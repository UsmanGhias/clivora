import 'package:supabase_flutter/supabase_flutter.dart';

/// Monthly Connect credit costs (must match SQL connect_spend_credits).
class ConnectCreditCosts {
  static const proposal = 1;
  static const contact = 1;
  static const publishNeed = 3;
  static const publishProfile = 3;
}

class ConnectCreditSummary {
  const ConnectCreditSummary({
    required this.plan,
    required this.allowance,
    required this.balance,
    required this.periodStart,
    required this.periodEnd,
    required this.legacyUnlimited,
    this.grandfatherUntil,
  });

  final String plan;
  final int allowance;
  final int balance;
  final DateTime? periodStart;
  final DateTime? periodEnd;
  final bool legacyUnlimited;
  final DateTime? grandfatherUntil;

  factory ConnectCreditSummary.fromRow(Map<String, dynamic> row) {
    DateTime? parse(dynamic v) => v == null ? null : DateTime.tryParse(v.toString());
    return ConnectCreditSummary(
      plan: row['plan']?.toString() ?? 'free',
      allowance: (row['allowance'] as num?)?.toInt() ?? 0,
      balance: (row['balance'] as num?)?.toInt() ?? 0,
      periodStart: parse(row['period_start']),
      periodEnd: parse(row['period_end']),
      legacyUnlimited: row['legacy_unlimited'] == true,
      grandfatherUntil: parse(row['grandfather_until']),
    );
  }

  String get label {
    if (legacyUnlimited) {
      final until = grandfatherUntil;
      if (until == null) return 'Unlimited (grandfathered)';
      return 'Unlimited until ${until.toLocal().toIso8601String().split('T').first}';
    }
    return '$balance / $allowance credits';
  }
}

class ConnectCreditException implements Exception {
  ConnectCreditException(this.code, [this.detail]);
  final String code;
  final String? detail;

  String get message {
    switch (code) {
      case 'INSUFFICIENT_CREDITS':
        return 'Not enough Connect credits this month.';
      case 'PROFILE_INCOMPLETE':
        return 'Complete your Connect profile (60%+) and confirm email first.';
      case 'ACTION_NOT_ALLOWED':
        return 'This Connect action is not allowed.';
      case 'DUPLICATE_ACTION':
        return 'That action was already processed.';
      default:
        return detail ?? 'Connect action failed';
    }
  }

  @override
  String toString() => message;
}

ConnectCreditException mapConnectRpcError(Object error) {
  final raw = error is PostgrestException
      ? (error.message)
      : error.toString();
  final upper = raw.toUpperCase();
  for (final code in const [
    'INSUFFICIENT_CREDITS',
    'PROFILE_INCOMPLETE',
    'ACTION_NOT_ALLOWED',
    'DUPLICATE_ACTION',
    'AUTH_REQUIRED',
  ]) {
    if (upper.contains(code)) return ConnectCreditException(code, raw);
  }
  return ConnectCreditException('UNKNOWN', raw);
}

class ProposalFeeBreakdown {
  const ProposalFeeBreakdown({
    required this.grossMinor,
    required this.clivoraNetMinor,
    required this.upworkNetMinor,
    required this.upworkSavedMinor,
    required this.fiverrNetMinor,
    required this.fiverrSavedMinor,
  });

  final int grossMinor;
  final int clivoraNetMinor;
  final int upworkNetMinor;
  final int upworkSavedMinor;
  final int fiverrNetMinor;
  final int fiverrSavedMinor;

  double get gross => grossMinor / 100.0;
  double get clivoraNet => clivoraNetMinor / 100.0;
  double get upworkNet => upworkNetMinor / 100.0;
  double get upworkSaved => upworkSavedMinor / 100.0;
  double get fiverrNet => fiverrNetMinor / 100.0;
  double get fiverrSaved => fiverrSavedMinor / 100.0;
}

/// Computes exact integer minor-unit take-home savings on Clivora (0% fee) vs
/// Upwork (10% fee) and Fiverr (20% fee).
ProposalFeeBreakdown calculateProposalFeeBreakdown(double amount) {
  if (!amount.isFinite || amount <= 0) {
    return const ProposalFeeBreakdown(
      grossMinor: 0,
      clivoraNetMinor: 0,
      upworkNetMinor: 0,
      upworkSavedMinor: 0,
      fiverrNetMinor: 0,
      fiverrSavedMinor: 0,
    );
  }
  final grossMinor = (amount * 100).round();
  final upworkFeeMinor = (grossMinor * 10 / 100).round();
  final fiverrFeeMinor = (grossMinor * 20 / 100).round();
  return ProposalFeeBreakdown(
    grossMinor: grossMinor,
    clivoraNetMinor: grossMinor,
    upworkNetMinor: grossMinor - upworkFeeMinor,
    upworkSavedMinor: upworkFeeMinor,
    fiverrNetMinor: grossMinor - fiverrFeeMinor,
    fiverrSavedMinor: fiverrFeeMinor,
  );
}

/// Computes remaining time in the deterministic 14-day escrow review window.
String formatAutoReleaseCountdown(String? submittedAtIso, {DateTime? now}) {
  if (submittedAtIso == null || submittedAtIso.trim().isEmpty) {
    return '14-Day Auto-Release Protection: Work submitted for review.';
  }
  final submittedAt = DateTime.tryParse(submittedAtIso);
  if (submittedAt == null) {
    return '14-Day Auto-Release Protection: Work submitted for review.';
  }
  final deadline = submittedAt.toUtc().add(const Duration(days: 14));
  final current = (now ?? DateTime.now()).toUtc();
  final remaining = deadline.difference(current);
  if (remaining <= Duration.zero) {
    return '14-day review window elapsed - eligible for release.';
  }
  final days = remaining.inDays;
  final hours = remaining.inHours % 24;
  if (days > 0) {
    return '14-Day Auto-Release: ${days}d ${hours}h left in review window.';
  }
  final displayHours = hours > 0 ? hours : 1;
  return '14-Day Auto-Release: ${displayHours}h left in review window.';
}
