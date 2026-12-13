@TestOn('!windows')
library;

import 'dart:io';

import 'package:test/test.dart';

void main() {
  final script = File('tool/release.sh').absolute.path;
  late Directory root;
  late Map<String, String> env;

  Future<ProcessResult> run(String command, List<String> args) => Process.run(
        command,
        args,
        workingDirectory: root.path,
        environment: env,
        includeParentEnvironment: false,
      );

  Future<String> git(List<String> args) async {
    final result = await run('git', args);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    return (result.stdout as String).trim();
  }

  Future<String> remote(List<String> args) =>
      git(['-C', 'origin.git', ...args]);

  Future<void> release(String package, {bool succeeds = true}) async {
    final version = package == 'famon' ? '1.6.1' : '1.6.0';
    final result = await run('bash', [script, package, version]);
    expect(
      result.exitCode,
      succeeds ? isZero : isNot(isZero),
      reason: '${result.stdout}${result.stderr}',
    );
  }

  setUp(() async {
    root = Directory.systemTemp.createTempSync('release_test');
    addTearDown(() => root.deleteSync(recursive: true));
    env = {
      'HOME': root.path,
      'PATH': '${root.path}:/usr/bin:/bin',
      'GIT_CONFIG_NOSYSTEM': '1',
      'GIT_ALLOW_PROTOCOL': 'file',
    };
    await git(['config', '--global', 'user.name', 'Test']);
    await git(['config', '--global', 'user.email', 'test@example.com']);
    await git(['init', '-q', '--bare', '-b', 'main', 'origin.git']);
    await git(['init', '-q', '-b', 'main']);
    await git(['remote', 'add', 'origin', '${root.path}/origin.git']);
    await git(['commit', '--allow-empty', '-qm', 'base']);
    await git(['checkout', '-qb', 'dev']);
    for (final (dir, version) in [
      ('.', '1.6.1'),
      ('packages/famon_core', '1.6.0'),
    ]) {
      Directory('${root.path}/$dir').createSync(recursive: true);
      File('${root.path}/$dir/pubspec.yaml')
          .writeAsStringSync('version: $version\n');
      File('${root.path}/$dir/CHANGELOG.md')
          .writeAsStringSync('## [$version]\n');
    }
    File('${root.path}/lib/src/version.dart')
      ..createSync(recursive: true)
      ..writeAsStringSync("const packageVersion = '1.6.1';\n");
    await git(['add', 'pubspec.yaml', 'CHANGELOG.md', 'lib', 'packages']);
    await git(['commit', '-qm', 'prepare both packages']);
    await git(['push', '-q', 'origin', 'main', 'dev']);

    // Only the GitHub operations are simulated. The merge and tags are real.
    final gh = File('${root.path}/gh')..writeAsStringSync(r'''
#!/bin/bash
set -eu
case "$1 $2" in
  'pr list') ;;
  'pr create')
    echo create >> "$HOME/requests"
    echo https://example.invalid/pull/7 ;;
  'pr checks') ;;
  'pr view') echo CLEAN/MERGEABLE ;;
  'pr merge')
    git clone -q "$HOME/origin.git" "$HOME/server"
    cd "$HOME/server"
    echo "$*" > "$HOME/merge-args"
    git merge -q --no-ff origin/dev -m release
    git push -q origin main ;;
  *) exit 1 ;;
esac
''');
    expect((await run('chmod', ['+x', gh.path])).exitCode, 0);
    addTearDown(() {
      expect(File('${root.path}/requests').readAsLinesSync(), ['create']);
    });
  });

  test('both package tags share one release merge', () async {
    await release('famon_core');
    final merged = await remote(['rev-parse', 'main']);
    expect(
      await remote(['rev-parse', 'main^2']),
      await git(['rev-parse', 'dev']),
    );
    final first = await remote(['rev-parse', 'famon_core-v1.6.0']);
    await git(['config', 'push.followTags', 'true']);
    await git(['tag', '-a', 'unrelated', '-m', 'local only']);
    await release('famon');
    final dev = await git(['rev-parse', 'dev']);
    expect(
      File('${root.path}/merge-args').readAsStringSync(),
      contains('--match-head-commit $dev'),
    );
    expect(await remote(['tag', '-l', 'unrelated']), isEmpty);
    expect(await remote(['rev-parse', 'famon_core-v1.6.0']), first);
    for (final tag in ['famon_core-v1.6.0', 'famon-v1.6.1']) {
      expect(await remote(['cat-file', '-t', tag]), 'tag');
      expect(await remote(['rev-parse', '$tag^{commit}']), merged);
    }
  });

  test('does not release extra content from main', () async {
    await release('famon_core');
    File('${root.path}/extra').writeAsStringSync('main only');
    await git(['add', 'extra']);
    await git(['commit', '-qm', 'change on main']);
    await git(['push', '-q', 'origin', 'main']);
    await release('famon', succeeds: false);
    expect(await remote(['tag', '-l']), 'famon_core-v1.6.0');
  });

  test('does not release an unpushed local main commit', () async {
    await release('famon_core');
    await git(['commit', '--allow-empty', '-qm', 'local only']);
    await release('famon', succeeds: false);
    expect(await remote(['tag', '-l']), 'famon_core-v1.6.0');
  });

  test('identical files without dev ancestry still require a merge', () async {
    await git(['checkout', '-q', 'main']);
    await git(['merge', '-q', '--squash', 'dev']);
    await git(['commit', '-qm', 'squashed']);
    await git(['push', '-q', 'origin', 'main']);
    await release('famon');
    expect(
      await remote(['rev-parse', 'main^2']),
      await git(['rev-parse', 'dev']),
    );
  });
}
