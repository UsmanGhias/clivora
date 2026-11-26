import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// Authenticated backup encryption using PBKDF2-HMAC-SHA256 + AES-256-CTR +
/// Encrypt-then-MAC (HMAC-SHA256). Implemented in pure Dart over `package:crypto`
/// with zero third-party native dependencies.
class BackupCrypto {
  static const int currentVersion = 2;
  static const int defaultIterations = 100000;
  static const _macDomain = 'clivora-backup-v2';

  static Uint8List randomBytes(int length) {
    final rng = Random.secure();
    return Uint8List.fromList(List<int>.generate(length, (_) => rng.nextInt(256)));
  }

  static bool constantTimeEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }

  /// PBKDF2-HMAC-SHA256 key derivation (RFC 2898 / NIST SP 800-132).
  static Uint8List pbkdf2HmacSha256({
    required List<int> password,
    required List<int> salt,
    int iterations = defaultIterations,
    int dkLen = 64,
  }) {
    if (iterations < 1 || dkLen < 1) {
      throw ArgumentError('Invalid PBKDF2 parameters');
    }
    final hmac = Hmac(sha256, password);
    const hLen = 32;
    final blocks = (dkLen + hLen - 1) ~/ hLen;
    final out = Uint8List(blocks * hLen);

    for (var blockIndex = 1; blockIndex <= blocks; blockIndex++) {
      final initialInput = Uint8List(salt.length + 4)
        ..setAll(0, salt)
        ..[salt.length] = (blockIndex >> 24) & 0xff
        ..[salt.length + 1] = (blockIndex >> 16) & 0xff
        ..[salt.length + 2] = (blockIndex >> 8) & 0xff
        ..[salt.length + 3] = blockIndex & 0xff;

      var u = Uint8List.fromList(hmac.convert(initialInput).bytes);
      final t = Uint8List.fromList(u);
      for (var i = 2; i <= iterations; i++) {
        u = Uint8List.fromList(hmac.convert(u).bytes);
        for (var j = 0; j < hLen; j++) {
          t[j] ^= u[j];
        }
      }
      out.setRange((blockIndex - 1) * hLen, blockIndex * hLen, t);
    }
    return Uint8List.sublistView(out, 0, dkLen);
  }

  static Map<String, dynamic> encryptJson(
    String plaintextJson,
    String password, {
    int iterations = defaultIterations,
  }) {
    final salt = randomBytes(16);
    final iv = randomBytes(16);
    final derived = pbkdf2HmacSha256(
      password: utf8.encode(password),
      salt: salt,
      iterations: iterations,
      dkLen: 64,
    );
    final encKey = Uint8List.sublistView(derived, 0, 32);
    final macKey = Uint8List.sublistView(derived, 32, 64);

    final cipher = _aes256Ctr(encKey, iv, utf8.encode(plaintextJson));
    final mac = _computeMac(macKey, salt, iv, cipher);

    return {
      'encrypted': true,
      'v': currentVersion,
      'kdf': 'pbkdf2-hmac-sha256',
      'iter': iterations,
      'alg': 'aes-256-ctr+hmac-sha256',
      'salt': base64Encode(salt),
      'iv': base64Encode(iv),
      'cipher': base64Encode(cipher),
      'mac': base64Encode(mac),
    };
  }

  static String decryptEnvelope(Map<String, dynamic> envelope, String password) {
    final version = envelope['v'];
    if (version == currentVersion) {
      final iter = (envelope['iter'] as num?)?.toInt() ?? defaultIterations;
      if (iter < 10000 || iter > 2000000) {
        throw const FormatException('Unsupported key derivation parameters');
      }
      final salt = base64Decode(envelope['salt'] as String);
      final iv = base64Decode(envelope['iv'] as String);
      final cipher = base64Decode(envelope['cipher'] as String);
      final mac = base64Decode(envelope['mac'] as String);
      if (salt.length < 8 || iv.length != 16 || mac.length != 32) {
        throw const FormatException('Malformed encrypted backup header');
      }

      final derived = pbkdf2HmacSha256(
        password: utf8.encode(password),
        salt: salt,
        iterations: iter,
        dkLen: 64,
      );
      final encKey = Uint8List.sublistView(derived, 0, 32);
      final macKey = Uint8List.sublistView(derived, 32, 64);

      final expectedMac = _computeMac(macKey, salt, iv, cipher);
      if (!constantTimeEquals(mac, expectedMac)) {
        throw const FormatException('Incorrect password or corrupted backup');
      }

      final plain = _aes256Ctr(encKey, iv, cipher);
      try {
        return utf8.decode(plain);
      } catch (_) {
        throw const FormatException('Incorrect password or corrupted backup');
      }
    }

    // Legacy v1 compatibility (base64 XOR with SHA-256)
    final legacyPayload = envelope['payload'];
    if (legacyPayload is String) {
      final key = sha256.convert(utf8.encode(password)).bytes;
      final bytes = base64Decode(legacyPayload);
      final out = List<int>.generate(bytes.length, (i) => bytes[i] ^ key[i % key.length]);
      try {
        return utf8.decode(out);
      } catch (_) {
        throw const FormatException('Incorrect password or corrupted backup');
      }
    }

    throw const FormatException('Unsupported encrypted backup format');
  }

  static Uint8List _computeMac(
    Uint8List macKey,
    List<int> salt,
    List<int> iv,
    List<int> cipher,
  ) {
    final domain = utf8.encode(_macDomain);
    final input = BytesBuilder(copy: false)
      ..add(domain)
      ..add(salt)
      ..add(iv)
      ..add(cipher);
    return Uint8List.fromList(Hmac(sha256, macKey).convert(input.takeBytes()).bytes);
  }

  /// AES-256 CTR stream cipher (FIPS-197 block cipher over 128-bit incrementing counter).
  static Uint8List _aes256Ctr(Uint8List key, Uint8List iv, List<int> data) {
    if (key.length != 32) throw ArgumentError('AES-256 key must be 32 bytes');
    if (iv.length != 16) throw ArgumentError('AES-CTR IV must be 16 bytes');
    final roundKeys = _expandAes256Key(key);
    final counter = Uint8List.fromList(iv);
    final keystream = Uint8List(16);
    final out = Uint8List(data.length);

    for (var offset = 0; offset < data.length; offset += 16) {
      aes256EncryptBlock(roundKeys, counter, keystream);
      final chunk = min(16, data.length - offset);
      for (var i = 0; i < chunk; i++) {
        out[offset + i] = data[offset + i] ^ keystream[i];
      }
      for (var c = 15; c >= 0; c--) {
        counter[c] = (counter[c] + 1) & 0xff;
        if (counter[c] != 0) break;
      }
    }
    return out;
  }

  /// Exposed for unit testing against NIST FIPS-197 Appendix C.3 AES-256 KAT.
  static Uint8List encryptBlockForTest(Uint8List key, Uint8List block) {
    final rk = _expandAes256Key(key);
    final out = Uint8List(16);
    aes256EncryptBlock(rk, block, out);
    return out;
  }

  static const _sbox = <int>[
    0x63,0x7c,0x77,0x7b,0xf2,0x6b,0x6f,0xc5,0x30,0x01,0x67,0x2b,0xfe,0xd7,0xab,0x76,
    0xca,0x82,0xc9,0x7d,0xfa,0x59,0x47,0xf0,0xad,0xd4,0xa2,0xaf,0x9c,0xa4,0x72,0xc0,
    0xb7,0xfd,0x93,0x26,0x36,0x3f,0xf7,0xcc,0x34,0xa5,0xe5,0xf1,0x71,0xd8,0x31,0x15,
    0x04,0xc7,0x23,0xc3,0x18,0x96,0x05,0x9a,0x07,0x12,0x80,0xe2,0xeb,0x27,0xb2,0x75,
    0x09,0x83,0x2c,0x1a,0x1b,0x6e,0x5a,0xa0,0x52,0x3b,0xd6,0xb3,0x29,0xe3,0x2f,0x84,
    0x53,0xd1,0x00,0xed,0x20,0xfc,0xb1,0x5b,0x6a,0xcb,0xbe,0x39,0x4a,0x4c,0x58,0xcf,
    0xd0,0xef,0xaa,0xfb,0x43,0x4d,0x33,0x85,0x45,0xf9,0x02,0x7f,0x50,0x3c,0x9f,0xa8,
    0x51,0xa3,0x40,0x8f,0x92,0x9d,0x38,0xf5,0xbc,0xb6,0xda,0x21,0x10,0xff,0xf3,0xd2,
    0xcd,0x0c,0x13,0xec,0x5f,0x97,0x44,0x17,0xc4,0xa7,0x7e,0x3d,0x64,0x5d,0x19,0x73,
    0x60,0x81,0x4f,0xdc,0x22,0x2a,0x90,0x88,0x46,0xee,0xb8,0x14,0xde,0x5e,0x0b,0xdb,
    0xe0,0x32,0x3a,0x0a,0x49,0x06,0x24,0x5c,0xc2,0xd3,0xac,0x62,0x91,0x95,0xe4,0x79,
    0xe7,0xc8,0x37,0x6d,0x8d,0xd5,0x4e,0xa9,0x6c,0x56,0xf4,0xea,0x65,0x7a,0xae,0x08,
    0xba,0x78,0x25,0x2e,0x1c,0xa6,0xb4,0xc6,0xe8,0xdd,0x74,0x1f,0x4b,0xbd,0x8b,0x8a,
    0x70,0x3e,0xb5,0x66,0x48,0x03,0xf6,0x0e,0x61,0x35,0x57,0xb9,0x86,0xc1,0x1d,0x9e,
    0xe1,0xf8,0x98,0x11,0x69,0xd9,0x8e,0x94,0x9b,0x1e,0x87,0xe9,0xce,0x55,0x28,0xdf,
    0x8c,0xa1,0x89,0x0d,0xbf,0xe6,0x42,0x68,0x41,0x99,0x2d,0x0f,0xb0,0x54,0xbb,0x16,
  ];

  static const _rcon = <int>[0x01, 0x02, 0x04, 0x08, 0x10, 0x20, 0x40];

  static Uint8List _expandAes256Key(Uint8List key) {
    final rk = Uint8List(240);
    rk.setRange(0, 32, key);
    var bytesGenerated = 32;
    var rconIdx = 0;
    final temp = Uint8List(4);

    while (bytesGenerated < 240) {
      temp[0] = rk[bytesGenerated - 4];
      temp[1] = rk[bytesGenerated - 3];
      temp[2] = rk[bytesGenerated - 2];
      temp[3] = rk[bytesGenerated - 1];

      if (bytesGenerated % 32 == 0) {
        final t0 = temp[0];
        temp[0] = _sbox[temp[1]] ^ _rcon[rconIdx++];
        temp[1] = _sbox[temp[2]];
        temp[2] = _sbox[temp[3]];
        temp[3] = _sbox[t0];
      } else if (bytesGenerated % 32 == 16) {
        temp[0] = _sbox[temp[0]];
        temp[1] = _sbox[temp[1]];
        temp[2] = _sbox[temp[2]];
        temp[3] = _sbox[temp[3]];
      }

      for (var i = 0; i < 4; i++) {
        rk[bytesGenerated] = rk[bytesGenerated - 32] ^ temp[i];
        bytesGenerated++;
      }
    }
    return rk;
  }

  static int _xtime(int a) => ((a << 1) ^ ((a & 0x80) != 0 ? 0x1b : 0)) & 0xff;

  static void aes256EncryptBlock(Uint8List rk, Uint8List input, Uint8List output) {
    final s = Uint8List.fromList(input);

    void addRoundKey(int round) {
      final offset = round * 16;
      for (var i = 0; i < 16; i++) {
        s[i] ^= rk[offset + i];
      }
    }

    void subBytesAndShiftRows() {
      final t = Uint8List(16);
      for (var i = 0; i < 16; i++) {
        t[i] = _sbox[s[i]];
      }
      // Column-major AES ShiftRows
      s[0] = t[0]; s[1] = t[5]; s[2] = t[10]; s[3] = t[15];
      s[4] = t[4]; s[5] = t[9]; s[6] = t[14]; s[7] = t[3];
      s[8] = t[8]; s[9] = t[13]; s[10] = t[2]; s[11] = t[7];
      s[12] = t[12]; s[13] = t[1]; s[14] = t[6]; s[15] = t[11];
    }

    void mixColumns() {
      for (var c = 0; c < 4; c++) {
        final i = c * 4;
        final a0 = s[i];
        final a1 = s[i + 1];
        final a2 = s[i + 2];
        final a3 = s[i + 3];
        final tmp = a0 ^ a1 ^ a2 ^ a3;
        s[i] = a0 ^ tmp ^ _xtime(a0 ^ a1);
        s[i + 1] = a1 ^ tmp ^ _xtime(a1 ^ a2);
        s[i + 2] = a2 ^ tmp ^ _xtime(a2 ^ a3);
        s[i + 3] = a3 ^ tmp ^ _xtime(a3 ^ a0);
      }
    }

    addRoundKey(0);
    for (var round = 1; round < 14; round++) {
      subBytesAndShiftRows();
      mixColumns();
      addRoundKey(round);
    }
    subBytesAndShiftRows();
    addRoundKey(14);
    output.setRange(0, 16, s);
  }
}
