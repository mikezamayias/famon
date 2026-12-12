# Security policy

This policy covers the `famon` command-line tool and the `famon_core` Dart library.

## Report a vulnerability

[Report a vulnerability privately on GitHub](https://github.com/mikezamayias/famon/security/advisories/new).
Sign in to GitHub and use the private form even if you are unsure whether the problem is a security issue.
Keep sensitive details out of public issues, pull requests and `famon issue`, which can create a public bug report.

Include the affected package and version, the host operating system and the Dart version.
For a device log problem, say whether the source was Android, an iOS simulator or a physical iOS device.
Describe the expected behavior, what happened, the impact and the shortest steps that reproduce it with synthetic data.

Remove real identifiers, tokens, private file paths and customer values.
Use a small invented event in place of a device log, database, backup or screenshot.
For example, if a product name triggers a problem with parentheses, try `Paper filters (100)`.

## Handling analytics data

Both default and `--raw` output can expose event parameters and item values.
With `--verbose`, the output can also include original log lines.
Treat terminal recordings, redirected output, clipboard contents and exported files as sensitive.
Event filters are not a privacy control.
Check the contents before sharing them with a person or sending them to an external service.

## Security review guidance

- Treat device logs and imported files as untrusted input.
  Check that malformed or oversized input cannot cause unbounded buffering or expose unrelated records in errors.
- Keep event values out of shell commands and scripts.
  Pass arguments separately, validate Android package names before `adb shell` and send clipboard text through standard input.
- Check file destinations and overwrite behavior before writing.
  For imports and restores, verify size and structure before replacing existing data.
  Test failures against a disposable database that already contains records.
- Review every new destination for event data, including diagnostics, issue templates and telemetry.
  Require an explicit user choice before transmitting analytics data and keep private values out of diagnostic reports.
- Pin new or updated third-party GitHub Actions to the full commit hash and record the version in a comment.
