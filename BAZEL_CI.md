# Bazel CI Quick Reference

## Manual Build Commands

```bash
cd /path/to/Poem-of-the-Day  # repository root (MODULE.bazel)

# Build everything
bazel build //...

# Build specific targets
bazel build //:PoemOfTheDay
bazel build //Poem\ of\ the\ Day\ Widget:PoemOfTheDayWidget

# Run tests
bazel test //...
bazel test --config=ci //PoemOfTheDayTests:PoemOfTheDayTests
bazel test //PoemOfTheDayUITests:PoemOfTheDayUITests

# Clean build
bazel clean
```

## CI/CD Integration

The project uses Bazel for builds in CI via GitHub Actions.

### Workflow: `.github/workflows/bazel-ci.yml`

**Triggers:**
- Push to `main` or `develop` branches
- Pull requests to `main` or `develop`
- Manual workflow dispatch

**Steps:**
1. Checkout code
2. Install Bazelisk (Bazel version manager)
3. Cache Bazel build artifacts
4. Build app library
5. Build main app
6. Build widget extension
7. Run unit tests
8. Upload the staged simulator IPA and test logs (UI tests are not enabled in the hosted workflow)

**Caching:**
- Caches `~/.cache/bazel` and `~/Library/Caches/bazel`
- Cache key based on MODULE.bazel, .bazelrc, and BUILD files
- Significantly speeds up subsequent builds

### Local Development

Developers can use either:
- **Xcode** for editing, debugging, and local testing
- **Bazel** for reproducible builds matching CI

### Benefits

✅ **Hermetic builds** - same results every time
✅ **Fast incremental builds** - only rebuilds changed code
✅ **Shared cache** - across team and CI
✅ **No Xcode version conflicts** - controlled via .bazelrc
✅ **Cross-platform CI** - can run on Linux (future)

### Requirements

Team members need:
```bash
brew install bazelisk
```

Bazelisk automatically uses the version specified in `.bazelversion`.

### Read-only release preflight

The release IPA must match the intended marketing version and build number in
both the app and its embedded widget. The preflight rejects a wrong app/widget
identifier, missing or ambiguous widget, missing executable, and simulator
metadata. It does **not** perform signing, validate provisioning, query App
Store Connect, prove a build number is unused, or upload anything.

Run the standard-library regression fixtures:

```bash
PYTHONDONTWRITEBYTECODE=1 python3 -m unittest discover -s scripts -p test_check_release_ipa.py
```

After choosing the next version and build in App Store Connect and building the
device IPA, use the exact intended values (example only):

```bash
python3 scripts/check_release_ipa.py inputs --version 2.0 --build 500
python3 scripts/check_release_ipa.py ipa bazel-bin/PoemOfTheDay.ipa --version 2.0 --build 500
```

The app's Bazel-generated Info.plist, the widget Info.plist and the Xcode project
must stay in agreement. Check App Store Connect before selecting a build number.
A successful local, unsigned or simulator build is not a distributable release.

Ordinary pushes, PRs and manual checks build/test only. To intentionally upload,
choose **Actions → Bazel CI → Run workflow** on `main`, enable
`upload_release`, and supply the expected marketing version and build. The
release job runs only after the normal build/test job succeeds and validates
the actual device IPA before using the existing App Store Connect uploader.
If intent is absent, the job is skipped; if intent is invalid or metadata
does not match, it stops before upload. There is no automatic upload on merge.

Equivalent explicit command (example values only):

```bash
gh workflow run bazel-ci.yml --ref main -f upload_release=true -f expected_version=2.0 -f expected_build=500
```

On an Apple silicon developer Mac, use native arm64 Bazelisk/Bazel. With a
nonstandard Xcode installation, set `DEVELOPER_DIR` and the supported
`BAZEL_ALLOW_NON_APPLICATIONS_XCODE=1` repository environment variable. For
example (replace the path with your installed Xcode):

```bash
DEVELOPER_DIR="/path/to/Xcode.app/Contents/Developer" \
BAZEL_ALLOW_NON_APPLICATIONS_XCODE=1 \
bazelisk build --repo_env=BAZEL_ALLOW_NON_APPLICATIONS_XCODE=1 \
  --ios_multi_cpus=sim_arm64 //:PoemOfTheDay
```
