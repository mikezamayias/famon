import 'dart:async';
import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:famon/src/config/shortcuts_config_loader.dart';
import 'package:famon/src/keyboard/action_context.dart';
import 'package:famon/src/keyboard/actions/action_registry.dart';
import 'package:famon/src/keyboard/actions/clear_screen_action.dart';
import 'package:famon/src/keyboard/actions/copy_to_clipboard_action.dart';
import 'package:famon/src/keyboard/actions/quit_action.dart';
import 'package:famon/src/keyboard/actions/save_to_file_action.dart';
import 'package:famon/src/keyboard/actions/show_help_action.dart';
import 'package:famon/src/keyboard/actions/show_stats_action.dart';
import 'package:famon/src/keyboard/actions/toggle_event_params_action.dart';
import 'package:famon/src/keyboard/actions/toggle_global_params_action.dart';
import 'package:famon/src/keyboard/actions/toggle_pause_action.dart';
import 'package:famon/src/keyboard/keyboard_input_interface.dart';
import 'package:famon/src/keyboard/keyboard_input_service.dart';
import 'package:famon/src/keyboard/shortcut_manager.dart';
import 'package:famon/src/platform/clipboard_service.dart';
import 'package:famon/src/platform/file_dialog_service.dart';
import 'package:famon/src/platform/terminal.dart';
import 'package:famon_core/famon_core.dart';
import 'package:injectable/injectable.dart';
import 'package:mason_logger/mason_logger.dart';

/// Command for monitoring Firebase Analytics events in real-time
@injectable
class MonitorCommand extends Command<int> {
  /// Creates a new MonitorCommand with injected dependencies
  MonitorCommand({
    required Logger logger,
    required LogSourceFactory logSourceFactory,
    required LogParserFactory logParserFactory,
    required EventCacheInterface eventCache,
  })  : _logger = logger,
        _logSourceFactory = logSourceFactory,
        _logParserFactory = logParserFactory,
        _eventCache = eventCache {
    argParser
      ..addOption(
        'platform',
        abbr: 'p',
        allowed: ['android', 'ios-simulator', 'ios-device', 'auto'],
        defaultsTo: 'auto',
        help: 'Target platform for monitoring.',
      )
      ..addMultiOption(
        'hide',
        help: 'Event names to hide from output. Can be used multiple times.',
        valueHelp: 'EVENT_NAME',
      )
      ..addMultiOption(
        'show-only',
        abbr: 's',
        help: 'Only show these event names. Can be used multiple times.',
        valueHelp: 'EVENT_NAME',
      )
      ..addFlag('no-color', negatable: false, help: 'Disables colorful output.')
      ..addFlag(
        'suggestions',
        help: 'Show smart suggestions based on session history.',
      )
      ..addFlag('stats', help: 'Show session statistics periodically.')
      ..addFlag(
        'raw',
        abbr: 'r',
        negatable: false,
        help: 'Print raw parameter values without formatting or grouping.',
      )
      ..addFlag(
        'verbose',
        abbr: 'V',
        negatable: false,
        help:
            'Verbose mode: stream and print all Firebase Analytics/Crashlytics '
            'log lines.',
      )
      ..addOption(
        'enable-debug',
        abbr: 'D',
        valueHelp: 'PACKAGE',
        help: 'Enable Analytics debug for PACKAGE and raise log levels '
            'before monitoring.',
      )
      ..addFlag(
        'replay',
        defaultsTo: true,
        help: 'Replay existing buffered log lines on Android before '
            'streaming new events. Use --no-replay to only show new events.',
      )
      ..addFlag(
        'raise-log-levels',
        negatable: false,
        help: 'Raise log levels to VERBOSE before monitoring.',
      )
      ..addFlag(
        'no-shortcuts',
        negatable: false,
        help: 'Disable keyboard shortcuts (for non-interactive environments).',
      )
      ..addMultiOption(
        'global-params',
        abbr: 'g',
        help: 'Parameter names to classify as global/default. '
            'These are separated from event-specific parameters in the '
            'output and can be toggled with the G key at runtime.',
        valueHelp: 'PARAM_NAME',
      )
      ..addFlag(
        'hide-global-params',
        negatable: false,
        help: 'Start with global parameters hidden from output. '
            'Toggle at runtime with G.',
      )
      ..addFlag(
        'hide-event-params',
        negatable: false,
        help: 'Start with event-specific parameters hidden from output. '
            'Toggle at runtime with E.',
      )
      ..addMultiOption(
        'show-only-params',
        abbr: 'P',
        help: 'Only show these parameter keys in output. '
            'Can be used multiple times. '
            'Applies to both parameters and items.',
        valueHelp: 'PARAM_NAME',
      );
  }

