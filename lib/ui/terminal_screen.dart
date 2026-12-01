import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:xterm/xterm.dart';

import 'package:littup/herdr/herdr_service.dart';
import 'package:littup/terminal/terminal_config.dart';
import 'package:littup/theme/littup_themes.dart';
import 'package:littup/ui/widgets/cockpit.dart';

/// Terminal screen: compact AppBar + tab pills, bordered terminal,
/// keyboard row + toggleable chord grid. Swipe gestures unchanged.
class TerminalScreen extends StatefulWidget {
  final String title;
  final HerdrPrefix prefix;
  final LittupTheme theme;

  /// Runs the PTY command and returns a session-like bridge.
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

int? ctrlByteFor(String data) {
  if (data.length != 1) return null;
  final code = data.toLowerCase().codeUnits.first;
  if (code < 97 || code > 122) return null;
  return code & 0x1F;
}

class TerminalBridge {
  final void Function(List<int> bytes) write;
  final void Function(int width, int height)? resize;
  final Future<void> Function()? close;

  const TerminalBridge({required this.write, this.resize, this.close});
}

class _TerminalScreenState extends State<TerminalScreen> {
  static bool ctrlTransform(String data, bool armed) => armed && ctrlByteFor(data) != null;

  int ctrlByte(String data) => ctrlByteFor(data)!;
  late final Terminal _terminal =
      Terminal(maxLines: TerminalConfig().scrollback);
  TerminalBridge? _bridge;
  String? _error;
  bool _ready = false;
  double _scale = 1.0;
  double _baseScale = 1.0;
  int _retry = 0;
  bool _showChords = false;
  bool _ctrlArmed = false;
  bool _ctrlLocked = false;
  Timer? _repeatTimer;

  @override
  void initState() {
    super.initState();
    _terminal.onOutput = (String data) {
      if (ctrlTransform(data, _ctrlArmed && !_ctrlLocked)) {
        _bridge?.write([ctrlByte(data)]);
        setState(() => _ctrlArmed = false);
      } else {
        _bridge?.write(utf8.encode(data));
        if (_ctrlArmed && !_ctrlLocked) {
          setState(() => _ctrlArmed = false);
        }
      }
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
      if (_retry < 3) {
        _retry++;
        setState(() => _error = 'Reconnecting (attempt $_retry)...\n$e');
        await Future.delayed(_reconnectDelayFor(_retry));
        if (!mounted) return;
        return _open();
      }
      setState(() => _error = '$e');
    }
  }

  static Duration _reconnectDelayFor(int attempt) {
    final ms = (1 << attempt.clamp(0, 5)) * 1000;
    final capped = ms.clamp(1000, 30000);
    return Duration(milliseconds: capped + (attempt * 100 % 500));
  }

  List<int> get _p => widget.prefix.firstPrefixBytes;

  void _chord(List<int> follow) {
    HapticFeedback.selectionClick();
    _bridge?.write([..._p, ...follow]);
  }

  void _sendChord(List<int> bytes, String label) {
    _bridge?.write(bytes);
  }

  void _key(TerminalKey k) {
    HapticFeedback.selectionClick();
    _terminal.keyInput(k);
  }

  void _char(String ch) {
    HapticFeedback.selectionClick();
    _terminal.textInput(ch);
  }

  void _repeatStart(TerminalKey k) {
    _repeatTimer?.cancel();
    _repeatTimer = Timer(const Duration(milliseconds: 350), () {
      _repeatTimer = Timer.periodic(const Duration(milliseconds: 60), (_) => _key(k));
    });
  }

  void _repeatStop() {
    _repeatTimer?.cancel();
  }

