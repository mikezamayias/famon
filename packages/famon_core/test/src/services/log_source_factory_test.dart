import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:famon_core/famon_core.dart';
import 'package:mason_logger/mason_logger.dart';
import 'package:mocktail/mocktail.dart';
import 'package:process/process.dart';
import 'package:test/test.dart';

import '../../helpers/test_helpers.dart';

class _MockProcessManager extends Mock implements ProcessManager {}

class _MockProcess extends Mock implements Process {}

/// Status output from a log source must keep a piped stdout free for event
/// lines (`famon monitor --enable-debug x | ...`).
void main() {
  late MockLogger logger;
  late MockStdout stdout;
  late _MockProcessManager processManager;
  late LogSourceFactory factory;
  late _MockProcess process;

  setUp(() {
    logger = MockLogger();
    when(() => logger.level).thenReturn(Level.verbose);
    stdout = MockStdout();
    processManager = _MockProcessManager();
    process = _MockProcess();
    when(() => process.exitCode).thenAnswer((_) async => 0);
    when(() => processManager.start(any())).thenAnswer((_) async => process);
    factory = LogSourceFactory(processManager, logger);
  });

  Future<void> enableDebugAndRaiseLevels([
    PlatformType platform = PlatformType.iosSimulator,
  ]) =>
      runWithStdout(stdout, () async {
        final source = await factory.create(platform);
        await source.enableAnalyticsDebug('com.example.app');
        await source.raiseLogLevels();
      });

  test('writes status lines to stderr when stdout is piped', () async {
    when(() => stdout.hasTerminal).thenReturn(false);

    await enableDebugAndRaiseLevels();

    verify(
      () => logger.err(
        'iOS Analytics debug mode must be enabled in Xcode:',
        style: any(named: 'style'),
      ),
    ).called(1);
    verify(
      () => logger.err(
        'iOS log levels are controlled by the log stream predicate.',
        style: any(named: 'style'),
      ),
    ).called(1);
    verifyNever(() => logger.info(any()));
    verifyNever(() => logger.detail(any()));
  });

  for (final platform in [PlatformType.android, PlatformType.iosDevice]) {
    test('writes ${platform.name} detail lines to stderr when stdout is piped',
        () async {
      when(() => stdout.hasTerminal).thenReturn(false);

      await enableDebugAndRaiseLevels(platform);

      verify(() => logger.err(any(), style: any(named: 'style')))
          .called(greaterThan(0));
      verifyNever(() => logger.info(any()));
      verifyNever(() => logger.detail(any()));
    });
  }

  test('keeps status lines on stdout when it is a terminal', () async {
    when(() => stdout.hasTerminal).thenReturn(true);

    await enableDebugAndRaiseLevels();

    verify(
      () => logger.info('iOS Analytics debug mode must be enabled in Xcode:'),
    ).called(1);
    verify(
      () => logger.detail(
        'iOS log levels are controlled by the log stream predicate.',
      ),
    ).called(1);
    verifyNever(() => logger.err(any(), style: any(named: 'style')));
  });

  group('startLogStream replay', () {
    const androidTags = [
      '-s',
      'FA',
      'FA-SVC',
      'FA-Ads',
      'FirebaseCrashlytics',
      'Crashlytics',
    ];
    const dateCommand = ['adb', 'shell', "date '+%m-%d %H:%M:%S.000'"];

    List<String> startedArgs() =>
        verify(() => processManager.start(captureAny())).captured.single
            as List<String>;

    test('Android replays the log buffer by default without asking the time',
        () async {
      final source = await factory.create(PlatformType.android);

      await source.startLogStream();

      expect(startedArgs(), ['adb', 'logcat', '-v', 'time', ...androidTags]);
      verifyNever(() => processManager.run(any()));
    });

    test('Android with replay: false starts logcat at the device time',
        () async {
      when(() => processManager.run(dateCommand)).thenAnswer(
        (_) async => ProcessResult(1, 0, '12-09 01:51:07.000\r\n', ''),
      );
      final source = await factory.create(PlatformType.android);

      await source.startLogStream(replay: false);

      expect(startedArgs(), [
        'adb',
        'logcat',
        '-v',
        'time',
        '-T',
        '12-09 01:51:07.000',
        ...androidTags,
      ]);
    });

    test('Android with replay: false and verbose passes -T without tags',
        () async {
      when(() => processManager.run(dateCommand)).thenAnswer(
        (_) async => ProcessResult(1, 0, '12-09 01:51:07.000\n', ''),
      );
      final source = await factory.create(PlatformType.android);

      await source.startLogStream(verbose: true, replay: false);

      expect(
        startedArgs(),
        ['adb', 'logcat', '-v', 'time', '-T', '12-09 01:51:07.000'],
      );
    });

    test('Android with replay: false falls back to host time', () async {
      when(() => processManager.run(dateCommand)).thenAnswer(
        (_) async => ProcessResult(
          1,
          1,
          '',
          'adb: error: more than one device/emulator',
        ),
      );
      final source = await factory.create(PlatformType.android);

      await source.startLogStream(replay: false);

      final args = startedArgs();
      expect(args.sublist(0, 5), ['adb', 'logcat', '-v', 'time', '-T']);
      expect(args[5], matches(r'^\d{2}-\d{2} \d{2}:\d{2}:\d{2}\.000$'));
      expect(args.sublist(6), androidTags);
    });

    for (final platform in [
      PlatformType.iosSimulator,
      PlatformType.iosDevice,
    ]) {
      test('${platform.name} ignores replay: false', () async {
        final source = await factory.create(platform);

        await source.startLogStream();
        await source.startLogStream(replay: false);

        final calls = verify(() => processManager.start(captureAny())).captured;
        expect(calls, hasLength(2));
        expect(calls[1], calls[0]);
        verifyNever(() => processManager.run(any()));
      });
    }
  });

  group('androidLogcatStartTime', () {
    final hostNow = DateTime(2026, 3, 4, 5, 6, 7, 890);

    test('uses the host time when adb is missing', () async {
      when(() => processManager.run(any()))
          .thenThrow(const ProcessException('adb', [], 'not found'));

      final time = await androidLogcatStartTime(
        processManager,
        now: () => hostNow,
      );

      expect(time, '03-04 05:06:07.000');
    });

    test('uses the host time when adb prints something else', () async {
      when(() => processManager.run(any()))
          .thenAnswer((_) async => ProcessResult(1, 0, 'garbage', ''));

      final time = await androidLogcatStartTime(
        processManager,
        now: () => hostNow,
      );

      expect(time, '03-04 05:06:07.000');
    });
  });

  group('log process from startLogStream', () {
    void exitsAtOnce(int exitCode, List<String> stderrLines) {
      when(() => process.stderr).thenAnswer(
        (_) => Stream.value(utf8.encode(stderrLines.map((l) => '$l\n').join())),
      );
      when(() => process.exitCode).thenAnswer((_) async => exitCode);
      when(process.kill).thenReturn(true);
    }

    for (final platform in [
      PlatformType.android,
      PlatformType.iosSimulator,
      PlatformType.iosDevice,
    ]) {
      test('${platform.name}: an immediate exit 1 is reported with stderr',
          () async {
        exitsAtOnce(1, ['error: more than one device/emulator']);
        final source = await factory.create(platform);

        final tracker = LogProcessTracker(await source.startLogStream());
        final failure = await tracker.unexpectedExit();

        expect(failure, isNotNull);
        expect(failure!.exitCode, 1);
        expect(failure.errorOutput, ['error: more than one device/emulator']);
      });

      test('${platform.name}: a stop() is not reported', () async {
        exitsAtOnce(-15, ['killed']);
        final source = await factory.create(platform);

        final tracker = LogProcessTracker(await source.startLogStream())
          ..stop();

        expect(tracker.stopRequested, isTrue);
        expect(await tracker.unexpectedExit(), isNull);
        verify(process.kill).called(1);
      });
    }

    test('an exit with code 0 is not reported', () async {
      exitsAtOnce(0, ['bye']);

      final tracker = LogProcessTracker(process);

      expect(await tracker.unexpectedExit(), isNull);
    });

    test('keeps only the last stderr lines', () async {
      exitsAtOnce(1, [for (var i = 1; i <= 25; i++) 'line $i', '   ']);

      final tracker = LogProcessTracker(process, maxErrorLines: 3);
      final failure = await tracker.unexpectedExit();

      expect(failure!.errorOutput, ['line 23', 'line 24', 'line 25']);
    });

    test('returns null when the process outlives the timeout', () async {
      when(() => process.stderr).thenAnswer((_) => const Stream.empty());
      when(() => process.exitCode).thenAnswer((_) => Completer<int>().future);

      final tracker = LogProcessTracker(process);

      expect(
        await tracker.unexpectedExit(timeout: Duration.zero),
        isNull,
      );
    });
  });
}
