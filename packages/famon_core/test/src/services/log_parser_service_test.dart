import 'package:famon_core/famon_core.dart';
import 'package:test/test.dart';

void main() {
  group('LogParserService', () {
    test('strips GA4 debug shortcode from Android event names', () {
      final parser = LogParserService();
      const logLine =
          '09-10 15:41:35.626  3815 28115 V FA-SVC  : Logging event: '
          'origin=auto,name=screen_view(_vs),params=Bundle[{'
          'ga_screen=HomeScreen, ga_screen_class=HomeActivity}]';

      final result = parser.parse(logLine);

      expect(result, isNotNull);
      expect(result!.eventName, equals('screen_view'));
      expect(result.parameters['ga_screen'], equals('HomeScreen'));
      expect(result.parameters['ga_screen_class'], equals('HomeActivity'));
    });

    group('Event logged confirmation (#149)', () {
      String loggingLine(String time, String name) =>
          '12-05 $time  4821  4900 V FA-SVC  : Logging event: '
          'origin=app,name=$name,params=Bundle[{currency=EUR, value=650.0}]';

      String eventLoggedLine(String time, String name) =>
          '12-05 $time  4821  4900 I FA      : Event logged: $name, '
          'params=Bundle[{currency=EUR, ga_debug(_dbg)=1, '
          'ga_realtime(_r)=1, value=650.0}]';

      late LogParserService parser;

      setUp(() => parser = LogParserService());

      test('Logging event followed by Event logged emits one event', () {
        final first = parser.parse(loggingLine('21:55:41.208', 'add_to_cart'));
        final second =
            parser.parse(eventLoggedLine('21:55:41.210', 'add_to_cart'));

        expect(first, isNotNull);
        expect(first!.eventName, equals('add_to_cart'));
        expect(first.parameters.containsKey('ga_debug'), isFalse);
        expect(second, isNull);
      });

      test('two Logging event lines for the same event emit two events', () {
        final first = parser.parse(loggingLine('21:55:41.208', 'add_to_cart'));
        final second = parser.parse(loggingLine('21:55:41.209', 'add_to_cart'));

        expect(first, isNotNull);
        expect(second, isNotNull);
      });

      test('each Event logged consumes one pending Logging event', () {
        final results = [
          parser.parse(loggingLine('21:55:41.208', 'add_to_cart')),
          parser.parse(loggingLine('21:55:41.209', 'add_to_cart')),
          parser.parse(eventLoggedLine('21:55:41.210', 'add_to_cart')),
          parser.parse(eventLoggedLine('21:55:41.211', 'add_to_cart')),
          parser.parse(eventLoggedLine('21:55:41.212', 'add_to_cart')),
        ];

        expect(results.whereType<AnalyticsEvent>(), hasLength(3));
        expect(results.last, isNotNull);
      });

      test('standalone Event logged emits one event', () {
        final result =
            parser.parse(eventLoggedLine('21:55:41.210', 'add_to_cart'));

        expect(result, isNotNull);
        expect(result!.eventName, equals('add_to_cart'));
        expect(result.parameters['ga_debug'], equals('1'));
      });

      test('Event logged for a different event name is emitted', () {
        parser.parse(loggingLine('21:55:41.208', 'add_to_cart'));

        expect(
          parser.parse(eventLoggedLine('21:55:41.210', 'view_item')),
          isNotNull,
        );
      });

      test('Event logged outside the window is emitted', () {
        parser.parse(loggingLine('21:55:41.208', 'add_to_cart'));

        expect(
          parser.parse(eventLoggedLine('21:55:45.000', 'add_to_cart')),
          isNotNull,
        );
      });
    });

    group('parameter values with parentheses (#150)', () {
      late LogParserService parser;

      setUp(() => parser = LogParserService());

      AnalyticsEvent parseBundle(String bundle) => parser.parse(
            '12-05 22:07:24.320  4821  4900 V FA-SVC  : Logging event: '
            'origin=app,name=view_item,params=Bundle[{$bundle}]',
          )!;

      test('keeps a trailing ) that belongs to the value', () {
        final event = parseBundle(
          'item_name=Paper filters (100), search_term=kettle (glass), '
          'quantity=1',
        );

        expect(event.parameters['item_name'], equals('Paper filters (100)'));
        expect(event.parameters['search_term'], equals('kettle (glass)'));
        expect(event.parameters['quantity'], equals('1'));
      });

      test('keeps a value with a trailing ) when it is the only param', () {
        final event = parseBundle('item_name=Paper filters (100)');

        expect(event.parameters['item_name'], equals('Paper filters (100)'));
      });

      test('does not unwrap an arbitrary Word(...) value', () {
        final event = parseBundle('search_term=Size(XL), quantity=1');

        expect(event.parameters['search_term'], equals('Size(XL)'));
      });

      test('unwraps known typed wrappers and keeps inner parentheses', () {
        final event = parseBundle(
          'item_name=String(Paper filters (100)), quantity=Long(2), '
          'price=Double(49.0), in_stock=Boolean(true)',
        );

        expect(event.parameters['item_name'], equals('Paper filters (100)'));
        expect(event.parameters['quantity'], equals('2'));
        expect(event.parameters['price'], equals('49.0'));
        expect(event.parameters['in_stock'], equals('true'));
      });

      test('strips only a matched pair around the whole value', () {
        final event = parseBundle(
          'a=(wrapped), b=(a) (b), c="quoted (1)", d=open (',
        );

        expect(event.parameters['a'], equals('wrapped'));
        expect(event.parameters['b'], equals('(a) (b)'));
        expect(event.parameters['c'], equals('quoted (1)'));
        expect(event.parameters['d'], equals('open ('));
      });

      test('keeps a trailing ) in items fields', () {
        final event = parseBundle(
          'currency=EUR, items=[Bundle[{item_name=Paper filters (100), '
          'item_variant=Size(XL), quantity=1}]], value=49.0',
        );

        expect(event.items, hasLength(1));
        expect(
          event.items.single['item_name'],
          equals('Paper filters (100)'),
        );
        expect(event.items.single['item_variant'], equals('Size(XL)'));
      });
    });

    group('parameter name short codes (#152)', () {
      late LogParserService parser;

      setUp(() => parser = LogParserService());

      test('strips (_x) short codes from parameter names', () {
        final event = parser.parse(
          '12-05 22:07:24.320  4821  4900 V FA-SVC  : Logging event: '
          'origin=auto,name=screen_view(_vs),params=Bundle[{'
          'ga_event_origin(_o)=auto, ga_screen(_sn)=Home, '
          'ga_screen_class(_sc)=MainActivity, ga_screen_id(_si)=-123}]',
        )!;

        expect(
          event.parameters,
          equals({
            'ga_event_origin': 'auto',
            'ga_screen': 'Home',
            'ga_screen_class': 'MainActivity',
            'ga_screen_id': '-123',
          }),
        );
      });

      test('strips short codes when the aggressive fallback is skipped', () {
        // Three plain params keep the aggressive fallback from running, so
        // only the main Bundle patterns can read the short-coded name.
        final event = parser.parse(
          '12-05 22:07:24.320  4821  4900 V FA-SVC  : Logging event: '
          'origin=app,name=view_item,params=Bundle[{'
          'ga_event_origin(_o)=app, currency=EUR, quantity=1, value=49.0}]',
        )!;

        expect(event.parameters['ga_event_origin'], equals('app'));
        expect(event.parameters.containsKey('ga_event_origin(_o)'), isFalse);
      });

      test('strips short codes in the aggressive fallback too', () {
        final event = parser.parse(
          '12-05 22:07:24.320  4821  4900 V FA-SVC  : Logging event: '
          'origin=app,name=view_item,params=Bundle[{'
          'ga_event_origin(_o)=app, value=49.0}]',
        )!;

        expect(event.parameters['ga_event_origin'], equals('app'));
        expect(event.parameters.containsKey('ga_event_origin(_o)'), isFalse);
        // Numbers stay as logged.
        expect(event.parameters['value'], equals('49.0'));
      });

      test('keeps the logcat timestamp text for display', () {
        final event = parser.parse(
          '12-05 22:07:24.320  4821  4900 V FA-SVC  : Logging event: '
          'origin=app,name=view_item,params=Bundle[{value=49.0}]',
        )!;

        expect(event.displayTimestamp, equals('12-05 22:07:24.320'));
        expect(event.timestamp.month, equals(12));
        expect(event.timestamp.day, equals(5));
        expect(event.timestamp.millisecond, equals(320));
      });
    });
  });
}