  @override
  void dispose() {
    _repeatTimer?.cancel();
    _bridge?.close?.call();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.lc;
    if (_error != null && _ready) {
      return Scaffold(
        appBar: AppBar(title: Text(widget.title)),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: LittCard(
              borderColor: c.danger,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.error_outline, size: 18, color: c.danger),
                      const SizedBox(width: 8),
                      const Text('Sessão fechada', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(_error!, style: TextStyle(fontSize: 12, color: c.textDim)),
                  const SizedBox(height: 10),
                  SizedBox(
                    height: 44,
                    width: double.infinity,
                    child: OutlinedButton(onPressed: () => Navigator.maybePop(context), child: const Text('Voltar')),
                  ),
                ],
              ),
            ),
          ),
        ),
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
              Text(_error!, textAlign: TextAlign.center),
              const SizedBox(height: 12),
              SizedBox(
                height: 44,
                child: ElevatedButton(
                  onPressed: () {
                    setState(() {
                      _retry = 0;
                      _error = null;
                    });
                    _open();
                  },
                  child: const Text('Tentar de novo'),
                ),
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
      appBar: AppBar(
        leading: const BackButton(),
        title: Text(widget.title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
        actions: [
          PopupMenuButton<String>(
            itemBuilder: (context) => [
              const PopupMenuItem(value: 'dec', child: Text('A− (fonte menor)')),
              const PopupMenuItem(value: 'inc', child: Text('A+ (fonte maior)')),
            ],
            onSelected: (v) => setState(
              () => _scale = (v == 'inc' ? _scale + 0.2 : _scale - 0.2).clamp(0.6, 2.5),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            SizedBox(
              height: 44,
              child: ListView.builder(
                scrollDirection: Axis.horizontal,
                itemCount: 3,
                itemBuilder: (context, i) {
                  final active = i == 1;
                  return GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => setState(() {}),
                    child: Container(
                      margin: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      constraints: const BoxConstraints(minHeight: 44, minWidth: 44),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: active ? c.surfaceHigh : c.surface,
                        border: Border.all(color: active ? c.accent : c.border, width: 1),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        'aba ${i + 1}',
                        style: TextStyle(fontFamily: 'JetBrains Mono', fontSize: 12, color: active ? c.text : c.textDim),
                      ),
                    ),
                  );
                },
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Container(
                  decoration: BoxDecoration(
                    border: Border.all(color: c.border, width: 1),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onScaleStart: (_) => _baseScale = _scale,
                      onScaleUpdate: (d) => setState(
                        () => _scale = (_baseScale * d.scale).clamp(0.6, 2.5),
                      ),
                      onHorizontalDragEnd: (d) {
                        final v = d.primaryVelocity ?? 0;
                        if (v < -200) {
                          _chord([0x6E]);
                        } else if (v > 200) {
                          _chord([0x70]);
                        }
                      },
                      onVerticalDragEnd: (d) {
                        final v = d.primaryVelocity ?? 0;
                        if (v < -200) {
                          _chord([0x6A]);
                        } else if (v > 200) {
                          _chord([0x6B]);
                        }
                      },
                      child: Row(
                        children: [
                          Expanded(
                            child: TerminalView(
                              _terminal,
                              theme: widget.theme.toTerminal(),
                              textScaler: TextScaler.linear(_scale),
                            ),
                          ),
                          Container(
                            width: 14,
                            margin: const EdgeInsets.symmetric(horizontal: 2),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                for (var i = 0; i < 3; i++)
                                  Container(
                                    width: 3,
                                    height: 14,
                                    margin: const EdgeInsets.symmetric(horizontal: 1),
                                    decoration: BoxDecoration(color: c.textDim, borderRadius: BorderRadius.circular(2)),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            KeyRow(
              ctrlArmed: _ctrlArmed,
              ctrlLocked: _ctrlLocked,
              onKey: _key,
              onChar: _char,
              onCtrlTap: () {
                HapticFeedback.selectionClick();
                setState(() {
                  if (_ctrlLocked) {
                    _ctrlLocked = false;
                    _ctrlArmed = false;
                  } else {
                    _ctrlArmed = !_ctrlArmed;
                  }
                });
              },
              onCtrlDoubleTap: () => setState(() => _ctrlLocked = !_ctrlLocked),
              onRepeatStart: _repeatStart,
              onRepeatStop: _repeatStop,
            ),
            SizedBox(
              height: 48,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                children: [
                  _KeyButton(label: 'esc', onTap: () => _bridge?.write([0x1B])),
                  _KeyButton(label: 'tab', onTap: () => _bridge?.write([0x09])),
                  _KeyButton(label: 'ctrl', onTap: () => _bridge?.write([0x02])),
                  _KeyButton(label: '↑', onTap: () => _bridge?.write([0x1B, 0x5B, 0x41])),
                  _KeyButton(label: '↓', onTap: () => _bridge?.write([0x1B, 0x5B, 0x42])),
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      setState(() => _showChords = !_showChords);
                    },
                    child: Container(
                      margin: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      constraints: const BoxConstraints(minHeight: 40, minWidth: 44),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: c.accent,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text('⌃B', style: TextStyle(fontFamily: 'JetBrains Mono', fontSize: 13, fontWeight: FontWeight.w700, color: c.onAccent)),
                    ),
                  ),
                ],
              ),
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 180),
              alignment: Alignment.topCenter,
              child: _showChords
                  ? Padding(
                      padding: const EdgeInsets.all(8),
                      child: GridView.count(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        crossAxisCount: 4,
                        crossAxisSpacing: 8,
                        mainAxisSpacing: 8,
                        childAspectRatio: 1.0,
                        mainAxisExtent: 64,
                        children: [
                          ChordKey(keyChar: 'c', label: 'nova aba', onTap: () => _chord([0x63])),
                          ChordKey(keyChar: 'w', label: 'workspaces', onTap: () => _chord([0x77])),
                          ChordKey(keyChar: 'g', label: 'ir para', onTap: () => _chord([0x67])),
                          ChordKey(keyChar: 'z', label: 'zoom', onTap: () => _chord([0x7A])),
                          ChordKey(keyChar: 'n', label: 'próxima', onTap: () => _chord([0x6E])),
                          ChordKey(keyChar: 'p', label: 'anterior', onTap: () => _chord([0x70])),
                          ChordKey(keyChar: 'x', label: 'fechar', danger: true, onTap: () => _chord([0x78])),
                          ChordKey(keyChar: 'q', label: 'detach', onTap: () => _chord([0x71])),
                        ],
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
            SizedBox(
              height: 40,
              child: ListView.builder(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                itemCount: 9,
                itemBuilder: (context, i) {
                  final n = i + 1;
                  return GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      _sendChord([..._p, 0x30 + n], 'Tab $n');
                    },
                    child: Container(
                      width: 44,
                      height: 36,
                      margin: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: c.surfaceHigh,
                        border: Border.all(color: c.border, width: 1),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text('$n', style: TextStyle(fontFamily: 'JetBrains Mono', fontSize: 12, color: c.text)),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _KeyButton extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  const _KeyButton({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = context.lc;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        constraints: const BoxConstraints(minHeight: 40, minWidth: 44),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: c.surfaceHigh,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: c.border, width: 1),
        ),
        child: Text(label, style: TextStyle(fontFamily: 'JetBrains Mono', fontSize: 12, color: c.text)),
      ),
    );
  }
}
