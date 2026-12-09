import 'package:flutter_test/flutter_test.dart';

import 'package:clivora/core/services/marketplace/connect_credits.dart';

void main() {
  test('calculateProposalFeeBreakdown computes exact minor-unit fee savings', () {
    final b = calculateProposalFeeBreakdown(2500);
    expect(b.grossMinor, 250000);
    expect(b.clivoraNetMinor, 250000);
    expect(b.upworkNetMinor, 225000);
    expect(b.upworkSavedMinor, 25000);
    expect(b.fiverrNetMinor, 200000);
    expect(b.fiverrSavedMinor, 50000);
    expect(b.clivoraNet, 2500.0);
    expect(b.upworkSaved, 250.0);
    expect(b.fiverrSaved, 500.0);
  });

  test('calculateProposalFeeBreakdown handles zero and negative amounts safely', () {
    expect(calculateProposalFeeBreakdown(0).grossMinor, 0);
    expect(calculateProposalFeeBreakdown(-50).clivoraNetMinor, 0);
    expect(calculateProposalFeeBreakdown(double.nan).upworkSavedMinor, 0);
  });

  test('formatAutoReleaseCountdown reports days/hours, sub-day hours, and elapsed state', () {
    const submitted = '2026-12-01T00:00:00.000Z';
    expect(
      formatAutoReleaseCountdown(
        submitted,
        now: DateTime.utc(2026, 12, 3, 6, 0),
      ),
      '14-Day Auto-Release: 11d 18h left in review window.',
    );
    expect(
      formatAutoReleaseCountdown(
        submitted,
        now: DateTime.utc(2026, 12, 14, 18, 0),
      ),
      '14-Day Auto-Release: 6h left in review window.',
    );
    expect(
      formatAutoReleaseCountdown(
        submitted,
        now: DateTime.utc(2026, 12, 16, 0, 0),
      ),
      '14-day review window elapsed - eligible for release.',
    );
    expect(
      formatAutoReleaseCountdown(null),
      '14-Day Auto-Release Protection: Work submitted for review.',
    );
  });

  test('computeMobileEscrowSummary calculates exact minor-unit totals and savings', () {
    final summary = computeMobileEscrowSummary([
      {'amount': 500, 'status': 'pending_funding'},
      {'amount': 1000, 'status': 'funded'},
      {'amount': 250.5, 'status': 'submitted'},
      {'amount': 750, 'status': 'released'},
      {'amount': -20, 'status': 'disputed'},
    ]);
    expect(summary.totalCount, 5);
    expect(summary.pendingMinor, 50000);
    expect(summary.lockedMinor, 100000);
    expect(summary.inReviewMinor, 25050);
    expect(summary.releasedMinor, 75000);
    expect(summary.disputedMinor, 0);
    expect(summary.totalVolumeMinor, 250050);
    expect(summary.locked, 1250.5);
    expect(summary.freelancerSavedVsUpwork, 250.05);
    expect(summary.clientSavedVsUpwork, 199.79);
  });

  test('resolveProposalTitle and formatProposalReadReceipt handle fallbacks', () {
    expect(
      resolveProposalTitle(
        needTitle: 'Flutter POS Build',
        jobTitle: 'Senior Engineer',
        clientName: 'Acme',
        isClientView: false,
      ),
      'Flutter POS Build',
    );
    expect(
      resolveProposalTitle(
        needTitle: null,
        jobTitle: null,
        clientName: 'Northwind',
        isClientView: false,
      ),
      'Role at Northwind',
    );
    expect(
      resolveProposalTitle(
        needTitle: null,
        jobTitle: null,
        clientName: 'Northwind',
        isClientView: true,
      ),
      'Proposal for Northwind',
    );
    expect(formatProposalReadReceipt(false, null, 'pending'), isNull);
    expect(formatProposalReadReceipt(true, null, 'viewed'), 'Opened by client');
    expect(
      formatProposalReadReceipt(true, '2026-12-03T10:00:00.000Z', 'viewed'),
      contains('Opened by client ('),
    );
  });

  test('isMarketplaceJobListing treats direct Clivora jobs and crawled jobs as jobs, not need posts', () {
    expect(
      isMarketplaceJobListing({
        'id': 'job-1',
        'entry_kind': 'job',
        'is_crawled_job': false,
        'company_name': '',
      }),
      isTrue,
    );
    expect(
      isMarketplaceJobListing({
        'id': 'job-2',
        'is_crawled_job': false,
        'company_name': 'CODCrafters',
      }),
      isTrue,
    );
    expect(
      isMarketplaceJobListing({
        'id': 'need-1',
        'entry_kind': 'need',
        'is_crawled_job': false,
      }),
      isFalse,
    );
  });

  test('buildMobileMilestoneSplitPlan generates exact-sum milestone splits', () {
    final two = buildMobileMilestoneSplitPlan(
      totalAmount: 1001,
      totalDays: 15,
      template: 'two_phase',
    );
    expect(two, contains('1. Kickoff & Core Implementation (\$500.50 USD) - Day 1 to Day 8'));
    expect(two, contains('2. QA, Revisions & Production Handoff (\$500.50 USD) - Day 9 to Day 15'));

    final three = buildMobileMilestoneSplitPlan(
      totalAmount: 3000,
      totalDays: 20,
      template: 'three_phase',
    );
    expect(three, contains('1. Architecture, Schema & Wireframes (\$900 USD) - Day 1 to Day 5'));
    expect(three, contains('2. Core Build & Staging Demo (\$1200 USD) - Day 6 to Day 15'));
    expect(three, contains('3. Testing, Launch & Handover (\$900 USD) - Day 16 to Day 20'));
  });

  test('formatProposalCounterpartLabel avoids leaking private client names before hire', () {
    expect(
      formatProposalCounterpartLabel(
        isClient: false,
        status: 'pending',
        counterpartName: 'PrivateUser',
        isPublicJob: false,
      ),
      'Client: Hidden until hire',
    );
    expect(
      formatProposalCounterpartLabel(
        isClient: false,
        status: 'pending',
        counterpartName: 'Acme Studio',
        isPublicJob: true,
      ),
      'Company: Acme Studio',
    );
    expect(
      formatProposalCounterpartLabel(
        isClient: false,
        status: 'accepted',
        counterpartName: 'Acme Studio',
        isPublicJob: false,
      ),
      'Client: Acme Studio',
    );
    expect(
      formatProposalCounterpartLabel(
        isClient: true,
        status: 'pending',
        counterpartName: 'Ali Raza',
      ),
      'Candidate: Ali Raza',
    );
  });

  test('summarizeMobileProposals and sortMobileProposals match web KPI semantics', () {
    final sample = [
      {
        'id': 'p1',
        'amount': 2500,
        'timeline_days': 14,
        'status': 'pending',
        'is_viewed': false,
        'created_at': '2026-12-01T10:00:00.000Z',
      },
      {
        'id': 'p2',
        'amount': 1200,
        'timeline_days': 21,
        'status': 'accepted',
        'is_viewed': true,
        'created_at': '2026-12-03T10:00:00.000Z',
      },
      {
        'id': 'p3',
        'amount': 3800,
        'timeline_days': 7,
        'status': 'declined',
        'is_viewed': false,
        'created_at': '2026-12-02T10:00:00.000Z',
      },
    ];

    expect(sortMobileProposals(sample, 'newest').map((e) => e['id']), ['p2', 'p3', 'p1']);
    expect(sortMobileProposals(sample, 'lowest_bid').map((e) => e['id']), ['p2', 'p1', 'p3']);
    expect(sortMobileProposals(sample, 'highest_bid').map((e) => e['id']), ['p3', 'p1', 'p2']);
    expect(sortMobileProposals(sample, 'fastest').map((e) => e['id']), ['p3', 'p1', 'p2']);

    final summary = summarizeMobileProposals(sample);
    expect(summary.totalCount, 3);
    expect(summary.activeCount, 1);
    expect(summary.hiredCount, 1);
    expect(summary.openedCount, 1);
    expect(summary.activeVolume, 2500);
    expect(summary.hiredVolume, 1200);
    expect(summary.averageBid, 2500);
    expect(summary.freelancerSavedVsUpwork, 370);
    expect(summary.clientSavedVsUpwork, 303.62);
  });

  test('extractMilestoneIdFromAcceptResult and buildEscrowCheckoutUri resolve milestone handoff', () {
    expect(
      extractMilestoneIdFromAcceptResult({
        'success': true,
        'milestone_id': 'ms-abc-123',
        'redirect_url': '/checkout/escrow?milestone=ms-abc-123',
      }),
      'ms-abc-123',
    );
    expect(
      extractMilestoneIdFromAcceptResult({
        'redirect_url': '/checkout/escrow?milestone=ms-from-url',
      }),
      'ms-from-url',
    );
    expect(extractMilestoneIdFromAcceptResult(null), isNull);
    expect(extractMilestoneIdFromAcceptResult({'milestone_id': '  '}), isNull);

    final uri = buildEscrowCheckoutUri('ms-abc-123');
    expect(uri.toString(), 'https://clivora.io/checkout/escrow?milestone=ms-abc-123');
  });
}
