# Working on famon

Branch from `dev` and target `dev` with pull requests.
`main` tracks releases.

## Where changes belong

- The root `famon` package owns the command-line interface, terminal output, keyboard shortcuts, clipboard and file dialogs.
  Register commands in [FamonCommandRunner](lib/src/command_runner.dart) and keep each command's arguments and help together.
- [famon_core](packages/famon_core/README.md) owns log sources, parsing, filtering, storage and reusable monitoring behavior.
  Keep terminal interaction out of the library.
  Check its [public exports](packages/famon_core/lib/famon_core.dart) and compatibility commitments before changing a shared type.
- Both `monitor` and `filter` use `MonitoringPipeline`.
  Fix shared stream handling there and keep command-specific display and exit decisions in the callers.

## Verification

Use the Dart version pinned in the [build workflow](.github/workflows/firebase_analytics_monitor.yaml).
For code changes, run these commands from the repository root.
If you change core, repeat them in `packages/famon_core/`.
The root test suite does not run the core suite.

```sh
dart pub get
dart format --output=none --set-exit-if-changed .
dart analyze --fatal-infos
dart test
```

When generator inputs change, regenerate after `dart pub get` and before the remaining checks.
First check for local work in generated files because the build can replace them.

- At the root, run `dart run build_runner build`.
- In `packages/famon_core/`, run `dart run build_runner build --delete-conflicting-outputs`.
  The core generator otherwise prompts about tracked outputs and can fail without a terminal.

Review the generated diff and keep tracked outputs current without editing them by hand.

Reproduce a bug with a failing test that checks what the caller sees.
Use synthetic log lines, a fresh parser per stream and the [standard input and output fakes](test/helpers/stdio_fakes.dart) for command tests.
For changes to pipes or shutdown, run `tool/pipe_probe/run.sh` from the root on a Unix host with no other Famon monitors running.
The probe uses a fake `adb` and can stop other matching monitor processes on the host.

## Code Review Rules

### Event accuracy

- Put shared parsing fixes in `BaseLogParserService` or `ItemArrayParser` and keep platform syntax in the Android and iOS hooks.
  Test equivalent Android and iOS inputs, including nested items and literal values such as `Paper filters (100)`.
- Suppress an `Event logged` line only when it confirms one pending event of the same name within two seconds of log time.
  Keep standalone confirmations and repeated `Logging event` lines, even when two purchases have the same name.

### Pipes and process lifetime

- Check both `monitor` and `filter` without a terminal.
  Keep piped event output on stdout and diagnostics on stderr.
  Avoid prompts and keyboard reads when input is unavailable.
- A closed output pipe is a normal stop.
  If the log source exits unexpectedly with an error, report it on stderr and exit with status 1.
  Stop the child process on shutdown and restore terminal modes before you cancel the input subscription.
- Check host support before listening for signals.
  Preserve Ctrl+C on Windows, where watching SIGTERM fails.
- On Android, `--no-replay` must skip old entries without clearing the device log.

### Package and data boundaries

- The local path override can hide a dependency on an unpublished core change.
  When using a new core feature, verify that the command still builds with the lowest `famon_core` version allowed by the root [package manifest](pubspec.yaml).
  The [publish checks](.github/workflows/pr_publish_check.yaml) analyze the command against that version when it is available on pub.dev.
- Apply the [security review guidance](SECURITY.md#security-review-guidance) when changing log handling, external commands, imports or exports.
