import 'dart:collection';

import 'package:famon_core/src/core/domain/entities/analytics_event.dart';
import 'package:famon_core/src/services/interfaces/log_parser_interface.dart';
import 'package:famon_core/src/shared/status_logger.dart';
import 'package:mason_logger/mason_logger.dart';

/// Shared parsing skeleton for the Android and iOS log parsers.
///
/// Both platforms follow the same shape: a cheap marker check, an ordered
/// list of line patterns, a key/value scan over the params block, and a
/// depth-aware scan over the items array. Only the patterns, the token that
/// opens an item, and the value cleaning differ, so those are the hooks.
///
/// A parser instance is stateful: it remembers events it emitted in the last
/// [confirmationWindow] so an SDK confirmation line for the same event is not
/// emitted a second time. Use one instance per log stream.
abstract class BaseLogParserService implements LogParserInterface {
  /// Creates the base parser with an optional [logger] for parse failures.
  BaseLogParserService({this.logger});

  /// Logger used for reporting parsing errors.
  final Logger? logger;

  /// Short platform label used in warning messages, e.g. `Android` or `iOS`.
  String get platformLabel;

  /// Substrings that must appear in a line for it to be worth matching.
  List<String> get faMarkers;

  /// Line patterns, ordered by expected frequency.
  List<RegExp> get logPatterns;

  /// Key/value patterns applied to the params block.
  List<RegExp> get paramPatterns;

  /// Token that opens one item inside the items array.
  ///
  /// Android bundles read `Bundle[{...}]`, iOS dictionaries read `{...}`.
  /// The last character of the token must be `{`.
  String get itemOpenToken;

  /// Builds an event from a matched line, or `null` to keep trying patterns.
  AnalyticsEvent? createAnalyticsEvent(RegExpMatch match, String fullLine);

  /// Called when no line pattern matched. Returns `null` by default.
  AnalyticsEvent? parseUnmatched(String logLine) => null;

  /// Prepares the params block before the key/value scan.
  ///
  /// Implementations strip wrappers and the items array here.
  String normalizeParamsString(String paramsString);

  /// Called after the key/value scan with the normalized block.
  ///
  /// Android uses this for a looser second pass when few params matched.
  void afterParamScan(String cleanParamsString, Map<String, String> params) {}

  /// Whether [paramsString] carries an items array worth scanning.
  bool hasItemsArray(String paramsString);

  /// Extracts the items array substring, bounded by the matching `]`.
  String? extractItemsSubstring(String paramsString);

  /// Wraps one item's inner content so [parseParams] can read it.
  String wrapItemContent(String itemContent) => itemContent;

  /// Cleans and normalizes a single parameter value.
  String cleanValue(String value);

  /// Whether [pattern] matches an SDK confirmation line such as
  /// `Event logged`, which the SDK writes after the `Logging event` line for
  /// the same event.
  ///
  /// A confirmation is dropped when an event with the same name was emitted
  /// within [confirmationWindow] and has not been confirmed yet. A
  /// confirmation with no such event is emitted, so SDKs that write only one
  /// of the two lines still show every event.
  bool isConfirmationPattern(RegExp pattern) => false;

  /// How far apart, in log time, a confirmation may be from the event it
  /// confirms.
  static const Duration confirmationWindow = Duration(seconds: 2);

  /// Upper bound on remembered events, so a stream that never confirms
  /// cannot grow memory without limit.
  static const int _maxUnconfirmedEvents = 256;

  /// Emitted events still waiting for a confirmation, oldest first.
  final ListQueue<AnalyticsEvent> _unconfirmedEvents = ListQueue();

  /// Known typed wrappers around values, e.g. `String(...)` from Android
  /// Bundle output. Any other `Word(...)` value is kept as logged.
  static const List<String> _typedWrapperPrefixes = [
    'String(',
    'Long(',
    'Double(',
    'Boolean(',
    'Integer(',
    'Float(',
  ];

  @override
  AnalyticsEvent? parse(String logLine) {
    if (logLine.isEmpty) return null;

    if (!containsFaMarker(logLine)) {
      return null;
    }

    for (final regex in logPatterns) {
      final match = regex.firstMatch(logLine);
      if (match != null) {
        final event = createAnalyticsEvent(match, logLine);
        if (event == null) continue;
        return isConfirmationPattern(regex)
            ? _acceptConfirmation(event)
            : _rememberUnconfirmed(event);
      }
    }

    return parseUnmatched(logLine);
  }

  AnalyticsEvent _rememberUnconfirmed(AnalyticsEvent event) {
    _dropExpired(event.timestamp);
    if (_unconfirmedEvents.length >= _maxUnconfirmedEvents) {
      _unconfirmedEvents.removeFirst();
    }
    _unconfirmedEvents.addLast(event);
    return event;
  }

  /// Returns `null` when [confirmation] confirms a recently emitted event,
  /// consuming that event so a later confirmation is emitted on its own.
  AnalyticsEvent? _acceptConfirmation(AnalyticsEvent confirmation) {
    _dropExpired(confirmation.timestamp);
    for (final pending in _unconfirmedEvents) {
      if (pending.eventName == confirmation.eventName &&
          confirmation.timestamp.difference(pending.timestamp).abs() <=
              confirmationWindow) {
        _unconfirmedEvents.remove(pending);
        return null;
      }
    }
    return confirmation;
  }

