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
}
