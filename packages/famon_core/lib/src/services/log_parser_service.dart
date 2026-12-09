import 'package:famon_core/src/core/domain/entities/analytics_event.dart';
import 'package:famon_core/src/models/platform_type.dart';
import 'package:famon_core/src/services/interfaces/log_parser_interface.dart';
import 'package:famon_core/src/services/shared/base_log_parser_service.dart';
import 'package:famon_core/src/services/shared/item_array_parser.dart';
import 'package:injectable/injectable.dart';

/// Service for parsing Firebase Analytics log lines from adb logcat output.
///
/// ## Regex Pattern Matching Strategy
///
/// This service uses a collection of pre-compiled static regex patterns to
/// parse various Firebase Analytics log formats from Android logcat output.
/// The patterns are stored as `static final` to ensure they are compiled once
/// at class load time, avoiding the overhead of regex compilation on each
/// parse call.
///
/// ### Pattern Evaluation Order
///
/// Patterns are ordered by expected frequency of occurrence to minimize
/// unnecessary regex evaluations:
///
/// 1. **Standard format** (`Logging event: origin=\w+,name=...`) - Most common
///    format in modern Firebase Analytics implementations. Accepts any origin
///    value (`app`, `auto`, `firebase`).
/// 2. **FA-SVC tagged patterns** - Firebase Analytics Service logs, frequently
///    seen in debug builds.
/// 3. **FA tagged patterns** - General Firebase Analytics logs.
/// 4. **FA `Logging event (FE)` / `Event logged` formats** - Native Firebase
///    SDK auto-events. Matched by `\bFA\b` to cover both brief (`I/FA:`) and
///    `-v time` (`V FA-SVC  :`, `V FA  :`) logcat output formats.
/// 5. **Basic/legacy formats** - Older or simplified log formats.
///
/// The marker check, pattern loop, params scan, and items scan live in
/// [BaseLogParserService]. This class supplies the Android patterns, the
/// Bundle wrapper handling, and the value cleaning.
@Injectable(as: LogParserInterface)
class LogParserService extends BaseLogParserService {
  /// Creates a new LogParserService
  ///
  /// [logger] - Optional logger for reporting parsing errors
  LogParserService({super.logger});

  @override
  PlatformType get platform => PlatformType.android;

  @override
  String get platformLabel => 'Android';

  @override
  List<String> get faMarkers => _faMarkers;

  @override
  List<RegExp> get logPatterns => _logPatterns;

  @override
  List<RegExp> get paramPatterns => _paramPatterns;

  @override
  String get itemOpenToken => 'Bundle[{';

  /// Set of markers that indicate a line may contain Firebase Analytics data.
  static const _faMarkers = ['FA', 'Logging event', 'Event logged'];

