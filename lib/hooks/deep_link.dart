import 'package:app_links/app_links.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import 'package:littup/herdr/herdr_service.dart';

/// Deep link: `littup://herdr?workspace=<id>[&session=<name>]`
/// (omitted session = default). Resolves to a PTY attach command.
/// Validates params; never opens a new session or auto-uses credentials.
String deepLinkToCommand(Uri uri, List<HerdrSessionInfo> allowed) {
  if (uri.scheme != 'littup' || uri.host != 'herdr') {
    throw FormatException('Invalid deep link: $uri');
  }
  final workspace = uri.queryParameters['workspace'];
  if (workspace != null && workspace.isEmpty) {
    throw const FormatException('Invalid workspace id');
  }
  final session = uri.queryParameters['session'];
  // Reuse allowlist + charset validation; workspace is informational
  // (Herdr navigates within the session; no separate API needed).
  return HerdrClient.buildAttachCommand(session, allowed);
}

/// Foreground hook polling: while connected, poll
/// `herdr session list --json` every [interval] and notify when the
/// running set changes. Background push is post-MVP (no relay/FCM).
class HookPoll {
  final HerdrClient herdr;
  final Future<void> Function(String workspaceId, String title, String body) notify;
  final Duration interval;

  HookPoll({
    required this.herdr,
    required this.notify,
    this.interval = const Duration(seconds: 15),
  });

  Set<String> _last = {};
  List<HerdrWorkspaceInfo> _latest = [];

  List<HerdrWorkspaceInfo> get latest => _latest;
  final Map<String, HerdrAgentState> _lastState = {};

  Future<void> pollOnce() async {
    final sessions = await herdr.listRunning();
    final current = sessions.map((s) => s.name).toSet();
    final changed = !_setEquals(current, _last);
    _last = current;
    if (changed && current.isNotEmpty) {
      await notify(
        'sessions',
        'Herdr sessions changed',
        'Running: ${current.join(", ")}',
      );
    }
  }

  /// Polls workspaces and notifies when an agent enters `blocked`.
  /// Fires once per transition (no repeat while state stays blocked).
  Future<List<HerdrWorkspaceInfo>> pollWorkspacesOnce() async {
    final workspaces = await herdr.listWorkspaces();
    _latest = workspaces;
    for (final w in workspaces) {
      final prev = _lastState[w.id];
      _lastState[w.id] = w.state;
      if (w.state == HerdrAgentState.blocked && prev != HerdrAgentState.blocked) {
        await notify(
          w.id,
          'Blocked agent',
          '${w.name} pede sua atenção',
        );
      }
    }
    return _latest;
  }

  static bool _setEquals(Set<String> a, Set<String> b) =>
      a.length == b.length && a.containsAll(b);
}

Future<FlutterLocalNotificationsPlugin> initNotifications() async {
  final plugin = FlutterLocalNotificationsPlugin();
  const settings = AndroidInitializationSettings('@mipmap/ic_launcher');
  await plugin.initialize(settings: const InitializationSettings(android: settings));
  return plugin;
}

int workspaceNotifyId(String workspaceId) => workspaceId.hashCode;

Future<void> showLocalForWorkspace(FlutterLocalNotificationsPlugin plugin, String workspaceId, String title, String body) async {
  const android = AndroidNotificationDetails(
    'littup-hooks',
    'littup hooks',
    importance: Importance.defaultImportance,
    priority: Priority.defaultPriority,
  );
  await plugin.show(id: workspaceNotifyId(workspaceId), title: title, body: body, notificationDetails: const NotificationDetails(android: android));
}

Future<void> showLocal(FlutterLocalNotificationsPlugin plugin, String title, String body) async {
  const android = AndroidNotificationDetails(
    'littup-hooks',
    'littup hooks',
    importance: Importance.defaultImportance,
    priority: Priority.defaultPriority,
  );
  await plugin.show(id: 0, title: title, body: body, notificationDetails: const NotificationDetails(android: android));
}

class LittupLinks {
  final AppLinks _appLinks = AppLinks();
  final void Function(Uri uri) onLink;

  LittupLinks({required this.onLink});

  Future<void> init() async {
    final initial = await _appLinks.getInitialLink();
    if (initial != null) onLink(initial);
    _appLinks.uriLinkStream.listen(onLink);
  }
}
