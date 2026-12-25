import 'dart:async';
import 'dart:convert';
import 'dart:io' show SocketException;

import 'package:dartssh2/dartssh2.dart' show SSHAuthAbortError, SSHAuthFailError, SSHHostkeyError, SSHKeyDecodeError;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'package:littup/herdr/herdr_service.dart';
import 'package:littup/hooks/deep_link.dart';
import 'package:littup/hooks/hook_service.dart';
import 'package:littup/hosts/host_connector.dart';
import 'package:littup/hosts/host_probe.dart';
import 'package:littup/hosts/host_repository.dart';
import 'package:littup/hosts/saved_host.dart';
import 'package:littup/l10n/locale_preference.dart';
import 'package:littup/l10n/l10n.dart';
import 'package:littup/ssh/reconnecting_connection.dart';
import 'package:littup/ssh/ssh_connection.dart';
import 'package:littup/theme/littup_themes.dart';
import 'package:littup/ui/session_picker.dart';
import 'package:littup/ui/settings_sheet.dart';
import 'package:littup/ui/terminal_screen.dart';
import 'package:littup/ui/update_dialog.dart';
import 'package:littup/ui/widgets/cockpit.dart';
import 'package:littup/ui/widgets/version_link.dart';
import 'package:littup/update/apk_installer.dart';
import 'package:littup/update/release_client.dart';
import 'package:littup/update/update_controller.dart';
import 'package:littup/update/update_prefs.dart';
import 'package:xterm/xterm.dart' show Terminal;

final themeNotifier = ValueNotifier<LittupTheme>(littupThemes.first);
final workspacesNotifier = ValueNotifier<List<HerdrWorkspaceInfo>>([]);
FlutterLocalNotificationsPlugin? globalNotifications;
final routeObserver = RouteObserver<ModalRoute<void>>();

Future<void> loadPersistedTheme() async {
  try {
    final store = SecureHostKeyStore();
    final slug = await store.get('theme');
    if (slug != null) themeNotifier.value = themeBySlug(slug);
  } catch (_) {}
}

Future<void> persistTheme(String slug) async {
  try {
    await SecureHostKeyStore().put('theme', slug);
  } catch (_) {}
}

void _onDeepLink(Uri uri) {
  // Deep links never auto-open a session or use credentials alone;
  // the user must confirm in-app. Handler is a no-op anchor for now:
  // navigation to a workspace happens via the session attach flow.
  try {
    deepLinkToCommand(uri, const []);
  } catch (_) {}
}

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const LittupApp());
  // Background init; failures must never block the first frame.
  // Own task so a slow step below cannot delay the saved language.
  Future.microtask(loadPersistedLocale);
  Future.microtask(() async {
    try {
      await LittupLinks(onLink: _onDeepLink).init();
    } catch (_) {}
    try {
      final plugin = await initNotifications();
      globalNotifications = plugin;
      await plugin
          .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
          ?.requestNotificationsPermission();
    } catch (_) {}
    try {
      await loadPersistedTheme();
    } catch (_) {}
  });
}

class LittupApp extends StatelessWidget {
  final dynamic notifications;
  final HostRepository? repository;
  final HostConnector? connector;
  final UpdateController? updates;
  const LittupApp({
    super.key,
    this.notifications,
    this.repository,
    this.connector,
    this.updates,
  });

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<LittupTheme>(
      valueListenable: themeNotifier,
      builder: (context, theme, _) => AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle(
          statusBarColor: theme.background.withValues(alpha: 0),
          statusBarIconBrightness: theme.brightness == Brightness.dark
              ? Brightness.light
              : Brightness.dark,
          systemNavigationBarColor: theme.background.withValues(alpha: 0),
          systemNavigationBarIconBrightness: theme.brightness == Brightness.dark
              ? Brightness.light
              : Brightness.dark,
          systemNavigationBarContrastEnforced: false,
        ),
        child: ValueListenableBuilder<Locale?>(
          valueListenable: localeNotifier,
          builder: (context, locale, _) => MaterialApp(
            title: 'littup',
            locale: locale,
            localizationsDelegates: littupLocalizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            theme: theme.toThemeData(),
            navigatorObservers: [routeObserver],
            home: ConnectScreen(
              repository: repository,
              connector: connector,
              updates: updates,
            ),
          ),
        ),
      ),
    );
  }
}

