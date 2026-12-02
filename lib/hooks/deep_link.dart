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
  final parameters = uri.queryParametersAll;
  final workspaces = parameters['workspace'];
  final sessions = parameters['session'];
  if ((workspaces?.length ?? 0) > 1 || (sessions?.length ?? 0) > 1) {
    throw const FormatException('Duplicate workspace or session parameter');
  }
  if (workspaces?.single.isEmpty == true) {
    throw const FormatException('Invalid workspace id');
  }
  final session = sessions?.single;
  // Reuse allowlist + charset validation; workspace is informational
  // (Herdr navigates within the session; no separate API needed).
  return HerdrClient.buildAttachCommand(session, allowed);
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
