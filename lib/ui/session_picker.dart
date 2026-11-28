import 'package:flutter/material.dart';

import 'package:littup/herdr/herdr_service.dart';

/// Session picker: tabs = Herdr / Shell, lists running Herdr sessions.
/// "Plain shell (Skip)" is the Moshi fallback when Herdr is absent.
class SessionPicker extends StatelessWidget {
  final List<HerdrSessionInfo> sessions;
  final Future<void> Function(String? sessionName) onAttach;

  const SessionPicker({
    super.key,
    required this.sessions,
    required this.onAttach,
  });

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Sessions'),
          bottom: const TabBar(
            tabs: [Tab(text: 'Herdr'), Tab(text: 'Shell')],
          ),
        ),
        body: TabBarView(
          children: [
            _HerdrTab(sessions: sessions, onAttach: onAttach),
            _ShellTab(onAttach: onAttach),
          ],
        ),
      ),
    );
  }
}

class _HerdrTab extends StatelessWidget {
  final List<HerdrSessionInfo> sessions;
  final Future<void> Function(String? sessionName) onAttach;

  const _HerdrTab({required this.sessions, required this.onAttach});

  @override
  Widget build(BuildContext context) {
    if (sessions.isEmpty) {
      return const Center(
        child: Text(
          'No running Herdr sessions.\nStart one with `herdr` on the host.',
          textAlign: TextAlign.center,
        ),
      );
    }
    return ListView.separated(
      itemCount: sessions.length,
      separatorBuilder: (_, __) => const Divider(height: 1),
      itemBuilder: (context, i) {
        final s = sessions[i];
        return ListTile(
          title: Text(s.name),
          subtitle: Text(s.isDefault ? 'default' : 'named'),
          leading: const Icon(Icons.terminal),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => onAttach(s.name),
        );
      },
    );
  }
}

class _ShellTab extends StatelessWidget {
  final Future<void> Function(String? sessionName) onAttach;
  const _ShellTab({required this.onAttach});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('Plain login shell (no Herdr).'),
          const SizedBox(height: 12),
          ElevatedButton(
            onPressed: () => onAttach(null),
            child: const Text('Open shell'),
          ),
        ],
      ),
    );
  }
}
