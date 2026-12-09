/// Pre-compiled regex pattern for Android logcat timestamp parsing.
///
/// Matches format: `MM-DD HH:mm:ss.SSS`
final _logcatTimestampPattern = RegExp(
  r'^(\d{2})-(\d{2}) (\d{2}):(\d{2}):(\d{2})\.(\d{3})',
);

/// Pre-compiled regex pattern for timestamps that carry a year.
///
/// Matches `YYYY-MM-DD HH:mm:ss` with optional fractional seconds, as written
/// by iOS `log stream` (`2026-12-05 21:55:33.844`).
final _yearTimestampPattern = RegExp(
  r'^(\d{4})-(\d{2})-(\d{2})(?:\s+|T)(\d{2}):(\d{2}):(\d{2})(?:\.(\d+))?',
);

/// Parses a log timestamp into a [DateTime] in local time.
///
/// Accepts Android logcat timestamps (`MM-DD HH:mm:ss.SSS`) and timestamps
/// that carry a year (`YYYY-MM-DD HH:mm:ss.SSS`, as written on iOS).
/// Fractional seconds beyond microseconds are ignored. Returns `null` for
/// any other text.
///
/// The logcat format does not include a year, so we infer it using
/// [reference].
/// By default we use [DateTime.now]. When the inferred timestamp ends up more
/// than ~30 days in the future we roll it back one year, and when it is more
/// than ~335 days in the past we roll it forward a year. This keeps year
/// boundaries stable when capturing logs near New Year's.
DateTime? parseLogcatTimestamp(String value, {DateTime? reference}) {
  // Use pre-compiled static pattern for better performance
  final match = _logcatTimestampPattern.firstMatch(value);
  if (match == null) {
    return _parseYearTimestamp(value);
  }

  final ref = reference ?? DateTime.now();
  final month = int.parse(match.group(1)!);
  final day = int.parse(match.group(2)!);
  final hour = int.parse(match.group(3)!);
  final minute = int.parse(match.group(4)!);
  final second = int.parse(match.group(5)!);
  final millisecond = int.parse(match.group(6)!);

  var inferred = DateTime(
    ref.year,
    month,
    day,
    hour,
    minute,
    second,
    millisecond,
  );

  // If the inferred time is too far in the future relative to the reference,
  // we likely crossed a year boundary (e.g., logs from December replayed in
  // January). Roll back one year.
  if (inferred.isAfter(ref.add(const Duration(days: 30)))) {
    inferred = DateTime(
      ref.year - 1,
      month,
      day,
      hour,
      minute,
      second,
      millisecond,
    );
  }

  // Likewise, if the inferred time is almost a full year behind, bump it
  // forward. This guards replays recorded late in the previous year being read
  // near the next New Year.
  if (inferred.isBefore(ref.subtract(const Duration(days: 335)))) {
    inferred = DateTime(
      ref.year + 1,
      month,
      day,
      hour,
      minute,
      second,
      millisecond,
    );
  }

  return inferred;
}

DateTime? _parseYearTimestamp(String value) {
  final match = _yearTimestampPattern.firstMatch(value);
  if (match == null) return null;

  // Pad or cut the fraction to six digits: '844' -> 844000 microseconds.
  final fraction = (match.group(7) ?? '').padRight(6, '0').substring(0, 6);
  final microseconds = int.parse(fraction);

  return DateTime(
    int.parse(match.group(1)!),
    int.parse(match.group(2)!),
    int.parse(match.group(3)!),
    int.parse(match.group(4)!),
    int.parse(match.group(5)!),
    int.parse(match.group(6)!),
    microseconds ~/ 1000,
    microseconds % 1000,
  );
}
