# littup — Architecture

Flutter/Android-only client inspired by Moshi + Herdr. MIT license.

## Reference behavior (Moshi docs, herdr.dev)

- Herdr is an agent-aware multiplexer: persistent named sessions
  (`herdr session attach <name>`), each with workspaces / tabs / panes.
- Agents show state: blocked / working / done.
- Prefix: `Ctrl-B` (default, tmux-compatible). Configurable in
  `~/.config/herdr/config.toml` on the host (`[keys] prefix = "ctrl+b"`,
  may be an array `prefix = ["ctrl+space","ctrl+s"]`); mobile Settings
  mirrors it. Single-string model is insufficient; parse to byte
  sequences (0x02 + key) with multi-prefix support.
- Keyboard for mobile: `C-b c` new tab, `C-b n/p` next/prev tab,
  `C-b w` workspace nav, `C-b g` goto, `C-b z` zoom, `C-b x` kill,
  `C-b q` detach.
- Gestures: swipe = tab, two-finger swipe = pane, two-finger vertical
  swipe = workspace (implements `prefix+w` -> navigate -> confirm;
  Herdr has no native next-workspace key), pinch = zoom pane
  (Moshi generic pinch = font size conflicts; per-context: in Herdr,
  pinch zooms pane; elsewhere pinch scales font).
- Detection over SSH (non-interactive exec, no PTY, timeout 10s):
  `herdr session list --json` -> `{sessions:[{name,default,running,
  session_dir,socket_path}]}`, show only running servers. Malformed/
  empty output and missing binary are explicit error states. Non-login
  SSH PATH often misses `~/.local/bin/herdr`; probe fallback paths.
  Attached PTY: `herdr session attach <name>` (named) or `herdr`
  (default). Session name MUST be allowlisted against detection
  results (case-sensitive); never interpolate raw user input into
  shell (command-injection risk) — exec without shell concatenation.
- Hooks (descoped in MVP): Moshi's host daemon + push cannot be
  replicated SSH-only; inbox/agent-state sidebar is foreground-only
  (poll via SSH exec while connected). Background push is post-MVP
  (webhook + local notification). Deep link grammar:
  `littup://herdr?workspace=<id>[&session=<name>]` (omitted session =
  default; prefers active card on workspace, else most-recent card for
  that server session; bound to saved host; validates params; never
  opens a new session or auto-uses credentials).

## Transport — SSH + Tailscale

- SSH is the only transport. Tailscale is just SSH to a tailnet IP/MagicDNS.
- Library: `dartssh2` (pure Dart). PTY `xterm-256color`.
- Auth: key auth first (identity file on device), password fallback.
- Host key verification: pin `{host:port, keyType, SHA256 fingerprint}`
  in integrity-protected storage (flutter_secure_storage / Android
  Keystore); on mismatch abort before `identities`/`onPasswordRequest`.
  No `disableHostkeyVerification` escape hatch. TOFU on first connect,
  prompt on change. dartssh2 accepts all keys when `onVerifyHostKey`
  is null — treat as MITM risk if left unset.
- Keepalive + reconnect with backoff; PTY resize propagation.
- Never embed credentials in source; keys live in app-private storage.
- No relay server in MVP — direct device ↔ host.

## Layers

```
lib/
  main.dart            — app entry, theme, routing
  ssh/ssh_connection.dart    — dartssh2 client, PTY channel, keepalive
  herdr/herdr_service.dart   — detection, session list, prefix, shortcuts
  herdr/hooks.dart           — (planned) inbox events, deep links
  terminal/terminal_config.dart — xterm config, scrollback, colors
  ui/session_picker.dart     — Herdr/Shell tabs, running sessions
  ui/terminal_screen.dart    — terminal + shortcut panel + gestures
  ui/settings.dart           — prefix, tab selector visibility, gestures
  ui/settings_sheet.dart     — update switch and manual check
  ui/update_dialog.dart      — update offer, download, install prompts
  update/                    — release check (GitHub API, host allowlist),
                               SHA-256 download, changelog cleanup, state
                               machine; ApkInstaller channel to the Kotlin
                               PackageInstaller (verifies signature/versionCode)
```

