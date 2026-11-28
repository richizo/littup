# littup

Android-only (Flutter) client to connect to a [Herdr](https://herdr.dev)
agent multiplexer running on your own machine. Inspired by the
Moshi + Herdr workflow, released as free software (MIT).

## What it does

- Detects Herdr over SSH/Tailscale (`herdr session list --json`).
- Session picker for running Herdr servers (default + named sessions).
- Interactive terminal with workspaces, tabs and panes.
- Shortcut panel for the `Ctrl-B` prefix chords (new/next/prev tab,
  workspace nav, goto, zoom, kill, detach).
- Gestures: swipe = tab, two-finger swipe = pane, vertical two-finger
  swipe = workspace, pinch = zoom pane.
- Hooks & notifications: agent state (blocked / working / done) with
  deep links to reopen the right session/workspace.

## Quick start (needs Flutter SDK)

```sh
# 1. Initialize Android platform (requires flutter SDK installed)
flutter create . --platforms=android --project-name littup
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
