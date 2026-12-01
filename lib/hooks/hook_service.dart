import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:littup/herdr/herdr_service.dart';
import 'package:littup/hooks/deep_link.dart';

/// Owns the HookPoll lifecycle: starts after connect, stops on
/// disconnect or when the app goes to background.
class HookService {
  final HerdrClient herdr;
  final ValueNotifier<List<HerdrWorkspaceInfo>> sink;
  final Future<void> Function(String workspaceId, String title, String body) notify;

  late final HookPoll _poll = HookPoll(herdr: herdr, notify: notify);
  Timer? _timer;
  bool _busy = false;

  HookService({
    required this.herdr,
    required this.sink,
    required this.notify,
  });

  void start() {
    _timer?.cancel();
    // Immediate first poll so the screen isn't stale.
    _tick();
    _timer = Timer.periodic(const Duration(seconds: 15), (_) async {
      if (_busy) return;
      _busy = true;
      try {
        final latest = await _poll.pollWorkspacesOnce();
        sink.value = latest;
      } catch (e) {
        // Metadata only; never leak secrets.
        debugPrint('[hook] poll failed: ${e.runtimeType}');
      } finally {
        _busy = false;
      }
    });
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  void dispose() => stop();

  Future<void> _tick() async {
    if (_busy) return;
    _busy = true;
    try {
      final latest = await _poll.pollWorkspacesOnce();
      sink.value = latest;
    } catch (e) {
      debugPrint('[hook] poll failed: ${e.runtimeType}');
    } finally {
      _busy = false;
    }
  }
}
