import 'package:material_ui/material_ui.dart';
import 'package:xterm/xterm.dart';

import 'package:littup/theme/littup_themes.dart';

enum AgentState { blocked, working, done, offline, online }

/// 8px state dot. Warn/info pulse unless animations are disabled.
class StatusLed extends StatefulWidget {
  final AgentState state;
  const StatusLed({super.key, required this.state});

  @override
  State<StatusLed> createState() => _StatusLedState();
}

class _StatusLedState extends State<StatusLed> with TickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    final pulses = widget.state == AgentState.blocked || widget.state == AgentState.working;
    _ctrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400));
    if (pulses) _ctrl.repeat(reverse: true);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Color _color(LittupColors c) {
    switch (widget.state) {
      case AgentState.blocked:
        return c.warn;
      case AgentState.working:
        return c.info;
      case AgentState.done:
        return c.ok;
      case AgentState.online:
        return c.accent;
      case AgentState.offline:
        return c.textDim;
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.lc;
    final pulses = widget.state == AgentState.blocked || widget.state == AgentState.working;
    Widget dot = Container(
      width: 8,
      height: 8,
      decoration: BoxDecoration(color: _color(c), shape: BoxShape.circle),
    );
    if (pulses && !MediaQuery.of(context).disableAnimations) {
      dot = AnimatedBuilder(
        animation: _ctrl,
        builder: (context, child) {
          final s = 0.7 + 0.5 * _ctrl.value;
          return Opacity(opacity: s.clamp(0.5, 1.0), child: child!);
        },
        child: dot,
      );
    }
    return SizedBox(width: 24, height: 44, child: Center(child: dot));
  }
}

/// Dense cockpit card: surface, 1px border, radius 16.
class LittCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? borderColor;
  const LittCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(14),
    this.borderColor,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.lc;
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: c.surface,
        border: Border.all(color: borderColor ?? c.border, width: 1),
        borderRadius: BorderRadius.circular(16),
      ),
      child: child,
    );
  }
}

/// Host row: LED, name, mono latency, mono address, tags.
class HostCard extends StatelessWidget {
  final String name;
  final AgentState state;
  final String latency;
  final String address;
  final List<String> tags;
  final bool selected;
  final VoidCallback? onTap;