  @override
  final name = 'monitor';

  @override
  final description =
      'Monitors Firebase Analytics events from Android and iOS logs '
      'in real-time.';

  final Logger _logger;
  final LogSourceFactory _logSourceFactory;
  final LogParserFactory _logParserFactory;
  final EventCacheInterface _eventCache;
  late final EventFormatterService _formatter;
  late final LogSourceInterface _logSource;
  late final LogParserInterface _logParser;

  // Keyboard shortcuts support
  KeyboardInputInterface? _keyboardInput;
  ShortcutManager? _shortcutManager;
  bool _isPaused = false;
  bool _hideGlobalParams = false;
  bool _hideEventParams = false;
  Completer<void>? _quitCompleter;

  @override
  Future<int> run() async {
    final platformArg = argResults?['platform'] as String? ?? 'auto';
    final hideEvents = (argResults?['hide'] as List<String>?) ?? <String>[];
    final showOnlyEvents =
        (argResults?['show-only'] as List<String>?) ?? <String>[];
    final showSuggestions = argResults?['suggestions'] as bool? ?? false;
    final showStats = argResults?['stats'] as bool? ?? false;
    final rawOutput = argResults?['raw'] as bool? ?? false;
    final noColor = argResults?['no-color'] as bool? ?? false;
    final verbose = argResults?['verbose'] as bool? ?? false;
    final enableDebugFor = argResults?['enable-debug'] as String?;
    final raiseLogLevels = argResults?['raise-log-levels'] as bool? ?? false;
    final noShortcuts = argResults?['no-shortcuts'] as bool? ?? false;
    final replay = argResults?['replay'] as bool? ?? true;
    final globalParamNames =
        ((argResults?['global-params'] as List<String>?) ?? <String>[]).toSet();
    final showOnlyParamNames =
        ((argResults?['show-only-params'] as List<String>?) ?? <String>[])
            .toSet();
    final initialHideGlobal =
        argResults?['hide-global-params'] as bool? ?? false;
    final initialHideEvent = argResults?['hide-event-params'] as bool? ?? false;

    // Parse platform type from argument
    final platformType = PlatformType.fromCliValue(platformArg);

    // Reset state for new session
    _isPaused = false;
    _hideGlobalParams = initialHideGlobal;
    _hideEventParams = initialHideEvent;

    // Ensure verbose logs are visible when monitor --verbose is used
    if (verbose) {
      _logger.level = Level.verbose;
    }

    // Initialize formatter with color, raw, and global params settings
    _formatter = EventFormatterService(
      _logger,
      rawOutput: rawOutput,
      colorEnabled: !noColor,
      globalParamNames: globalParamNames,
      showOnlyParamNames: showOnlyParamNames,
    )
      ..hideGlobalParams = initialHideGlobal
      ..hideEventParams = initialHideEvent;

    // Reset tracking for new session
    _formatter.resetTracking();

    // Clear cache for new session
    _eventCache.clear();

    // Create the appropriate log source for the platform
    _logSource = await _logSourceFactory.create(platformType);

    // Create the appropriate log parser for the detected platform
    _logParser = _logParserFactory.create(_logSource.platform);

    // Check if required tools are available
    if (!await _logSource.checkToolsAvailable()) {
      _logger
        ..err(
          '❌ Required tools not available for '
          '${_logSource.platformDisplayName}',
        )
        ..status(_logSource.getToolsInstallationInstructions());
      return 1;
    }

    _logger
      ..status('🔥 ${lightCyan.wrap('Firebase Analytics Monitor Started')}')
      ..status('📱 Connecting to ${_logSource.platformDisplayName}...')
      ..statusDetail('Platform: ${_logSource.platform.displayName}')
      ..statusDetail('Verbose mode: ${verbose ? 'ON' : 'OFF'}');

    // Optionally enable analytics debug and raise log levels
    if (enableDebugFor != null && enableDebugFor.isNotEmpty) {
      await _logSource.enableAnalyticsDebug(enableDebugFor);
    }
    if (raiseLogLevels || enableDebugFor != null) {
      await _logSource.raiseLogLevels();
    }

    if (hideEvents.isNotEmpty) {
      _logger.status('🙈 Hiding events: ${hideEvents.join(', ')}');
    }

    if (showOnlyEvents.isNotEmpty) {
      _logger.status('👀 Showing only: ${showOnlyEvents.join(', ')}');
    }

    if (globalParamNames.isNotEmpty) {
      _logger.status('🌐 Global parameters: ${globalParamNames.join(', ')}');
    }

    if (showOnlyParamNames.isNotEmpty) {
      _logger.status(
        '🔎 Showing only params: ${showOnlyParamNames.join(', ')}',
      );
    }

    // Initialize keyboard shortcuts if enabled
    final shortcutsEnabled = !noShortcuts && stdinIsInteractive();
    if (shortcutsEnabled) {
      await _initializeKeyboardShortcuts();
      _logger.status('Press ? for help, Q to quit');
    } else {
      _logger.status('Press Ctrl+C to stop monitoring');
    }
    _logger.status('');

    try {
      // Start log stream using platform-specific log source
      final process = await _logSource.startLogStream(
        verbose: verbose,
        replay: replay,
      );
      // Reads the process's stderr and tells a stop asked for here from
      // the process ending on its own with an error.
      final logProcess = LogProcessTracker(process);

      // If nothing shows up for a while, guide the user with
      // platform-specific tips
      var sawRelevantLine = false;
      Timer(troubleshootingTimeout, () {
        if (!sawRelevantLine) {
          _logger
            ..warn('No Firebase Analytics logs detected yet...')
            ..status('Troubleshooting steps:');
          for (final tip in _logSource.getTroubleshootingTips()) {
            _logger.status('  $tip');
          }
        }
      });

      // Setup periodic stats display if requested
      Timer? statsTimer;
      if (showStats) {
        statsTimer = Timer.periodic(
          statsDisplayInterval,
          (_) => _showSessionStats(),
        );
      }

      // Setup suggestions display if requested
      Timer? suggestionsTimer;
      if (showSuggestions) {
        suggestionsTimer = Timer.periodic(
          suggestionsDisplayInterval,
          (_) => _showSmartSuggestions(),
        );
      }

      // Setup signal handlers for graceful shutdown
      StreamSubscription<ProcessSignal>? sigintSub;
      StreamSubscription<ProcessSignal>? sigtermSub;
      StreamSubscription<KeyInputEvent>? keyboardSub;

      void cleanup({bool triggerQuit = false}) {
        statsTimer?.cancel();
        suggestionsTimer?.cancel();
        unawaited(keyboardSub?.cancel());
        _keyboardInput?.dispose();
        logProcess.stop();
        if (triggerQuit && !(_quitCompleter?.isCompleted ?? true)) {
          _quitCompleter!.complete();
        }
      }

      sigintSub = ProcessSignal.sigint.watch().listen((_) {
        try {
          cleanup(triggerQuit: true);
        } finally {
          // Always cancel subscriptions and exit, even if cleanup throws
          unawaited(sigintSub?.cancel());
          unawaited(sigtermSub?.cancel());
          exit(0);
        }
      });
      sigtermSub = ProcessSignal.sigterm.watch().listen((_) {
        try {
          cleanup(triggerQuit: true);
        } finally {
          // Always cancel subscriptions and exit, even if cleanup throws
          unawaited(sigintSub?.cancel());
          unawaited(sigtermSub?.cancel());
          exit(0);
        }
      });

      // Setup keyboard shortcuts listener
      if (shortcutsEnabled && _keyboardInput != null) {
        _keyboardInput!.start();
        keyboardSub = _keyboardInput!.keyEvents.listen((event) async {
          await _handleKeyEvent(event);
        });
      }
      // Initialize quit completer for immediate exit
      _quitCompleter = Completer<void>();

      // When the reader of a stdout or stderr pipe goes away
      // (`famon monitor 2>&1 | head`), stop through the same cleanup a
      // SIGINT uses, then exit 0. This also fires when the pipe closed
      // during startup.
      unawaited(outputReaderGone().then((_) => cleanup(triggerQuit: true)));

      // Wire the shared monitoring pipeline: it owns UTF-8 decoding,
      // malformed-byte tracking, verbose-line emission, and parse +
      // filter via `LogEventProcessor`. The callback below performs the
      // CLI-only formatting, caching, and display work.
      final pipeline = MonitoringPipeline(
        processor: LogEventProcessor(parser: _logParser),
        onWarning: _logger.warn,
      );

      // Set when the log stream ends by itself rather than through a
      // stop asked for here.
      var streamEnded = false;
      final pipelineFuture = pipeline
          .run(
        stdout: process.stdout,
        // `logProcess` reads stderr.
        stderr: const Stream<List<int>>.empty(),
        verbose: verbose,
        onResult: (result) {
          switch (result) {
            case LogVerboseResult(:final line):
              if (!_isPaused) {
                sawRelevantLine = true;
                _logger.detail(line);
              }
            case LogEventResult(:final event):
              // Cache every parsed event for export / stats / suggestions,
              // even when the basic hide / show-only filter would
              // suppress it from display. Matches the historical
              // ordering in `MonitorCommand`'s pre-refactor loop.
              _eventCache.addFullEvent(event);
              if (EventFilterUtils.shouldSkipEvent(
                event.eventName,
                hideEvents,
                showOnlyEvents,
              )) {
                break;
              }
              if (!_isPaused) {
                // Flush any buffered grouped output before printing.
                _formatter.flushPending();
                sawRelevantLine = true;
                _formatter.formatAndPrint(event);
              }
            case LogDiscardedResult():
              // Unreachable: the pipeline only emits LogEventResult and
              // LogVerboseResult. Kept here for switch exhaustiveness.
              break;
          }
          return true;
        },
      )
          .then((_) {
        streamEnded = true;
      }).catchError((Object e) {
        _logger.err('Error reading log stream: $e');
      }).whenComplete(() {
        // Stream closed (process exited or pipeline saw an error).
        // surface the same quit signal a SIGINT would raise.
        if (!_quitCompleter!.isCompleted) {
          _quitCompleter!.complete();
        }
      });
      unawaited(pipelineFuture);

      // Wait for quit signal or stream completion
      await _quitCompleter!.future;

      // Q, a signal or a closed output pipe stop the session on purpose.
      // A stream that ended by itself may mean the log process failed.
      final failure = streamEnded ? await logProcess.unexpectedExit() : null;

      // Tear down: kill the child process so the pipeline exits its
      // await loop, then cancel signal subscriptions.
      cleanup();
      await pipelineFuture;
      unawaited(sigintSub.cancel());
      unawaited(sigtermSub.cancel());

      if (failure != null) {
        _reportUnexpectedExit(failure);
        return 1;
      }
    } on ProcessException catch (e, stackTrace) {
      // Handle adb process failures with specific guidance
      _logger
        ..err('❌ Failed to start adb. Make sure:')
        ..status('   1. Android SDK platform-tools are installed')
        ..status('   2. adb is in your PATH')
        ..status('   3. An Android device/emulator is connected')
        ..status('   4. USB debugging is enabled')
        ..statusDetail('Process error: ${e.message}')
        ..statusDetail('Stack trace: $stackTrace');
      return 1;
    } on IOException catch (e, stackTrace) {
      // Handle I/O errors (connection issues, pipe broken, etc.)
      _logger
        ..err('❌ I/O error while communicating with adb: $e')
        ..statusDetail('Stack trace: $stackTrace');
      return 1;
    } on FormatException catch (e, stackTrace) {
      // Handle malformed data from logcat
      _logger
        ..err('❌ Failed to parse logcat output: $e')
        ..statusDetail('Stack trace: $stackTrace');
      return 1;
    } on Exception catch (e, stackTrace) {
      // Handle other known exceptions
      _logger
        ..err('❌ Unexpected error: $e')
        ..statusDetail('Stack trace: $stackTrace');
      return 1;
    }

    return 0;
  }