class ConnectScreen extends StatefulWidget {
  final HostRepository? repository;
  final HostConnector? connector;
  final UpdateController? updates;
  const ConnectScreen({
    super.key,
    this.repository,
    this.connector,
    this.updates,
  });

  @override
  State<ConnectScreen> createState() => _ConnectScreenState();
}

Future<TerminalBridge> _openPty(
  SshConnection conn,
  String command,
  Terminal terminal,
  String closedNotice,
) async {
  final session = await conn.openPty(
    command: command,
    width: terminal.viewWidth,
    height: terminal.viewHeight,
  );
  final outSub = utf8.decoder.bind(session.stdout).listen(
    (String s) => terminal.write(s),
  );
  final errSub = utf8.decoder.bind(session.stderr).listen(
    (String s) => terminal.write(s),
  );
  session.done.whenComplete(() {
    terminal.write('\r\n$closedNotice\r\n');
  });
  return TerminalBridge(
    lost: session.done.then(
      (_) => session.exitCode == null && session.exitSignal == null,
    ),
    write: (bytes) => session.write(Uint8List.fromList(bytes)),
    resize: (w, h) => session.resizeTerminal(w, h),
    close: () async {
      await outSub.cancel();
      await errSub.cancel();
      session.close();
    },
  );
}

class _HostStorageException implements Exception {
  const _HostStorageException();
}

class _HostKeyResetException implements Exception {
  const _HostKeyResetException();
}

String _herdrErrorMessage(HerdrException error, AppLocalizations l10n) {
  final message = switch (error.kind) {
    HerdrError.detectionFailed => l10n.herdrDetectionFailed(error.exitCode!),
    HerdrError.notExecutable => l10n.herdrNotExecutable,
    HerdrError.notFound => l10n.herdrNotFound,
    HerdrError.invalidSessions => l10n.herdrInvalidSessions,
    HerdrError.invalidWorkspaces => l10n.herdrInvalidWorkspaces,
  };
  final cause = error.cause;
  return cause == null ? message : '$message\n($cause)';
}

String _connectionErrorMessage(Object error, AppLocalizations l10n) =>
    switch (error) {
      HerdrException() => _herdrErrorMessage(error, l10n),
      HostKeyMismatchError() => l10n.errorHostKeyChanged,
      TailscaleSshAuthError() => l10n.errorTailscaleSshAuth,
      TailscaleSshAuthTimeout() => l10n.errorTailscaleSshTimeout,
      SshAlgorithmNegotiationError() => l10n.errorNoCommonAlgorithms,
      SSHHostkeyError() => l10n.errorHostKeyUnverified,
      _HostKeyResetException() => l10n.errorHostKeyReset,
      _HostStorageException() => l10n.errorHostStorage,
      SSHAuthFailError() => l10n.errorAuthFailed,
      SSHAuthAbortError() => l10n.errorAuthInterrupted,
      SSHKeyDecodeError() || FormatException() || UnsupportedError() =>
        l10n.errorKeyFormat,
      TimeoutException() => l10n.errorTimeout,
      SocketException(:final osError) when osError?.errorCode == 111 =>
        l10n.errorRefused,
      SocketException() => l10n.errorUnreachable,
      _ => l10n.errorUnknown,
    };

