# littup

[![OpenSSF Scorecard](https://api.scorecard.dev/projects/github.com/richizo/littup/badge)](https://scorecard.dev/viewer/?uri=github.com/richizo/littup)
[![OpenSSF Best Practices](https://www.bestpractices.dev/projects/17372/badge)](https://www.bestpractices.dev/projects/17372)
[![CodeQL](https://github.com/richizo/littup/actions/workflows/codeql.yml/badge.svg?event=push)](https://github.com/richizo/littup/actions/workflows/codeql.yml)
[![OSV-Scanner](https://github.com/richizo/littup/actions/workflows/osv-scanner.yml/badge.svg?branch=main)](https://github.com/richizo/littup/actions/workflows/osv-scanner.yml)
[![zizmor](https://github.com/richizo/littup/actions/workflows/zizmor.yml/badge.svg?branch=main)](https://github.com/richizo/littup/actions/workflows/zizmor.yml)

<div align="center">

<img src="assets/logo.png" alt="LittUP logo" width="360"/>

</div>

Android-only (Flutter) client to connect to a [Herdr](https://herdr.dev)
agent multiplexer running on your own machine. Inspired by the
Moshi + Herdr workflow, released as free software (MIT).

[Download the latest Android APK](https://github.com/richizo/littup/releases/latest/download/app-release.apk)
or see [how to contribute](CONTRIBUTING.md).

## Screenshots

<div align="center">

<img src="screenshots/cockpit-matrix.png" alt="Cockpit (Matrix)" width="260"/>
<img src="screenshots/themes-picker.png" alt="Theme picker" width="260"/>
<img src="screenshots/cockpit-dracula.png" alt="Cockpit (Dracula)" width="260"/>
<img src="screenshots/cockpit-coffee.png" alt="Cockpit (Coffee)" width="260"/>

</div>

## Themes

12 Moshi themes (exact colors from [getmoshi.app/themes](https://getmoshi.app/themes)):
Moshi Matrix, 0x96f, Atom One Dark, Dracula, GitHub Dark, Cool Night,
Ayu, Nord, 3024 Night, Adwaita Dark, Molokai, Coffee. Selected via
the palette icon; persisted in the Android Keystore.

## What it does

- Detects Herdr over SSH/Tailscale (`herdr session list --json`).
- Session picker for running Herdr servers (default + named sessions).
- Interactive terminal with workspaces, tabs and panes.
- Shortcut panel for the prefix chords (new/next/prev tab,
  workspace nav, goto, zoom, kill, detach) with tab quick-access 1–9.
- Gestures: swipe = tab, swipe up/down = pane, zoom buttons + pinch
  (local font scale; pane zoom stays `C-b z`), `C-b w` for workspaces.
- Hooks: foreground polling (15s) with local notifications on change.
- Deep links: `littup://herdr?workspace=<id>[&session=<name>]`.
- Prefix loaded from host `~/.config/herdr/config.toml`.
- Reconnect with backoff (max 3 tries), host-key pinning with
  "forget pin" on mismatch.

## Quick start (needs Flutter SDK)

```sh
# 1. SDK prerequisites (see ARCHITECTURE.md disk notes)
# 2. Configure SSH host
flutter run
```

> The Flutter SDK and Android SDK are **not** vendored. On a small disk,
> install only what you need (`flutter SDK`, `Android cmdline-tools`,
> `platform-tools`, `platforms;android-34`, `build-tools;*`).

## Tests

```sh
flutter test
```

## License

MIT — see [LICENSE](LICENSE). See [ARCHITECTURE.md](ARCHITECTURE.md) for
design notes.
