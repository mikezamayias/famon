import 'package:args/args.dart';
import 'package:args/command_runner.dart';
import 'package:famon_core/famon_core.dart';

/// Adds the `--has-param` option shared by `monitor` and `filter`.
void addHasParamOption(ArgParser parser) {
  parser.addMultiOption(
    'has-param',
    help: 'Show events when the event or an item contains any listed '
        'parameter key. Use commas or repeat the option.',
    valueHelp: 'PARAM_NAME',
  );
}

/// Trims comma-separated and repeated names without turning an explicitly
/// blank list into an unrestricted filter.
List<String> trimmedNames(Command<int> command, String option) {
  final results = command.argResults!;
  final names = results
      .multiOption(option)
      .map((name) => name.trim())
      .where((name) => name.isNotEmpty)
      .toList();
  if (results.wasParsed(option) && names.isEmpty) {
    command.usageException('--$option needs at least one name.');
  }
  return names;
}

/// Whether [event] has any key in [names] in its parameters, manual
/// parameters or items. An empty [names] matches every event.
bool hasAnyParam(AnalyticsEvent event, Set<String> names) =>
    names.isEmpty ||
    event.parameters.keys.any(names.contains) ||
    event.manualParameters.keys.any(names.contains) ||
    event.items.any((item) => item.keys.any(names.contains));
