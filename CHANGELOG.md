# Changelog

All notable changes to the `famon` CLI will be documented in this file.
Library-side changes live in
[`packages/famon_core/CHANGELOG.md`](packages/famon_core/CHANGELOG.md).

Format follows [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
versioning follows [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## Versioning policy

`famon` (CLI) and `famon_core` (library) version on independent tracks since
2026-05-24. From this version forward, tags use the form `famon-v<version>`
and `famon_core-v<version>` (e.g. `famon-v1.5.1`). Legacy `v<version>` tags
remain in history.

Default release type is **PATCH**. **MINOR** requires a user-visible new
feature. **MAJOR** requires a documented breaking change (CLI flag removal,
output-format change, or runtime behavior change).

## [Unreleased]

<!-- Add entries under: ### Added / Changed / Deprecated / Removed / Fixed / Security -->

## [1.6.1] - 2026-12-12

[1.6.1]: https://github.com/mikezamayias/famon/compare/famon-v1.6.0...famon-v1.6.1

### Fixed

- `famon monitor` and `famon filter` no longer crash at startup on Windows.

## [1.6.0] - 2026-12-09

[1.6.0]: https://github.com/mikezamayias/famon/compare/famon-v1.5.2...famon-v1.6.0

### Added

- Pipeline support for `famon monitor` and `famon filter`: when stdout is
  piped or redirected, only event lines go to stdout while banners, hints,
  and status messages go to stderr; keyboard shortcut setup is skipped
  without a terminal, and closing the downstream pipe (e.g. `| head -N`)
  exits cleanly with status 0.
- `--[no-]replay` flag on `famon monitor` and `famon filter` (default on) to
  skip older buffered Android logcat events with `--no-replay` without
  clearing the device buffer.

### Fixed

- `famon monitor` and `famon filter` now print the log process stderr and
  troubleshooting hints (including `ANDROID_SERIAL`) and exit with status 1
  when the underlying log process stops unexpectedly instead of exiting 0
  silently.
- iOS Simulator monitoring no longer prints duplicate events for each
  `Logging event` / `Event logged` pair, parameter values ending in `)` or
  shaped like `Word(...)` are preserved, Android strips `(_x)` parameter
  short codes, and iOS events store the real log timestamp (via `famon_core`
  1.6.0).
- Save-to-file fallback terminal prompt now reads the path once instead of
  twice, and awaits the prompt inside `showSaveDialog` so errors reach the
  catch handler.
- Updated dependency constraints (`cli_completion`, `pub_updater`,
  `very_good_analysis`) and CI release checks.

## [1.5.2] - 2026-09-05

[1.5.2]: https://github.com/mikezamayias/famon/compare/famon-v1.5.1...famon-v1.5.2

### Changed

- Monitor banner text simplified to "Firebase Analytics Monitor".

### Fixed

- iOS Simulator monitoring now parses split Firebase Analytics log blocks
  with full parameters (via `famon_core` 1.5.2 pipeline buffering fix).
- Clipboard and native file dialog failures are caught and reported instead
  of escaping the platform helpers.

## [1.5.1] - 2026-05-24

First release on the decoupled tag scheme — this version tags as
`famon-v1.5.1` (legacy `v*` tags are no longer produced). `famon_core`
moved on its own track at the same time; see
[`packages/famon_core/CHANGELOG.md`](packages/famon_core/CHANGELOG.md)
for library changes.

### Fixed

- Replaced 9 silent `catch (_)` swallows with logged failures (project
  rule: every catch must log or rethrow with context). Affected:
  `ClipboardService.copy` / `paste`,
  `FileDialogService.showSaveDialog`,
  `IssueCommand._getSystemInfo` / `_getDartVersion` /
  `_openBrowserWithCommand`,
  `FamonCommandRunner._checkForUpdates`,
  `KeyboardInputService.stop`,
  `ShortcutsConfigLoader.loadCustomBindings`.
- Coverage badge now points at the `dev` branch (was `main`, which
  meant the README showed a stale or missing badge for unreleased
  work).

### Security

- `.pubignore`: added explicit `firebase-debug.log` entry (defense in
  depth — `*.log` already matches, but the explicit name documents
  intent and survives future ignore-pattern edits).

### Changed

- `tool/update_version.dart` now requires `--package famon | famon_core
  | both`. The previous always-update-both behavior is reachable via
  `--package both` and remains useful for synchronized bumps.
- `tool/release.sh` now requires `<package> <version>` and produces
  per-package tags (`famon-v*`, `famon_core-v*`). Legacy `v*` tag flow
  remains supported by the publish workflow for one release cycle so
  in-flight reverts still work.
- `.github/workflows/publish.yaml`: dispatches per-package publish jobs
  based on tag prefix. Famon CLI only waits for `famon_core` to be
  indexed on pub.dev when both packages publish in the same workflow
  run (legacy single-tag mode).
- `CHANGELOG.md` (this file): added `[Unreleased]` placeholder section
  and versioning-policy block. Library entries now live in
  `packages/famon_core/CHANGELOG.md` exclusively from this version
  onward.

## [1.5.0](https://github.com/mikezamayias/famon/compare/v1.4.1...v1.5.0) (2026-05-17)

### Changed

- Refactored `monitor` and `filter` commands to share a single stream-processing pipeline (`MonitoringPipeline`, now part of `famon_core`). Behavior is preserved; per-line cost stays flat.

### Fixed

- `monitor` no longer crashes with `StateError: Stream has already been listened to` on child-process startup. `process.stderr` was being drained twice (outer command setup plus the new pipeline); the outer drain is gone.
- `famon filter --limit N` no longer hangs after the limit is reached. The adb child process is now killed when the pipeline exits early.

### Removed

- Internal: unreachable `HelpCommand`. It was exported from `lib/src/commands/commands.dart` but never registered on `FamonCommandRunner`, so the visible CLI surface is unchanged.

### Internal

- Widened the `injectable` constraint to `>=2.3.5 <4.0.0` so consumers on injectable 3.x are no longer blocked. Local solver still resolves to 2.7.x because `isar_generator` pins `source_gen ^1.2.2`; the concrete 3.x bump arrives with the Isar → Drift migration.
- CI: removed the `|| true` that was swallowing failed `famon_core` test runs, and tightened the Codacy gate so the pipeline file is re-indexed against `dev` without exclusions.

## [1.4.1](https://github.com/mikezamayias/famon/compare/v1.4.0...v1.4.1) (2026-05-07)


### Bug Fixes

* address review findings on release-flow PR ([f21549f](https://github.com/mikezamayias/famon/commit/f21549fd56a1ded3753fc42e664c0b409845a12e))
* address review-toolkit findings on release-please PR ([fb10cba](https://github.com/mikezamayias/famon/commit/fb10cba3637cf9472c7f52bc5b0c38c3af7b7c78))
* address review-toolkit findings on release-please tuning PR ([eb97341](https://github.com/mikezamayias/famon/commit/eb97341b58e8d6c8b8011d4a5b5af88dd9ef9957))
* **ci:** tune release-please config to bound history and link versions ([691ccc8](https://github.com/mikezamayias/famon/commit/691ccc8444540bc618e65a3d24024c15282cfc92))
* harden update_version.dart for atomicity and major-bump safety ([d4b17fe](https://github.com/mikezamayias/famon/commit/d4b17fe3feb21b0d5296cffe023ee5524e8a1a66))
* remove orphaned publish workflow and fix spell-check ([d6cf9cd](https://github.com/mikezamayias/famon/commit/d6cf9cd25c593efe207461fca0a23934c068b071))
* restore pub.dev publish pipeline for monorepo ([39d4a66](https://github.com/mikezamayias/famon/commit/39d4a664fcae2855a71c32cbf14e77385e5c8a7a))

## [1.4.0] - 2026-04-27

### Added
- Keyboard action tests: clear screen, copy to clipboard, quit, save to file, show help, show stats
- Codecov component tracking: CLI and Core Library reported separately
- Coverage collection from `famon_core` package in CI
- `famon issue` command in help output and README
- Demo recording, example scripts, submission drafts, blog post draft

### Fixed
- 3 use cases (`MonitorEventsUseCase`, `AddManualParametersUseCase`, `DataExportImportUseCase`) now registered in DI module
- Monitor signal handlers hardened with try-finally for reliable shutdown
- Test assertion accuracy in help and stats action tests
- codecov/patch no longer blocks test-only PRs

### Changed
- Bumped `softprops/action-gh-release` from 2 to 3
- All markdown files humanized: removed AI patterns, emoji overuse, redundancy, stale content (-727 lines)

## [1.3.0] - 2026-04-02

### Added
- `--show-only-params` / `-P` flag to filter which parameter keys are displayed (applies to `parameters` and `items`, in formatted and raw modes, on both `monitor` and `filter` commands)
- 16 unit tests for `IssueCommand` template builder (`_generateIssueBody`)
- 7 unit tests for `EventFormatterService` show-only-params filtering

### Fixed
- Orphaned "Items:" header no longer appears when all items are filtered by `--show-only-params`
- Consistent feedback message for `--show-only-params` across `monitor` and `filter` commands

## [1.2.0] - 2026-03-13

### Added
- `famon issue` command for bug reporting with system info and log collection

### Fixed
- `q` and Ctrl+C now quit without delay
- Native Firebase events in `Logging event (FE)` format now parsed correctly

## [1.1.1] - 2026-03-02

### Added
- Codecov integration; coverage badge now links to live report

## [1.1.0] - 2026-03-02

### Added
- Separate global (session-level) parameters from event-specific parameters in output
- `toggle_event_params` and `toggle_global_params` keyboard actions
- Formatter support for global vs. event parameter distinction

### Fixed
- Items array parsing for nested bundles on Android (`LogParserService`) and iOS (`IosLogParserService`)

## [1.0.3] - 2026-01-24

### Security
- SEC-001: Package name validation in `enableAnalyticsDebug()` to prevent command injection
- SEC-003: File size limits (100MB) and schema validation for JSON imports
- SEC-006: Chunked import processing (1000 records/transaction) to prevent memory exhaustion

### Added
- Security audit documentation (`doc/SECURITY_AUDIT.md`)
- Input validation patterns for external data handling

### Changed
- Import operations validate JSON structure before processing

## [1.0.2] - 2026-01-24

### Added
- pub.dev badge and link in README

## [1.0.1] - 2026-01-20

### Added
- Example file for pub.dev documentation

### Fixed
- Static analysis warnings in generated files

## [1.0.0] - 2026-01-20

### Changed
- Package renamed from `firebase_analytics_monitor` to `famon`
- Install: `dart pub global activate famon`
- Repository: `github.com/mikezamayias/famon`
- Internal class names updated (e.g. `FamonCommandRunner`)

**Migrating from firebase_analytics_monitor:**
```bash
dart pub global deactivate firebase_analytics_monitor
dart pub global activate famon
```

---

## Previous releases (as firebase_analytics_monitor)

## [1.3.3] - 2026-01-20

### Fixed
- Update message showed wrong command (`firebase_analytics_monitor update` instead of `famon update`)
- Version display always showed `1.1.0` regardless of installed version

### Added
- `tool/update_version.dart` script to keep pubspec.yaml and version.dart in sync

## [1.3.2] - 2026-01-16

### Changed
- Added `firebase-debug.log` to `.gitignore`

## [1.3.1] - 2026-01-16

### Security
- Fixed command injection in ClipboardService (Windows) — use stdin instead of command arguments
- Fixed command injection in FileDialogService (macOS) — escape AppleScript strings
- Added ReDoS protection in `EventCacheService.searchEvents()` with pattern length limits and dangerous pattern detection

### Performance
- RegExp patterns in `IosLogParserService._extractTimestamp()` and `_cleanValue()` moved to `static final`
- Fallback substring search when regex is deemed unsafe

### Removed
- Unused `ActionResult` class from `shortcut_action.dart`

## [1.3.0] - 2026-01-16

### Added
- Interactive keyboard shortcuts during monitoring sessions:
  - `s` — copy recent events to clipboard
  - `f` — save events to file
  - `p` — toggle pause/resume
  - `t` — show session statistics
  - `c` — clear screen
  - `?` — show help overlay
  - `q` — quit
- Customizable shortcuts via `~/.famon/shortcuts.yaml`
- `ShortcutManager`, `ActionRegistry`, `KeyboardInputService`

## [1.2.0] - 2026-01-15

### Added
- iOS support: simulators via `xcrun simctl spawn`, physical devices via `idevicesyslog`
- `--platform` flag (`android`, `ios-simulator`, `ios-device`)
- iOS log parsing with multiple timestamp format support

### Performance
- All regex patterns moved to `static final` across the codebase
- `EventCacheService` memory bound with LRU eviction (max 10,000 events)
- Graceful shutdown and resource cleanup for long-running sessions
- stderr consumed to prevent buffer overflow

### Changed
- Android log handling refactored into dedicated services
- `LogSourceFactory` and `LogParserFactory` for platform-specific implementations
- `PlatformType` enum for type-safe platform selection

## [1.1.0] - 2026-01-13

### Security
- Input validation for custom parameters and frequency options
- File path validation to prevent path traversal
- Null handling for `stdin.readLineSync()`
- Safe type casting in `DatabaseCommand`
- Validation added to `DateTimeRange` constructor

### Changed
- Replaced broad exception handling with specific types
- `MonitorCommand.run()` split into focused methods
- Event filtering logic consolidated in `EventFilterUtils`
- `FilteredMonitorDependencies` container for DI
- `FaWarningBuffer` extracted from `EventFormatterService`
- `DatabaseDirectoryResolver` extracted from `IsarDatabase`
- Magic numbers replaced with named constants
- Consistent DI for `UpdateCommand`
- Log parser regex evaluation order optimized
- Event filtering pushed to database level

### Added
- Warning for malformed UTF-8 in logcat output
- Visible warnings for parameter parsing failures
- Tests for `FilteredMonitorCommand`

### Fixed
- Branch name in static analysis workflow
- Minimum test coverage threshold raised to 30%

## [1.0.2] - 2026-01-12

### Fixed
- Generated files (`*.g.dart`, `*.config.dart`) now included so `dart pub global activate firebase_analytics_monitor` works correctly

## [1.0.1] - 2025-12-19

### Added
- MIT LICENSE file
- CHANGELOG.md
- GitHub Actions workflow for static analysis on PRs to dev

### Changed
- Example output in README uses generic event names

## [1.0.0] - 2025-12-19

### Added
- Real-time Firebase Analytics monitoring via `adb logcat`
- `--hide` and `--show-only` filtering
- Colorized output
- Session statistics and filter suggestions
- Parameter and item array parsing
- `famon monitor` and `famon help` commands
- Shell completion
- Isar-backed persistent event storage
- Export/import functionality
