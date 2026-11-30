import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final connectivityServiceProvider = Provider<ConnectivityService>((ref) {
  final service = ConnectivityService(ref);
  ref.onDispose(service.dispose);
  return service;
});

final isOnlineProvider = StreamProvider<bool>((ref) {
  return ref.watch(connectivityServiceProvider).onlineStream;
});

/// Tracks offline/online transitions cleanly, including cold-starts while offline.
class ConnectivityTransitionTracker {
  bool _wasOffline = false;
  bool? _lastOnline;

  void seedInitial(bool initialOnline) {
    if (_lastOnline != null) return;
    _lastOnline = initialOnline;
    _wasOffline = !initialOnline;
  }

  /// Returns `true` when transitioning from offline to online, `false` when
  /// transitioning to offline, or `null` when state is unchanged.
  bool? record(bool online) {
    if (_lastOnline == online) return null;
    bool? emitted;
    if (_wasOffline && online) {
      emitted = true;
    } else if (!online) {
      emitted = false;
    }
    _wasOffline = !online;
    _lastOnline = online;
    return emitted;
  }
}

/// Monitors network status and triggers sync when connection returns.
class ConnectivityService {
  ConnectivityService(this.ref);

  final Ref ref;

  final _connectivity = Connectivity();
  StreamSubscription<List<ConnectivityResult>>? _subscription;
  final _tracker = ConnectivityTransitionTracker();

  Stream<bool> get onlineStream async* {
    yield await isOnlineNow();
    await for (final results in _connectivity.onConnectivityChanged) {
      yield _isOnline(results);
    }
  }

  Future<bool> isOnlineNow() async {
    final results = await _connectivity.checkConnectivity();
    return _isOnline(results);
  }

  bool _isOnline(List<ConnectivityResult> results) {
    return results.any((r) => r != ConnectivityResult.none);
  }

  void startListening(void Function(bool online) onChange) {
    _subscription?.cancel();
    unawaited(
      isOnlineNow().then(_tracker.seedInitial).catchError((_) {}),
    );
    _subscription = _connectivity.onConnectivityChanged.listen((results) {
      final online = _isOnline(results);
      final emitted = _tracker.record(online);
      if (emitted != null) {
        onChange(emitted);
      }
    });
  }

  void dispose() {
    _subscription?.cancel();
    _subscription = null;
  }
}
