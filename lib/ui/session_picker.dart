import 'package:material_ui/material_ui.dart';

import 'package:littup/l10n/l10n.dart';
import 'package:littup/herdr/herdr_service.dart';
import 'package:littup/theme/littup_themes.dart';
import 'package:littup/ui/widgets/cockpit.dart';

/// Agents screen: machine pill, Segmented Herdr/Shell, stat counters,
/// LittCard per running session. Empty state shows `herdr` command.
class SessionPicker extends StatefulWidget {
  final List<HerdrSessionInfo> sessions;
  final ValueNotifier<List<HerdrWorkspaceInfo>>? liveWorkspaces;
  final List<HerdrWorkspaceInfo> workspaces;
  final void Function(HerdrWorkspaceInfo workspace)? onOpenWorkspace;
  final Future<void> Function(String? sessionName) onAttach;
  final Future<void> Function()? onShell;
  final String hostLabel;
  final String? latency;
  final AgentState probeState;

  const SessionPicker({
    super.key,
    required this.sessions,
    this.workspaces = const [],
    this.liveWorkspaces,
    this.onOpenWorkspace,
    required this.onAttach,
    this.onShell,
    required this.hostLabel,
    this.latency,
    this.probeState = AgentState.online,
  });

  @override
  State<SessionPicker> createState() => _SessionPickerState();
}

class _SessionPickerState extends State<SessionPicker> {
  int _tab = 0;
  late final ValueNotifier<List<HerdrWorkspaceInfo>> _fallbackNotifier = ValueNotifier(widget.workspaces);

  List<HerdrSessionInfo> get sessions => widget.sessions;
  ValueNotifier<List<HerdrWorkspaceInfo>>? get _live => widget.liveWorkspaces;
  List<HerdrWorkspaceInfo> get workspaces => widget.workspaces;
  void Function(HerdrWorkspaceInfo)? get onOpenWorkspace => widget.onOpenWorkspace;
  Future<void> Function(String?)? get onAttach => widget.onAttach;
  Future<void> Function()? get onShell => widget.onShell;
  String get hostLabel => widget.hostLabel;
  String? get latency => widget.latency;
  AgentState get probeState => widget.probeState;


  @override
  Widget build(BuildContext context) {
    final c = context.lc;
    return Scaffold(
            appBar: AppBar(
              leading: const BackButton(),
              title: Row(
                children: [
                  StatusLed(state: probeState),
                  Text(hostLabel, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                  const SizedBox(width: 8),
                  if (latency != null)
                    Text(
                      latency!,
                      style: TextStyle(fontFamily: 'JetBrains Mono', fontSize: 10.5, color: c.textDim),
                    ),
                ],
              ),
            ),
            body: SafeArea(
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Text(context.l10n.agents, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700, letterSpacing: -0.66)),
                  const SizedBox(height: 12),
                  Segmented(
                    options: const ['Herdr', 'Shell'],
                    selected: _tab,
                    onSelected: (i) => setState(() => _tab = i),
                  ),
                  const SizedBox(height: 12),
                  ValueListenableBuilder<List<HerdrWorkspaceInfo>>(
                    valueListenable: _live ?? _fallbackNotifier,
                    builder: (context, live, _) {
                      int cnt(HerdrAgentState s) => live.where((w) => w.state == s).length;
                      return Row(
                        children: [
                          Expanded(child: StatCounter(count: cnt(HerdrAgentState.blocked), label: context.l10n.blockedCount, state: AgentState.blocked)),
                          const SizedBox(width: 8),
                          Expanded(child: StatCounter(count: cnt(HerdrAgentState.working), label: context.l10n.workingCount, state: AgentState.working)),
                          const SizedBox(width: 8),
                          Expanded(child: StatCounter(count: cnt(HerdrAgentState.done), label: context.l10n.doneCount, state: AgentState.done)),
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 12),
                  if (_tab == 0)
                    ValueListenableBuilder<List<HerdrWorkspaceInfo>>(
                      valueListenable: _live ?? ValueNotifier(workspaces),
                      builder: (context, live, _) => _HerdrTab(
                        sessions: sessions,
                        workspaces: live,
                        onAttach: onAttach!,
                        onOpenWorkspace: onOpenWorkspace,
                        onShell: onShell,
                      ),
                    )
                  else
                    _ShellTab(onShell: onShell ?? () => onAttach!(null)),
                ],
              ),
            ),
          );
  }
}

class _HerdrTab extends StatelessWidget {
  final List<HerdrSessionInfo> sessions;
  final List<HerdrWorkspaceInfo> workspaces;
  final Future<void> Function(String? sessionName) onAttach;
  final void Function(HerdrWorkspaceInfo workspace)? onOpenWorkspace;

  const _HerdrTab({required this.sessions, required this.workspaces, required this.onAttach, this.onOpenWorkspace, this.onShell});
  final Future<void> Function()? onShell;

  @override
  Widget build(BuildContext context) {
    final c = context.lc;
    if (sessions.isEmpty) {
      return LittCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(context.l10n.noActiveSession, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: c.surfaceHigh, borderRadius: BorderRadius.circular(8)),
              child: const Text(
                'herdr',
                style: TextStyle(fontFamily: 'JetBrains Mono', fontSize: 14, fontWeight: FontWeight.w700),
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              height: 44,
              width: double.infinity,
              child: OutlinedButton(
                onPressed: onShell,
                child: Text(context.l10n.openShell),
              ),
            ),
          ],
        ),
      );
    }
    AgentState ledFor(HerdrAgentState s) {
      switch (s) {
        case HerdrAgentState.blocked:
          return AgentState.blocked;
        case HerdrAgentState.working:
          return AgentState.working;
        case HerdrAgentState.done:
          return AgentState.done;
        case HerdrAgentState.unknown:
          return AgentState.offline;
      }
    }

    return Column(
      children: [
        for (final w in workspaces)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => onOpenWorkspace?.call(w),
              child: LittCard(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                child: Row(
                  children: [
                    StatusLed(state: ledFor(w.state)),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            w.name,
                            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            '${w.id} · ${context.l10n.tabCount(w.tabCount)}',
                            style: TextStyle(fontFamily: 'JetBrains Mono', fontSize: 10.5, color: c.textDim),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    const Icon(Icons.chevron_right, size: 20),
                  ],
                ),
              ),
            ),
          ),
        for (final s in sessions)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => onAttach(s.isDefault ? null : s.name),
              child: LittCard(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                child: Row(
                  children: [
                    const StatusLed(state: AgentState.working),
                    Expanded(
                      child: Text(
                        s.name,
                        style: const TextStyle(fontFamily: 'JetBrains Mono', fontSize: 14, fontWeight: FontWeight.w700),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(color: c.surfaceHigh, borderRadius: BorderRadius.circular(6)),
                      child: Text(context.l10n.serverActive, style: TextStyle(fontSize: 9, color: c.textDim)),
                    ),
                    const SizedBox(width: 8),
                    const Icon(Icons.chevron_right, size: 20),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _ShellTab extends StatelessWidget {
  final Future<void> Function() onShell;
  const _ShellTab({required this.onShell});

  @override
  Widget build(BuildContext context) {
    return LittCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(context.l10n.plainShell, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
          const SizedBox(height: 12),
          SizedBox(
            height: 44,
            width: double.infinity,
            child: FilledButton(onPressed: onShell, child: Text(context.l10n.openShell)),
          ),
        ],
      ),
    );
  }
}
