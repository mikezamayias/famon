import 'dart:io';

import 'package:process/process.dart';

/// The time format `adb logcat -T` accepts, as `date` prints it.
const _deviceDateFormat = '+%m-%d %H:%M:%S.000';

/// Matches a time in [_deviceDateFormat], such as `12-09 01:51:07.000`.
final _logcatTimePattern = RegExp(r'^\d{2}-\d{2} \d{2}:\d{2}:\d{2}\.000$');

/// Returns the current time on the Android device in the format that
/// `adb logcat -T` takes, so logcat prints only lines logged from now on.
///
/// This leaves the device's log buffer intact, unlike `adb logcat -c`, which
/// would clear it for every other tool. When `adb shell date` fails or prints
/// something else, this falls back to the host's local time, which is only
/// right when the host and the device share a clock and time zone.
Future<String> androidLogcatStartTime(
  ProcessManager processManager, {
  DateTime Function() now = DateTime.now,
}) async {
  try {
    final result = await processManager.run([
      'adb',
      'shell',
      // adb shell joins its arguments with spaces for the device shell, so
      // the format must be quoted to stay one argument of `date`.
      "date '$_deviceDateFormat'",
    ]);
    if (result.exitCode == 0) {
      final deviceTime = '${result.stdout}'.trim();
      if (_logcatTimePattern.hasMatch(deviceTime)) return deviceTime;
    }
  } on ProcessException {
    // Fall back to the host clock below.
  }
  return formatLogcatStartTime(now());
}

/// Formats [time] as `MM-DD hh:mm:ss.000` for `adb logcat -T`.
String formatLogcatStartTime(DateTime time) {
  String two(int value) => value.toString().padLeft(2, '0');
  return '${two(time.month)}-${two(time.day)} '
      '${two(time.hour)}:${two(time.minute)}:${two(time.second)}.000';
}
