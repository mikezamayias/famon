import 'package:famon_core/famon_core.dart';
import 'package:test/test.dart';

const _iosSubsystem = '[com.google.firebase:FirebaseAnalytics]';

/// Builds an iOS `log stream --style compact` event block, buffered into one
/// string the way `MonitoringPipeline` passes it to the parser.
String _iosBlock(
  String timestamp,
  String header,
  List<String> params,
) =>
    [
      '$timestamp Df Runner[4821:1a2b3] $_iosSubsystem 12.6.0 - $header {',
      ...params.map((p) => '    $p'),
      '}',
    ].join('\n');

String _loggingEvent(String timestamp, String name, List<String> params) =>
    _iosBlock(
      timestamp,
      '[FirebaseAnalytics][I-ACS023051] Logging event: origin, name, params: '
      'app, $name,',
      params,
    );

String _eventLogged(String timestamp, String name, List<String> params) =>
    _iosBlock(
      timestamp,
      '[FirebaseAnalytics][I-ACS023072] Event logged. Event name, event '
      'params: $name,',
      params,
    );

void main() {
  group('IosLogParserService', () {
    test('does not parse incomplete event logged header as name event', () {
      final parser = IosLogParserService();
      const logLine =
          '[FirebaseAnalytics][I-ACS023072] Event logged. Event name, '
          'event params:';

      expect(parser.parse(logLine), isNull);
    });

    group('Event logged confirmation (#149)', () {
      const loggedParams = [
        'currency = EUR;',
        'ga_event_origin (_o) = app;',
        'value = 650;',
      ];
      const confirmedParams = [
        'currency = EUR;',
        'ga_debug (_dbg) = 1;',
        'ga_event_origin (_o) = app;',
        'ga_realtime (_r) = 1;',
        'value = 650;',
      ];

      late IosLogParserService parser;

      setUp(() => parser = IosLogParserService());

      test('I-ACS023051 followed by I-ACS023072 emits one event', () {
        final first = parser.parse(
          _loggingEvent('2026-12-05 21:55:41.208', 'add_to_cart', loggedParams),
        );
        final second = parser.parse(
          _eventLogged(
            '2026-12-05 21:55:41.210',
            'add_to_cart',
            confirmedParams,
          ),
        );

        expect(first, isNotNull);
        expect(first!.eventName, equals('add_to_cart'));
        expect(
          first.parameters,
          equals({'currency': 'EUR', 'ga_event_origin': 'app', 'value': '650'}),
        );
        expect(second, isNull);
      });

      test('two Logging event lines for the same event emit two events', () {
        final first = parser.parse(
          _loggingEvent('2026-12-05 21:55:41.208', 'add_to_cart', loggedParams),
        );
        final second = parser.parse(
          _loggingEvent('2026-12-05 21:55:41.209', 'add_to_cart', loggedParams),
        );

        expect(first, isNotNull);
        expect(second, isNotNull);
      });

      test('each Event logged consumes one pending Logging event', () {
        final results = [
          parser.parse(
            _loggingEvent('2026-12-05 21:55:41.208', 'add_to_cart', []),
          ),
          parser.parse(
            _loggingEvent('2026-12-05 21:55:41.209', 'add_to_cart', []),
          ),
          parser.parse(
            _eventLogged('2026-12-05 21:55:41.210', 'add_to_cart', []),
          ),
          parser.parse(
            _eventLogged('2026-12-05 21:55:41.211', 'add_to_cart', []),
          ),
          parser.parse(
            _eventLogged('2026-12-05 21:55:41.212', 'add_to_cart', []),
          ),
        ];

        expect(results.whereType<AnalyticsEvent>(), hasLength(3));
        expect(results.last, isNotNull);
      });

      test('standalone Event logged emits one event', () {
        final result = parser.parse(
          _eventLogged(
            '2026-12-05 21:55:41.210',
            'add_to_cart',
            confirmedParams,
          ),
        );

        expect(result, isNotNull);
        expect(result!.eventName, equals('add_to_cart'));
        expect(result.parameters['ga_debug'], equals('1'));
      });

      test('standalone name-only Event logged emits one event', () {
        const logLine =
            '[FirebaseAnalytics][I-ACS023072] Event logged. Event name, '
            'event params: purchase';

        expect(parser.parse(logLine)?.eventName, equals('purchase'));
      });

      test('Event logged for a different event name is emitted', () {
        parser.parse(
          _loggingEvent('2026-12-05 21:55:41.208', 'add_to_cart', loggedParams),
        );

        expect(
          parser.parse(
            _eventLogged('2026-12-05 21:55:41.210', 'view_item', []),
          ),
          isNotNull,
        );
      });

      test('Event logged outside the window is emitted', () {
        parser.parse(
          _loggingEvent('2026-12-05 21:55:41.208', 'add_to_cart', loggedParams),
        );

        expect(
          parser.parse(
            _eventLogged('2026-12-05 21:55:45.000', 'add_to_cart', []),
          ),
          isNotNull,
        );
      });
    });

    group('parameter values with parentheses (#150)', () {
      late IosLogParserService parser;

      setUp(() => parser = IosLogParserService());

      AnalyticsEvent parseParams(List<String> params) => parser.parse(
            _loggingEvent('2026-12-05 21:55:41.208', 'view_item', params),
          )!;

      test('keeps a trailing ) that belongs to the value', () {
        final event = parseParams([
          'item_name = "Paper filters (100)";',
          'search_term = "kettle (glass)";',
          'quantity = 1;',
        ]);

        expect(event.parameters['item_name'], equals('Paper filters (100)'));
        expect(event.parameters['search_term'], equals('kettle (glass)'));
        expect(event.parameters['quantity'], equals('1'));
      });

      test('keeps an unquoted value with a trailing )', () {
        final event = parseParams(['item_name = Paper filters (100);']);

        expect(event.parameters['item_name'], equals('Paper filters (100)'));
      });

      test('does not unwrap an arbitrary Word(...) value', () {
        final event = parseParams(['search_term = Size(XL);']);

        expect(event.parameters['search_term'], equals('Size(XL)'));
      });

      test('unwraps known typed wrappers and keeps inner parentheses', () {
        final event = parseParams([
          'item_name = String(Paper filters (100));',
          'quantity = Long(2);',
          'price = Double(49.0);',
          'in_stock = Boolean(true);',
        ]);

        expect(event.parameters['item_name'], equals('Paper filters (100)'));
        expect(event.parameters['quantity'], equals('2'));
        expect(event.parameters['price'], equals('49.0'));
        expect(event.parameters['in_stock'], equals('true'));
      });

      test('strips only a matched pair around the whole value', () {
        final event = parseParams([
          'a = (wrapped);',
          'b = (a) (b);',
          'c = "quoted (1)";',
          'd = open (;',
        ]);

        expect(event.parameters['a'], equals('wrapped'));
        expect(event.parameters['b'], equals('(a) (b)'));
        expect(event.parameters['c'], equals('quoted (1)'));
        expect(event.parameters['d'], equals('open ('));
      });

      test('keeps a trailing ) in items fields', () {
        final event = parseParams([
          'currency = EUR;',
          'items = [{',
          '    item_name = "Paper filters (100)";',
          '    item_variant = Size(XL);',
          '    quantity = 1;',
          '}];',
          'value = 49;',
        ]);

        expect(event.items, hasLength(1));
        expect(
          event.items.single['item_name'],
          equals('Paper filters (100)'),
        );
        expect(event.items.single['item_variant'], equals('Size(XL)'));
      });
    });

    group('timestamps and parameter names (#152)', () {
      test('stores the log time, not the parse time', () {
        final event = IosLogParserService().parse(
          _loggingEvent('2026-12-05 21:55:41.208', 'view_item', [
            'ga_event_origin (_o) = app;',
            'value = 49;',
          ]),
        )!;

        expect(event.displayTimestamp, equals('2026-12-05 21:55:41.208'));
        expect(
          event.timestamp,
          equals(DateTime(2026, 12, 5, 21, 55, 41, 208)),
        );
        expect(event.parameters['ga_event_origin'], equals('app'));
        // Numbers stay as logged.
        expect(event.parameters['value'], equals('49'));
      });
    });
  });
}