## Security & privacy (ISO/IEC 27001 alignment)

- A.8.5 secure auth: SSH key auth, host-key verification. Self-update: the
  APK must carry the installed app's package, a higher `versionCode`, the
  expected `versionName` and a signing certificate in the lineage of the
  installed one (checked in Kotlin, and again by Android).
- A.8.12 data-leak prevention: no key/password logging, no secrets in logs.
  The update check sends no identifier; GitHub sees the IP address and the
  `littup` User-Agent, which the privacy policy states.
- A.8.15/A.8.16 logging: connection metadata only (host, time, result).
  Updates log only stage, error code, version and time (never URLs); the
  settings show when the last check completed.
- A.8.24 crypto: SSH over TLS-free transport, no custom crypto. Update
  traffic uses TLS with default validation, a host allowlist per phase and
  the SHA-256 that GitHub publishes for the asset.
- A.8.32 change control: this doc + commit trail. A release is staged as a
  draft, reviewed and then published; tag and assets are immutable once
  published.
- Accepted update risks: the digest comes from the same origin as the APK, so
  it proves integrity, not authenticity (the signature does); a compromised
  GitHub account could hide a newer version or show a false changelog (plain
  text, no links); a compromised signing key is outside the app's reach.
- Secrets never in repo, never in chat transcript.

## MVP scope (this project)

1. SSH+Tailscale connect + host picker.
2. Herdr detection + session picker.
3. Terminal (xterm) + attach + resize.
4. Shortcut panel (`Ctrl-B` chords) + tab quick-access 1–9 only
   (Herdr only defines prefix+1..9; tabs 10-20 via prefix+g goto picker).
5. Gestures (swipe/tab, pane, workspace via prefix+w sequence, pinch zoom).
6. Hooks (foreground-only poll) + agent-state sidebar + `littup://` deep links.
   Background push post-MVP.
7. Settings: Herdr prefix, hide tab selector, gesture remap.

Out of scope: iOS, Chat View (Claude/Codex), file browser, relay server,
FCM push (later: use webhook → local notification instead).

## Disk constraint (host dev machine)

- Dev disk ~9.5 GB free: avoid full Android Studio bundle.
- Required installs (ask user before each): Flutter SDK (~1.5 GB),
  Android cmdline-tools + platform-tools + platform + build-tools.
- `flutter create . --platforms=android` generates `android/` locally;
  it is not committed as source until it builds.

## Herdr workspace/agent state (investigation, 2026-11-30)

Evidence collected on the host (Herdr 0.9.5, `herdr` CLI):

Commands (exact):

```
herdr --help
herdr session list --json
herdr workspace list
herdr tab list
herdr agent list
herdr api snapshot
```

Real sessions output (`herdr session list --json`):

```json
{"sessions":[{"default":true,"name":"default","running":true,"session_dir":"/home/user/.config/herdr","socket_path":"/home/user/.config/herdr/herdr.sock"}]}
```

Real workspace output (`herdr workspace list` — JSON on stdout):

```json
{"id":"cli:workspace:list","result":{"type":"workspace_list","workspaces":[
{"active_tab_id":"wD:t1","agent_status":"working","focused":true,"label":"example-app","number":5,"pane_count":1,"tab_count":1,"workspace_id":"wD"},
{"active_tab_id":"wF:t1","agent_status":"idle","focused":false,"label":"example-project","number":1,"pane_count":1,"tab_count":1,"workspace_id":"wF"}
]}}
```

`herdr tab list` and `herdr agent list` expose the same per-pane state.
`herdr api snapshot` returns agents + tabs + workspaces in one payload.
Agents states (herdr.dev agents docs): `idle`, `working`, `blocked`.
`idle` maps to timer "done" in the UI; `unknown` covers anything else.

Result: case C.2 — real data exists via the socket API
(`herdr workspace list` over SSH exec, no shell interpolation needed).
`listWorkspaces()` parses `result.workspaces[]` (blocked first).
