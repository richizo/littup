import 'dart:async';
import 'dart:convert';
import 'dart:io' show SocketException;

import 'package:dartssh2/dartssh2.dart' show SSHAuthAbortError, SSHAuthFailError, SSHHostkeyError, SSHKeyDecodeError;
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter/services.dart';

import 'package:littup/herdr/herdr_service.dart';
import 'package:littup/hooks/deep_link.dart';
import 'package:littup/hooks/hook_service.dart';
import 'package:littup/hosts/host_connector.dart';
import 'package:littup/hosts/host_probe.dart';
import 'package:littup/hosts/host_repository.dart';
import 'package:littup/hosts/saved_host.dart';
import 'package:littup/ssh/ssh_connection.dart';
import 'package:littup/theme/littup_themes.dart';
import 'package:littup/ui/session_picker.dart';
import 'package:littup/ui/terminal_screen.dart';
import 'package:littup/ui/widgets/cockpit.dart';
import 'package:littup/ui/widgets/version_link.dart';
import 'package:xterm/xterm.dart' show Terminal;

final themeNotifier = ValueNotifier<LittupTheme>(littupThemes.first);
final workspacesNotifier = ValueNotifier<List<HerdrWorkspaceInfo>>([]);
FlutterLocalNotificationsPlugin? globalNotifications;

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
  const LittupApp({
    super.key,
    this.notifications,
    this.repository,
    this.connector,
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
        child: MaterialApp(
          title: 'littup',
          theme: theme.toThemeData(),
          home: ConnectScreen(
            repository: repository,
            connector: connector,
          ),
        ),
      ),
    );
  }
}

class ConnectScreen extends StatefulWidget {
  final HostRepository? repository;
  final HostConnector? connector;
  const ConnectScreen({super.key, this.repository, this.connector});

  @override
  State<ConnectScreen> createState() => _ConnectScreenState();
}

