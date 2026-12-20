import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:famon/src/commands/monitor_command.dart';
import 'package:famon/src/platform/terminal.dart';
import 'package:famon_core/famon_core.dart';
import 'package:mason_logger/mason_logger.dart';
import 'package:mocktail/mocktail.dart';
import 'package:test/test.dart';

import '../../helpers/stdio_fakes.dart';
import '../../helpers/test_helpers.dart'
    show MockLogParser, createMockAnalyticsEvent;

class MockLogger extends Mock implements Logger {}

class MockLogSourceFactory extends Mock implements LogSourceFactory {}

class MockLogParserFactory extends Mock implements LogParserFactory {}

class MockEventCache extends Mock implements EventCacheInterface {}

class MockLogSource extends Mock implements LogSourceInterface {}

void main() {
  group('MonitorCommand', () {
    late MockLogger mockLogger;
    late MockLogSourceFactory mockLogSourceFactory;
    late MockLogParserFactory mockLogParserFactory;
    late MockEventCache mockEventCache;
    late MonitorCommand command;

    setUp(() {
      mockLogger = MockLogger();
      mockLogSourceFactory = MockLogSourceFactory();
      mockLogParserFactory = MockLogParserFactory();
      mockEventCache = MockEventCache();

      command = MonitorCommand(
        logger: mockLogger,
        logSourceFactory: mockLogSourceFactory,
        logParserFactory: mockLogParserFactory,
        eventCache: mockEventCache,
      );
    });

    test('should have correct name and description', () {
      expect(command.name, equals('monitor'));
      expect(command.description, contains('Firebase Analytics events'));
    });

    test('should filter events correctly with hide option', () {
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

    test('should filter events correctly with show-only option', () {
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

    // The verbose-line heuristic moved from `MonitorCommand` into
    // `MonitoringPipeline` as part of the monitor-loop extraction.
    group('verbose log filter', () {
      const firebaseLines = {
        'Android FA tag': '12-25 10:30:45.123 V/FA      ( 1234): Connected',
        'Android FA-SVC tag':
            '12-25 10:30:45.123 I/FA-SVC  ( 1234): Logging event',
        'Android I/FA prefix': 'I/FA: App measurement initialized',
        'Android D/FA prefix': 'D/FA: Setting user property',
        'Crashlytics': 'I/FirebaseCrashlytics: Initializing',
        'iOS FirebaseAnalytics': '[FirebaseAnalytics][I-ACS023051] Logging',
        'iOS Firebase/Analytics':
            '[Firebase/Analytics][I-ACS023073] Debug mode is enabled.',
        'iOS FIRAnalytics': 'FIRAnalytics: event logged',
      };
      const otherLines = {
        'another Android tag':
            '12-25 10:30:45.123 D/ActivityManager( 123): Start proc',
        'FA inside a longer word': 'FAST boot completed',
        'another Firebase SDK': 'FirebaseAuth: signed in',
        'an empty line': '',
      };

      firebaseLines.forEach((name, line) {
        test('includes $name lines', () {
          expect(MonitoringPipeline.isFirebaseRelatedLogLine(line), isTrue);
        });
      });

      otherLines.forEach((name, line) {
        test('excludes $name', () {
          expect(MonitoringPipeline.isFirebaseRelatedLogLine(line), isFalse);
        });
      });
    });

    test('replays the log buffer unless --no-replay is given', () {
      expect(command.argParser.parse([])['replay'], isTrue);
      expect(command.argParser.parse(['--replay'])['replay'], isTrue);
      expect(command.argParser.parse(['--no-replay'])['replay'], isFalse);
    });
  });

  group('MonitorCommand.run without a terminal', () {
    late MockLogger logger;
    late MockLogSource logSource;
    late MockProcess process;
    late StreamController<List<int>> logcat;
    late MockStdout stdout;
    late Completer<void> stdoutDone;
    late MockStdout stderr;
    late Completer<void> stderrDone;
    late MockEventCache eventCache;
    late Map<Duration, void Function()> periodicTimers;
    late CommandRunner<int> runner;
    late MockLogParser parser;

    const eventLine = 'event-line';

    setUpAll(() {
      registerFallbackValue(PlatformType.android);
      registerFallbackValue(createMockAnalyticsEvent());
    });

    setUp(() {
      logger = MockLogger();
      when(() => logger.level).thenReturn(Level.info);
      logSource = MockLogSource();
      (:process, :logcat) = fakeLogProcess();
      stdoutDone = Completer<void>();
      stdout = pipedStdout(() => stdoutDone.future);
      stderrDone = Completer<void>();
      stderr = pipedStdout(() => stderrDone.future);
      eventCache = MockEventCache();
      periodicTimers = {};

      when(() => logSource.platform).thenReturn(PlatformType.android);
      when(() => logSource.platformDisplayName).thenReturn('Android');
      when(logSource.checkToolsAvailable).thenAnswer((_) async => true);
      when(
        () => logSource.startLogStream(
          verbose: any(named: 'verbose'),
          replay: any(named: 'replay'),
        ),
      ).thenAnswer((_) async => process);

      final logSourceFactory = MockLogSourceFactory();
      when(
        () => logSourceFactory.create(any()),
      ).thenAnswer((_) async => logSource);
      parser = MockLogParser();
      when(() => parser.parse(any())).thenReturn(
        createMockAnalyticsEvent(
          eventName: 'add_to_cart',
          parameters: const {'currency': 'USD'},
        ),
      );
      final parserFactory = MockLogParserFactory();
      when(() => parserFactory.create(any())).thenReturn(parser);

      runner = CommandRunner<int>('famon', 'test')
        ..addCommand(
          MonitorCommand(
            logger: logger,
            logSourceFactory: logSourceFactory,
            logParserFactory: parserFactory,
            eventCache: eventCache,
          ),
        );
    });

    /// Runs `famon monitor --raw` plus [extraArgs] with [stdin] and the
    /// mock stdout, feeds one logcat line, then lets [whileRunning] act on
    /// the session. Each periodic timer the command starts is recorded in
    /// [periodicTimers] by its interval, so a test can fire it at once.
    Future<int?> runMonitor(
      Stdin stdin,
      Future<void> Function() whileRunning, {
      List<String> extraArgs = const [],
    }) {
      return IOOverrides.runZoned(
        () => runZoned(
          () async {
            final result = runner.run(['monitor', '--raw', ...extraArgs]);
            await pumpEventQueue();
            if (!logcat.isClosed) logcat.add(utf8.encode('$eventLine\n'));
            await pumpEventQueue();
            await whileRunning();
            final exitCode = await result;
            return exitCode;
          },
          zoneSpecification: ZoneSpecification(
            createPeriodicTimer: (self, parent, zone, period, onTick) {
              final timer = parent.createPeriodicTimer(zone, period, onTick);
              periodicTimers[period] = () => onTick(timer);
              return timer;
            },
          ),
        ),
        stdin: () => stdin,
        stdout: () => stdout,
        stderr: () => stderr,
      );
    }

    /// Runs `famon monitor --raw --stats --suggestions` and fires one stats
    /// tick and one suggestions tick before the log stream ends.
    Future<void> runWithStatsAndSuggestions() {
      when(() => eventCache.getSessionStats()).thenReturn(
        const SessionStats(
          totalUniqueEvents: 1,
          totalEventOccurrences: 1,
          mostFrequentEvent: 'add_to_cart',
        ),
      );
      when(() => eventCache.getEventCount('add_to_cart')).thenReturn(1);
      when(() => eventCache.getTopEvents(any())).thenReturn(['add_to_cart']);
      when(() => eventCache.getSuggestedToHide()).thenReturn(['add_to_cart']);
      return runMonitor(
        devNullStdin(),
        () async {
          periodicTimers[statsDisplayInterval]!();
          periodicTimers[suggestionsDisplayInterval]!();
          await logcat.close();
        },
        extraArgs: ['--stats', '--suggestions'],
      );
    }

    const statsAndSuggestionLines = [
      '\n📊 Session Stats:',
      '   Unique Events: 1',
      '   Total Events: 1',
      '   Most Frequent: add_to_cart (1)',
      '\n💡 Smart Suggestions:',
      '   Most frequent events: add_to_cart',
      '   Consider hiding: add_to_cart',
      '   Use: famon monitor --hide add_to_cart',
    ];

    test('starts with shortcuts off when stdin is /dev/null', () async {
      final stdin = devNullStdin();

      final status = await runMonitor(stdin, logcat.close);

      expect(status, 0);
      verifyNever(() => stdin.lineMode = any());
      verify(
        () => logger.err(
          'Press Ctrl+C to stop monitoring',
          style: any(named: 'style'),
        ),
      ).called(1);
      verifyNever(() => logger.err(any(that: contains('I/O error'))));
    });

    for (final (name, readerDone) in [
      ('stdout', () => stdoutDone),
      ('stderr', () => stderrDone),
    ]) {
      test('stops quietly with status 0 when the $name reader closes',
          () async {
        final status = await runMonitor(devNullStdin(), () async {
          readerDone().completeError(brokenPipe);
        });

        expect(status, 0);
        verify(process.kill).called(greaterThan(0));
        verifyNever(() => logger.err(any(that: startsWith('❌'))));
        verifyNever(() => logger.err(any(that: contains('Error reading'))));
      });
    }

    test('stops at once when a pipe closed during startup', () async {
      // The pipe is gone before the command starts its own watch, as with
      // `famon monitor 2>&1 | head -1`. `main` armed the watch first.
      unawaited(
        IOOverrides.runZoned(
          outputReaderGone,
          stdout: () => stdout,
          stderr: () => stderr,
        ),
      );
      stderrDone.completeError(brokenPipe);
      await pumpEventQueue();

      final status = await runMonitor(devNullStdin(), () async {});

      expect(status, 0);
      verify(process.kill).called(greaterThan(0));
    });

    test('sends the tools-missing instructions to stderr when piped', () async {
      when(logSource.checkToolsAvailable).thenAnswer((_) async => false);
      when(logSource.getToolsInstallationInstructions)
          .thenReturn('Install adb');

      final status = await runMonitor(devNullStdin(), () async {});

      expect(status, 1);
      verify(() => logger.err('Install adb', style: any(named: 'style')))
          .called(1);
      verifyNever(() => logger.info(any()));
    });

    test('sends the adb start-failure hints to stderr when piped', () async {
      when(() => logger.level).thenReturn(Level.verbose);
      when(
        () => logSource.startLogStream(
          verbose: any(named: 'verbose'),
          replay: any(named: 'replay'),
        ),
      ).thenThrow(const ProcessException('adb', [], 'adb: not found'));

      final status = await runMonitor(devNullStdin(), () async {});

      expect(status, 1);
      verify(
        () => logger.err(
          '   2. adb is in your PATH',
          style: any(named: 'style'),
        ),
      ).called(1);
      verify(
        () => logger.err(
          'Process error: adb: not found',
          style: any(named: 'style'),
        ),
      ).called(1);
      verifyNever(() => logger.info(any()));
      verifyNever(() => logger.detail(any()));
    });

    test('starts the log stream with replay by default', () async {
      await runMonitor(devNullStdin(), logcat.close);

      verify(() => logSource.startLogStream()).called(1);
    });

    test('starts the log stream without replay for --no-replay', () async {
      await runMonitor(
        devNullStdin(),
        logcat.close,
        extraArgs: ['--no-replay'],
      );

      verify(() => logSource.startLogStream(replay: false)).called(1);
    });

    group('when the log process exits at once with an error', () {
      setUp(() {
        when(
          () => logSource.startLogStream(
            verbose: any(named: 'verbose'),
            replay: any(named: 'replay'),
          ),
        ).thenAnswer((_) async => exitedLogProcess());
        when(logSource.getTroubleshootingTips)
            .thenReturn(['1. Confirm device is connected: adb devices']);
      });

      for (final stdoutIsTerminal in [false, true]) {
        test(
            'reports it on stderr and exits 1 '
            '(stdout is ${stdoutIsTerminal ? 'a terminal' : 'piped'})',
            () async {
          when(() => stdout.hasTerminal).thenReturn(stdoutIsTerminal);

          final status = await runMonitor(devNullStdin(), () async {});

          expect(status, 1);
          verify(
            () => logger.err(
              '❌ Android log stream stopped unexpectedly (exit code 1)',
            ),
          ).called(1);
          verify(
            () => logger.err(
              '   adb: error: more than one device/emulator',
              style: any(named: 'style'),
            ),
          ).called(1);
          verify(
            () => logger.err(
              '  1. Confirm device is connected: adb devices',
              style: any(named: 'style'),
            ),
          ).called(1);
          verifyNever(() => logger.info(any(that: contains('adb'))));
        });
      }
    });

    test('exits 0 when the log process ends with code 0', () async {
      final status = await runMonitor(devNullStdin(), logcat.close);

      expect(status, 0);
      verifyNever(() => logger.err(any(that: contains('unexpectedly'))));
    });

    test('sends the banner to stderr and events to stdout', () async {
      await runMonitor(devNullStdin(), logcat.close);

      final infoLines = verify(() => logger.info(captureAny())).captured;
      expect(infoLines, hasLength(1));
      expect(infoLines.single, contains(' | add_to_cart | '));
      verify(
        () => logger.err(
          any(that: contains('Firebase Analytics Monitor Started')),
          style: any(named: 'style'),
        ),
      ).called(1);
      verify(
        () => logger.err(
          '📱 Connecting to Android...',
          style: any(named: 'style'),
        ),
      ).called(1);
      verify(() => logger.err('', style: any(named: 'style'))).called(1);
    });

    test('keeps the banner on stdout when stdout is a terminal', () async {
      when(() => stdout.hasTerminal).thenReturn(true);

      await runMonitor(devNullStdin(), logcat.close);

      verify(
        () => logger.info(
          any(that: contains('Firebase Analytics Monitor Started')),
        ),
      ).called(1);
      verify(() => logger.info('Press Ctrl+C to stop monitoring')).called(1);
      verify(() => logger.info('')).called(1);
      verifyNever(() => logger.err(any(), style: any(named: 'style')));
    });

    test('sends --stats and --suggestions output to stderr when piped',
        () async {
      await runWithStatsAndSuggestions();

      final infoLines = verify(() => logger.info(captureAny())).captured;
      expect(infoLines, hasLength(1));
      expect(infoLines.single, contains(' | add_to_cart | '));
      for (final line in statsAndSuggestionLines) {
        verify(() => logger.err(line, style: any(named: 'style'))).called(1);
      }
      // The banner's blank line, then one after stats and one after
      // suggestions.
      verify(() => logger.err('', style: any(named: 'style'))).called(3);
    });

    test('keeps --stats and --suggestions output on stdout in a terminal',
        () async {
      when(() => stdout.hasTerminal).thenReturn(true);

      await runWithStatsAndSuggestions();

      for (final line in statsAndSuggestionLines) {
        verify(() => logger.info(line)).called(1);
      }
      verify(() => logger.info('')).called(3);
      verifyNever(() => logger.err(any(), style: any(named: 'style')));
    });

    test('matches event and item keys before choosing fields to print',
        () async {
      const prefix =
          '12-21 10:00:01.100 I/FA-SVC  : Logging event: origin=app,';
      final logParser = LogParserService();
      when(() => parser.parse(any())).thenAnswer(
        (call) => logParser.parse(call.positionalArguments.first as String),
      );
      final status = await runMonitor(
        devNullStdin(),
        () async {
          logcat.add(
            utf8.encode(
              '${prefix}name=purchase,params=Bundle[{order=A,note=coupon}]\n'
              '${prefix}name=purchase,params=Bundle[{order=B,coupon=SAVE}]\n'
              '${prefix}name=purchase,params=Bundle[{order=C,'
              'items=[Bundle[{coupon=TEA}]]}]\n'
              '${prefix}name=login,params=Bundle[{coupon=SAVE}]\n',
            ),
          );
          await logcat.close();
        },
        extraArgs: [
          '-p',
          'android',
          '-s',
          'refund, purchase',
          '--has-param',
          'discount, coupon',
          '-P',
          'value, order',
        ],
      );

      expect(status, 0);
      final lines = verify(() => logger.info(captureAny())).captured;
      expect(lines, [contains('{order: B}'), contains('{order: C}')]);
      verify(() => eventCache.addFullEvent(any())).called(4);
    });

    test('trims global parameter names and hides the matching fields',
        () async {
      final status = await runMonitor(
        devNullStdin(),
        logcat.close,
        extraArgs: ['-g', 'value, currency', '--hide-global-params'],
      );

      expect(status, 0);
      verify(() => logger.info(any(that: endsWith(' | {}')))).called(1);
    });

    test('a filtered event still confirms that logs are arriving', () async {
      late void Function() checkForLogs;
      when(logSource.getTroubleshootingTips).thenReturn([]);
      await runZoned(
        () => runMonitor(
          devNullStdin(),
          () async {
            checkForLogs();
            await logcat.close();
          },
          extraArgs: ['--has-param', 'coupon'],
        ),
        zoneSpecification: ZoneSpecification(
          createTimer: (self, parent, zone, duration, callback) {
            final timer = parent.createTimer(zone, duration, callback);
            if (duration == troubleshootingTimeout) {
              timer.cancel();
              checkForLogs = callback;
            }
            return timer;
          },
        ),
      );
      verifyNever(logSource.getTroubleshootingTips);
      verifyNever(() => logger.info(any()));
    });

    for (final option in ['--has-param', '--show-only', '--show-only-params']) {
      test('rejects a blank $option before opening the log', () async {
        await expectLater(
          runner.run(['monitor', option, ' , ']),
          throwsA(
            isA<UsageException>().having(
              (e) => e.message,
              'message',
              contains('at least one name'),
            ),
          ),
        );
        verifyNever(logSource.checkToolsAvailable);
      });
    }
  });
}