  /// Regex patterns for different Firebase Analytics log formats.
  ///
  /// Patterns are ordered by expected frequency of occurrence (most common
  /// first) to minimize the average number of regex evaluations per line.
  /// Each pattern captures:
  /// - Group 1: Timestamp (MM-DD HH:MM:SS.mmm)
  /// - Group 2: Event name
  /// - Group 3: Parameters (Bundle format, optional in some patterns)
  static final List<RegExp> _logPatterns = [
    // Pattern 1: Standard format with explicit origin field
    // Matches both app-logged (origin=app) and auto/native (origin=auto, origin=firebase) events.
    // Example: Logging event: origin=app,name=purchase,params=Bundle[{...}]
    // Example: Logging event: origin=auto,name=screen_view,params=Bundle[{...}]
    RegExp(
      r'(\d{2}-\d{2} \d{2}:\d{2}:\d{2}\.\d{3}).*Logging event: '
      r'origin=\w+,name=([^,]+),params=(Bundle\[.*\])',
    ),

    // Pattern 2: FA-SVC with "Logging event" format
    // Example: FA-SVC Logging event (FE): name=purchase, params=Bundle[{...}]
    RegExp(
      r'(\d{2}-\d{2} \d{2}:\d{2}:\d{2}\.\d{3}).*FA-SVC.*Logging event.*name=([^,\s]+).*params=(Bundle\[.*\])',
    ),

    // Pattern 3: FA with "Logging event" format
    // Example: FA Logging event: name=add_to_cart, params=Bundle[{...}]
    RegExp(
      r'(\d{2}-\d{2} \d{2}:\d{2}:\d{2}\.\d{3}).*\bFA\b.*Logging event.*name=([^,\s]+).*params=(Bundle\[.*\])',
    ),

    // Pattern 4: FA-SVC with "Event:" format
    // Example: FA-SVC Event: screen_view Bundle[{screen_name=Home}]
    RegExp(
      r'(\d{2}-\d{2} \d{2}:\d{2}:\d{2}\.\d{3}).*FA-SVC.*Event: ([^,\s]+).*Bundle\[(.*)\]',
    ),

    // Pattern 5: FA with "Event:" format
    // Example: FA Event: login Bundle[{method=google}]
    RegExp(
      r'(\d{2}-\d{2} \d{2}:\d{2}:\d{2}\.\d{3}).*\bFA\b.*Event: ([^,\s]+).*Bundle\[(.*)\]',
    ),

    // Pattern 6: FA "Logging event (FE)" format without name= prefix
    // Matches both brief (I/FA:) and -v time (V FA-SVC  :) logcat formats.
    // Example (brief):    I/FA: Logging event (FE): screen_view, Bundle[...]
    // Example (-v time):  V FA-SVC  : Logging event (FE): screen_view, ...
    RegExp(
      r'(\d{2}-\d{2} \d{2}:\d{2}:\d{2}\.\d{3}).*\bFA\b.*Logging event \(FE\): ([^,\s]+),.*(Bundle\[.*\])',
    ),

    // Pattern 7: FA "Event logged" format
    _faEventLoggedPattern,

    // Pattern 8: Alternative "Event logged" format (less common)
    _altEventLoggedPattern,

    // Pattern 9: FA-SVC basic format with event_name: prefix
    // Example: FA-SVC event_name:custom_event
    RegExp(
      r'(\d{2}-\d{2} \d{2}:\d{2}:\d{2}\.\d{3}).*FA-SVC.*event_name:([^\s,]+)',
    ),

    // Pattern 10: FA basic format with event_name: prefix
    // Example: FA event_name:custom_event
    RegExp(
      r'(\d{2}-\d{2} \d{2}:\d{2}:\d{2}\.\d{3}).*\bFA\b.*event_name:([^\s,]+)',
    ),
  ];

  /// FA "Event logged" confirmation format.
  ///
  /// Matches both brief (I/FA:) and -v time (V FA  :) logcat formats.
  /// Example (brief):   I/FA: Event logged: purchase, params=Bundle[{...}]
  /// Example (-v time): V FA  : Event logged: purchase, params=Bundle[{...}]
  static final RegExp _faEventLoggedPattern = RegExp(
    r'(\d{2}-\d{2} \d{2}:\d{2}:\d{2}\.\d{3}).*\bFA\b.*Event logged: ([^,\s]+).*params[:=](Bundle\[.*\])',
  );

  /// Alternative "Event logged" confirmation format (less common).
  ///
  /// Example: Event logged: add_to_cart params:Bundle[{...}]
  static final RegExp _altEventLoggedPattern = RegExp(
    r'(\d{2}-\d{2} \d{2}:\d{2}:\d{2}\.\d{3}).*Event logged: ([^\s]+).*params:(Bundle\[.*\])?',
  );

  /// Pattern for FA warnings about invalid default parameter types.
  ///
  /// Example: W/FA: Invalid default event parameter type. Name, value:
  /// cart_total_items, 1
  static final RegExp _faInvalidDefaultParamPattern = RegExp(
    r'^(\d{2}-\d{2} \d{2}:\d{2}:\d{2}\.\d{3}).*\b[VDIWE]/FA\b.*Invalid default event parameter type\.\s*Name, value:\s*([^,]+),\s*(.+)$',
  );

