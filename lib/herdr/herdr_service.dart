// Herdr integration via SSH exec + PTY attach.
//
// Detection (non-interactive, no PTY, timeout 10s):
//   herdr session list --json
// Schema: {"sessions":[{name,default,running,session_dir,socket_path}]}
//
// Attach (interactive PTY):
//   herdr session attach <name>   (named)
//   herdr                         (default session)

class HerdrSessionInfo {
  final String name;
  final bool isDefault;
  final bool running;
  final String? sessionDir;
  final String? socketPath;
  const HerdrSessionInfo({
    required this.name,
    required this.isDefault,
    required this.running,
    this.sessionDir,
    this.socketPath,
  });
}

class HerdrPrefix {
  // Reads ~/.config/herdr/config.toml: [keys] prefix = "ctrl+b"
  // or prefix = ["ctrl+space", "ctrl+s"]. Single string cannot
  // represent this; model as list of byte sequences.
  final List<String> prefixes;
  const HerdrPrefix({this.prefixes = const ['ctrl+b']});
}

class HerdrShortcuts {
  // Only Herdr-indexed jumps 1..9 exist (switch_tab=prefix+1..9).
  // Tabs 10-20 must go through prefix+g goto picker.
  static const Map<String, String> defaults = {
    'newTab': 'C-b c',
    'nextTab': 'C-b n',
    'prevTab': 'C-b p',
    'workspaceNav': 'C-b w',
    'goto': 'C-b g',
    'zoom': 'C-b z',
    'killPane': 'C-b x',
    'detach': 'C-b q',
  };
}
