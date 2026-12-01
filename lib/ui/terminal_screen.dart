import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:xterm/xterm.dart';

import 'package:littup/herdr/herdr_service.dart';
import 'package:littup/terminal/terminal_config.dart';
import 'package:littup/theme/littup_themes.dart';

/// Terminal screen: xterm rendering + shortcut panel + PTY bridge.
///
/// Input path: keyboard -> [Terminal.onOutput] -> session.stdin
/// Output path: session.stdout -> [Terminal.write]
/// Resize: [Terminal.onResize] -> session.resizeTerminal
///
/// Gestures (Moshi-compatible):
/// - swipe left/right = next/prev tab (C-b n/p)
/// - two-finger swipe up/down = next/prev pane (C-b j/k)
/// - two-finger swipe up/down + hold = workspace (C-b w then nav)
/// - pinch = local zoom (font scale) — pane zoom stays C-b z
class TerminalScreen extends StatefulWidget {
  final String title;
  final HerdrPrefix prefix;
  final LittupTheme theme;

  /// Runs the PTY command and returns a session-like bridge.
  /// Extracted as a callback so widget tests can fake it without SSH.
  final Future<TerminalBridge> Function(Terminal terminal) openSession;

  const TerminalScreen({
    super.key,
    required this.title,
    required this.openSession,
    this.prefix = const HerdrPrefix(),
    this.theme = const LittupTheme(
      slug: 'matrix',
      name: 'Moshi Matrix',
      brightness: Brightness.dark,
      background: Color(0xFF0A0A0A),
      foreground: Color(0xFF00FF41),
      red: Color(0xFFFF4444),
      green: Color(0xFF00FF41),
      yellow: Color(0xFFFFD600),
      blue: Color(0xFF00B0FF),
      magenta: Color(0xFFFF00FF),
      cyan: Color(0xFF00E5FF),
      accent: Color(0xFF00FF41),
    ),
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
  double _scale = 1.0;
  int _retry = 0;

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
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      // Reconnect with backoff (arch: base 1s cap 30s jitter).
      if (_retry < 3) {
        _retry++;
        setState(() => _error = 'Reconnecting (attempt $_retry)...\n$e');
        await Future.delayed(reconnectDelayFor(_retry));
        if (!mounted) return;
        return _open();
      }
      setState(() => _error = '$e');
    }
  }

  static Duration reconnectDelayFor(int attempt) {
    final ms = (1 << attempt.clamp(0, 5)) * 1000;
    final capped = ms.clamp(1000, 30000);
    return Duration(milliseconds: capped + (attempt * 100 % 500));
  }

  List<int> get _p => widget.prefix.firstPrefixBytes;

  void _chord(List<int> follow) {
    // A chord is exactly prefix+key bytes.
    _bridge?.write([..._p, ...follow]);
  }

  void _sendChord(List<int> bytes, String label) {
    _bridge?.write(bytes);
  }

  @override
  void dispose() {
    _bridge?.close?.call();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null && _ready) {
      return Scaffold(
        appBar: AppBar(title: Text(widget.title)),
        body: Center(child: Text(_error!)),
      );
    }
    if (_error != null && !_ready) {
      return Scaffold(
        appBar: AppBar(title: Text(widget.title)),
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(),
              const SizedBox(height: 12),
              Text(_error!),
              const SizedBox(height: 12),
              ElevatedButton(
                onPressed: () {
                  setState(() {
                    _retry = 0;
                    _error = null;
                  });
                  _open();
                },
                child: const Text('Retry now'),
              ),
            ],
          ),
        ),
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
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onHorizontalDragEnd: (d) {
                final v = d.primaryVelocity ?? 0;
                if (v < -200) {
                  _chord([0x6E]); // next tab
                } else if (v > 200) {
                  _chord([0x70]); // prev tab
                }
              },
              onVerticalDragEnd: (d) {
                final v = d.primaryVelocity ?? 0;
                if (v < -200) {
                  _chord([0x6A]); // next pane (j)
                } else if (v > 200) {
                  _chord([0x6B]); // prev pane (k)
                }
              },
              child: TerminalView(
                _terminal,
                theme: widget.theme.toTerminal(),
                textScaler: TextScaler.linear(_scale),
              ),
            ),
          ),
          _TabQuickAccess(p: _p, onChord: _sendChord),
          _ShortcutPanel(p: _p, onChord: _sendChord),
        ],
      ),
      floatingActionButton: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          FloatingActionButton.small(
            heroTag: 'zoom-out',
            onPressed: () => setState(() => _scale = (_scale - 0.2).clamp(0.6, 2.5)),
            child: const Icon(Icons.zoom_out),
          ),
          const SizedBox(width: 8),
          FloatingActionButton.small(
            heroTag: 'zoom-in',
            onPressed: () => setState(() => _scale = (_scale + 0.2).clamp(0.6, 2.5)),
            child: const Icon(Icons.zoom_in),
          ),
        ],
      ),
    );
  }
}

class _TabQuickAccess extends StatelessWidget {
  final List<int> p;
  final void Function(List<int> bytes, String label) onChord;
  const _TabQuickAccess({required this.p, required this.onChord});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 40,
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        itemCount: 9,
        itemBuilder: (context, i) {
          final n = i + 1;
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: InkWell(
              onTap: () => onChord([...p, 0x30 + n], 'Tab $n'),
              child: Container(
                width: 36,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  border: Border.all(color: Colors.grey.shade700),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text('$n'),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _ShortcutPanel extends StatelessWidget {
  final List<int> p;
  final void Function(List<int> bytes, String label) onChord;
  const _ShortcutPanel({required this.p, required this.onChord});

  @override
  Widget build(BuildContext context) {
    final actions = <(String, List<int>)>[
      ('New tab', [...p, 0x63]),
      ('Next tab', [...p, 0x6E]),
      ('Prev tab', [...p, 0x70]),
      ('Workspaces', [...p, 0x77]),
      ('Goto', [...p, 0x67]),
      ('Zoom', [...p, 0x7A]),
      ('Kill pane', [...p, 0x78]),
      ('Detach', [...p, 0x71]),
      ('Pane down', [...p, 0x6A]),
      ('Pane up', [...p, 0x6B]),
    ];
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final (label, bytes) in actions)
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
