# Contributing to LittUP

LittUP is an Android client for Herdr, built with Flutter. Use
[GitHub Issues](https://github.com/richizo/littup/issues) for bugs and feature
requests. Report security issues through the private channel in
[SECURITY.md](SECURITY.md).

For a bug report, include the LittUP version, Android version, and steps to
reproduce it. Add the Herdr version if the issue involves a remote session.
Remove credentials and private host details before sharing logs or screenshots.

## Changes

1. Start from `main` and work on a branch. If you do not have write access,
   fork the repository and work on a branch in your fork.
2. Install Flutter and the Android SDK as described in the
   [README](README.md#quick-start-needs-flutter-sdk). The CI workflow specifies
   the Flutter version used by the project.
3. Run the same analysis and tests as CI:

   ```sh
   flutter pub get
   flutter analyze --no-fatal-infos
   flutter test
   ```

   `--no-fatal-infos` is there only because Flutter 3.50 deprecates
   `package:flutter/material.dart` in favor of `package:material_ui`, which would
   add new dependencies. Warnings and errors fail the check, and the strict modes
   in `analysis_options.yaml` report as warnings or errors. Do not add new infos.

4. Open a pull request against `main`. Describe the change and how you tested
   it. Add automated tests for major new functionality. For a bug fix,
   include a regression test when practical.

To measure test coverage, run the tests with coverage and print the table
that CI also publishes in the job summary:

```sh
flutter test --coverage
python3 scripts/coverage_summary.py
```

`coverage/lcov.info` can be opened with any lcov viewer, for example
`genhtml coverage/lcov.info -o coverage/html`. Generated localization files are
left out of the table. Changes to non-UI logic should keep its line coverage
above 80%.

The input fuzz tests use a fixed random seed for repeatable results. If a case
fails, the test output includes the seed and input.
