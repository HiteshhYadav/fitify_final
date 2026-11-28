import 'package:fitify/features/app/providers/units_controller.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('feet and inches never show 12 inches', () {
    // 182 cm = 71.65 in: rounds to 72 in = 6'0" (used to read 5'12").
    expect(UnitsController.ftIn(182), "6'0\"");
    expect(UnitsController.ftIn(180), "5'11\"");
    expect(UnitsController.ftIn(152.4), "5'0\"");
    expect(UnitsController.ftIn(167), "5'6\"");
    for (var cm = 120; cm <= 230; cm++) {
      final inches = int.parse(
          UnitsController.ftIn(cm).split("'")[1].replaceAll('"', ''));
      expect(inches, inInclusiveRange(0, 11), reason: '$cm cm');
    }
  });
}
