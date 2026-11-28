// Terminal rendering on top of package:xterm.
// - VT/xterm parser, SGR colors, scrollback
// - resize propagation to the SSH PTY channel
// - pinch/scroll gestures are wired in ui/terminal_screen.dart

class TerminalConfig {
  final String termType;
  final int scrollback;
  const TerminalConfig({this.termType = 'xterm-256color', this.scrollback = 5000});
}
