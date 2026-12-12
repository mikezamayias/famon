#!/usr/bin/env dart
// This is a CI tool that uses print for its output.
// ignore_for_file: avoid_print

/// Reads the `famon_core` constraint from the root pubspec.yaml for the
/// publish workflows.
///
///   dart tool/famon_core_constraint.dart lower-bound
///     Prints the lowest famon_core version the constraint admits.
///
///   curl -fsS https://pub.dev/api/packages/famon_core |
///     dart tool/famon_core_constraint.dart match
///     Prints the highest published version the constraint admits. Exits 3
///     when none is published yet, 4 when the response is not readable, and
///     65 when the constraint is not readable.
///
/// Uses only dart: libraries so it runs before `dart pub get`.
library;

import 'dart:convert';
import 'dart:io';

final _constraintPattern = RegExp(
  r'''^  famon_core:[ \t]*["']?([^"'\n#]+?)["']?[ \t]*(#.*)?$''',
  multiLine: true,
);
final _versionPattern = RegExp(
  r'^(\d+)\.(\d+)\.(\d+)(?:-([0-9A-Za-z.-]+))?(?:\+([0-9A-Za-z.-]+))?$',
);
final _numericPattern = RegExp(r'^\d+$');
final _boundPattern = RegExp(r'^(>=|<=|>|<)?(.+)$');

/// A semantic version as pub uses it.
class Version implements Comparable<Version> {
  /// Creates a version from its parts.
  const Version(
    this.major,
    this.minor,
    this.patch, [
    this.preRelease,
    this.build,
  ]);

  /// Parses `X.Y.Z`, with an optional `-pre` and `+build` suffix.
  factory Version.parse(String text) {
    final match = _versionPattern.firstMatch(text.trim());
    if (match == null) throw FormatException('Not a version: $text');
    final preRelease = match[4];
    final build = match[5];
    for (final part in [preRelease, build]) {
      if (part != null && part.split('.').contains('')) {
        throw FormatException('Empty identifier in version: $text');
      }
    }
    return Version(
      int.parse(match[1]!),
      int.parse(match[2]!),
      int.parse(match[3]!),
      preRelease,
      build,
    );
  }

  /// The major part.
  final int major;

  /// The minor part.
  final int minor;

  /// The patch part.
  final int patch;

  /// The pre-release suffix without its dash, or null.
  final String? preRelease;

  /// The build suffix without its plus, or null.
  final String? build;

  /// Whether this is a pre-release such as `2.0.0-dev.1`.
  bool get isPreRelease => preRelease != null;

  @override
  int compareTo(Version other) {
    for (final (a, b) in [
      (major, other.major),
      (minor, other.minor),
      (patch, other.patch),
    ]) {
      if (a != b) return a.compareTo(b);
    }
    final p = preRelease;
    final q = other.preRelease;
    if (p != q) {
      if (p == null) return 1;
      if (q == null) return -1;
      final c = _compareIdentifiers(p, q);
      if (c != 0) return c;
    }
    final x = build;
    final y = other.build;
    if (x == y) return 0;
    if (x == null) return -1;
    if (y == null) return 1;
    return _compareIdentifiers(x, y);
  }

  @override
  String toString() =>
      '$major.$minor.$patch${preRelease == null ? '' : '-$preRelease'}'
      '${build == null ? '' : '+$build'}';
}

/// Compares two dot-separated identifier lists as pub does for pre-release
/// and build parts.
///
/// Numeric identifiers compare numerically and sort before non-numeric ones,
/// which compare lexically. When one list is a prefix of the other, the
/// shorter one is lower.
int _compareIdentifiers(String a, String b) {
  final left = a.split('.');
  final right = b.split('.');
  for (var i = 0; i < left.length && i < right.length; i++) {
    final x = left[i];
    final y = right[i];
    final xNumeric = _numericPattern.hasMatch(x);
    final yNumeric = _numericPattern.hasMatch(y);
    final int c;
    if (xNumeric && yNumeric) {
      c = BigInt.parse(x).compareTo(BigInt.parse(y));
    } else if (xNumeric != yNumeric) {
      c = xNumeric ? -1 : 1;
    } else {
      c = x.compareTo(y);
    }
    if (c != 0) return c;
  }
  return left.length.compareTo(right.length);
}

/// A version constraint with an inclusive lower bound, as pub writes it:
/// `^1.5.3`, `1.5.3`, or bounds such as `">=1.5.3 <2.0.0"`.
class VersionConstraint {
  const VersionConstraint._(this.min, this.max, {required this.maxInclusive});