  /// Prints why the log process ended and how to fix it, all on stderr so
  /// a piped stdout keeps only event lines.
  void _reportUnexpectedExit(LogProcessExit failure) {
    _logger.err(
      '❌ ${_logSource.platformDisplayName} log stream stopped unexpectedly '
      '(exit code ${failure.exitCode})',
    );
    for (final line in failure.errorOutput) {
      _logger.statusErr('   $line');
    }
    _logger.statusErr('Troubleshooting steps:');
    for (final tip in _logSource.getTroubleshootingTips()) {
      _logger.statusErr('  $tip');
    }
  }

  /// Display session statistics
  void _showSessionStats() {
    final stats = _eventCache.getSessionStats();
    _logger
      ..status('\n📊 Session Stats:')
      ..status('   Unique Events: ${stats.totalUniqueEvents}')
      ..status('   Total Events: ${stats.totalEventOccurrences}');
    final mostFrequent = stats.mostFrequentEvent;
    if (mostFrequent != null) {
      _logger.status(
        '   Most Frequent: $mostFrequent '
        '(${_eventCache.getEventCount(mostFrequent)})',
      );
    }
    _logger.status('');
  }

  /// Display smart suggestions based on session data
  void _showSmartSuggestions() {
    final topEvents = _eventCache.getTopEvents(topEventsForSuggestions);
    final suggestedToHide = _eventCache.getSuggestedToHide();

    if (topEvents.isNotEmpty) {
      _logger
        ..status('\n💡 Smart Suggestions:')
        ..status('   Most frequent events: ${topEvents.join(', ')}');

      if (suggestedToHide.isNotEmpty) {
        _logger
          ..status('   Consider hiding: ${suggestedToHide.join(', ')}')
          ..status(
            '   Use: famon monitor --hide ${suggestedToHide.join(' --hide ')}',
          );
      }

      _logger.status('');
    }
  }

