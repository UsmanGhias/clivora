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

class MobileEscrowSummary {
  const MobileEscrowSummary({
    required this.totalCount,
    required this.pendingMinor,
    required this.lockedMinor,
    required this.inReviewMinor,
    required this.releasedMinor,
    required this.disputedMinor,
    required this.totalVolumeMinor,
    required this.freelancerFeeSavedVsUpworkMinor,
    required this.clientFeeSavedVsUpworkMinor,
  });

  final int totalCount;
  final int pendingMinor;
  final int lockedMinor;
  final int inReviewMinor;
  final int releasedMinor;
  final int disputedMinor;
  final int totalVolumeMinor;
  final int freelancerFeeSavedVsUpworkMinor;
  final int clientFeeSavedVsUpworkMinor;

  double get pending => pendingMinor / 100.0;
  double get locked => (lockedMinor + inReviewMinor) / 100.0;
  double get inReview => inReviewMinor / 100.0;
  double get released => releasedMinor / 100.0;
  double get disputed => disputedMinor / 100.0;
  double get freelancerSavedVsUpwork => freelancerFeeSavedVsUpworkMinor / 100.0;
  double get clientSavedVsUpwork => clientFeeSavedVsUpworkMinor / 100.0;
}

/// Computes exact minor-unit escrow totals and 0% fee savings across milestones.
MobileEscrowSummary computeMobileEscrowSummary(List<Map<String, dynamic>> milestones) {
  var pendingMinor = 0;
  var lockedMinor = 0;
  var inReviewMinor = 0;
  var releasedMinor = 0;
  var disputedMinor = 0;
  var totalMinor = 0;

  for (final m in milestones) {
    final rawAmt = double.tryParse(m['amount']?.toString() ?? '0') ?? 0;
    final minor = rawAmt.isFinite && rawAmt > 0 ? (rawAmt * 100).round() : 0;
    final status = (m['status']?.toString() ?? '').toLowerCase();
    totalMinor += minor;

    if (status == 'pending' || status == 'pending_funding') {
      pendingMinor += minor;
    } else if (status == 'funded') {
      lockedMinor += minor;
    } else if (status == 'submitted') {
      inReviewMinor += minor;
    } else if (status == 'released') {
      releasedMinor += minor;
    } else if (status == 'disputed') {
      disputedMinor += minor;
    }
  }

  return MobileEscrowSummary(
    totalCount: milestones.length,
    pendingMinor: pendingMinor,
    lockedMinor: lockedMinor,
    inReviewMinor: inReviewMinor,
    releasedMinor: releasedMinor,
    disputedMinor: disputedMinor,
    totalVolumeMinor: totalMinor,
    freelancerFeeSavedVsUpworkMinor: (totalMinor * 10 / 100).round(),
    clientFeeSavedVsUpworkMinor: (totalMinor * 799 / 10000).round(),
  );
}

/// Resolves human-readable title for a Connect proposal from job/need/client context.
String resolveProposalTitle({
  String? needTitle,
  String? jobTitle,
  String? clientName,
  required bool isClientView,
}) {
  final need = needTitle?.trim() ?? '';
  if (need.isNotEmpty) return need;
  final job = jobTitle?.trim() ?? '';
  if (job.isNotEmpty) return job;
  final client = clientName?.trim() ?? '';
  if (client.isNotEmpty) {
    return isClientView ? 'Proposal for $client' : 'Role at $client';
  }
  return isClientView ? 'Job proposal' : 'Direct proposal';
}

/// Formats a client read-receipt badge string when a proposal has been opened.
String? formatProposalReadReceipt(
  bool isViewed,
  String? viewedAtIso,
  String? status,
) {
  final s = (status ?? '').toLowerCase();
  if (!isViewed && s != 'viewed') return null;
  if (viewedAtIso != null && viewedAtIso.trim().isNotEmpty) {
    final parsed = DateTime.tryParse(viewedAtIso);
    if (parsed != null) {
      final local = parsed.toLocal();
      final mm = local.month.toString().padLeft(2, '0');
      final dd = local.day.toString().padLeft(2, '0');
      return 'Opened by client ($mm/$dd)';
    }
  }
  return 'Opened by client';
}

/// Returns true when a Connect feed item represents a `connect_jobs` listing
/// (direct Clivora client job or crawled opportunity) rather than a
/// `connect_need_posts` contact-only brief.
bool isMarketplaceJobListing(Map<String, dynamic> row) {
  final kind = row['entry_kind']?.toString().trim().toLowerCase();
  if (kind == 'job') return true;
  if (kind == 'need') return false;
  if (row['is_crawled_job'] == true) return true;
  final company = row['company_name']?.toString().trim() ?? '';
  return company.isNotEmpty;
}

