#!/usr/bin/env dart
// This is a CI tool that uses print for its output.
// ignore_for_file: avoid_print

/// Checks that the CLI's version sources agree and that the in-tree
/// `famon_core` satisfies the CLI's `famon_core` dependency.
///
///   dart tool/verify_versions.dart
///
/// The CLI and the library version independently, so a command-only release
/// bumps the CLI alone and a library-only release bumps `famon_core` alone.
/// Exits 1 when a check fails, including when a version or the dependency is
/// missing or malformed.
///
/// Uses only dart: libraries and relative imports so it runs before
/// `dart pub get`.
library;

import 'dart:io';

// A package: import needs `dart pub get`, which this check avoids.
// ignore: avoid_relative_lib_imports
import '../lib/src/version.dart' show packageVersion;
import 'famon_core_constraint.dart';

final _versionLine = RegExp(
  r'''^version:[ \t]*["']?([^"'\n#]+?)["']?[ \t]*(#.*)?$''',
  multiLine: true,
);

/// Returns the top-level `version:` in [pubspec], or throws a
/// [FormatException].
String _readVersion(String pubspec, String label) {
  final match = _versionLine.firstMatch(pubspec);
  if (match == null) throw FormatException('$label has no version');
  return match[1]!.trim();
}

/// Returns a diagnostic if the CLI version or library constraint is invalid.
String? verifyVersions({
  required String rootPubspec,
  required String corePubspec,
  required String dartVersion,
}) {
  try {
    final manifest = _readVersion(rootPubspec, 'pubspec.yaml');
    Version.parse(manifest);
    if (manifest != dartVersion) {
      return 'pubspec.yaml version $manifest differs from '
          'lib/src/version.dart packageVersion $dartVersion';
    }
    final core = Version.parse(
      _readVersion(corePubspec, 'packages/famon_core/pubspec.yaml'),
    );
    final text = readConstraint(rootPubspec);
    if (!VersionConstraint.parse(text).allows(core)) {
      return 'pubspec.yaml requires famon_core $text but '
          'packages/famon_core is $core';
    }
    return null;
  } on FormatException catch (error) {
    return error.message;
  }
}

void main() {
  try {
    final problem = verifyVersions(
      rootPubspec: File('pubspec.yaml').readAsStringSync(),
      corePubspec: File('packages/famon_core/pubspec.yaml').readAsStringSync(),
      dartVersion: packageVersion,
    );
    if (problem == null) {
      print('Version sources agree.');
      return;
    }
    stderr.writeln('::error::$problem');
  } on FileSystemException catch (error) {
    stderr.writeln('::error::$error');
  }
  exitCode = 1;
}