  /// Initialize keyboard shortcuts system.
  Future<void> _initializeKeyboardShortcuts() async {
    // Create keyboard input service
    _keyboardInput = KeyboardInputService();

    // Create action registry and register all actions
    final registry = ActionRegistry();
    final clipboard = ClipboardService();
    final fileDialog = FileDialogService(logger: _logger);

    registry.registerAll([
      CopyToClipboardAction(clipboard: clipboard),
      SaveToFileAction(fileDialog: fileDialog),
      TogglePauseAction(
        onToggle: ({required isPaused}) => _isPaused = isPaused,
      ),
      ToggleGlobalParamsAction(
        onToggle: ({required hideGlobalParams}) {
          _hideGlobalParams = hideGlobalParams;
          _formatter.hideGlobalParams = hideGlobalParams;
        },
      ),
      ToggleEventParamsAction(
        onToggle: ({required hideEventParams}) {
          _hideEventParams = hideEventParams;
          _formatter.hideEventParams = hideEventParams;
        },
      ),
      ShowStatsAction(),
      ClearScreenAction(),
      QuitAction(onQuit: _handleQuit),
    ]);

    // Create shortcut manager
    final configLoader = ShortcutsConfigLoader();
    _shortcutManager = ShortcutManager(
      actionRegistry: registry,
      configLoader: configLoader,
      logger: _logger,
    );

    // Add show help action (needs access to manager)
    registry.register(
      ShowHelpAction(
        registry: registry,
        getBinding: _shortcutManager!.getBinding,
      ),
    );

    // Load custom bindings from config file
    await _shortcutManager!.loadCustomBindings();
  }

  /// Handle a keyboard input event.
  Future<void> _handleKeyEvent(KeyInputEvent event) async {
    if (_shortcutManager == null) return;

    // Build action context with current state
    final context = ActionContext(
      recentEvents: _eventCache.getRecentEvents(1000),
      eventCache: _eventCache,
      logger: _logger,
      isPaused: _isPaused,
      hideGlobalParams: _hideGlobalParams,
      hideEventParams: _hideEventParams,
    );

    await _shortcutManager!.handleKeyEvent(event, context);
  }

  /// Handle quit request from keyboard shortcut.
  void _handleQuit() {
    _quitCompleter?.complete();
  }
}
