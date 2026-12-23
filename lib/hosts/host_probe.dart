import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'package:littup/hosts/saved_host.dart';

/// Opens a raw TCP socket, measures connect time, closes immediately.
/// Does not authenticate or send bytes. Returns null on timeout/error.
Future<Duration?> probeTcp(
  String host,
  int port, {
  Duration timeout = const Duration(seconds: 3),
  Future<Socket> Function(String host, int port, {Duration? timeout})? connector,
}) async {
  final connect = connector ?? Socket.connect;
  final sw = Stopwatch()..start();
  Socket? socket;
  try {
    socket = await connect(host, port, timeout: timeout).timeout(timeout);
    sw.stop();
    return sw.elapsed;
  } catch (_) {
    return null;
  } finally {
    socket?.destroy();
  }
}

enum ProbeStatus { checking, online, offline }

class ProbeState {
  final ProbeStatus status;
  final Duration? latency;
  const ProbeState(this.status, [this.latency]);
}

/// One ValueNotifier per host; probes in parallel, re-probes every 30s
/// while the screen is visible (pauses in background).
class ProbeController {
  final Map<String, ValueNotifier<ProbeState>> states = {};

  ValueNotifier<ProbeState> stateFor(String hostId) {
    return states.putIfAbsent(hostId, () => ValueNotifier(const ProbeState(ProbeStatus.checking)));
  }

  Future<void> probeAll(List<SavedHost> hosts) async {
    final futures = <Future<void>>[];
    for (final h in hosts) {
      futures.add(_probe(h));
    }
    await Future.wait(futures);
  }

  Future<void> _probe(SavedHost h) async {
    final notifier = stateFor(h.id);
    if (notifier.value.status == ProbeStatus.online || notifier.value.status == ProbeStatus.offline) {
      // keep last result until the new one arrives
    } else {
      notifier.value = const ProbeState(ProbeStatus.checking);
    }
    final latency = await probeTcp(h.hostname, h.port);
    if (states[h.id] != notifier) return;
    if (latency == null) {
      notifier.value = const ProbeState(ProbeStatus.offline);
    } else {
      notifier.value = ProbeState(ProbeStatus.online, latency);
    }
  }

  void dispose() {
    for (final n in states.values) {
      n.dispose();
    }
    states.clear();
  }
}

/// True for MagicDNS names (.ts.net) or Tailnet IPv4 (100.64.0.0/10).
bool looksLikeTailscale(String hostname) {
  final h = hostname.toLowerCase();
  if (h.endsWith('.ts.net')) return true;
  final parts = h.split('.');
  if (parts.length != 4) return false;
  final o = parts.map(int.tryParse).toList();
  if (o.any((v) => v == null || v < 0 || v > 255)) return false;
  return o[0] == 100 && o[1]! >= 64 && o[1]! <= 127;
}

bool looksLikeMagicDns(String hostname) => looksLikeTailscale(hostname);