  const HostCard({
    super.key,
    required this.name,
    required this.state,
    required this.latency,
    required this.address,
    required this.tags,
    this.selected = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.lc;
    final box = Opacity(
      opacity: state == AgentState.offline ? 0.55 : 1.0,
      child: Container(
        constraints: const BoxConstraints(minHeight: 44),
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? c.accent.withValues(alpha: 0.07) : c.surface,
          border: Border.all(
            color: selected ? c.accent.withValues(alpha: 0.6) : c.border,
            width: 1,
          ),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                StatusLed(state: state),
                Expanded(
                  child: Text(
                    name,
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  latency,
                  style: TextStyle(fontFamily: 'JetBrains Mono', fontSize: 10.5, color: c.textDim),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.only(left: 24),
              child: Text(
                address,
                style: TextStyle(fontFamily: 'JetBrains Mono', fontSize: 10.5, color: c.textDim),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.only(left: 24),
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final t in tags)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: c.surfaceHigh,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(t, style: TextStyle(fontSize: 9, color: c.textDim)),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    if (onTap == null) return box;
    return GestureDetector(onTap: onTap, behavior: HitTestBehavior.opaque, child: box);
  }
}

/// Big mono counter with LED + label. Blocked variant uses warn border.
class StatCounter extends StatelessWidget {
  final int count;
  final String label;
  final AgentState state;

  const StatCounter({
    super.key,
    required this.count,
    required this.label,
    required this.state,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.lc;
    final blocked = state == AgentState.blocked;
    return LittCard(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      borderColor: blocked ? c.warn : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              StatusLed(state: state),
              Text(
                '$count',
                style: const TextStyle(fontFamily: 'JetBrains Mono', fontSize: 20, fontWeight: FontWeight.w700),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(label, style: TextStyle(fontSize: 10.5, color: c.textDim)),
        ],
      ),
    );
  }
}

/// 2-option segmented control (surface, selected surfaceHigh, r12).
class Segmented extends StatelessWidget {
  final List<String> options;
  final int selected;
  final ValueChanged<int> onSelected;

  const Segmented({
    super.key,
    required this.options,
    required this.selected,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.lc;
    return Container(
      height: 44,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(12)),
      child: Row(
        children: [
          for (var i = 0; i < options.length; i++)
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => onSelected(i),
                child: Container(
                  alignment: Alignment.center,
                  constraints: const BoxConstraints(minHeight: 44 - 8),
                  decoration: BoxDecoration(
                    color: i == selected ? c.surfaceHigh : c.surface,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    options[i],
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: i == selected ? FontWeight.w600 : FontWeight.w500,
                      color: c.text,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Chord key: accent mono letter + dim label, r10, surfaceHigh bg.
class ChordKey extends StatelessWidget {
  final String keyChar;
  final String label;
  final bool danger;
  final VoidCallback onTap;

  const ChordKey({
    super.key,
    required this.keyChar,
    required this.label,
    this.danger = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.lc;
    final color = danger ? c.danger : null;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 44),
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
        decoration: BoxDecoration(
          color: c.surfaceHigh,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: c.border, width: 1),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              keyChar,
              style: TextStyle(
                fontFamily: 'JetBrains Mono',
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: color ?? c.accent,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              style: TextStyle(fontSize: 9, color: c.textDim),
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }
}

/// Horizontal key row above the ⌃B button: esc, tab, sticky ctrl,
/// arrows and hard-to-type symbols. Height 36, scrolls horizontally.
class KeyRow extends StatelessWidget {
  final bool ctrlArmed;
  final bool ctrlLocked;
  final void Function(TerminalKey key) onKey;
  final void Function(String ch) onChar;
  final VoidCallback onCtrlTap;
  final VoidCallback onCtrlDoubleTap;
  final void Function(TerminalKey key) onRepeatStart;
  final VoidCallback onRepeatStop;

  const KeyRow({
    super.key,
    required this.ctrlArmed,
    required this.ctrlLocked,
    required this.onKey,
    required this.onChar,
    required this.onCtrlTap,
    required this.onCtrlDoubleTap,
    required this.onRepeatStart,
    required this.onRepeatStop,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.lc;
    Widget key(String label, VoidCallback onTap) => GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Container(
            height: 36,
            constraints: const BoxConstraints(minHeight: 36, minWidth: 44),
            margin: const EdgeInsets.only(right: 6),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: c.surfaceHigh,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: c.border, width: 1),
            ),
            child: Text(label, style: TextStyle(fontFamily: 'JetBrains Mono', fontSize: 12, color: c.text)),
          ),
        );
    Widget repeatKey(String label, TerminalKey k) => GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => onKey(k),
          onLongPressStart: (_) => onRepeatStart(k),
          onLongPressEnd: (_) => onRepeatStop(),
          child: Container(
            height: 36,
            constraints: const BoxConstraints(minHeight: 36, minWidth: 44),
            margin: const EdgeInsets.only(right: 6),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: c.surfaceHigh,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: c.border, width: 1),
            ),
            child: Text(label, style: TextStyle(fontFamily: 'JetBrains Mono', fontSize: 12, color: c.text)),
          ),
        );
    return SizedBox(
      height: 36,
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: [
          key('esc', () => onKey(TerminalKey.escape)),
          key('tab', () => onKey(TerminalKey.tab)),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onCtrlTap,
            onDoubleTap: onCtrlDoubleTap,
            child: Container(
              height: 36,
              constraints: const BoxConstraints(minHeight: 36, minWidth: 44),
              margin: const EdgeInsets.only(right: 6),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: ctrlArmed || ctrlLocked ? c.accent : c.surfaceHigh,
                borderRadius: BorderRadius.circular(8),
                border: Border(
                  bottom: ctrlLocked ? BorderSide(color: c.accent, width: 2) : BorderSide.none,
                  left: BorderSide(color: c.border, width: 1),
                  right: BorderSide(color: c.border, width: 1),
                  top: BorderSide(color: c.border, width: 1),
                ),
              ),
              child: Text(
                ctrlLocked ? 'CTRL' : 'ctrl',
                style: TextStyle(
                  fontFamily: 'JetBrains Mono',
                  fontSize: 12,
                  fontWeight: ctrlArmed || ctrlLocked ? FontWeight.w700 : FontWeight.w400,
                  color: ctrlArmed || ctrlLocked ? c.onAccent : c.text,
                ),
              ),
            ),
          ),
          repeatKey('↑', TerminalKey.arrowUp),
          repeatKey('↓', TerminalKey.arrowDown),
          repeatKey('←', TerminalKey.arrowLeft),
          repeatKey('→', TerminalKey.arrowRight),
          key('|', () => onChar('|')),
          key('~', () => onChar('~')),
          key('/', () => onChar('/')),
          key('-', () => onChar('-')),
        ],
      ),
    );
  }
}

/// Mini terminal preview of a theme (3 mono 8.5 lines, warn+info).
class ThemeSwatchCard extends StatelessWidget {
  final LittupTheme theme;
  final bool selected;
  final VoidCallback onTap;

  const ThemeSwatchCard({
    super.key,
    required this.theme,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.lc;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(10),
        constraints: const BoxConstraints(minHeight: 44),
        decoration: BoxDecoration(
          color: theme.background,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? c.accent.withValues(alpha: 0.6) : c.border,
            width: 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: Text(theme.name, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600))),
                if (selected) Icon(Icons.check, size: 16, color: c.accent),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'user@host:~\$ herdr',
              style: TextStyle(fontFamily: 'JetBrains Mono', fontSize: 8.5, color: theme.foreground),
            ),
            Text(
              'waiting for you…',
              style: TextStyle(fontFamily: 'JetBrains Mono', fontSize: 8.5, color: theme.yellow),
            ),
            Text(
              'ok: session work 12ms',
              style: TextStyle(fontFamily: 'JetBrains Mono', fontSize: 8.5, color: theme.cyan),
            ),
          ],
        ),
      ),
    );
  }
}