String _formatMilestoneAmount(int minorUnits) {
  final whole = minorUnits ~/ 100;
  final cents = minorUnits % 100;
  if (cents == 0) return '\$$whole USD';
  return '\$${(minorUnits / 100).toStringAsFixed(2)} USD';
}

/// Builds a dollar-exact milestone breakdown string for mobile proposal pitches.
String buildMobileMilestoneSplitPlan({
  required double totalAmount,
  required int totalDays,
  required String template,
}) {
  final safeDays = totalDays > 0 ? totalDays : 14;
  final safeMinor =
      totalAmount.isFinite && totalAmount > 0 ? (totalAmount * 100).round() : 0;
  final hasAmount = safeMinor > 0;

  if (template == 'two_phase') {
    final p1Minor = (safeMinor * 0.5).round();
    final p2Minor = safeMinor - p1Minor;
    final d1 = (safeDays * 0.5).round().clamp(1, safeDays);
    final d2 = (safeDays - d1) > 0 ? (safeDays - d1) : 1;
    final l1 = hasAmount ? ' (${_formatMilestoneAmount(p1Minor)})' : ' (50%)';
    final l2 = hasAmount ? ' (${_formatMilestoneAmount(p2Minor)})' : ' (50%)';
    return [
      '1. Kickoff & Core Implementation$l1 - Day 1 to Day $d1',
      '2. QA, Revisions & Production Handoff$l2 - Day ${d1 + 1} to Day ${d1 + d2}',
    ].join('\n');
  }

  final p1Minor = (safeMinor * 0.3).round();
  final p2Minor = (safeMinor * 0.4).round();
  final p3Minor = safeMinor - p1Minor - p2Minor;
  final d1 = (safeDays * 0.25).round().clamp(1, safeDays);
  final d2 = (safeDays * 0.5).round().clamp(1, safeDays);
  final d3 = (safeDays - d1 - d2) > 0 ? (safeDays - d1 - d2) : 1;
  final l1 = hasAmount ? ' (${_formatMilestoneAmount(p1Minor)})' : ' (30%)';
  final l2 = hasAmount ? ' (${_formatMilestoneAmount(p2Minor)})' : ' (40%)';
  final l3 = hasAmount ? ' (${_formatMilestoneAmount(p3Minor)})' : ' (30%)';
  return [
    '1. Architecture, Schema & Wireframes$l1 - Day 1 to Day $d1',
    '2. Core Build & Staging Demo$l2 - Day ${d1 + 1} to Day ${d1 + d2}',
    '3. Testing, Launch & Handover$l3 - Day ${d1 + d2 + 1} to Day ${d1 + d2 + d3}',
  ].join('\n');
}

/// Formats the proposal counterpart line without leaking private need client names
/// prior to hire while still showing public company names on Connect job postings.
String formatProposalCounterpartLabel({
  required bool isClient,
  required String status,
  required String counterpartName,
  bool isPublicJob = false,
}) {
  if (isClient) {
    return 'Candidate: $counterpartName';
  }
  final s = status.toLowerCase();
  if (s == 'accepted') {
    return 'Client: $counterpartName';
  }
  if (isPublicJob && counterpartName.trim().isNotEmpty && counterpartName != 'Client') {
    return 'Company: $counterpartName';
  }
  return 'Client: Hidden until hire';
}

class MobileProposalSummary {
  const MobileProposalSummary({
    required this.totalCount,
    required this.activeCount,
    required this.hiredCount,
    required this.openedCount,
    required this.activeMinor,
    required this.hiredMinor,
    required this.averageMinor,
    required this.freelancerSavedVsUpworkMinor,
    required this.clientSavedVsUpworkMinor,
  });

  final int totalCount;
  final int activeCount;
  final int hiredCount;
  final int openedCount;
  final int activeMinor;
  final int hiredMinor;
  final int averageMinor;
  final int freelancerSavedVsUpworkMinor;
  final int clientSavedVsUpworkMinor;

  double get activeVolume => activeMinor / 100.0;
  double get hiredVolume => hiredMinor / 100.0;
  double get averageBid => averageMinor / 100.0;
  double get freelancerSavedVsUpwork => freelancerSavedVsUpworkMinor / 100.0;
  double get clientSavedVsUpwork => clientSavedVsUpworkMinor / 100.0;
}

