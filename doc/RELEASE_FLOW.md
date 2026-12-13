# Release Flow

`famon` is a monorepo that publishes two packages to pub.dev:

| Package | Path | Role |
|---|---|---|
| [`famon_core`](https://pub.dev/packages/famon_core) | `packages/famon_core/` | Reusable library (parsing, formatting, persistence) |
| [`famon`](https://pub.dev/packages/famon) | `.` (repo root) | CLI frontend, depends on `famon_core` |

Version and release each package independently.
Only raise the minimum `famon_core` version when the CLI needs a newer library.

## Branches

- `dev` is the default branch for day-to-day work and pull requests.
- `main` tracks code that has been released to pub.dev.

All feature and fix branches branch from `dev` (e.g. `feature/<name>`, `fix/<name>`) and merge back via pull requests targeting `dev`.

Use squash or rebase when merging changes into `dev`.
For the release pull request from `dev` to `main`, use a merge commit to preserve ancestry.

## Step-by-step

Prepare the release on a `chore/release-X.Y.Z` branch off `dev`.
The examples below release only `famon`.

### 1. Bump the selected package

```bash
dart run tool/update_version.dart --package famon X.Y.Z
```

- `--package famon` updates `pubspec.yaml` and `lib/src/version.dart` without changing the library or its dependency constraint.
- `--package famon_core` updates only `packages/famon_core/pubspec.yaml`.
- `--package both` sets both versions and the CLI's `famon_core` constraint to the same release number.
  Use this only for an intentional synchronized release.

### 2. Update the changelog of each released package

Each package keeps its own changelog (Keep a Changelog format).
Generate entries only for the selected packages:

- `CHANGELOG.md` for `famon`, end-user-facing CLI changes.
- `packages/famon_core/CHANGELOG.md` for `famon_core`, library API changes.

Add a new `## [X.Y.Z] - YYYY-MM-DD` section to each changelog being released, followed by a reference-style compare link:

- root: `[X.Y.Z]: https://github.com/mikezamayias/famon/compare/famon-vPREVIOUS...famon-vX.Y.Z`
- core: `[X.Y.Z]: https://github.com/mikezamayias/famon/compare/famon_core-vPREVIOUS...famon_core-vX.Y.Z`

Use the same `--package` selection for `prompt`, `draft` and `validate`.
Omitting the flag preserves the old `both` behavior.
Review the generated prompt before drafting:

```bash
dart run tool/changelog.dart prompt X.Y.Z --package famon
```

If the prompt looks reasonable, explicitly opt in to the LLM call:

```bash
dart run tool/changelog.dart draft X.Y.Z --package famon --llm codex --yes
dart run tool/changelog.dart validate X.Y.Z --package famon
```

Review the generated entries before committing.
The helper requires `--yes` for model calls and limits the prompt size and execution time.
It fences untrusted Git history as data, runs Codex read-only without user config or rules, and disables tools for Claude.
Do not bypass these safeguards or paste raw history into a model prompt.

### 3. Run pre-push checks

Run formatting, analysis and tests in the root and again in `packages/famon_core/`.
Run the version check and both publication dry runs from the root:

```bash
dart format --set-exit-if-changed .
dart analyze --fatal-infos
dart test
dart tool/verify_versions.dart
./tool/dry_run_publish.sh
```

`dart tool/verify_versions.dart` checks that the CLI `pubspec.yaml` version matches the `packageVersion` constant in `lib/src/version.dart`.
It also checks that the local `famon_core` version satisfies the `famon_core` constraint in the root `pubspec.yaml`.
It does not require the two package versions to be equal.

Both dry runs should report zero warnings.
A hint about the local `dependency_overrides` entry in `famon` is expected.
The helper copies `famon_core` outside the repository because the root `.pubignore` excludes `packages/`.

### 4. Commit, push the release branch, open the PR

Stage explicitly (no `git add -A`) and only the files of the package or packages being released.
For the CLI-only example:

```bash
git add pubspec.yaml lib/src/version.dart CHANGELOG.md
git commit -m "chore(release): X.Y.Z"
git push -u origin chore/release-X.Y.Z
gh pr create --base dev --title "chore(release): X.Y.Z" --fill
```

For a `famon_core` release, stage `packages/famon_core/pubspec.yaml` and `packages/famon_core/CHANGELOG.md` instead.
For a release of both, stage all five files.

Wait for the version check, both publication dry runs and the library example to pass before merging.

### 5. Open the release-sync PR and tag

After the release-prep PR merges into `dev`, a repository admin runs the helper from a clean working tree for the selected package.
Only admins can create release tags, and the repository rules prohibit moving or deleting them, even for admins.

```bash
git checkout dev
git pull origin dev --ff-only
bash tool/release.sh famon X.Y.Z
```

For a `famon_core` release, run `bash tool/release.sh famon_core X.Y.Z` instead.
If the CLI needs a new `famon_core` release, publish the library first and wait for pub.dev to index it.
Otherwise the already published library can satisfy the CLI constraint.

The helper is **PR-based**. It opens (or reuses) a `dev → main` pull request, waits for the required status checks to pass, merges the PR with the "merge" method so dev's commits become ancestors of main, then tags the resulting merge commit and pushes a package-specific tag (`famon-vX.Y.Z` or `famon_core-vX.Y.Z`). The "Protect main" repository ruleset rejects direct pushes to `main` for everyone, including admins — the release flow earns its merge the same way every other change does.

`tool/release.sh <famon|famon_core> X.Y.Z` does:

1. **Guards**: working tree must be clean; both `dev` and `main` must exist locally and match their `origin/...` counterparts; the selected package's version sources match `X.Y.Z`.
   - `famon`: root `pubspec.yaml`, `lib/src/version.dart`, and root `CHANGELOG.md`.
   - `famon_core`: `packages/famon_core/pubspec.yaml` and `packages/famon_core/CHANGELOG.md`.
2. **Find or open the PR**: reuse the open `dev` to `main` pull request or create one titled `chore(release): <package> X.Y.Z → main`.
   Use **Create a merge commit** to preserve the commits from `dev` on `main`.
3. **Wait for CI**: `gh pr checks <N> --watch --required` blocks until every required status check has finished. Required checks are the five configured on the "Protect main" ruleset: `build / build`, `Analyze + format + test (famon_core) / build`, `Verify version sources agree`, `dart pub publish --dry-run (famon)`, and `dart pub publish --dry-run (famon_core)`. A failed check exits the script with status 1 — fix the failure and re-run.
4. **Merge the PR** only if the head still matches the checked `dev` commit.
5. **Verify the target**: `origin/main` must contain that commit with the same tracked files.
   If `dev` was already merged, the helper skips steps 2 to 4 and still checks the target.
6. **Tag and push** only the selected annotated tag (`famon-vX.Y.Z` or `famon_core-vX.Y.Z`) at that exact commit on `main`.

The **Manual Release** workflow on `dev` runs the helper with `--prepare-only` through step 5.
It cannot create protected tags.
After verifying the package, version and commit in the job log, a repository admin runs the printed commands locally to complete step 6.

## Automated publish workflow

A release tag push starts `release-publish.yaml`.
The old `publish.yaml` and `github-release.yaml` workflows are disabled in GitHub so that tagging an earlier revision cannot start either legacy job.

1. **`verify-versions`** checks that the tag matches the checkout and belongs to the first-parent history of `main`, then validates the selected package's version sources.
   This accepts a verified release commit if `main` advanced while the job was queued, but not a commit from a merged side branch.
2. **`publish-core`** validates and publishes `famon_core` when selected.
3. **`publish-cli`** waits up to five minutes for a compatible published library before publishing `famon` when selected.
4. **`release`** calls `release-announce.yaml` only after all selected publishers succeed.
   It confirms each exact package version on pub.dev before creating a GitHub Release from the corresponding changelog.
   If only this step fails, use **Re-run failed jobs** on the original run instead of publishing again or moving the tag.

The CLI cannot publish before the required library version exists on pub.dev because the published `famon` pubspec resolves `famon_core: ^X.Y.Z` from pub.dev (the local `dependency_overrides` is stripped on publish).

### Recovery from a partial publish

Check which package versions are already available on pub.dev before retrying.
If the library was published but the CLI failed before upload, fix the failure and retry only the CLI.
Do not bump or publish the library again.
A published version cannot be replaced.

If an upload failed after pub.dev accepted it, **do not retry the upload**.
The failed publisher intentionally blocks the automatic announcement.
Recover manually for each package on the tag:

1. Fetch the tag and `origin/main` and confirm `git rev-parse "$TAG^{commit}"` appears in `git rev-list --first-parent origin/main`.
2. Fetch `https://pub.dev/api/packages/PACKAGE/versions/VERSION` and verify the exact package, version and absence of retraction.
   Download `https://pub.dev/api/archives/PACKAGE-VERSION.tar.gz` into an empty directory and compare its SHA-256 digest with `archive_sha256` from that response.
3. Without running archive contents, compare the complete file list and each file's bytes against the tag's package tree, accounting for `.pubignore` and pub's automatic exclusions.
   Use the repository root for `famon` and `packages/famon_core/` for the library.
   Stop on any discrepancy or missing evidence.
4. Only after every selected package matches, use **Releases → Draft a new release** on GitHub, select the existing tag, and publish its matching changelog section.
   Never create a replacement tag.

### Authentication

Both publish jobs use OpenID Connect (OIDC) trusted publishing with `id-token: write` and the pinned Dart setup action.
The workflow expects `famon-v{{version}}` for `famon` and `famon_core-v{{version}}` for `famon_core` in the package settings on pub.dev.

**Trusted publishing cannot be configured for a package that does not yet exist on pub.dev.** The very first publish of a new package must be done manually (see [Manual publish](#manual-publish) below); after the package appears on pub.dev, return to its admin page and enable Automated publishing.

## Continuous integration on PRs

`.github/workflows/pr_publish_check.yaml` runs on every PR (and push to `dev`/`main`) that touches publish-relevant files (`pubspec.yaml`, `lib/src/version.dart`, `packages/famon_core/**`, `.pubignore`, `tool/update_version.dart`, `tool/release.sh`, the publish workflows). It runs five jobs:

- `verify-versions-consistent` - runs `dart tool/verify_versions.dart`: the CLI version matches its Dart constant and the local `famon_core` satisfies the root constraint.
- `dry-run-famon-core` and `dry-run-famon` — `dart pub publish --dry-run` for both packages, catching publish-blocking issues before tagging.
- `verify-core-constraint` — copies the CLI to a temp directory, removes `dependency_overrides`, pins `famon_core` to the lowest version the root constraint admits, and runs `dart analyze`. This fails when the CLI uses a `famon_core` API that the constraint does not guarantee. When that lowest version is not on pub.dev yet, the job passes with a notice, because `publish-cli` waits for a matching `famon_core` before it publishes `famon`.
- `example-smoke-run` — executes `packages/famon_core/example/famon_core_example.dart` to keep the published example honest.

## Manual publish

For the first publication of a package, sign in with `dart pub login` and publish only that package.
Run `dart pub publish` from the root for `famon`.
For `famon_core`, use a clean copy of `packages/famon_core/` outside the repository, as in the dry run.

## Dependabot

Dependabot pull requests target `dev`. Group or defer dependency updates as needed. Keep release-specific changes (version bump and changelogs) in a dedicated `chore(release)` commit.
