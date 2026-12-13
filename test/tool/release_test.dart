@TestOn('!windows')
library;

import 'dart:io';

import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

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

  Future<ProcessResult> release(
    String package, {
    bool succeeds = true,
    List<String> extra = const [],
  }) async {
    final version = package == 'famon' ? '1.6.1' : '1.6.0';
    final result = await run('bash', [script, package, version, ...extra]);
    expect(
      result.exitCode,
      succeeds ? isZero : isNot(isZero),
      reason: '${result.stdout}${result.stderr}',
    );
    return result;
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
      final requests = File('${root.path}/requests');
      if (requests.existsSync()) {
        expect(requests.readAsLinesSync(), ['create']);
      }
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

  test('preparation creates no tag and the admin run reuses the merge',
      () async {
    final prepared = await release('famon', extra: ['--prepare-only']);
    final merged = await remote(['rev-parse', 'main']);
    expect(
      await remote(['rev-parse', 'main^2']),
      await git(['rev-parse', 'dev']),
    );
    expect(await remote(['tag', '-l']), isEmpty);
    expect(await git(['tag', '-l']), isEmpty);
    final instructions = (prepared.stdout as String).trim().split('\n');
    final commands = instructions.sublist(instructions.length - 3).join('\n');
    expect(
      commands,
      contains("git tag -a famon-v1.6.1 -m 'Release famon 1.6.1' $merged"),
    );
    final result = await run('bash', ['-c', commands]);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    expect(await remote(['rev-parse', 'main']), merged);
    expect(await remote(['rev-parse', 'famon-v1.6.1^{commit}']), merged);
    expect(File('${root.path}/requests').readAsLinesSync(), ['create']);
  });

  test('invalid flags fail closed before any side effect', () async {
    for (final extra in [
      ['--prepare'],
      ['--tag'],
      ['--prepare-only', '--prepare-only'],
      ['--prepare-only', 'extra'],
      [''],
    ]) {
      await release('famon', succeeds: false, extra: extra);
    }
    expect(await remote(['tag', '-l']), isEmpty);
    expect(await git(['tag', '-l']), isEmpty);
    expect(File('${root.path}/requests').existsSync(), isFalse);
  });

  test('publication follows main history, not merged side branches', () async {
    final workflow = loadYaml(
      File('.github/workflows/release-publish.yaml').readAsStringSync(),
    ) as YamlMap;
    final jobs = workflow['jobs'] as YamlMap;
    final verify = jobs['verify-versions'] as YamlMap;
    final guard = (verify['steps'] as YamlList)
        .cast<YamlMap>()
        .map((step) => step['run'])
        .whereType<String>()
        .singleWhere((step) => step.contains('refs/remotes/origin/main'));
    Future<int> check(String tag) async {
      env['GITHUB_REF_NAME'] = tag;
      final result = await run('bash', ['-c', guard]);
      return result.exitCode;
    }

    await release('famon');
    expect(await check('famon-v1.6.1'), 0);
    await git(['commit', '--allow-empty', '-qm', 'next release']);
    await git(['push', '-q', 'origin', 'main']);
    await git(['checkout', '-q', '--detach', 'famon-v1.6.1']);
    expect(await check('famon-v1.6.1'), 0);
    await git(['tag', 'famon-v1.6.2', 'dev']);
    expect(await check('famon-v1.6.2'), isNot(0));
    await git(['checkout', '-q', 'dev']);
    expect(await check('famon-v1.6.1'), isNot(0));
    expect(await check('famon-v1.6.2'), isNot(0));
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