/// Summarizes mobile Connect proposals in integer minor units.
MobileProposalSummary summarizeMobileProposals(List<Map<String, dynamic>> rows) {
  if (rows.isEmpty) {
    return const MobileProposalSummary(
      totalCount: 0,
      activeCount: 0,
      hiredCount: 0,
      openedCount: 0,
      activeMinor: 0,
      hiredMinor: 0,
      averageMinor: 0,
      freelancerSavedVsUpworkMinor: 0,
      clientSavedVsUpworkMinor: 0,
    );
  }

  var activeCount = 0;
  var hiredCount = 0;
  var openedCount = 0;
  var activeMinor = 0;
  var hiredMinor = 0;
  var totalMinor = 0;
  var highestMinor = 0;

  for (final r in rows) {
    final status = (r['status']?.toString() ?? 'pending').toLowerCase();
    final amt = double.tryParse(r['amount']?.toString() ?? '0') ?? 0;
    final minor = amt.isFinite && amt > 0 ? (amt * 100).round() : 0;
    totalMinor += minor;
    if (minor > highestMinor) highestMinor = minor;

    if (r['is_viewed'] == true ||
        status == 'viewed' ||
        status == 'shortlisted' ||
        status == 'accepted') {
      openedCount += 1;
    }

    if (status == 'accepted') {
      hiredCount += 1;
      hiredMinor += minor;
    } else if (status != 'declined' && status != 'withdrawn') {
      activeCount += 1;
      activeMinor += minor;
    }
  }

  final savingsMinor = activeMinor + hiredMinor;
  return MobileProposalSummary(
    totalCount: rows.length,
    activeCount: activeCount,
    hiredCount: hiredCount,
    openedCount: openedCount,
    activeMinor: activeMinor,
    hiredMinor: hiredMinor,
    averageMinor: (totalMinor / rows.length).round(),
    freelancerSavedVsUpworkMinor: (savingsMinor * 10 / 100).round(),
    clientSavedVsUpworkMinor: (highestMinor * 799 / 10000).round(),
  );
}

/// Sorts mobile proposal rows by newest, lowest_bid, highest_bid, or fastest.
List<Map<String, dynamic>> sortMobileProposals(
  List<Map<String, dynamic>> rows,
  String sortBy,
) {
  final copy = List<Map<String, dynamic>>.from(rows);
  double amountOf(Map<String, dynamic> r) =>
      double.tryParse(r['amount']?.toString() ?? '0') ?? 0;
  int createdMs(Map<String, dynamic> r) =>
      DateTime.tryParse(r['created_at']?.toString() ?? '')?.millisecondsSinceEpoch ?? 0;
  int daysOf(Map<String, dynamic> r) {
    final d = int.tryParse(r['timeline_days']?.toString() ?? '');
    return (d != null && d > 0) ? d : 1 << 30;
  }

  switch (sortBy) {
    case 'lowest_bid':
      copy.sort((a, b) {
        final cmp = amountOf(a).compareTo(amountOf(b));
        return cmp != 0 ? cmp : createdMs(b).compareTo(createdMs(a));
      });
      break;
    case 'highest_bid':
      copy.sort((a, b) {
        final cmp = amountOf(b).compareTo(amountOf(a));
        return cmp != 0 ? cmp : createdMs(b).compareTo(createdMs(a));
      });
      break;
    case 'fastest':
      copy.sort((a, b) {
        final cmp = daysOf(a).compareTo(daysOf(b));
        return cmp != 0 ? cmp : amountOf(a).compareTo(amountOf(b));
      });
      break;
    case 'newest':
    default:
      copy.sort((a, b) => createdMs(b).compareTo(createdMs(a)));
      break;
  }
  return copy;
}

/// Extracts the newly created milestone ID from `accept_proposal_and_create_milestone`.
String? extractMilestoneIdFromAcceptResult(Map<String, dynamic>? result) {
  if (result == null) return null;
  final direct = result['milestone_id']?.toString().trim();
  if (direct != null && direct.isNotEmpty) return direct;
  final redirectUrl = result['redirect_url']?.toString().trim();
  if (redirectUrl == null || redirectUrl.isEmpty) return null;
  final uri = Uri.tryParse(redirectUrl);
  final fromQuery = uri?.queryParameters['milestone']?.trim();
  return (fromQuery != null && fromQuery.isNotEmpty) ? fromQuery : null;
}

/// Builds the canonical Clivora web escrow checkout URI for a milestone.
Uri buildEscrowCheckoutUri(String milestoneId) {
  return Uri.https('clivora.io', '/checkout/escrow', {
    'milestone': milestoneId.trim(),
  });
}