  /// Parameter name with an optional GA4 debug short code, e.g.
  /// `ga_event_origin(_o)`. Only the name is captured, matching iOS, which
  /// logs the same parameter as `ga_event_origin (_o)`.
  static const String _paramKey = r'(\w+)(?:\(_[A-Za-z]+\))?';

  /// Pre-compiled regex patterns for parameter parsing.
  ///
  /// These patterns handle various Firebase Analytics Bundle parameter formats.
  static final List<RegExp> _paramPatterns = [
    // Standard key=value format
    RegExp('$_paramKey' r'=([^,\[\]{}]+)(?=[,\]}]|$)'),
    // Typed parameters: String(value), Long(value), etc. The wrapper is kept
    // in the capture and removed by cleanValue, so a value that contains
    // parentheses, e.g. String(Paper filters (100)), stays whole.
    RegExp(
      '$_paramKey'
      r'=((?:String|Long|Double|Boolean|Integer|Float)\(.*?\))(?=[,\]}]|$)',
    ),
    // Handle quoted strings
    RegExp('$_paramKey="([^"]*)"'),
    RegExp("$_paramKey='([^']*)'"),
    // Handle parameters separated by commas with spaces
    RegExp(r'(\w+):\s*([^,\[\]{}]+)(?=[,\]}]|$)'),
    // Key-value pairs with colon separator
    RegExp(r'(\w+)\s*:\s*([^,\[\]{}]+)(?=[,\]}]|$)'),
    // Parameters without type wrapper but with equals
    RegExp('$_paramKey' r'\s*=\s*([^,\[\]{}()]+)(?=[,\]}]|$)'),
  ];

  /// Validates Firebase event names: letters/digits/underscores, starts with
  /// a letter, max 40 characters.
  static final RegExp _validFirebaseNamePattern =
      RegExp(r'^[a-zA-Z][a-zA-Z0-9_]*$');

  /// Maximum allowed length for a Firebase event name.
  static const int _maxEventNameLength = 40;

  /// Maximum allowed length for a Firebase parameter value.
  static const int _maxParamValueLength = 100;

  /// Create AnalyticsEvent from regex match.
  ///
  /// Returns `null` if the captured event name does not conform to the
  /// Firebase naming convention (`^[a-zA-Z][a-zA-Z0-9_]*$`, max 40 chars),
  /// dropping malformed or potentially malicious log lines.
  @override
  AnalyticsEvent? createAnalyticsEvent(RegExpMatch match, String fullLine) {
    final timestamp = match.group(1)!;
    // GA4 debug logcat appends internal shortcodes: "screen_view(_vs)",
    // "user_engagement(_e)", etc. Strip before validation.
    final eventName = _stripGa4DebugShortcode(match.group(2)!);

    if (!_isValidEventName(eventName)) {
      logger?.warn('Skipping invalid Firebase event name: "$eventName"');
      return null;
    }

    final paramsString = match.groupCount >= 3 ? match.group(3) ?? '' : '';

    return AnalyticsEvent.fromParsedLog(
      rawTimestamp: timestamp,
      eventName: eventName,
      parameters: parseParams(paramsString),
      items: parseItems(paramsString),
    );
  }

  @override
  bool isConfirmationPattern(RegExp pattern) =>
      identical(pattern, _faEventLoggedPattern) ||
      identical(pattern, _altEventLoggedPattern);

  /// Special handling for FA warnings about invalid default parameter types.
  @override
  AnalyticsEvent? parseUnmatched(String logLine) {
    final warn = _faInvalidDefaultParamPattern.firstMatch(logLine);
    if (warn == null) return null;

    return AnalyticsEvent.fromParsedLog(
      rawTimestamp: warn.group(1)!,
      eventName: 'fa_invalid_default_param',
      parameters: {warn.group(2)!.trim(): cleanValue(warn.group(3)!.trim())},
    );
  }