  /// Parses a constraint string.
  ///
  /// Throws a [FormatException] for a constraint whose lower bound is
  /// missing or exclusive, since no single lowest version exists for it.
  factory VersionConstraint.parse(String text) {
    final trimmed = text.trim();
    if (trimmed.startsWith('^')) {
      final min = Version.parse(trimmed.substring(1));
      final ceiling = min.major > 0
          ? Version(min.major + 1, 0, 0, '0')
          : Version(0, min.minor + 1, 0, '0');
      return VersionConstraint._(min, ceiling, maxInclusive: false);
    }

    Version? min;
    Version? max;
    var maxInclusive = false;
    for (final part in trimmed.split(RegExp(r'\s+'))) {
      final match = _boundPattern.firstMatch(part);
      if (match == null) throw FormatException('Empty constraint: $text');
      final op = match[1];
      if (op == '>') throw FormatException('Exclusive lower bound in: $text');
      final version = Version.parse(match[2]!);
      // An exact version is both an inclusive minimum and maximum.
      if (op == null || op == '>=') {
        if (min == null || version.compareTo(min) > 0) min = version;
        if (op == '>=') continue;
      }
      final comparison = max == null ? -1 : version.compareTo(max);
      if (comparison < 0 || (comparison == 0 && op == '<')) {
        max = version;
        maxInclusive = op != '<';
      }
    }
    if (min == null) throw FormatException('No lower bound in: $text');
    if (max != null) {
      // Pub applies the prerelease boundary after intersecting all bounds.
      // An explicit range within one prerelease series keeps its stable cap.
      final sameSeries = min.isPreRelease &&
          min.major == max.major &&
          min.minor == max.minor &&
          min.patch == max.patch;
      if (!maxInclusive &&
          !max.isPreRelease &&
          max.build == null &&
          !sameSeries) {
        max = Version(max.major, max.minor, max.patch, '0');
      }
      final order = min.compareTo(max);
      if (order > 0 || (order == 0 && !maxInclusive)) {
        throw FormatException('Empty range: $text');
      }
    }
    return VersionConstraint._(min, max, maxInclusive: maxInclusive);
  }

  /// The lowest version this constraint admits.
  final Version min;

  /// The upper bound, or null when there is none.
  final Version? max;

  /// Whether [max] itself is admitted.
  final bool maxInclusive;

  /// Whether [version] satisfies this constraint.
  ///
  /// A pre-release is admitted only when [min] is a pre-release too, so a
  /// `2.0.0-dev.1` never satisfies `^1.5.3`.
  bool allows(Version version) {
    if (version.isPreRelease && !min.isPreRelease) return false;
    if (version.compareTo(min) < 0) return false;
    final upper = max;
    if (upper == null) return true;
    final c = version.compareTo(upper);
    return maxInclusive ? c <= 0 : c < 0;
  }
}

/// Returns the `famon_core` constraint under `dependencies:` in [pubspec].
///
/// Ignore development dependencies and overrides, even if they appear first.
String readConstraint(String pubspec) {
  var dependencies = false;
  for (final line in const LineSplitter().convert(pubspec)) {
    if (line.trim().isEmpty || line.trimLeft().startsWith('#')) continue;
    if (!line.startsWith(' ')) {
      dependencies = line.startsWith('dependencies:');
    } else if (dependencies) {
      final match = _constraintPattern.firstMatch(line);
      if (match != null) return match[1]!.trim();
    }
  }
  throw const FormatException('No famon_core constraint in pubspec.yaml');
}

/// Returns the highest version in a pub.dev `/api/packages/<name>` response
/// that [constraint] allows, or null when none does.
Version? highestAllowed(VersionConstraint constraint, String apiJson) {
  final body = jsonDecode(apiJson) as Map<String, dynamic>;
  Version? best;
  for (final entry in body['versions'] as List<dynamic>) {
    final text = (entry as Map<String, dynamic>)['version'] as String;
    final Version version;
    try {
      version = Version.parse(text);
    } on FormatException {
      continue;
    }
    if (!constraint.allows(version)) continue;
    if (best == null || version.compareTo(best) > 0) best = version;
  }
  return best;
}

Future<void> main(List<String> args) async {
  if (args.isEmpty || args.length > 2) {
    stderr.writeln('Usage: famon_core_constraint.dart <lower-bound|match> '
        '[pubspec.yaml]');
    exit(64);
  }
  final pubspecPath = args.length == 2 ? args[1] : 'pubspec.yaml';
  final VersionConstraint constraint;
  try {
    final text = readConstraint(File(pubspecPath).readAsStringSync());
    constraint = VersionConstraint.parse(text);
    stderr.writeln('famon_core constraint: $text');
  } on Object catch (e) {
    stderr.writeln('Error: $e');
    exit(65);
  }

  switch (args[0]) {
    case 'lower-bound':
      print(constraint.min);
    case 'match':
      final json = await stdin.transform(utf8.decoder).join();
      final Version? best;
      try {
        best = highestAllowed(constraint, json);
      } on Object catch (e) {
        stderr.writeln('Error: could not read the pub.dev response: $e');
        exit(4);
      }
      if (best == null) exit(3);
      print(best);
    default:
      stderr.writeln('Unknown command: ${args[0]}');
      exit(64);
  }
}