class _ConnectScreenState extends State<ConnectScreen>
    with WidgetsBindingObserver, RouteAware {
  bool _busy = false;
  bool _openingHost = false;
  bool _focusingWorkspace = false;
  ({String message, String actionLabel, VoidCallback action})? _error;
  late final HostRepository _repo = widget.repository ?? SecureHostRepository();
  final ValueNotifier<List<SavedHost>> _hostsNotifier = ValueNotifier([]);
  final ProbeController _probes = ProbeController();
  Timer? _probeTimer;
  HookService? _activeHook;
  ReconnectingConnection? _activeConnection;
  Timer? _heartbeat;
  late final UpdateController _updates;
  String? _offeredTag;

  // Only release builds check on their own, so tests and `flutter run` never
  // spend the GitHub API quota.
  static UpdateController _createUpdates() => UpdateController(
    client: ReleaseClient(),
    prefs: const SecureUpdatePrefs(),
    installer: MethodChannelApkInstaller(),
    packageInfo: PackageInfo.fromPlatform,
    autoCheckEnabled: kReleaseMode,
    open: openExternal,
  );

  @override
  void initState() {
    super.initState();
    _updates = widget.updates ?? _createUpdates();
    _updates.addListener(_onUpdateChanged);
    unawaited(_updates.clearStale());
    unawaited(_updates.autoCheck());
    WidgetsBinding.instance.addObserver(this);
    _refreshHosts();
    _startProbeTimer();
  }

  // The dialog never opens over a terminal, a form or a connection attempt;
  // the offer then waits in the settings sheet.
  void _onUpdateChanged() {
    final s = _updates.state;
    if (s is! Available || !s.automatic || _offeredTag == s.release.tag) return;
    if (!mounted || _busy || ModalRoute.of(context)?.isCurrent != true) return;
    _offeredTag = s.release.tag;
    unawaited(showUpdateDialog(context, _updates));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route != null) routeObserver.subscribe(this, route);
  }

  // Back on the home screen after a terminal or form: show an offer that
  // arrived meanwhile.
  @override
  void didPopNext() {
    // The navigator is locked while the route pops.
    WidgetsBinding.instance.addPostFrameCallback((_) => _onUpdateChanged());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _updates.onPaused();
      _probeTimer?.cancel();
      _heartbeat?.cancel();
      _activeHook?.stop();
    } else if (state == AppLifecycleState.resumed) {
      unawaited(_updates.onResumed());
      _onUpdateChanged();
      _refreshHosts();
      _startProbeTimer();
      unawaited(_activeConnection?.checkAlive() ?? Future<void>.value());
      if (_activeConnection != null) _startHeartbeat();
      _activeHook?.start();
    }
  }

  Future<void> _refreshHosts() async {
    try {
      final list = await _repo.list();
      if (!mounted) return;
      _hostsNotifier.value = list;
      await _probes.probeAll(list);
    } catch (e) {
      debugPrint('[hosts] refresh: ${e.runtimeType}');
    }
  }

  // The SSH library keepalive never gives up on a silent peer.
  void _startHeartbeat() {
    _heartbeat?.cancel();
    _heartbeat = Timer.periodic(
      const Duration(seconds: 15),
      (_) => _activeConnection?.checkAlive(),
    );
  }

  void _startProbeTimer() {
    _probeTimer?.cancel();
    _probeTimer = Timer.periodic(const Duration(seconds: 30), (_) => _refreshHosts());
  }

  @override
  void dispose() {
    _activeHook?.stop();
    _probeTimer?.cancel();
    _heartbeat?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    routeObserver.unsubscribe(this);
    _updates.removeListener(_onUpdateChanged);
    if (widget.updates == null) _updates.dispose();
    _probes.dispose();
    _hostsNotifier.dispose();
    super.dispose();
  }

  Future<void> _connectWith({
    required SshHost host,
    required HostSecret secret,
    required String hostId,
    SavedHost? existing,
    bool? remember,
    VoidCallback? onConnected,
  }) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final SshHost(:hostname, :port, :username) = host;
    SshConnection? conn;
    try {
      final connector = widget.connector ?? HostConnector();
      final result = await connector.connect(
        hostname: hostname,
        port: port,
        username: username,
        password: secret.password,
        privateKeyPem: secret.privateKey,
      );
      final activeConn = ReconnectingConnection(
        result.connection,
        () => connector.redial(
          host: host,
          password: secret.password,
          privateKeyPem: secret.privateKey,
        ),
      );
      conn = activeConn;
      _activeConnection = activeConn;
      _startHeartbeat();
      final prefix = result.prefix;
      final sessions = result.sessions;
      final herdr = HerdrClient(activeConn);
      final workspaces = await herdr.listWorkspaces().catchError(
        (_) => <HerdrWorkspaceInfo>[],
      );
      final saved = connector.toSavedHost(
        id: hostId,
        name: existing?.name ?? hostname,
        hostname: hostname,
        port: port,
        username: username,
      );
      try {
        await _repo.upsert(saved);
        if (remember == true) {
          // Store replacements before removing any cleared fields.
          if (secret.password case final password?) {
            await _repo.putSecret(saved.id, 'password', password);
          }
          if (secret.privateKey case final key?) {
            await _repo.putSecret(saved.id, 'key', key);
          }
          if (secret.password == null) {
            await _repo.putSecret(saved.id, 'password', null);
          }
          if (secret.privateKey == null) {
            await _repo.putSecret(saved.id, 'key', null);
          }
        } else if (remember == false) {
          await _repo.removeSecret(saved.id);
        }
      } catch (_) {
        throw const _HostStorageException();
      }
      unawaited(_refreshHosts());
      if (!mounted) return;
      onConnected?.call();
      workspacesNotifier.value = workspaces;
      final hookService = HookService(
        herdr: herdr,
        sink: workspacesNotifier,
        blockedMessage: (workspace) => (
          title: context.l10n.notificationBlockedTitle,
          body: context.l10n.notificationBlockedBody(workspace),
        ),
        notify: (id, title, body) async {
          final plugin = globalNotifications;
          if (plugin != null) {
            await showLocalForWorkspace(plugin, id, title, body);
          }
        },
      );
      _activeHook = hookService;
      if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.paused) {
        hookService.start();
      }
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (pickerContext) => SessionPicker(
            sessions: sessions,
            workspaces: workspaces,
            liveWorkspaces: workspacesNotifier,
            hostLabel: hostname,
            onAttach: (name) async {
              final cmd = HerdrClient.buildAttachCommand(name, sessions);
              await Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (routeContext) => TerminalScreen(
                    title: name ?? 'herdr',
                    prefix: prefix,
                    theme: themeNotifier.value,
                    describeError: (error) =>
                        _connectionErrorMessage(error, routeContext.l10n),
                    isFatal: isFatalConnectError,
                    openSession: (terminal) => _openPty(
                      activeConn,
                      HerdrClient.remoteCommand(cmd),
                      terminal,
                      routeContext.l10n.sessionClosedNotice,
                    ),
                  ),
                ),
              );
            },
            onOpenWorkspace: (w) async {
              if (_focusingWorkspace) return;
              _focusingWorkspace = true;
              var focused = true;
              try {
                await herdr.focusWorkspace(w.id);
              } catch (_) {
                focused = false;
              } finally {
                _focusingWorkspace = false;
              }
              // Leaving the picker closes the connection.
              if (!pickerContext.mounted ||
                  ModalRoute.of(pickerContext)?.isCurrent != true) {
                return;
              }
              if (!focused) {
                ScaffoldMessenger.of(pickerContext).showSnackBar(SnackBar(
                  content: Text(pickerContext.l10n.workspaceFocusFailed),
                ));
              }
              final cmd = HerdrClient.buildAttachCommand(null, sessions);
              await Navigator.of(pickerContext).push(
                MaterialPageRoute<void>(
                  builder: (routeContext) => TerminalScreen(
                    title: 'herdr',
                    prefix: prefix,
                    theme: themeNotifier.value,
                    describeError: (error) =>
                        _connectionErrorMessage(error, routeContext.l10n),
                    isFatal: isFatalConnectError,
                    openSession: (terminal) => _openPty(
                      activeConn,
                      HerdrClient.remoteCommand(cmd),
                      terminal,
                      routeContext.l10n.sessionClosedNotice,
                    ),
                  ),
                ),
              );
            },
            onShell: () async {
              await Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (routeContext) => TerminalScreen(
                    title: 'shell',
                    prefix: prefix,
                    theme: themeNotifier.value,
                    describeError: (error) =>
                        _connectionErrorMessage(error, routeContext.l10n),
                    isFatal: isFatalConnectError,
                    openSession: (terminal) => _openPty(
                      activeConn,
                      'sh -l',
                      terminal,
                      routeContext.l10n.sessionClosedNotice,
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      );
    } finally {
      _activeHook?.stop();
      _activeHook = null;
      _activeConnection = null;
      _heartbeat?.cancel();
      try {
        await conn?.close();
      } finally {
        if (mounted) setState(() => _busy = false);
      }
    }
  }

  Future<void> _pickTheme() async {
    final picked = await showModalBottomSheet<LittupTheme>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) {
        final c = context.lc;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  context.l10n.appearance,
                  style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700, letterSpacing: -0.66),
                ),
                const SizedBox(height: 4),
                Text(
                  context.l10n.appearanceHint,
                  style: TextStyle(fontSize: 12, color: c.textDim),
                ),
                const SizedBox(height: 16),
                Flexible(
                  child: GridView.builder(
                    shrinkWrap: true,
                    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 2,
                      crossAxisSpacing: 10,
                      mainAxisSpacing: 10,
                      childAspectRatio: 1.2,
                    ),
                    itemCount: littupThemes.length,
                    itemBuilder: (context, i) {
                      final t = littupThemes[i];
                      return ThemeSwatchCard(
                        theme: t,
                        selected: t.slug == themeNotifier.value.slug,
                        onTap: () => Navigator.pop(context, t),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
    if (picked != null) {
      themeNotifier.value = picked;
      await persistTheme(picked.slug);
    }
  }


  Future<void> _connectSaved(SavedHost h) async {
    await _openSavedHost(h, edit: false);
  }

  Future<void> _editHost(SavedHost h) => _openSavedHost(h, edit: true);

  Future<void> _openSavedHost(SavedHost h, {required bool edit}) async {
    if (_busy || _openingHost) return;
    _openingHost = true;
    HostSecret secret;
    try {
      secret = await _repo.getSecret(h.id);
    } catch (_) {
      if (mounted) {
        setState(() => _error = (
          message: context.l10n.credentialsReadFailed,
          actionLabel: context.l10n.tryAgain,
          action: () => _openSavedHost(h, edit: edit),
        ));
      }
      return;
    } finally {
      _openingHost = false;
    }
    if (!mounted) return;
    final hasSecret =
        secret.password?.isNotEmpty == true || secret.privateKey?.isNotEmpty == true;
    if (edit) {
      await _newMachine(existing: h, secret: secret);
      return;
    }
    // Tailscale SSH can authenticate without a stored password or key.
    // Let the server respond before deciding whether to ask for credentials.
    try {
      await _connectWith(
        host: SshHost(hostname: h.hostname, port: h.port, username: h.username),
        secret: secret,
        hostId: h.id,
        existing: h,
      );
    } catch (error) {
      if (!mounted) return;
      if (!hasSecret && error is SSHAuthFailError) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.credentialNotSaved)),
        );
        await _newMachine(existing: h, secret: secret);
        return;
      }
      setState(() => _error = (
        message: _connectionErrorMessage(error, context.l10n),
        actionLabel: context.l10n.editMachine,
        action: () => _editHost(h),
      ));
    }
  }

  Future<void> _duplicateHost(SavedHost h) async {
    final copy = SavedHost(
      id: newHostId(),
      name: context.l10n.hostCopyName(h.name),
      hostname: h.hostname,
      port: h.port,
      username: h.username,
    );
    await _repo.upsert(copy);
    await _refreshHosts();
  }

  Future<void> _forgetPins(SavedHost h) async {
    await SecureHostRepository().removeHostKeyPins(h.hostname, h.port);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.hostKeysForgotten)),
      );
    }
  }

  Future<void> _removeHost(SavedHost h) async {
    await _repo.remove(h.id);
    await _repo.removeSecret(h.id);
    await SecureHostRepository().removeHostKeyPins(h.hostname, h.port);
    await _refreshHosts();
  }

  Future<void> _newMachine({
    SavedHost? existing,
    HostSecret secret = const HostSecret(),
  }) async {
    if (_busy || _openingHost) return;
    final hostId = existing?.id ?? newHostId();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => _MachineForm(
        existing: existing,
        secret: secret,
        onConnect: (host, credentials, remember) => _connectWith(
          host: host,
          secret: credentials,
          hostId: hostId,
          existing: existing,
          remember: remember,
          onConnected: () {
            if (context.mounted && ModalRoute.of(context)?.isCurrent == true) {
              Navigator.of(context).pop();
            }
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.lc;
    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            Text('>_', style: TextStyle(fontFamily: 'JetBrains Mono', fontSize: 24, color: c.accent)),
            const SizedBox(width: 6),
            const Text('Litt', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, letterSpacing: -0.66)),
            Text('UP', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, letterSpacing: -0.66, color: c.accent)),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.palette),
            tooltip: context.l10n.theme,
            onPressed: _pickTheme,
          ),
          IconButton(
            icon: const Icon(Icons.settings),
            tooltip: context.l10n.settings,
            onPressed: () => showSettingsSheet(context, _updates),
          ),
        ],
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _refreshHosts,
          child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(context.l10n.yourMachines, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700, letterSpacing: -0.66)),
            const SizedBox(height: 4),
            ValueListenableBuilder<List<SavedHost>>(
              valueListenable: _hostsNotifier,
              builder: (context, hosts, _) {
                var online = 0;
                var offline = 0;
                for (final h in hosts) {
                  final s = _probes.stateFor(h.id).value.status;
                  if (s == ProbeStatus.online) online++;
                  if (s == ProbeStatus.offline) offline++;
                }
                return Text(
                  hosts.isEmpty ? context.l10n.noSavedMachines : '$online online \u00b7 $offline offline',
                  style: TextStyle(fontFamily: 'JetBrains Mono', fontSize: 10.5, color: c.textDim),
                );
              },
            ),
            const SizedBox(height: 16),
            if (_error case final error?) ...[
              _ErrorCard(
                message: error.message,
                actionLabel: error.actionLabel,
                onAction: error.action,
                onDismiss: () => setState(() => _error = null),
              ),
              const SizedBox(height: 12),
            ],
            ValueListenableBuilder<List<SavedHost>>(
              valueListenable: _hostsNotifier,
              builder: (context, hosts, _) {
                if (hosts.isEmpty) {
                  return LittCard(
                    child: Text(
                      context.l10n.noMachinesYet,
                      style: TextStyle(fontSize: 12, color: c.textDim),
                    ),
                  );
                }
                return Column(
                  children: [
                    for (final h in hosts)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: _HostMenu(
                          host: h,
                          probe: _probes.stateFor(h.id),
                          onTap: () => _connectSaved(h),
                          onEdit: () => _editHost(h),
                          onDuplicate: () => _duplicateHost(h),
                          onForgetKey: () => _forgetPins(h),
                          onRemove: () => _removeHost(h),
                        ),
                      ),
                  ],
                );
              },
            ),
            const SizedBox(height: 16),
            SizedBox(
              height: 44,
              child: FilledButton(
                onPressed: _busy ? null : _newMachine,
                child: _busy
                    ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator())
                    : Text(context.l10n.newMachine),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              context.l10n.keysInKeystore,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: c.textDim),
            ),
            const VersionLink(),
          ],
        ),
        ),
      ),
    );
  }
}