  void _dropExpired(DateTime now) {
    while (_unconfirmedEvents.isNotEmpty &&
        now.difference(_unconfirmedEvents.first.timestamp) >
            confirmationWindow) {
      _unconfirmedEvents.removeFirst();
    }
  }

  /// Removes one known typed wrapper such as `String(...)`, then one pair of
  /// quotes or brackets, but only when that pair encloses the whole value.
  ///
  /// `Paper filters (100)` and `Size(XL)` are returned unchanged, and
  /// `String(Paper filters (100))` becomes `Paper filters (100)`.
  String stripValueWrappers(String value) {
    var v = value.trim();

    for (final prefix in _typedWrapperPrefixes) {
      if (v.startsWith(prefix) && _closesAtEnd(v, prefix.length - 1)) {
        v = v.substring(prefix.length, v.length - 1).trim();
        break;
      }
    }

    if (v.length >= 2) {
      final first = v.codeUnitAt(0);
      final isQuotePair = (first == _doubleQuote || first == _singleQuote) &&
          v.codeUnitAt(v.length - 1) == first;
      if (isQuotePair || _closesAtEnd(v, 0)) {
        v = v.substring(1, v.length - 1).trim();
      }
    }

    return v;
  }

  static const int _doubleQuote = 0x22;
  static const int _singleQuote = 0x27;

  /// Whether the bracket at [openIndex] is closed by the last character of
  /// [text], counting nested brackets of the same kind.
  static bool _closesAtEnd(String text, int openIndex) {
    final open = text.codeUnitAt(openIndex);
    final close = switch (open) {
      0x28 => 0x29, // ( )
      0x5B => 0x5D, // [ ]
      0x7B => 0x7D, // { }
      _ => -1,
    };
    if (close == -1) return false;

    var depth = 0;
    for (var i = openIndex; i < text.length; i++) {
      final codeUnit = text.codeUnitAt(i);
      if (codeUnit == open) {
        depth++;
      } else if (codeUnit == close) {
        depth--;
        if (depth == 0) return i == text.length - 1;
      }
    }
    return false;
  }

  /// Fast check that skips lines which cannot match any pattern.
  bool containsFaMarker(String line) {
    for (final marker in faMarkers) {
      if (line.contains(marker)) {
        return true;
      }
    }
    return false;
  }

  /// Parses a params block into a flat key/value map.
  Map<String, String> parseParams(String paramsString) {
    final params = <String, String>{};

    if (paramsString.isEmpty) {
      return params;
    }

    try {
      final cleanParamsString = normalizeParamsString(paramsString);

      for (final pattern in paramPatterns) {
        for (final match in pattern.allMatches(cleanParamsString)) {
          if (match.groupCount < 2) continue;
          final key = match.group(1)?.trim();
          final value = match.group(2)?.trim();

          if (key == null || value == null) continue;
          if (key.isEmpty || value.isEmpty) continue;
          // Items are parsed separately by [parseItems].
          if (key.toLowerCase() == 'items') continue;

          params[key] = cleanValue(value);
        }
      }

      afterParamScan(cleanParamsString, params);
    } on Exception catch (e, stackTrace) {
      _warn(
        '$platformLabel parameter parsing failed',
        e,
        stackTrace,
        paramsString,
      );
    }

    return params;
  }

  /// Parses the items array into one map per item.
  ///
  /// Items are located with a depth-aware brace scan so nested content
  /// inside an item does not end it early. A truncated item, one with no
  /// closing brace, ends the scan without adding partial data.
  List<Map<String, String>> parseItems(String paramsString) {
    final items = <Map<String, String>>[];

    if (paramsString.isEmpty || !hasItemsArray(paramsString)) {
      return items;
    }

    try {
      final itemsString = extractItemsSubstring(paramsString);
      if (itemsString == null) return items;

      var i = 0;
      while (i < itemsString.length) {
        final tokenStart = itemsString.indexOf(itemOpenToken, i);
        if (tokenStart == -1) break;

        final braceStart = tokenStart + itemOpenToken.length - 1;
        final endBrace = _matchingBrace(itemsString, braceStart);
        if (endBrace == -1) break;

        final itemContent = itemsString.substring(braceStart + 1, endBrace);
        i = endBrace + 1;

        if (itemContent.isNotEmpty) {
          final itemParams = parseParams(wrapItemContent(itemContent));
          if (itemParams.isNotEmpty) {
            items.add(itemParams);
          }
        }
      }
    } on Exception catch (e, stackTrace) {
      _warn(
        '$platformLabel items array parsing failed',
        e,
        stackTrace,
        paramsString,
      );
    }

    return items;
  }

  /// Returns the index of the `}` matching the `{` at [openIndex], or -1.
  static int _matchingBrace(String text, int openIndex) {
    var depth = 1;
    for (var j = openIndex + 1; j < text.length; j++) {
      final ch = text[j];
      if (ch == '{') {
        depth++;
      } else if (ch == '}') {
        depth--;
        if (depth == 0) return j;
      }
    }
    return -1;
  }

  void _warn(String what, Object error, StackTrace stackTrace, String input) {
    logger?.warn('$what: $error. Some event data may be missing.');
    logger?.statusDetail('Stack trace: $stackTrace');
    logger?.statusDetail('Input: $input');
  }
}
