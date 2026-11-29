import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:xterm/xterm.dart';

import 'package:littup/terminal/terminal_config.dart';

/// Terminal screen: xterm rendering + shortcut panel + PTY bridge.
///
/// Input path: keyboard -> [Terminal.onOutput] -> session.stdin
/// Output path: session.stdout -> [Terminal.write]
/// Resize: [Terminal.onResize] -> session.resizeTerminal
class TerminalScreen extends StatefulWidget {
  final String title;

  /// Runs the PTY command and returns a session-like bridge.
  /// Extracted as a callback so widget tests can fake it without SSH.
  final Future<TerminalBridge> Function(Terminal terminal) openSession;

  const TerminalScreen({
    super.key,
    required this.title,
    required this.openSession,
  });

  @override
  State<TerminalScreen> createState() => _TerminalScreenState();
}

class TerminalBridge {
  final void Function(List<int> bytes) write;
  final void Function(int width, int height)? resize;
  final Future<void> Function()? close;

  const TerminalBridge({required this.write, this.resize, this.close});
}

class _TerminalScreenState extends State<TerminalScreen> {
  late final Terminal _terminal =
      Terminal(maxLines: TerminalConfig().scrollback);
  TerminalBridge? _bridge;
  String? _error;
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    _terminal.onOutput = (String data) {
      _bridge?.write(utf8.encode(data));
    };
    _terminal.onResize = (int w, int h, int pw, int ph) {
      _bridge?.resize?.call(w, h);
    };
    _open();
  }

  Future<void> _open() async {
    try {
      final bridge = await widget.openSession(_terminal);
      if (!mounted) {
        await bridge.close?.call();
        return;
      }
      setState(() {
        _bridge = bridge;
        _ready = true;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = '$e');
    }
  }

  void _sendChord(List<int> bytes, String label) {
    // A chord is exactly prefix+key bytes; writing CR into the local
    // emulator would corrupt the TUI and send nothing to the host.
    _bridge?.write(bytes);
  }

  @override
  void dispose() {
    _bridge?.close?.call();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return Scaffold(
        appBar: AppBar(title: Text(widget.title)),
        body: Center(child: Text('Failed to open session:\n$_error')),
      );
    }
    if (!_ready) {
      return Scaffold(
        appBar: AppBar(title: Text(widget.title)),
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: Column(
        children: [
          Expanded(child: TerminalView(_terminal)),
          _ShortcutPanel(onChord: _sendChord),
        ],
      ),
    );
  }
}

class _ShortcutPanel extends StatelessWidget {
  final void Function(List<int> bytes, String label) onChord;
  const _ShortcutPanel({required this.onChord});

  // Ctrl-B (0x02) + follow key, matching Herdr defaults.
  static const _actions = <(String, List<int>)>[
    ('New tab', [0x02, 0x63]),
    ('Next tab', [0x02, 0x6E]),
    ('Prev tab', [0x02, 0x70]),
    ('Workspaces', [0x02, 0x77]),
    ('Goto', [0x02, 0x67]),
    ('Zoom', [0x02, 0x7A]),
    ('Kill pane', [0x02, 0x78]),
    ('Detach', [0x02, 0x71]),
  ];

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final (label, bytes) in _actions)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: OutlinedButton(
                onPressed: () => onChord(bytes, label),
                child: Text(label),
              ),
            ),
        ],
      ),
    );
  }
}
