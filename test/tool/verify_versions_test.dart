import 'package:test/test.dart';

import '../../tool/verify_versions.dart';

String _root(String version, {String constraint = '^1.6.0'}) => '''
name: famon
version: $version

dependencies:
  famon_core: $constraint

dependency_overrides:
  famon_core:
    path: packages/famon_core
''';

String _core(String version) => 'name: famon_core\nversion: $version\n';

String? _verify({
  String? root,
  String? core,
  String dart = '1.6.1',
}) =>
    verifyVersions(
      rootPubspec: root ?? _root('1.6.1'),
      corePubspec: core ?? _core('1.6.0'),
      dartVersion: dart,
    );

void main() {
  group('verifyVersions', () {
    test('passes a CLI-only release', () {
      expect(_verify(), isNull);
    });

    test('passes a core-only release within the constraint', () {
      expect(
        _verify(
          root: _root('1.6.0'),
          core: _core('1.7.0'),
          dart: '1.6.0',
        ),
        isNull,
      );
    });

    test('passes synchronized versions', () {
      expect(
        _verify(root: _root('1.6.1'), core: _core('1.6.1')),
        isNull,
      );
    });

    test('accepts quoted and commented manifest versions', () {
      expect(
        _verify(root: _root('"1.6.1" # current')),
        isNull,
      );
    });

    test('fails when the manifest and the Dart constant differ', () {
      expect(_verify(dart: '1.6.0'), isNotNull);
    });

    test('fails when the core is below the constraint', () {
      expect(
        _verify(root: _root('1.6.1', constraint: '^1.7.0')),
        isNotNull,
      );
    });

    test('fails when the core build differs from an exact dependency', () {
      final root = _root('1.6.1', constraint: '1.6.0+1');
      expect(_verify(root: root, core: _core('1.6.0+2')), isNotNull);
      expect(_verify(root: root, core: _core('1.6.0')), isNotNull);
      expect(_verify(root: root, core: _core('1.6.0+1')), isNull);
    });

    test('fails when the core build is below a caret lower bound', () {
      final root = _root('1.6.1', constraint: '^1.6.0+2');
      expect(_verify(root: root, core: _core('1.6.0+1')), isNotNull);
      expect(_verify(root: root, core: _core('1.6.0+10')), isNull);
    });

    test('fails when the core is above the constraint', () {
      expect(_verify(core: _core('2.0.0')), isNotNull);
    });

    test('fails when a core pre-release is of the next breaking version', () {
      for (final constraint in ['^1.6.0-dev.1', '>=1.6.0-dev.1 <2.0.0']) {
        final root = _root('1.6.1', constraint: constraint);
        expect(_verify(root: root, core: _core('2.0.0-dev.1')), isNotNull);
        expect(_verify(root: root, core: _core('1.7.0-dev.1')), isNull);
      }
      final zero = _root('1.6.1', constraint: '^0.9.0-dev.1');
      expect(_verify(root: zero, core: _core('0.10.0-dev.1')), isNotNull);
    });

    test('fails on a missing manifest version', () {
      expect(
        _verify(root: 'dependencies:\n  famon_core: ^1.6.0\n'),
        isNotEmpty,
      );
    });

    test('fails on a malformed manifest version', () {
      expect(_verify(root: _root('1.6'), dart: '1.6'), isNotEmpty);
    });

    test('fails on a malformed Dart constant', () {
      expect(_verify(dart: ''), isNotEmpty);
    });

    test('fails on a missing core version', () {
      expect(_verify(core: 'name: famon_core\n'), isNotEmpty);
    });

    test('fails on a malformed core version', () {
      expect(_verify(core: _core('one')), isNotEmpty);
    });

    test('fails on a missing dependency', () {
      expect(
        _verify(root: 'name: famon\nversion: 1.6.1\n'),
        isNotEmpty,
      );
    });

    test('an override cannot replace the hosted dependency', () {
      const root =
          'version: 1.6.1\ndependency_overrides:\n  famon_core: ^1.6.0\n';
      expect(_verify(root: root), isNotEmpty);
    });

    test('fails on an invalid constraint', () {
      expect(
        _verify(root: _root('1.6.1', constraint: 'any')),
        isNotEmpty,
      );
    });
  });
}
