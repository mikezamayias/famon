import 'dart:io';

import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

YamlMap _workflow(String name) => loadYaml(
      File('.github/workflows/$name.yaml').readAsStringSync(),
    ) as YamlMap;

void main() {
  final jobs = _workflow('release-publish')['jobs'] as YamlMap;

  test('only the publishing workflow can announce a release', () {
    final triggers = _workflow('release-announce')['on'] as YamlMap;
    expect(triggers.keys, ['workflow_call']);
    final release = jobs['release'] as YamlMap;
    expect(release['uses'], './.github/workflows/release-announce.yaml');
    expect(release['needs'], containsAll(['publish-core', 'publish-cli']));
    expect(release['if'], contains('!failure()'));
    expect(release['if'], contains('!cancelled()'));
    for (final job in ['publish-core', 'publish-cli']) {
      expect(release['if'], contains("needs.$job.result == 'success'"));
    }
  });

  test('both publishers require verification of the full tag history', () {
    for (final job in ['publish-core', 'publish-cli']) {
      final publisher = jobs[job] as YamlMap;
      expect(publisher['needs'], contains('verify-versions'));
    }
    final verify = jobs['verify-versions'] as YamlMap;
    final steps = (verify['steps'] as YamlList).cast<YamlMap>();
    expect((steps.first['with'] as YamlMap)['fetch-depth'], 0);
    expect(
      steps.map((s) => s['run']),
      contains(contains('refs/remotes/origin/main')),
    );
  });
}
