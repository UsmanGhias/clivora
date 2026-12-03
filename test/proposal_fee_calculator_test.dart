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
}
