import 'dart:io';

import 'package:famon/src/platform/file_dialog_service.dart';
import 'package:mocktail/mocktail.dart';
import 'package:test/test.dart';

import '../../helpers/stdio_fakes.dart';
import '../../helpers/test_helpers.dart' show MockLogger;

void main() {
  late MockLogger logger;
  late MockStdin stdin;
  late MockStdout stdout;
  late MockStdout stderr;

  setUp(() {
    logger = MockLogger();
    stdin = MockStdin();
    stdout = MockStdout();
    stderr = MockStdout();
  });

  /// Runs [body] with the mock stdio, stdout on a terminal or not.
  Future<String?> withStdio(
    Future<String?> Function() body, {
    required bool stdoutIsTerminal,
  }) {
    when(() => stdout.hasTerminal).thenReturn(stdoutIsTerminal);
    return IOOverrides.runZoned(
      body,
      stdin: () => stdin,
      stdout: () => stdout,
      stderr: () => stderr,
    );
  }

  group('promptForPath', () {
    /// Prompts for a path with `events.json` as the default.
    Future<String?> prompt({
      required bool stdoutIsTerminal,
      bool withLogger = true,
    }) =>
        withStdio(
          () => FileDialogService(logger: withLogger ? logger : null)
              .promptForPath(defaultFileName: 'events.json'),
          stdoutIsTerminal: stdoutIsTerminal,
        );

    group('when stdout is piped', () {
      test('asks on stderr and reads stdin', () async {
        when(stdin.readLineSync).thenReturn('out.json');

        expect(await prompt(stdoutIsTerminal: false), 'out.json');

        verify(() => stderr.write('Enter file path [events.json]: ')).called(1);
        verify(stdin.readLineSync).called(1);
        verifyNever(() => logger.prompt(any()));
        verifyNever(() => stdout.write(any()));
      });

      test('returns the default on empty input', () async {
        when(stdin.readLineSync).thenReturn('');

        expect(await prompt(stdoutIsTerminal: false), 'events.json');
      });

      test('returns the default at end of input', () async {
        when(stdin.readLineSync).thenReturn(null);

        expect(await prompt(stdoutIsTerminal: false), 'events.json');
      });
    });

    group('when stdout is a terminal', () {
      test('reads the answer once, through the logger', () async {
        when(() => logger.prompt(any())).thenReturn('out.json');

        expect(await prompt(stdoutIsTerminal: true), 'out.json');

        verify(() => logger.prompt('Enter file path [events.json]: '))
            .called(1);
        verifyNever(stdin.readLineSync);
        verifyNever(() => stderr.write(any()));
      });

      test('returns the default on empty input', () async {
        when(() => logger.prompt(any())).thenReturn('');

        expect(await prompt(stdoutIsTerminal: true), 'events.json');
        verifyNever(stdin.readLineSync);
      });

      test('asks on stderr and reads stdin without a logger', () async {
        when(stdin.readLineSync).thenReturn('out.json');

        expect(
          await prompt(stdoutIsTerminal: true, withLogger: false),
          'out.json',
        );

        verify(() => stderr.write('Enter file path [events.json]: ')).called(1);
        verify(stdin.readLineSync).called(1);
        verifyNever(() => stdout.write(any()));
      });
    });
  });

  group('showSaveDialog', () {
    test(
        'catches an error from the terminal prompt on a platform '
        'without a native dialog', () async {
      var reads = 0;
      when(stdin.readLineSync).thenAnswer((_) {
        if (reads++ == 0) {
          throw const StdinException('Error reading line');
        }
        return 'out.json';
      });

      final path = await withStdio(
        () => FileDialogService(operatingSystem: 'fuchsia')
            .showSaveDialog(defaultFileName: 'events.json'),
        stdoutIsTerminal: false,
      );

      expect(path, 'out.json');
      verify(stdin.readLineSync).called(2);
    });
  });
}
