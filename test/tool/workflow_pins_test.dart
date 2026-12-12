import 'dart:io';

import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

final _pinned = RegExp(r'^[\w.-]+/[\w./-]+@[0-9a-f]{40}$');

void _collectUses(Object? node, String where, List<String> found) {
  if (node is YamlMap) {
    node.forEach((key, value) {
      if (key == 'uses' && value is String) found.add('$where: $value');
      _collectUses(value, where, found);
    });
  } else if (node is YamlList) {
    for (final item in node) {
      _collectUses(item, where, found);
    }
  }
}

void main() {
  test('every external uses reference is pinned to a full commit SHA', () {
    final files = [
      ...Directory('.github/workflows').listSync(),
      if (Directory('.github/actions').existsSync())
        ...Directory('.github/actions').listSync(recursive: true),
    ].whereType<File>().where(
          (f) => RegExp(r'\.ya?ml$').hasMatch(f.path),
        );
    final uses = <String>[];
    for (final file in files) {
      _collectUses(loadYaml(file.readAsStringSync()), file.path, uses);
    }

    expect(uses, isNotEmpty);
    final mutable = uses.where((u) {
      final ref = u.substring(u.indexOf(': ') + 2);
      return !ref.startsWith('./') && !_pinned.hasMatch(ref);
    });
    expect(mutable, isEmpty);
  });
}
