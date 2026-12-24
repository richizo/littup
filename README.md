# littup

[![OpenSSF Scorecard](https://api.scorecard.dev/projects/github.com/richizo/littup/badge)](https://scorecard.dev/viewer/?uri=github.com/richizo/littup)
[![OpenSSF Best Practices](https://www.bestpractices.dev/projects/17372/badge)](https://www.bestpractices.dev/projects/17372)
[![CodeQL](https://github.com/richizo/littup/actions/workflows/codeql.yml/badge.svg?event=push)](https://github.com/richizo/littup/actions/workflows/codeql.yml)
[![OSV-Scanner](https://github.com/richizo/littup/actions/workflows/osv-scanner.yml/badge.svg?branch=main)](https://github.com/richizo/littup/actions/workflows/osv-scanner.yml)
[![zizmor](https://github.com/richizo/littup/actions/workflows/zizmor.yml/badge.svg?branch=main)](https://github.com/richizo/littup/actions/workflows/zizmor.yml)
[![Bitrise](https://app.bitrise.io/app/8b76840e-28a7-4831-8f4b-2b2a77602640/status.svg?token=lQ5m5PCM_VYF5QjcA79eRw&branch=main)](https://app.bitrise.io/app/8b76840e-28a7-4831-8f4b-2b2a77602640)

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
- Checks GitHub for new releases at most once a day (can be turned off in
  Settings) and, on sideloaded installs, updates the app after you confirm.

## SSH algorithms

LittUP offers only modern algorithms: post-quantum hybrid, Curve25519 and
NIST ECDH key exchange, Ed25519, ECDSA and RSA-SHA2 host keys, ChaCha20-Poly1305,
AES-GCM and AES-CTR ciphers, and SHA-2 MACs. SHA-1 key exchange, `ssh-rsa` host
keys, CBC ciphers, `hmac-sha1` and `hmac-md5` are never offered. A server that
supports only those (old routers, NAS boxes, SSH servers from before 2015)
cannot connect, and the app says so; update the server's SSH configuration.

## Quick start (needs Flutter SDK)

```sh
# 1. SDK prerequisites (see ARCHITECTURE.md disk notes)
# 2. Configure SSH host
flutter run
```

> The Flutter SDK and Android SDK are **not** vendored. On a small disk,
> install only what you need (`flutter SDK`, `Android cmdline-tools`,
> `platform-tools`, `platforms;android-34`, `build-tools;*`).

## SSH over Tailscale

Connect your Android device to the same tailnet and enter the server's
Tailscale IP or MagicDNS name, the server username, and the SSH port.

- **OpenSSH over Tailscale:** if built-in Tailscale SSH is disabled
  (`tailscale set --ssh=false`), use the port where OpenSSH is already
  listening and a password or private key accepted by that server. Tailscale
  carries the connection; OpenSSH handles authentication. You don't need to
  expose the port to the public internet.
- **Built-in Tailscale SSH:** use port 22 and leave both credential fields
  blank. Your tailnet SSH policy must allow your identity and the server
  username. If the policy requires check-mode approval, complete it in a
  compatible SSH client on the same device and try again. LittUP does not
  currently display the approval link, and policies that require approval
  for every connection are not supported by this workaround.

Before switching SSH servers on the same address and port, verify that you
have another way in. If LittUP warns about a changed host key, verify the
new fingerprint through a trusted channel before forgetting the old pin.
See the [Tailscale SSH documentation](https://tailscale.com/docs/features/tailscale-ssh).

## Tests

```sh
flutter test
```

## License

MIT — see [LICENSE](LICENSE). See [ARCHITECTURE.md](ARCHITECTURE.md) for
design notes.
