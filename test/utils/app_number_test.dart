import 'package:dieseldusel/utils/app_date.dart';
import 'package:dieseldusel/utils/app_number.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('app number parsing', () {
    test('parses German and English decimal formats', () {
      expect(tryParseAppDouble('1.234,56'), 1234.56);
      expect(tryParseAppDouble('1,234.56'), 1234.56);
      expect(tryParseAppDouble('59,31'), 59.31);
      expect(tryParseAppDouble('59.31'), 59.31);
      expect(tryParseAppDouble("1'234,56"), 1234.56);
    });

    test('parses integral decimals without multiplying them', () {
      expect(tryParseAppInt('155923.0'), 155923);
      expect(tryParseAppInt('155923,0'), 155923);
      expect(tryParseAppInt('155.923'), 155923);
      expect(tryParseAppInt('155,923'), 155923);
    });

    test('rejects malformed and fractional integer values', () {
      expect(tryParseAppDouble('1.23.4'), isNull);
      expect(tryParseAppDouble('12 EUR'), isNull);
      expect(tryParseAppDouble(double.nan), isNull);
      expect(tryParseAppInt('155923.5'), isNull);
    });
  });

  group('strict app dates', () {
    test('accepts supported dates and rejects overflow dates', () {
      expect(tryParseAppDate('2026-03-08'), DateTime(2026, 3, 8));
      expect(tryParseAppDate('08.03.2026'), DateTime(2026, 3, 8));
      expect(tryParseAppDate('2026-02-30'), isNull);
    });

    test('normalization no longer silently substitutes today', () {
      expect(() => normalizeAppDate('not-a-date'), throwsFormatException);
    });
  });
}
