import 'package:famon_core/famon_core.dart';
import 'package:test/test.dart';

void main() {
  group('parseLogcatTimestamp', () {
    test('parses Android MM-DD timestamps against the reference year', () {
      expect(
        parseLogcatTimestamp(
          '12-05 22:07:24.320',
          reference: DateTime(2026, 12, 9),
        ),
        equals(DateTime(2026, 12, 5, 22, 7, 24, 320)),
      );
    });

    test('parses iOS YYYY-MM-DD timestamps', () {
      expect(
        parseLogcatTimestamp('2026-12-05 21:55:33.844'),
        equals(DateTime(2026, 12, 5, 21, 55, 33, 844)),
      );
    });

    test('keeps the logged year regardless of the reference', () {
      expect(
        parseLogcatTimestamp(
          '2024-01-15 10:30:45.123',
          reference: DateTime(2026, 12, 9),
        ),
        equals(DateTime(2024, 1, 15, 10, 30, 45, 123)),
      );
    });

    test('parses microseconds and ignores digits beyond them', () {
      expect(
        parseLogcatTimestamp('2026-12-05 21:55:33.844512'),
        equals(DateTime(2026, 12, 5, 21, 55, 33, 844, 512)),
      );
      expect(
        parseLogcatTimestamp('2026-12-05 21:55:33.8445129'),
        equals(DateTime(2026, 12, 5, 21, 55, 33, 844, 512)),
      );
    });

    test('parses short fractions and whole seconds', () {
      expect(
        parseLogcatTimestamp('2026-12-05 21:55:33.8'),
        equals(DateTime(2026, 12, 5, 21, 55, 33, 800)),
      );
      expect(
        parseLogcatTimestamp('2026-12-05 21:55:33'),
        equals(DateTime(2026, 12, 5, 21, 55, 33)),
      );
    });

    test('returns null for unrecognized text', () {
      expect(parseLogcatTimestamp('21:55:33.844'), isNull);
      expect(parseLogcatTimestamp('not a timestamp'), isNull);
    });
  });
}