class _HostMenu extends StatelessWidget {
  final SavedHost host;
  final ValueNotifier<ProbeState> probe;
  final VoidCallback onTap;
  final VoidCallback onEdit;
  final VoidCallback onDuplicate;
  final VoidCallback onForgetKey;
  final VoidCallback onRemove;

  const _HostMenu({
    required this.host,
    required this.probe,
    required this.onTap,
    required this.onEdit,
    required this.onDuplicate,
    required this.onForgetKey,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      onLongPress: () => _menu(context),
      child: Stack(
        children: [
          ValueListenableBuilder<ProbeState>(
            valueListenable: probe,
            builder: (context, probe, _) {
              final state = probe.status;
              final latency = state == ProbeStatus.online
                  ? '${probe.latency?.inMilliseconds ?? 0} ms'
                  : state == ProbeStatus.checking
                      ? '…'
                      : context.l10n.noResponse;
              final hint = state == ProbeStatus.offline && looksLikeTailscale(host.hostname)
                  ? ' · ${context.l10n.tailscaleOnHint}'
                  : '';
              return HostCard(
                name: host.name,
                state: state == ProbeStatus.online
                    ? AgentState.online
                    : state == ProbeStatus.checking
                        ? AgentState.working
                        : AgentState.offline,
                latency: latency,
                address: '${host.username}@${host.hostname}:${host.port}$hint',
                tags: looksLikeTailscale(host.hostname) ? const ['Tailscale'] : const [],
              );
            },
          ),
          Positioned(
            right: 4,
            top: 4,
            child: PopupMenuButton<String>(
              icon: const Icon(Icons.more_vert, size: 20),
              onSelected: (v) {
                switch (v) {
                  case 'edit':
                    onEdit();
                  case 'duplicate':
                    onDuplicate();
                  case 'forget':
                    onForgetKey();
                  case 'remove':
                    onRemove();
                }
              },
              itemBuilder: (_) => [
                PopupMenuItem(value: 'edit', child: Text(context.l10n.edit)),
                PopupMenuItem(value: 'duplicate', child: Text(context.l10n.duplicate)),
                PopupMenuItem(value: 'forget', child: Text(context.l10n.forgetHostKey)),
                PopupMenuItem(value: 'remove', child: Text(context.l10n.remove)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _menu(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (_) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(title: Text(context.l10n.edit), onTap: () { Navigator.pop(context); onEdit(); }),
            ListTile(title: Text(context.l10n.duplicate), onTap: () { Navigator.pop(context); onDuplicate(); }),
            ListTile(title: Text(context.l10n.forgetHostKey), onTap: () { Navigator.pop(context); onForgetKey(); }),
            ListTile(title: Text(context.l10n.remove), onTap: () { Navigator.pop(context); onRemove(); }),
          ],
        ),
      ),
    );
  }
}

class _ErrorCard extends StatelessWidget {
  final String message;
  final String actionLabel;
  final VoidCallback onAction;
  final VoidCallback onDismiss;

  const _ErrorCard({
    required this.message,
    required this.actionLabel,
    required this.onAction,
    required this.onDismiss,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.lc;
    return LittCard(
      borderColor: c.danger,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.error_outline, size: 18, color: c.danger),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  context.l10n.somethingFailed,
                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                ),
              ),
              IconButton(
                onPressed: onDismiss,
                tooltip: context.l10n.dismissError,
                icon: const Icon(Icons.close),
              ),
            ],
          ),
          Text(message, style: TextStyle(fontSize: 12, color: c.textDim)),
          const SizedBox(height: 10),
          SizedBox(
            height: 44,
            width: double.infinity,
            child: OutlinedButton(onPressed: onAction, child: Text(actionLabel)),
          ),
        ],
      ),
    );
  }
}

