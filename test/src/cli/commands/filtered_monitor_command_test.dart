import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:famon/src/cli/commands/filtered_monitor_command.dart';
import 'package:famon_core/famon_core.dart';
import 'package:mason_logger/mason_logger.dart';
import 'package:mocktail/mocktail.dart';
import 'package:process/process.dart';
import 'package:test/test.dart';

import '../../../helpers/stdio_fakes.dart';
import '../../../helpers/test_helpers.dart' show createMockAnalyticsEvent;

class MockLogger extends Mock implements Logger {}

class MockProcessManager extends Mock implements ProcessManager {}

class MockLogParser extends Mock implements LogParserInterface {}

class MockEventFilterService extends Mock implements EventFilterService {}

class MockEventRepository extends Mock implements EventRepository {}

class FakeAnalyticsEvent extends Fake implements AnalyticsEvent {}

class FakeProcessSignal extends Fake implements ProcessSignal {}

void main() {
  group('FilteredMonitorCommand', () {
    late MockLogger mockLogger;
    late MockProcessManager mockProcessManager;
    late MockLogParser mockLogParser;
    late MockEventFilterService mockFilterService;
    late MockEventRepository mockEventRepository;
    late FilteredMonitorCommand command;
    late CommandRunner<int> runner;

    setUpAll(() {
      registerFallbackValue(FakeAnalyticsEvent());
      registerFallbackValue(FakeProcessSignal());
    });

    setUp(() {
      mockLogger = MockLogger();
      mockProcessManager = MockProcessManager();
      mockLogParser = MockLogParser();
      mockFilterService = MockEventFilterService();
      mockEventRepository = MockEventRepository();

      // Set up default logger behavior
      when(() => mockLogger.info(any())).thenReturn(null);
      when(() => mockLogger.err(any())).thenReturn(null);
      when(() => mockLogger.detail(any())).thenReturn(null);
      when(() => mockLogger.write(any())).thenReturn(null);

      final dependencies = FilteredMonitorDependencies(
        logger: mockLogger,
        processManager: mockProcessManager,
        logParser: mockLogParser,
        filterService: mockFilterService,
        eventRepository: mockEventRepository,
      );
      command = FilteredMonitorCommand(dependencies);

      runner = CommandRunner<int>('famon', 'Firebase Analytics Monitor')
        ..addCommand(command);
    });

    group('command metadata', () {
      test('should have correct name', () {
        expect(command.name, equals('filter'));
      });

      test('should have correct description', () {
        expect(command.description, contains('advanced filtering'));
      });
    });

    group('argument parsing', () {
      test('should parse hide option', () {
        final argParser = command.argParser;
        final results = argParser.parse([
          '--hide',
          'screen_view',
          '--hide',
          '_vs',
        ]);

        expect(results['hide'], equals(['screen_view', '_vs']));
      });

      test('should parse show-only option with abbreviation', () {
        final argParser = command.argParser;
        final results = argParser.parse([
          '-s',
          'purchase',
          '-s',
          'add_to_cart',
        ]);

        expect(results['show-only'], equals(['purchase', 'add_to_cart']));
      });

      test('should parse min-frequency option', () {
        final argParser = command.argParser;
        final results = argParser.parse(['--min-frequency', '5']);

        expect(results['min-frequency'], equals('5'));
      });

      test('should parse max-frequency option', () {
        final argParser = command.argParser;
        final results = argParser.parse(['--max-frequency', '100']);

        expect(results['max-frequency'], equals('100'));
      });

      test('should parse limit option with abbreviation', () {
        final argParser = command.argParser;
        final results = argParser.parse(['-l', '50']);

        expect(results['limit'], equals('50'));
      });

      test('should parse from-date option', () {
        final argParser = command.argParser;
        final results = argParser.parse(['--from-date', '2024-01-01']);

        expect(results['from-date'], equals('2024-01-01'));
      });

      test('should parse to-date option', () {
        final argParser = command.argParser;
        final results = argParser.parse(['--to-date', '2024-12-31']);

        expect(results['to-date'], equals('2024-12-31'));
      });

      test('should parse add-param option', () {
        final argParser = command.argParser;
        final results = argParser.parse([
          '--add-param',
          'purchase:test_mode:true',
          '--add-param',
          'screen_view:debug:enabled',
        ]);

        expect(
          results['add-param'],
          equals(['purchase:test_mode:true', 'screen_view:debug:enabled']),
        );
      });

      test('should parse persist flag', () {
        final argParser = command.argParser;
        final results = argParser.parse(['--persist']);

        expect(results['persist'], isTrue);
      });

      test('should parse stats-only flag', () {
        final argParser = command.argParser;
        final results = argParser.parse(['--stats-only']);

        expect(results['stats-only'], isTrue);
      });

      test('should parse no-color flag', () {
        final argParser = command.argParser;
        final results = argParser.parse(['--no-color']);

        expect(results['no-color'], isTrue);
      });

      test('should parse raw flag with abbreviation', () {
        final argParser = command.argParser;
        final results = argParser.parse(['-r']);

        expect(results['raw'], isTrue);
      });

      test('should replay the log buffer unless --no-replay is given', () {
        final argParser = command.argParser;

        expect(argParser.parse([])['replay'], isTrue);
        expect(argParser.parse(['--replay'])['replay'], isTrue);
        expect(argParser.parse(['--no-replay'])['replay'], isFalse);
      });

      test('should handle multiple options together', () {
        final argParser = command.argParser;
        final results = argParser.parse([
          '--hide',
          'screen_view',
          '-s',
          'purchase',
          '--min-frequency',
          '10',
          '--max-frequency',
          '100',
          '-l',
          '50',
          '--persist',
          '--no-color',
        ]);

        expect(results['hide'], equals(['screen_view']));
        expect(results['show-only'], equals(['purchase']));
        expect(results['min-frequency'], equals('10'));
        expect(results['max-frequency'], equals('100'));
        expect(results['limit'], equals('50'));
        expect(results['persist'], isTrue);
        expect(results['no-color'], isTrue);
      });
    });

    group('stats-only mode', () {
      test('should display statistics and return 0 on success', () async {
        final stats = EventStatistics(
          totalEvents: 100,
          uniqueEventTypes: 10,
          topEvents: {'screen_view': 50, 'purchase': 30, 'add_to_cart': 20},
          dateRange: DateTimeRange(
            start: DateTime(2024),
            end: DateTime(2024, 12, 31),
          ),
        );

        when(
          () => mockFilterService.getEventStatistics(
            fromDate: any(named: 'fromDate'),
            toDate: any(named: 'toDate'),
          ),
        ).thenAnswer((_) async => stats);

        when(
          () => mockFilterService.getHighFrequencyEvents(
            threshold: any(named: 'threshold'),
          ),
        ).thenAnswer((_) async => ['screen_view']);

        when(
          () => mockFilterService.getLowFrequencyEvents(),
        ).thenAnswer((_) async => ['rare_event']);

        final result = await runner.run(['filter', '--stats-only']);

        expect(result, equals(0));
        verify(
          () => mockLogger.info(any(that: contains('Statistics'))),
        ).called(greaterThan(0));
      });

      test('should filter stats by date range', () async {
        final stats = EventStatistics(
          totalEvents: 50,
          uniqueEventTypes: 5,
          topEvents: const {'purchase': 50},
        );

        when(
          () => mockFilterService.getEventStatistics(
            fromDate: any(named: 'fromDate'),
            toDate: any(named: 'toDate'),
          ),
        ).thenAnswer((_) async => stats);

        when(
          () => mockFilterService.getHighFrequencyEvents(
            threshold: any(named: 'threshold'),
          ),
        ).thenAnswer((_) async => []);

        when(
          () => mockFilterService.getLowFrequencyEvents(),
        ).thenAnswer((_) async => []);

        await runner.run([
          'filter',
          '--stats-only',
          '--from-date',
          '2024-06-01',
          '--to-date',
          '2024-06-30',
        ]);

        verify(
          () => mockFilterService.getEventStatistics(
            fromDate: any(named: 'fromDate'),
            toDate: any(named: 'toDate'),
          ),
        ).called(1);
      });

      test('should return 1 on statistics error', () async {
        when(
          () => mockFilterService.getEventStatistics(
            fromDate: any(named: 'fromDate'),
            toDate: any(named: 'toDate'),
          ),
        ).thenThrow(Exception('Database error'));

        final result = await runner.run(['filter', '--stats-only']);

        expect(result, equals(1));
        verify(() => mockLogger.err(any(that: contains('Failed')))).called(1);
      });

      test('should apply hide filter to top events in stats', () async {
        final stats = EventStatistics(
          totalEvents: 100,
          uniqueEventTypes: 3,
          topEvents: const {'screen_view': 50, 'purchase': 30, '_vs': 20},
        );

        when(
          () => mockFilterService.getEventStatistics(
            fromDate: any(named: 'fromDate'),
            toDate: any(named: 'toDate'),
          ),
        ).thenAnswer((_) async => stats);

        when(
          () => mockFilterService.getHighFrequencyEvents(
            threshold: any(named: 'threshold'),
          ),
        ).thenAnswer((_) async => []);

        when(
          () => mockFilterService.getLowFrequencyEvents(),
        ).thenAnswer((_) async => []);

        await runner.run(['filter', '--stats-only', '--hide', 'screen_view']);

        // Verify logger was called but screen_view should be hidden
        verify(() => mockLogger.info(any())).called(greaterThan(0));
      });

      test('should apply frequency filters to stats', () async {
        final stats = EventStatistics(
          totalEvents: 100,
          uniqueEventTypes: 3,
          topEvents: const {'high_freq': 200, 'mid_freq': 50, 'low_freq': 5},
        );

        when(
          () => mockFilterService.getEventStatistics(
            fromDate: any(named: 'fromDate'),
            toDate: any(named: 'toDate'),
          ),
        ).thenAnswer((_) async => stats);

        // With frequency filters, suggestions should not be shown
        await runner.run([
          'filter',
          '--stats-only',
          '--min-frequency',
          '10',
          '--max-frequency',
          '100',
        ]);

        // Verify that high frequency and low frequency suggestions
        // are not called when frequency filters are applied
        verifyNever(
          () => mockFilterService.getHighFrequencyEvents(
            threshold: any(named: 'threshold'),
          ),
        );
        verifyNever(() => mockFilterService.getLowFrequencyEvents());
      });

      test('should show suggestions when no frequency filters', () async {
        final stats = EventStatistics(
          totalEvents: 100,
          uniqueEventTypes: 3,
          topEvents: const {'screen_view': 50, 'purchase': 30},
        );

        when(
          () => mockFilterService.getEventStatistics(
            fromDate: any(named: 'fromDate'),
            toDate: any(named: 'toDate'),
          ),
        ).thenAnswer((_) async => stats);

        when(
          () => mockFilterService.getHighFrequencyEvents(
            threshold: any(named: 'threshold'),
          ),
        ).thenAnswer((_) async => ['screen_view', 'spam_event']);

        when(
          () => mockFilterService.getLowFrequencyEvents(),
        ).thenAnswer((_) async => ['rare_event']);

        await runner.run(['filter', '--stats-only']);

        verify(
          () => mockFilterService.getHighFrequencyEvents(
            threshold: any(named: 'threshold'),
          ),
        ).called(1);
        verify(() => mockFilterService.getLowFrequencyEvents()).called(1);
      });

      test('should handle empty statistics', () async {
        final stats = EventStatistics(
          totalEvents: 0,
          uniqueEventTypes: 0,
          topEvents: const <String, int>{},
        );

        when(
          () => mockFilterService.getEventStatistics(
            fromDate: any(named: 'fromDate'),
            toDate: any(named: 'toDate'),
          ),
        ).thenAnswer((_) async => stats);

        when(
          () => mockFilterService.getHighFrequencyEvents(
            threshold: any(named: 'threshold'),
          ),
        ).thenAnswer((_) async => <String>[]);

        when(
          () => mockFilterService.getLowFrequencyEvents(),
        ).thenAnswer((_) async => <String>[]);

        final result = await runner.run(['filter', '--stats-only']);

        expect(result, equals(0));
        verify(
          () => mockLogger.info(any(that: contains('Total Events: 0'))),
        ).called(1);
      });
    });

    group('adb error handling', () {
      test('should display helpful message when adb fails', () async {
        fakeStdio(stdoutIsTerminal: true);
        when(
          () => mockProcessManager.start(any()),
        ).thenThrow(const ProcessException('adb', [], 'adb: not found'));

        final result = await runner.run(['filter']);

        expect(result, equals(1));
        verify(
          () => mockLogger.err(any(that: contains('Failed to start adb'))),
        ).called(1);
        verify(
          () => mockLogger.info(any(that: contains('Android SDK'))),
        ).called(greaterThan(0));
      });

      test('sends the adb hints to stderr when stdout is piped', () async {
        fakeStdio(stdoutIsTerminal: false);
        when(() => mockLogger.level).thenReturn(Level.info);
        when(
          () => mockProcessManager.start(any()),
        ).thenThrow(const ProcessException('adb', [], 'adb: not found'));

        final result = await runner.run(['filter']);

        expect(result, equals(1));
        verify(
          () => mockLogger.err(
            '   1. Android SDK platform-tools are installed',
            style: any(named: 'style'),
          ),
        ).called(1);
        verifyNever(() => mockLogger.info(any()));
        verifyNever(() => mockLogger.detail(any()));
      });

      test('should handle unexpected errors gracefully', () async {
        when(
          () => mockProcessManager.start(any()),
        ).thenThrow(Exception('Unexpected error'));

        final result = await runner.run(['filter']);

        expect(result, equals(1));
        verify(
          () => mockLogger.err(any(that: contains('Unexpected error'))),
        ).called(1);
      });
    });

    group('without a terminal on stdout', () {
      late MockProcess process;
      late StreamController<List<int>> logcat;
      late MockStdout stdout;
      late Completer<void> stdoutDone;

      setUp(() {
        (:process, :logcat) = fakeLogProcess();
        stdoutDone = Completer<void>();
        stdout = pipedStdout(() => stdoutDone.future);
        when(
          () => mockProcessManager.start(any()),
        ).thenAnswer((_) async => process);
        when(() => mockLogParser.parse(any())).thenReturn(
          createMockAnalyticsEvent(
            eventName: 'add_to_cart',
            parameters: const {'currency': 'USD'},
          ),
        );
      });

      test(
          'sends the banner to stderr and events to stdout, '
          'and stops with status 0 when the stdout reader closes', () async {
        final status = await IOOverrides.runZoned(
          () async {
            final result = runner.run(['filter', '--raw']);
            await pumpEventQueue();
            logcat.add(utf8.encode('event-line\n'));
            await pumpEventQueue();
            stdoutDone.completeError(brokenPipe);
            final exitCode = await result;
            return exitCode;
          },
          stdout: () => stdout,
        );

        expect(status, 0);
        verify(process.kill).called(greaterThan(0));
        final infoLines = verify(() => mockLogger.info(captureAny())).captured;
        expect(infoLines, hasLength(1));
        expect(infoLines.single, contains(' | add_to_cart | '));
        verify(
          () => mockLogger.err(
            '📱 Connecting to adb logcat...',
            style: any(named: 'style'),
          ),
        ).called(1);
        verifyNever(() => mockLogger.err(any(that: startsWith('❌'))));
      });

      Future<int?> runFilter(
        List<String> args,
        Future<void> Function() whileRunning,
      ) =>
          IOOverrides.runZoned(
            () async {
              final result = runner.run(['filter', '--raw', ...args]);
              await pumpEventQueue();
              await whileRunning();
              final exitCode = await result;
              return exitCode;
            },
            stdout: () => stdout,
          );

      test('replays the log buffer by default', () async {
        await runFilter([], logcat.close);

        verify(
          () => mockProcessManager
              .start(['adb', 'logcat', '-v', 'time', '-s', 'FA-SVC']),
        ).called(1);
        verifyNever(() => mockProcessManager.run(any()));
      });

      test('starts logcat at the device time for --no-replay', () async {
        when(
          () => mockProcessManager
              .run(['adb', 'shell', "date '+%m-%d %H:%M:%S.000'"]),
        ).thenAnswer(
          (_) async => ProcessResult(1, 0, '12-09 01:51:07.000\n', ''),
        );

        await runFilter(['--no-replay'], logcat.close);

        verify(
          () => mockProcessManager.start([
            'adb',
            'logcat',
            '-v',
            'time',
            '-T',
            '12-09 01:51:07.000',
            '-s',
            'FA-SVC',
          ]),
        ).called(1);
      });

      test('reports an adb logcat that exits at once and exits 1', () async {
        when(() => mockLogger.level).thenReturn(Level.info);
        when(
          () => mockProcessManager.start(any()),
        ).thenAnswer((_) async => exitedLogProcess());

        final status = await runFilter([], () async {});

        expect(status, 1);
        verify(
          () => mockLogger.err(
            '❌ adb logcat stopped unexpectedly (exit code 1)',
          ),
        ).called(1);
        verify(
          () => mockLogger.err(
            '   adb: error: more than one device/emulator',
            style: any(named: 'style'),
          ),
        ).called(1);
        verify(
          () => mockLogger.err(
            '     export ANDROID_SERIAL=<serial from adb devices>',
            style: any(named: 'style'),
          ),
        ).called(1);
        verifyNever(() => mockLogger.info(any()));
      });

      test('exits 0 when adb logcat ends with code 0', () async {
        final status = await runFilter([], logcat.close);

        expect(status, 0);
        verifyNever(() => mockLogger.err(any(that: startsWith('❌'))));
      });

      test('exits 0 without an error when --limit stops adb', () async {
        final status = await runFilter(['--limit', '1'], () async {
          logcat.add(utf8.encode('event-line\n'));
          await pumpEventQueue();
        });

        expect(status, 0);
        verify(process.kill).called(greaterThan(0));
        verifyNever(() => mockLogger.err(any(that: startsWith('❌'))));
      });

      test('only matching events count toward --limit and --persist', () async {
        const prefix = '12-21 10:00:01.100 I/FA-SVC  : Logging event: '
            'origin=app,';
        final parser = LogParserService();
        when(() => mockLogParser.parse(any())).thenAnswer(
          (call) => parser.parse(call.positionalArguments.first as String),
        );
        when(() => mockEventRepository.saveEvent(any()))
            .thenAnswer((_) async => 1);

        final status = await runFilter([
          '--hide',
          'login, view_cart',
          '--has-param',
          'coupon',
          '--has-param',
          'discount',
          '--add-param',
          'refund:discount:yes',
          '--persist',
          '--limit',
          '2',
        ], () async {
          logcat.add(
            utf8.encode(
              '${prefix}name=view_cart,params=Bundle[{coupon=SAVE}]\n'
              '${prefix}name=purchase,params=Bundle[{note=coupon}]\n'
              '${prefix}name=purchase,params=Bundle[{'
              'items=[Bundle[{coupon=X}]]}]\n'
              '${prefix}name=refund,params=Bundle[{value=10}]\n'
              '${prefix}name=checkout,params=Bundle[{coupon=Y}]\n',
            ),
          );
          await logcat.close();
        });

        expect(status, 0);
        final lines = verify(() => mockLogger.info(captureAny())).captured;
        expect(lines, [contains('coupon: X'), contains(' | refund | ')]);
        final saved = verify(
          () => mockEventRepository.saveEvent(captureAny()),
        ).captured.cast<AnalyticsEvent>();
        expect(saved.map((e) => e.eventName), ['purchase', 'refund']);
        expect(saved.first.items.single['coupon'], 'X');
      });

      for (final option in ['-s', '-P', '--has-param']) {
        test('rejects a blank $option before persisting events', () async {
          await expectLater(
            runner.run(['filter', option, ' , ', '--persist']),
            throwsA(isA<UsageException>()),
          );
          verifyNever(() => mockProcessManager.start(any()));
        });
      }

      test('rejects --has-param with aggregate statistics', () async {
        await expectLater(
          runner.run(['filter', '--stats-only', '--has-param', 'coupon']),
          throwsA(
            isA<UsageException>().having(
              (e) => e.message,
              'message',
              contains('--stats-only'),
            ),
          ),
        );
      });

      test('stops with status 0 when the stderr reader closes', () async {
        final stderrDone = Completer<void>();
        final stderr = pipedStdout(() => stderrDone.future);

        final status = await IOOverrides.runZoned(
          () async {
            final result = runner.run(['filter', '--raw']);
            await pumpEventQueue();
            stderrDone.completeError(brokenPipe);
            final exitCode = await result;
            return exitCode;
          },
          stdout: () => stdout,
          stderr: () => stderr,
        );

        expect(status, 0);
        verify(process.kill).called(greaterThan(0));
        verifyNever(() => mockLogger.err(any(that: startsWith('❌'))));
      });
    });

    group('EventFilterUtils integration', () {
      test('should skip events with hide filter', () {
        expect(
          EventFilterUtils.shouldSkipEvent(
            'screen_view',
            <String>[
              'screen_view',
              '_vs',
            ],
            <String>[],
          ),
          isTrue,
        );

        expect(
          EventFilterUtils.shouldSkipEvent(
            'purchase',
            <String>[
              'screen_view',
              '_vs',
            ],
            <String>[],
          ),
          isFalse,
        );
      });

      test('should only show events with show-only filter', () {
        expect(
          EventFilterUtils.shouldSkipEvent('purchase', <String>[], <String>[
            'purchase',
            'add_to_cart',
          ]),
          isFalse,
        );

        expect(
          EventFilterUtils.shouldSkipEvent('screen_view', <String>[], <String>[
            'purchase',
            'add_to_cart',
          ]),
          isTrue,
        );
      });

      test('should prioritize show-only over hide option', () {
        expect(
          EventFilterUtils.shouldSkipEvent(
            'purchase',
            <String>['purchase'],
            <String>['purchase'],
          ),
          isFalse,
        );
      });

      test('should not skip events when no filters are applied', () {
        expect(
          EventFilterUtils.shouldSkipEvent('any_event', <String>[], <String>[]),
          isFalse,
        );
      });
    });

    group('custom parameter parsing', () {
      test('should parse valid custom parameter format', () {
        // Test that custom parameters with correct format are accepted
        final argParser = command.argParser;
        final results = argParser.parse([
          '--add-param',
          'purchase:test_mode:true',
        ]);

        expect(results['add-param'], equals(['purchase:test_mode:true']));
      });

      test('should accept multiple custom parameters for same event', () {
        final argParser = command.argParser;
        final results = argParser.parse([
          '--add-param',
          'purchase:test_mode:true',
          '--add-param',
          'purchase:debug:enabled',
        ]);

        expect(
          results['add-param'],
          equals(['purchase:test_mode:true', 'purchase:debug:enabled']),
        );
      });

      test('should accept custom parameters for different events', () {
        final argParser = command.argParser;
        final results = argParser.parse([
          '--add-param',
          'purchase:test_mode:true',
          '--add-param',
          'screen_view:debug:enabled',
        ]);

        expect(
          results['add-param'],
          equals(['purchase:test_mode:true', 'screen_view:debug:enabled']),
        );
      });

      test('should handle empty custom parameters list', () {
        final argParser = command.argParser;
        final results = argParser.parse(<String>[]);

        expect(results['add-param'], isEmpty);
      });
    });

    group('date filtering', () {
      test('should parse valid ISO 8601 dates', () {
        final argParser = command.argParser;
        final results = argParser.parse([
          '--from-date',
          '2024-01-01T00:00:00',
          '--to-date',
          '2024-12-31T23:59:59',
        ]);

        expect(results['from-date'], equals('2024-01-01T00:00:00'));
        expect(results['to-date'], equals('2024-12-31T23:59:59'));
      });

      test('should handle date-only format', () {
        final argParser = command.argParser;
        final results = argParser.parse([
          '--from-date',
          '2024-01-01',
          '--to-date',
          '2024-12-31',
        ]);

        expect(results['from-date'], equals('2024-01-01'));
        expect(results['to-date'], equals('2024-12-31'));
      });

      test('should work with only from-date', () {
        final argParser = command.argParser;
        final results = argParser.parse(['--from-date', '2024-06-01']);

        expect(results['from-date'], equals('2024-06-01'));
        expect(results['to-date'], isNull);
      });

      test('should work with only to-date', () {
        final argParser = command.argParser;
        final results = argParser.parse(['--to-date', '2024-06-30']);

        expect(results['from-date'], isNull);
        expect(results['to-date'], equals('2024-06-30'));
      });
    });

    group('frequency filtering arguments', () {
      test('should accept only min-frequency', () {
        final argParser = command.argParser;
        final results = argParser.parse(['--min-frequency', '5']);

        expect(results['min-frequency'], equals('5'));
        expect(results['max-frequency'], isNull);
      });

      test('should accept only max-frequency', () {
        final argParser = command.argParser;
        final results = argParser.parse(['--max-frequency', '100']);

        expect(results['min-frequency'], isNull);
        expect(results['max-frequency'], equals('100'));
      });

      test('should accept both frequency bounds', () {
        final argParser = command.argParser;
        final results = argParser.parse([
          '--min-frequency',
          '10',
          '--max-frequency',
          '100',
        ]);

        expect(results['min-frequency'], equals('10'));
        expect(results['max-frequency'], equals('100'));
      });
    });

    group('flag combinations', () {
      test('should handle persist with stats-only as separate modes', () {
        final argParser = command.argParser;
        final results = argParser.parse(['--persist', '--stats-only']);

        expect(results['persist'], isTrue);
        expect(results['stats-only'], isTrue);
      });

      test('should handle no-color with raw output', () {
        final argParser = command.argParser;
        final results = argParser.parse(['--no-color', '-r']);

        expect(results['no-color'], isTrue);
        expect(results['raw'], isTrue);
      });

      test('should have correct default flag values', () {
        final argParser = command.argParser;
        final results = argParser.parse(<String>[]);

        expect(results['persist'], isFalse);
        expect(results['stats-only'], isFalse);
        expect(results['no-color'], isFalse);
        expect(results['raw'], isFalse);
      });
    });

    group('AnalyticsEvent custom parameters', () {
      test('should merge manual parameters correctly', () {
        final event = AnalyticsEvent.fromParsedLog(
          rawTimestamp: '01-13 10:30:45.123',
          eventName: 'purchase',
          parameters: const {'original_param': 'original_value'},
        );

        final enhanced = event.copyWith(
          manualParameters: {
            ...event.manualParameters,
            'test_mode': 'true',
            'debug': 'enabled',
          },
        );

        expect(enhanced.manualParameters['test_mode'], equals('true'));
        expect(enhanced.manualParameters['debug'], equals('enabled'));
        expect(enhanced.parameters['original_param'], equals('original_value'));
        expect(enhanced.allParameters['test_mode'], equals('true'));
        expect(
          enhanced.allParameters['original_param'],
          equals('original_value'),
        );
      });

      test('should preserve original event properties when adding params', () {
        final event = AnalyticsEvent.fromParsedLog(
          rawTimestamp: '01-13 10:30:45.123',
          eventName: 'purchase',
          parameters: const {'value': '99.99'},
        );

        final enhanced = event.copyWith(
          manualParameters: const {'test': 'value'},
        );

        expect(enhanced.eventName, equals('purchase'));
        expect(enhanced.rawTimestamp, equals('01-13 10:30:45.123'));
        expect(enhanced.parameters, equals({'value': '99.99'}));
      });
    });

    group('EventStatistics handling', () {
      test('should handle statistics without date range', () async {
        final stats = EventStatistics(
          totalEvents: 50,
          uniqueEventTypes: 5,
          topEvents: const {'event_a': 20, 'event_b': 15, 'event_c': 15},
        );

        when(
          () => mockFilterService.getEventStatistics(
            fromDate: any(named: 'fromDate'),
            toDate: any(named: 'toDate'),
          ),
        ).thenAnswer((_) async => stats);

        when(
          () => mockFilterService.getHighFrequencyEvents(
            threshold: any(named: 'threshold'),
          ),
        ).thenAnswer((_) async => []);

        when(
          () => mockFilterService.getLowFrequencyEvents(),
        ).thenAnswer((_) async => []);

        final result = await runner.run(['filter', '--stats-only']);

        expect(result, equals(0));
      });

      test('should handle statistics with date range', () async {
        final stats = EventStatistics(
          totalEvents: 100,
          uniqueEventTypes: 10,
          topEvents: const {'screen_view': 50},
          dateRange: DateTimeRange(
            start: DateTime(2024),
            end: DateTime(2024, 12, 31),
          ),
        );

        when(
          () => mockFilterService.getEventStatistics(
            fromDate: any(named: 'fromDate'),
            toDate: any(named: 'toDate'),
          ),
        ).thenAnswer((_) async => stats);

        when(
          () => mockFilterService.getHighFrequencyEvents(
            threshold: any(named: 'threshold'),
          ),
        ).thenAnswer((_) async => []);

        when(
          () => mockFilterService.getLowFrequencyEvents(),
        ).thenAnswer((_) async => []);

        final result = await runner.run(['filter', '--stats-only']);

        expect(result, equals(0));
        verify(
          () => mockLogger.info(any(that: contains('Date Range'))),
        ).called(1);
      });
    });
  });
}
