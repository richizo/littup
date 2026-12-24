import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:xterm/xterm.dart';

import 'package:littup/l10n/l10n.dart';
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

  final String Function(Object error)? describeError;

  /// Errors for which automatic retries stop.
  final bool Function(Object error)? isFatal;

  const TerminalScreen({
    super.key,
    required this.title,
    required this.openSession,
    this.describeError,
    this.isFatal,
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

class CtrlResult {
  final List<int> bytes;
  final bool armed;
  const CtrlResult(this.bytes, this.armed);
}

CtrlResult applyCtrl(String data, {required bool armed, required bool locked}) {
  final byte = ctrlByteFor(data);
  if (byte != null) {
    if (armed && !locked) {
      return CtrlResult([byte], false);
    }
    if (locked) {
      return CtrlResult([byte], false);
    }
  }
  if (armed && !locked) {
    return CtrlResult(utf8.encode(data), false);
  }
  return CtrlResult(utf8.encode(data), armed);
}

/// xterm 4.0.0 reports wheel buttons as 68-71, which applications read as
/// Shift+wheel and ignore. The standard codes are 64-67.
class WheelFixMouseHandler implements TerminalMouseHandler {
  const WheelFixMouseHandler();

  @override
  String? call(TerminalMouseEvent event) {
    final report = defaultMouseHandler(event);
    // The id check keeps this inert if a later xterm sends 64-67 itself.
    if (report == null || !event.button.isWheel || event.button.id < 68) {
      return report;
    }
    final wrong = event.button.id;
    final right = wrong - 4;
    return switch (event.state.mouseReportMode) {
      MouseReportMode.sgr => report.replaceFirst('<$wrong;', '<$right;'),
      MouseReportMode.urxvt =>
        report.replaceFirst('[${32 + wrong};', '[${32 + right};'),
      MouseReportMode.normal || MouseReportMode.utf => report.replaceFirst(
          '[M${String.fromCharCode(32 + wrong)}',
          '[M${String.fromCharCode(32 + right)}',
        ),
    };
  }
}

class TerminalBridge {
  final void Function(List<int> bytes) write;
  final void Function(int width, int height)? resize;
  final Future<void> Function()? close;

  /// Completes when the session ends: true if the connection was lost, false
  /// if the remote command exited.
  final Future<bool>? lost;

  const TerminalBridge({
    required this.write,
    this.resize,
    this.close,
    this.lost,
  });
}

class _TerminalScreenState extends State<TerminalScreen> {
  late final Terminal _terminal = Terminal(
    maxLines: const TerminalConfig().scrollback,
    mouseHandler: const WheelFixMouseHandler(),
  );
  TerminalBridge? _bridge;
  String? _error;
  bool _reconnecting = false;
  bool _ready = false;
  bool _ended = false;
  bool _opening = false;
  // Bounds automatic reopening of sessions that drop right after opening.
  int _drops = 0;
  final Stopwatch _uptime = Stopwatch();
  double _scale = 1.0;
  double _baseScale = 1.0;
  int _retry = 0;
  bool _showChords = false;
  bool _pinchSeen = false;
  bool _ctrlArmed = false;
  bool _ctrlLocked = false;
  Timer? _repeatTimer;
  Timer? _reopenTimer;

  @override
  void initState() {
    super.initState();
    _terminal.onOutput = (String data) {
      final result = applyCtrl(data, armed: _ctrlArmed, locked: _ctrlLocked);
      _bridge?.write(result.bytes);
      if (result.armed != _ctrlArmed) {
        setState(() => _ctrlArmed = result.armed);
      }
    };
    _terminal.onResize = (int w, int h, int pw, int ph) {
      _bridge?.resize?.call(w, h);
    };
    _open();
  }

  Future<void> _open() async {
    if (_opening) return;
    _opening = true;
    try {
      await _openWithRetry();
    } finally {
      _opening = false;
      // The retry button depends on this flag.
      if (mounted) setState(() {});
    }
  }

  Future<void> _openWithRetry() async {
    while (mounted) {
      try {
        final bridge = await widget.openSession(_terminal);
        if (!mounted) {
          await bridge.close?.call();
          return;
        }
        _uptime
          ..reset()
          ..start();
        setState(() {
          _bridge = bridge;
          _ready = true;
          _ended = false;
          _reconnecting = false;
          _error = null;
          _retry = 0;
        });
        bridge.lost?.then((lost) => _onSessionEnd(bridge, lost));
        return;
      } catch (e) {
        if (!mounted) return;
        final retry = _retry < 3 && !(widget.isFatal?.call(e) ?? false);
        if (retry) _retry++;
        setState(() {
          _reconnecting = retry;
          _error = widget.describeError?.call(e) ?? '$e';
        });
        if (!retry) return;
        await Future<void>.delayed(_reconnectDelayFor(_retry));
      }
    }
  }

  void _onSessionEnd(TerminalBridge bridge, bool lost) {
    if (!mounted || !identical(bridge, _bridge)) return;
    _bridge = null;
    bridge.close?.call();
    if (_uptime.elapsed > const Duration(seconds: 30)) _drops = 0;
    if (lost && _drops < 3) {
      _drops++;
      setState(() {
        _ready = false;
        _reconnecting = true;
        _retry = 1;
        _error = '';
      });
      _reopenTimer = Timer(_reconnectDelayFor(1), _open);
    } else {
      setState(() => _ended = true);
    }
  }

  void _reopen() {
    _reopenTimer?.cancel();
    _drops = 0;
    setState(() {
      _retry = 0;
      _ready = false;
      _ended = false;
      _error = null;
    });
    _open();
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
    _reopenTimer?.cancel();
    _bridge?.close?.call();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.lc;
    if (_error != null && !_ready) {
      return Scaffold(
        appBar: AppBar(title: Text(widget.title)),
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(),
              const SizedBox(height: 12),
              Text(
                _reconnecting
                    ? '${context.l10n.reconnecting(_retry)}\n$_error'.trim()
                    : _error!,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 12),
              SizedBox(
                height: 44,
                child: ElevatedButton(
                  onPressed: _opening ? null : _reopen,
                  child: Text(context.l10n.tryAgain),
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
              PopupMenuItem(value: 'dec', child: Text(context.l10n.smallerFont)),
              PopupMenuItem(value: 'inc', child: Text(context.l10n.largerFont)),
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
            if (_ended)
              MaterialBanner(
                leading: Icon(Icons.error_outline, color: c.danger),
                content: Text(context.l10n.sessionClosed),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.maybePop(context),
                    child: Text(context.l10n.back),
                  ),
                  TextButton(
                    onPressed: _reopen,
                    child: Text(context.l10n.reconnect),
                  ),
                ],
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
                      onScaleUpdate: (d) {
                        if (d.pointerCount >= 2) {
                          _pinchSeen = true;
                          setState(() => _scale = (_baseScale * d.scale).clamp(0.6, 2.5));
                        }
                      },
                      onScaleEnd: (d) {
                        if (_pinchSeen) {
                          _pinchSeen = false;
                          return;
                        }
                        final v = d.velocity.pixelsPerSecond;
                        if (v.dx.abs() > v.dy.abs() && v.dx.abs() > 200) {
                          _chord(v.dx < 0 ? [0x6E] : [0x70]);
                        } else if (v.dy.abs() > 200) {
                          _chord(v.dy < 0 ? [0x6A] : [0x6B]);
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

                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Row(
              children: [
                Expanded(
                  child: KeyRow(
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
                ),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    HapticFeedback.selectionClick();
                    setState(() => _showChords = !_showChords);
                  },
                  child: Container(
                    margin: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    constraints: const BoxConstraints(minHeight: 36, minWidth: 44),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(color: c.accent, borderRadius: BorderRadius.circular(10)),
                    child: Text('⌃B', style: TextStyle(fontFamily: 'JetBrains Mono', fontSize: 13, fontWeight: FontWeight.w700, color: c.onAccent)),
                  ),
                ),
              ],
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
                          ChordKey(keyChar: 'c', label: context.l10n.chordNewTab, onTap: () => _chord([0x63])),
                          ChordKey(keyChar: 'w', label: 'workspaces', onTap: () => _chord([0x77])),
                          ChordKey(keyChar: 'g', label: context.l10n.chordGoTo, onTap: () => _chord([0x67])),
                          ChordKey(keyChar: 'z', label: 'zoom', onTap: () => _chord([0x7A])),
                          ChordKey(keyChar: 'n', label: context.l10n.chordNext, onTap: () => _chord([0x6E])),
                          ChordKey(keyChar: 'p', label: context.l10n.chordPrevious, onTap: () => _chord([0x70])),
                          ChordKey(keyChar: 'x', label: context.l10n.chordClose, danger: true, onTap: () => _chord([0x78])),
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
