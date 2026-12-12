import 'dart:convert';

import 'package:test/test.dart';

import '../../tool/famon_core_constraint.dart' as tool;

void main() {
  group('readConstraint', () {
    test('reads the dependency, not the path override', () {
      const pubspec = '''
dependencies:
  args: ^2.5.0
  famon_core: ^1.5.3
  get_it: ">=7.6.7 <10.0.0"

dependency_overrides:
  famon_core:
    path: packages/famon_core
''';
      expect(tool.readConstraint(pubspec), '^1.5.3');
    });

    test('strips quotes and a trailing comment', () {
      const pubspec = '''
dependencies:
  famon_core: ">=1.5.3 <2.0.0" # kept in step with the library
''';
      expect(tool.readConstraint(pubspec), '>=1.5.3 <2.0.0');
    });

    test('throws when the dependency is missing', () {
      expect(
        () => tool.readConstraint('dependencies:\n  args: ^2.5.0\n'),
        throwsFormatException,
      );
    });
  });

  group('VersionConstraint', () {
    bool allows(String constraint, String version) =>
        tool.VersionConstraint.parse(constraint)
            .allows(tool.Version.parse(version));

    test('caret admits compatible versions only', () {
      expect(allows('^1.5.3', '1.5.3'), isTrue);
      expect(allows('^1.5.3', '1.6.0'), isTrue);
      expect(allows('^1.5.3', '1.5.2'), isFalse);
      expect(allows('^1.5.3', '2.0.0'), isFalse);
      expect(allows('^1.5.3', '1.6.0-dev.1'), isFalse);
      expect(allows('^0.4.1', '0.4.9'), isTrue);
      expect(allows('^0.4.1', '0.5.0'), isFalse);
    });

    test('ranges and exact versions', () {
      expect(allows('>=1.5.3 <2.0.0', '1.9.9'), isTrue);
      expect(allows('>=1.5.3 <2.0.0', '2.0.0'), isFalse);
      expect(allows('>=1.5.3 <=1.6.0', '1.6.0'), isTrue);
      expect(allows('>=1.5.3', '9.0.0'), isTrue);
      expect(allows('1.5.3', '1.5.3'), isTrue);
      expect(allows('1.5.3', '1.5.4'), isFalse);
    });

    test('excludes prereleases of the next breaking version', () {
      for (final c in ['^1.6.0-dev.1', '>=1.6.0-dev.1 <2.0.0']) {
        expect(allows(c, '1.6.0-dev.1'), isTrue, reason: c);
        expect(allows(c, '1.9.0-dev.1'), isTrue, reason: c);
        expect(allows(c, '1.9.0'), isTrue, reason: c);
        expect(allows(c, '2.0.0-dev.1'), isFalse, reason: c);
        expect(allows(c, '2.0.0'), isFalse, reason: c);
      }
      expect(allows('^0.9.0-dev.1', '0.9.5-dev.1'), isTrue);
      expect(allows('^0.9.0-dev.1', '0.10.0-dev.1'), isFalse);
      expect(allows('^0.9.0-dev.1', '0.10.0'), isFalse);
      expect(allows('^0.0.1-dev.1', '0.0.2'), isTrue);
      expect(allows('^0.0.1-dev.1', '0.1.0-dev.1'), isFalse);
    });

    test('a pre-release of the upper bound itself stays admitted', () {
      expect(allows('>=2.0.0-dev.1 <2.0.0', '2.0.0-dev.5'), isTrue);
      expect(allows('>=2.0.0-dev.1 <2.0.0', '2.0.0'), isFalse);
      expect(allows('>=1.6.0-dev.1 <2.0.0-dev.3', '2.0.0-dev.2'), isTrue);
      expect(allows('>=1.6.0-dev.1 <2.0.0-dev.3', '2.0.0-dev.3'), isFalse);
      expect(allows('>=1.6.0-dev.1 <=2.0.0', '2.0.0'), isTrue);
      expect(allows('>=1.6.0-dev.1 <=2.0.0', '2.0.0-dev.1'), isTrue);
    });

    test('repeated bounds keep the stricter one', () {
      expect(allows('>=1.0.0 >=1.5.0', '1.2.0'), isFalse);
      expect(allows('>=1.5.0 >=1.0.0', '1.2.0'), isFalse);
      expect(allows('>=1.0.0 <3.0.0 <2.0.0', '2.5.0'), isFalse);
      expect(allows('>=1.0.0 <2.0.0 <3.0.0', '2.5.0'), isFalse);
      expect(allows('>=1.0.0 <=2.0.0 <2.0.0', '2.0.0'), isFalse);
      expect(allows('>=1.0.0 <2.0.0 <=2.0.0', '2.0.0'), isFalse);
      for (final upper in ['<2.0.0 <=2.0.0-rc.1', '<=2.0.0-rc.1 <2.0.0']) {
        expect(allows('>=1.6.0-dev.1 $upper', '2.0.0-rc.1'), isTrue);
        expect(allows('>=1.6.0-dev.1 $upper', '2.0.0-rc.2'), isFalse);
      }
    });

    test('rejects empty ranges', () {
      for (final c in [
        '>=2.0.0 <2.0.0',
        '>=2.0.0 <1.0.0',
        '>=1.0.0 1.0.0 <1.0.0',
      ]) {
        expect(
          () => tool.VersionConstraint.parse(c),
          throwsFormatException,
          reason: c,
        );
      }
      expect(
        () => tool.VersionConstraint.parse(''),
        throwsFormatException,
      );
    });

    test('lower bound is the minimum admitted version', () {
      expect(tool.VersionConstraint.parse('^1.5.3').min.toString(), '1.5.3');
      expect(
        tool.VersionConstraint.parse('>=1.4.0 <2.0.0').min.toString(),
        '1.4.0',
      );
    });

    test('rejects constraints without an inclusive lower bound', () {
      expect(
        () => tool.VersionConstraint.parse('<2.0.0'),
        throwsFormatException,
      );
      expect(
        () => tool.VersionConstraint.parse('>1.5.3 <2.0.0'),
        throwsFormatException,
      );
      expect(() => tool.VersionConstraint.parse('any'), throwsFormatException);
    });
  });

  group('version identifiers', () {
    test('preserves build numbers in exact, caret and range bounds', () {
      for (final input in ['1.6.0+1', '^1.6.0+1', '>=1.6.0+1 <2.0.0']) {
        final constraint = tool.VersionConstraint.parse(input);
        expect(constraint.min.toString(), '1.6.0+1');
        expect(constraint.allows(tool.Version.parse('1.6.0')), isFalse);
        expect(constraint.allows(tool.Version.parse('1.6.0+1')), isTrue);
      }
      final range = tool.VersionConstraint.parse('>=1.6.0+2 <1.6.0+10');
      expect(range.allows(tool.Version.parse('1.6.0+9')), isTrue);
      expect(range.allows(tool.Version.parse('1.6.0+10')), isFalse);
    });

    test('orders pre-release identifiers before comparing builds', () {
      const ordered = [
        '1.6.0-1',
        '1.6.0-dev',
        '1.6.0-dev.9+10',
        '1.6.0-dev.10',
        '1.6.0',
        '1.6.0+2',
        '1.6.0+10',
        '1.6.0+10.1',
        '1.6.0+a',
        '1.6.0+b',
        '1.6.1',
      ];
      final versions = ordered.reversed.map(tool.Version.parse).toList()
        ..sort();
      expect(versions.map((v) => v.toString()), ordered);
    });

    test('rejects empty identifiers', () {
      const invalid = ['+', '+a..b', '+.a', '+a.', '-', '-a..b', '-.a', '-a.'];
      for (final suffix in invalid) {
        expect(() => tool.Version.parse('1.0.0$suffix'), throwsFormatException);
      }
    });
  });

  group('highestAllowed', () {
    String api(List<String> versions) => jsonEncode({
          'name': 'famon_core',
          'versions': [
            for (final v in versions) {'version': v},
          ],
        });

    test('selects and returns the full build identifier', () {
      final body = api(['1.6.0', '1.6.0+1', '1.6.0+10', '1.6.0+2']);
      final exact = tool.VersionConstraint.parse('1.6.0+2');
      final range = tool.VersionConstraint.parse('^1.6.0');
      expect(tool.highestAllowed(exact, body).toString(), '1.6.0+2');
      expect(tool.highestAllowed(range, body).toString(), '1.6.0+10');
    });

    test('picks the highest published version in range', () {
      final constraint = tool.VersionConstraint.parse('^1.5.3');
      final best = tool.highestAllowed(
        constraint,
        api(['1.5.2', '1.5.3', '1.6.0', '1.7.0-dev.1', '2.0.0']),
      );
      expect(best.toString(), '1.6.0');
    });

    test('returns null when nothing in range is published', () {
      final constraint = tool.VersionConstraint.parse('^1.5.3');
      expect(
        tool.highestAllowed(constraint, api(['1.4.1', '1.5.2'])),
        isNull,
      );
    });
  });
}