Future<TerminalBridge> _openPty(
  SshConnection conn,
  String command,
  Terminal terminal,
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
    terminal.write('\r\n[session closed]\r\n');
  });
  return TerminalBridge(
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

String _connectionErrorMessage(Object error) => switch (error) {
  HerdrException(:final message) => message,
  HostKeyMismatchError() =>
    'A chave do host SSH mudou. A conexão foi interrompida. '
    'Use “Esquecer chave do host” somente se você confirmou que a troca é legítima.',
  TailscaleSshAuthError() =>
    'Esta máquina usa Tailscale SSH, que ignora senha e chave. '
    'Para usar senha ou chave, rode “sudo tailscale set --ssh=false” no servidor '
    'ou conecte em outra porta.',
  TailscaleSshAuthTimeout() =>
    'O Tailscale SSH não concluiu a autenticação a tempo. Se o tailnet usa o '
    'modo “check”, o LittUP ainda não exibe o link de aprovação: aprove por outro '
    'cliente SSH neste aparelho e tente novamente.',
  SSHHostkeyError() => 'Não foi possível verificar a chave do host SSH.',
  _HostKeyResetException() => 'Não foi possível esquecer a chave do host guardada.',
  _HostStorageException() =>
    'O SSH conectou, mas não foi possível salvar os dados da máquina neste aparelho.',
  SSHAuthFailError() =>
    'Falha na autenticação SSH. Confira a senha ou a chave privada.',
  SSHAuthAbortError() =>
    'A conexão SSH foi interrompida antes de autenticar. '
    'Confira a rede e tente novamente.',
  SSHKeyDecodeError() || FormatException() || UnsupportedError() =>
    'Confira o formato da chave privada PEM.',
  TimeoutException() =>
    'A conexão demorou demais. Confira se a máquina está acessível.',
  SocketException(:final osError) when osError?.errorCode == 111 =>
    'Conexão recusada. Confira se o sshd está rodando e a porta está correta.',
  SocketException() =>
    'Máquina inacessível. Confira a rede e se a VPN do Tailscale está ligada.',
  _ => 'Não foi possível conectar. Confira os dados da máquina e tente novamente.',
};

class _ConnectScreenState extends State<ConnectScreen> with WidgetsBindingObserver {
  bool _busy = false;
  bool _openingHost = false;
  bool _focusingWorkspace = false;
  ({String message, String actionLabel, VoidCallback action})? _error;
  late final HostRepository _repo = widget.repository ?? SecureHostRepository();
  final ValueNotifier<List<SavedHost>> _hostsNotifier = ValueNotifier([]);
  final ProbeController _probes = ProbeController();
  Timer? _probeTimer;
  HookService? _activeHook;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _refreshHosts();
    _startProbeTimer();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _probeTimer?.cancel();
      _activeHook?.stop();
    } else if (state == AppLifecycleState.resumed) {
      _refreshHosts();
      _startProbeTimer();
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

  void _startProbeTimer() {
    _probeTimer?.cancel();
    _probeTimer = Timer.periodic(const Duration(seconds: 30), (_) => _refreshHosts());
  }

  @override
  void dispose() {
    _activeHook?.stop();
    _probeTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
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
      conn = result.connection;
      final activeConn = result.connection;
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
                  builder: (_) => TerminalScreen(
                    title: name ?? 'herdr',
                    prefix: prefix,
                    theme: themeNotifier.value,
                    openSession: (terminal) => _openPty(
                      activeConn,
                      HerdrClient.remoteCommand(cmd),
                      terminal,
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
                ScaffoldMessenger.of(pickerContext).showSnackBar(const SnackBar(
                  content: Text('Não foi possível focar o workspace escolhido.'),
                ));
              }
              final cmd = HerdrClient.buildAttachCommand(null, sessions);
              await Navigator.of(pickerContext).push(
                MaterialPageRoute<void>(
                  builder: (_) => TerminalScreen(
                    title: 'herdr',
                    prefix: prefix,
                    theme: themeNotifier.value,
                    openSession: (terminal) => _openPty(
                      activeConn,
                      HerdrClient.remoteCommand(cmd),
                      terminal,
                    ),
                  ),
                ),
              );
            },
            onShell: () async {
              await Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => TerminalScreen(
                    title: 'shell',
                    prefix: prefix,
                    theme: themeNotifier.value,
                    openSession: (terminal) =>
                        _openPty(activeConn, 'sh -l', terminal),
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
                const Text(
                  'Aparência',
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, letterSpacing: -0.66),
                ),
                const SizedBox(height: 4),
                Text(
                  'O tema pinta o terminal e também o app inteiro.',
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
          message: 'Não foi possível ler as credenciais da máquina.',
          actionLabel: 'Tentar de novo',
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
    if (edit || !hasSecret) {
      if (!edit) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Credencial não salva. Digite senha ou chave.'),
          ),
        );
      }
      await _newMachine(existing: h, secret: secret);
      return;
    }
    try {
      await _connectWith(
        host: SshHost(hostname: h.hostname, port: h.port, username: h.username),
        secret: secret,
        hostId: h.id,
        existing: h,
      );
    } catch (error) {
      if (mounted) {
        setState(() => _error = (
          message: _connectionErrorMessage(error),
          actionLabel: 'Editar máquina',
          action: () => _editHost(h),
        ));
      }
    }
  }

  Future<void> _duplicateHost(SavedHost h) async {
    final copy = SavedHost(
      id: newHostId(),
      name: '${h.name} (cópia)',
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
        const SnackBar(content: Text('Chaves do host esquecidas.')),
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
            tooltip: 'Tema',
            onPressed: _pickTheme,
          ),
        ],
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _refreshHosts,
          child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Text('Suas máquinas', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, letterSpacing: -0.66)),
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
                  hosts.isEmpty ? 'Nenhuma máquina salva' : '$online online \u00b7 $offline offline',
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
                      'Nenhuma máquina ainda. Toque em "Nova máquina" para conectar.',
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
                    : const Text('Nova máquina'),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'chaves guardadas no Keystore do Android',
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
                      : 'sem resposta';
              final hint = state == ProbeStatus.offline && looksLikeTailscale(host.hostname)
                  ? ' · Tailscale está ligado?'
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
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'edit', child: Text('Editar')),
                PopupMenuItem(value: 'duplicate', child: Text('Duplicar')),
                PopupMenuItem(value: 'forget', child: Text('Esquecer chave do host')),
                PopupMenuItem(value: 'remove', child: Text('Remover')),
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
            ListTile(title: const Text('Editar'), onTap: () { Navigator.pop(context); onEdit(); }),
            ListTile(title: const Text('Duplicar'), onTap: () { Navigator.pop(context); onDuplicate(); }),
            ListTile(title: const Text('Esquecer chave do host'), onTap: () { Navigator.pop(context); onForgetKey(); }),
            ListTile(title: const Text('Remover'), onTap: () { Navigator.pop(context); onRemove(); }),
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
              const Expanded(
                child: Text(
                  'Algo falhou aqui',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                ),
              ),
              IconButton(
                onPressed: onDismiss,
                tooltip: 'Dispensar erro',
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
        title: const Text('Esquecer chave do host?'),
        content: Text(
          'Confirme a troca por um canal confiável antes de continuar.\n\n'
          'Impressão digital guardada: ${mismatch.pinned}\n'
          'Impressão digital recebida: ${mismatch.presented}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancelar'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Esquecer chave'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await SecureHostKeyStore().remove(mismatch.hostKey);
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
              widget.existing == null ? 'Nova máquina' : 'Editar máquina',
              style: const TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.66,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'SSH ou Tailscale host',
              style: TextStyle(fontSize: 12, color: c.textDim),
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: host,
              decoration: const InputDecoration(
                labelText: 'Host (IP, tailnet IP or MagicDNS)',
              ),
              validator: (v) =>
                  (v == null || v.trim().isEmpty) ? 'Required' : null,
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    controller: user,
                    decoration: const InputDecoration(labelText: 'User'),
                    validator: (v) =>
                        (v == null || v.trim().isEmpty) ? 'Required' : null,
                  ),
                ),
                const SizedBox(width: 12),
                SizedBox(
                  width: 90,
                  child: TextFormField(
                    controller: port,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Port'),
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
              decoration: const InputDecoration(
                labelText: 'Password (leave empty for key auth)',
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
                labelText: 'Private key PEM (optional)',
                alignLabelWithHint: true,
                helperText: _hasSavedKey && keyPem.text.trim().isEmpty
                    ? (_useSavedKey
                          ? 'Chave salva. Cole outra para substituir.'
                          : 'A chave salva será removida ao conectar.')
                    : null,
              ),
            ),
            if (_hasSavedKey && keyPem.text.trim().isEmpty)
              TextButton(
                onPressed: _busy
                    ? null
                    : () => setState(() => _useSavedKey = !_useSavedKey),
                child: Text(
                  _useSavedKey ? 'Remover chave salva' : 'Manter chave salva',
                ),
              ),
            SwitchListTile(
              title: const Text(
                'Lembrar credenciais neste aparelho',
                style: TextStyle(fontSize: 12),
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
                  _connectionErrorMessage(error),
                  style: TextStyle(color: c.danger),
                ),
              ),
            if (_error case final HostKeyMismatchError mismatch)
              TextButton(
                onPressed: _busy ? null : () => _forgetChangedKey(mismatch),
                child: const Text('Esquecer chave do host'),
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
                    : const Text('Conectar'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
