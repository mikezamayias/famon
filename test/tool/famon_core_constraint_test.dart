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

  group('highestAllowed', () {
    String api(List<String> versions) => jsonEncode({
          'name': 'famon_core',
          'versions': [
            for (final v in versions) {'version': v},
          ],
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
