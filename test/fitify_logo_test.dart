import 'package:fitify/core/widgets/fitify_logo.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('logo keeps the 5:2 mark ratio and paints', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Center(child: FitifyLogo(width: 200)),
    ));
    final size = tester.getSize(find.byType(FitifyLogo));
    expect(size, const Size(200, 80));
    expect(find.bySemanticsLabel('Fitify'), findsOneWidget);
  });

  testWidgets('app icon tile is square and holds the mark', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Center(child: FitifyAppIcon(size: 100)),
    ));
    expect(tester.getSize(find.byType(FitifyAppIcon)), const Size(100, 100));
    expect(tester.getSize(find.byType(FitifyLogo)), const Size(80, 32));
  });
}
