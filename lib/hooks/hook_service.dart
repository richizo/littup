import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:littup/herdr/herdr_service.dart';

/// Polls while connected in the foreground. The first successful poll after
/// start or resume refreshes the UI and establishes a notification baseline.
class HookService {
  final HerdrClient herdr;
  final ValueNotifier<List<HerdrWorkspaceInfo>> sink;
  final Future<void> Function(String workspaceId, String title, String body)
      notify;
  final ({String title, String body}) Function(String workspace) blockedMessage;

  Timer? _timer;
  int _generation = 0;
  bool _busy = false;
  Map<String, HerdrAgentState>? _previousStates;

  HookService({
    required this.herdr,
    required this.sink,
    required this.notify,
    required this.blockedMessage,
  });

  void start() {
    if (_timer != null) return;
    _timer = Timer.periodic(const Duration(seconds: 15), (_) => _tick());
    unawaited(_tick());
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    _generation++;
    _previousStates = null;
  }

  void dispose() => stop();

  Future<void> _tick() async {
    if (_timer == null || _busy) return;
    _busy = true;
    final generation = _generation;
    try {
      final latest = await herdr.listWorkspaces();
      if (generation != _generation) return;

      final previous = _previousStates;
      _previousStates = {
        for (final workspace in latest) workspace.id: workspace.state
      };
      sink.value = latest;
      if (previous == null) return;

      for (final workspace in latest) {
        if (generation != _generation) return;
        if (workspace.state == HerdrAgentState.blocked &&
            previous[workspace.id] != HerdrAgentState.blocked) {
          final message = blockedMessage(workspace.name);
          await notify(workspace.id, message.title, message.body);
        }
      }
    } catch (e) {
      debugPrint('[hook] poll failed: ${e.runtimeType}');
    } finally {
      _busy = false;
      // Resume may have happened while the previous SSH command was in flight.
      if (generation != _generation && _timer != null) unawaited(_tick());
    }
  }
}