class _MachineForm extends StatefulWidget {
  final SavedHost? existing;
  final HostSecret secret;
  final Future<void> Function(SshHost host, HostSecret secret, bool remember)
  onConnect;

  const _MachineForm({
    required this.existing,
    required this.secret,
    required this.onConnect,
  });

  @override
  State<_MachineForm> createState() => _MachineFormState();
}

class _MachineFormState extends State<_MachineForm> {
  final _form = GlobalKey<FormState>();
  late final host = TextEditingController(text: widget.existing?.hostname);
  late final user = TextEditingController(text: widget.existing?.username);
  late final port = TextEditingController(
    text: '${widget.existing?.port ?? 22}',
  );
  late final password = TextEditingController(text: widget.secret.password);
  final keyPem = TextEditingController();
  late final _hasSavedKey = widget.secret.privateKey?.isNotEmpty == true;
  bool _useSavedKey = true;
  Object? _error;
  late bool _remember;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _remember =
        widget.secret.password?.isNotEmpty == true || _hasSavedKey;
  }

  @override
  void dispose() {
    host.dispose();
    user.dispose();
    port.dispose();
    password.dispose();
    keyPem.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || !_form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    final replacementKey = keyPem.text.trim();
    try {
      await widget.onConnect(
        SshHost(
          hostname: host.text.trim(),
          port: int.parse(port.text.trim()),
          username: user.text.trim(),
        ),
        HostSecret(
          password: password.text.isEmpty ? null : password.text,
          privateKey: replacementKey.isNotEmpty
              ? replacementKey
              : (_hasSavedKey && _useSavedKey
                    ? widget.secret.privateKey
                    : null),
        ),
        _remember,
      );
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _forgetChangedKey(HostKeyMismatchError mismatch) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.forgetHostKeyQuestion),
        content: Text(
          context.l10n.forgetHostKeyDetails(mismatch.pinned, mismatch.presented),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.l10n.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.l10n.forgetKey),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      final hostPort = mismatch.hostPort.split(':');
      await SecureHostRepository().removeHostKeyPins(
        hostPort.sublist(0, hostPort.length - 1).join(':'),
        int.parse(hostPort.last),
      );
      if (mounted) setState(() => _error = null);
    } catch (_) {
      if (mounted) setState(() => _error = const _HostKeyResetException());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.lc;
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        16,
        0,
        16,
        MediaQuery.of(context).viewInsets.bottom + 16,
      ),
      child: Form(
        key: _form,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.existing == null ? context.l10n.newMachine : context.l10n.editMachine,
              style: const TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.66,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              context.l10n.sshOrTailscaleHost,
              style: TextStyle(fontSize: 12, color: c.textDim),
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: host,
              decoration: InputDecoration(
                labelText: context.l10n.hostField,
              ),
              validator: (v) =>
                  (v == null || v.trim().isEmpty) ? context.l10n.requiredField : null,
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    controller: user,
                    decoration: InputDecoration(labelText: context.l10n.userField),
                    validator: (v) =>
                        (v == null || v.trim().isEmpty) ? context.l10n.requiredField : null,
                  ),
                ),
                const SizedBox(width: 12),
                SizedBox(
                  width: 90,
                  child: TextFormField(
                    controller: port,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(labelText: context.l10n.portField),
                    validator: (v) {
                      final n = int.tryParse((v ?? '').trim());
                      return (n == null || n < 1 || n > 65535)
                          ? '1-65535'
                          : null;
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: password,
              obscureText: true,
              decoration: InputDecoration(
                labelText: context.l10n.passwordField,
                helperText: context.l10n.passwordHint,
              ),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: keyPem,
              maxLines: 5,
              style: const TextStyle(
                fontFamily: 'JetBrains Mono',
                fontSize: 12,
              ),
              autocorrect: false,
              enableSuggestions: false,
              onChanged: _hasSavedKey ? (_) => setState(() {}) : null,
              decoration: InputDecoration(
                labelText: context.l10n.privateKeyField,
                alignLabelWithHint: true,
                helperText: _hasSavedKey && keyPem.text.trim().isEmpty
                    ? (_useSavedKey
                          ? context.l10n.savedKeyHelper
                          : context.l10n.savedKeyWillBeRemoved)
                    : null,
              ),
            ),
            if (_hasSavedKey && keyPem.text.trim().isEmpty)
              TextButton(
                onPressed: _busy
                    ? null
                    : () => setState(() => _useSavedKey = !_useSavedKey),
                child: Text(
                  _useSavedKey ? context.l10n.removeSavedKey : context.l10n.keepSavedKey,
                ),
              ),
            SwitchListTile(
              title: Text(
                context.l10n.rememberCredentials,
                style: const TextStyle(fontSize: 12),
              ),
              value: _remember,
              onChanged: _busy
                  ? null
                  : (value) => setState(() => _remember = value),
            ),
            if (_error case final error?)
              Semantics(
                liveRegion: true,
                child: Text(
                  _connectionErrorMessage(error, context.l10n),
                  style: TextStyle(color: c.danger),
                ),
              ),
            if (_error case final HostKeyMismatchError mismatch)
              TextButton(
                onPressed: _busy ? null : () => _forgetChangedKey(mismatch),
                child: Text(context.l10n.forgetHostKey),
              ),
            const SizedBox(height: 8),
            SizedBox(
              height: 44,
              width: double.infinity,
              child: FilledButton(
                onPressed: _busy ? null : _submit,
                child: _busy
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(),
                      )
                    : Text(context.l10n.connect),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