  static String _stripGa4DebugShortcode(String eventName) {
    final shortcodeStart = eventName.lastIndexOf('(_');
    if (shortcodeStart <= 0 || !eventName.endsWith(')')) return eventName;

    for (var i = shortcodeStart + 2; i < eventName.length - 1; i++) {
      final codeUnit = eventName.codeUnitAt(i);
      final isAsciiLetter = (codeUnit >= 65 && codeUnit <= 90) ||
          (codeUnit >= 97 && codeUnit <= 122);
      if (!isAsciiLetter) return eventName;
    }

    return eventName.substring(0, shortcodeStart);
  }

  /// Strips the `Bundle[{` ... `}]` wrapper and the items array.
  @override
  String normalizeParamsString(String paramsString) {
    var clean = paramsString;
    if (clean.startsWith('Bundle[{')) {
      clean = clean.substring(8);
    }
    if (clean.endsWith('}]')) {
      clean = clean.substring(0, clean.length - 2);
    }
    // Remove items array so item_* fields don't bleed into top-level params.
    return ItemArrayParser.stripAndroidItemsArray(clean);
  }

  /// If the pattern scan found few params, try a looser split on commas.
  @override
  void afterParamScan(String cleanParamsString, Map<String, String> params) {
    if (params.length < 3 && cleanParamsString.isNotEmpty) {
      _parseParamsAggressive(cleanParamsString, params);
    }
  }

  @override
  bool hasItemsArray(String paramsString) => paramsString.contains('items=');

  @override
  String? extractItemsSubstring(String paramsString) =>
      ItemArrayParser.extractAndroidItemsSubstring(paramsString);

  @override
  String wrapItemContent(String itemContent) => 'Bundle[{$itemContent}]';

  /// More aggressive parameter parsing for complex formats
  void _parseParamsAggressive(String paramsString, Map<String, String> params) {
    // Split by comma and try to extract key=value pairs
    final parts = paramsString.split(',');

    for (final part in parts) {
      final trimmedPart = part.trim();

      // Look for key=value or key:value patterns
      final colonIndex = trimmedPart.indexOf(':');
      final equalsIndex = trimmedPart.indexOf('=');

      var separatorIndex = -1;
      if (colonIndex != -1 && (equalsIndex == -1 || colonIndex < equalsIndex)) {
        separatorIndex = colonIndex;
      } else if (equalsIndex != -1) {
        separatorIndex = equalsIndex;
      }

      if (separatorIndex > 0 && separatorIndex < trimmedPart.length - 1) {
        final key = _stripGa4DebugShortcode(
          trimmedPart.substring(0, separatorIndex).trim(),
        );
        final value = trimmedPart.substring(separatorIndex + 1).trim();

        if (key.isNotEmpty &&
            value.isNotEmpty &&
            !value.startsWith('[') &&
            !value.startsWith('{') &&
            key.toLowerCase() != 'items') {
          params[key] = cleanValue(value);
        }
      }
    }
  }

  /// Returns true if [name] conforms to Firebase event name conventions.
  bool _isValidEventName(String name) =>
      name.isNotEmpty &&
      name.length <= _maxEventNameLength &&
      _validFirebaseNamePattern.hasMatch(name);

  /// Clean and normalize a parameter value.
  ///
  /// 1. Remove a known typed wrapper and a matched pair of quotes or
  ///    brackets around the whole value ([stripValueWrappers]).
  /// 2. Iterate the remaining characters once: skip ASCII control characters
  ///    and stop after [_maxParamValueLength] characters have been written.
  @override
  String cleanValue(String value) {
    final candidate = stripValueWrappers(value);

    // Single pass: skip control characters, collect up to _maxParamValueLength.
    final out = StringBuffer();
    for (final codeUnit in candidate.codeUnits) {
      final isControl =
          (codeUnit >= 0x00 && codeUnit <= 0x1F) || codeUnit == 0x7F;
      if (!isControl) {
        out.writeCharCode(codeUnit);
        if (out.length >= _maxParamValueLength) break;
      }
    }

    return out.toString();
  }
}
