import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:littup/herdr/herdr_service.dart';
import 'package:littup/hooks/deep_link.dart';
import 'package:littup/ssh/ssh_connection.dart';
import 'package:littup/theme/littup_themes.dart';
import 'package:littup/ui/session_picker.dart';
import 'package:littup/ui/terminal_screen.dart';
import 'package:littup/ui/widgets/cockpit.dart';
import 'package:xterm/xterm.dart' show Terminal;

final themeNotifier = ValueNotifier<LittupTheme>(littupThemes.first);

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

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const LittupApp());
  // Background init; failures must never block the first frame.
  Future.microtask(() async {
    try {
      await initNotifications();
    } catch (_) {}
    try {
      await loadPersistedTheme();
    } catch (_) {}
  });
}

class LittupApp extends StatelessWidget {
  final dynamic notifications;
  const LittupApp({super.key, this.notifications});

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
          home: const ConnectScreen(),
        ),
      ),
    );
  }
}

class ConnectScreen extends StatefulWidget {
  const ConnectScreen({super.key});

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

class _ConnectScreenState extends State<ConnectScreen> {
  final _form = GlobalKey<FormState>();
  final _host = TextEditingController();
  final _port = TextEditingController(text: '22');
  final _user = TextEditingController();
  final _password = TextEditingController();
  final _keyPem = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _host.dispose();
    _port.dispose();
    _user.dispose();
    _password.dispose();
    _keyPem.dispose();
    super.dispose();
  }

  Future<void> _connect() async {
    if (!_form.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    SshConnection? conn;
    try {
      final host = SshHost(
        hostname: _host.text.trim(),
        port: int.parse(_port.text.trim()),
        username: _user.text.trim(),
      );
      conn = await SshConnection.connect(
        host: host,
        password: _password.text.isEmpty ? null : _password.text,
        privateKeyPem: _keyPem.text.isEmpty ? null : _keyPem.text,
        // Uses SecureHostKeyStore (Keystore) by default; in-memory would
        // re-TOFU on every cold start and accept MITM (review #1).
        onHostKeyMismatch: (presented, pinned) async {
          if (mounted) {
            final store = SecureHostKeyStore();
            final base = '${_host.text.trim()}:${_port.text.trim()}';
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  'Host key changed!\nPinned: $pinned\nPresented: $presented',
                ),
                duration: const Duration(seconds: 10),
                action: SnackBarAction(
                  label: 'Trust new key',
                  onPressed: () {
                    // Pin keys are stored as "host:port (type)".
                    for (final t in [
                      'ssh-rsa',
                      'ssh-ed25519',
                      'ecdsa-sha2-nistp256',
                      'ecdsa-sha2-nistp384',
                      'ecdsa-sha2-nistp521',
                    ]) {
                      store.remove('$base ($t)');
                    }
                  },
                ),
              ),
            );
          }
          return false;
        },
      );
      final activeConn = conn;
      final herdr = HerdrClient(activeConn);
      final prefix = await herdr.loadPrefix();
      final sessions = await herdr.listRunning();
      if (!mounted) {
        await conn.close();
        return;
      }
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => SessionPicker(
            sessions: sessions,
            onAttach: (name) async {
              final cmd = HerdrClient.buildAttachCommand(name, sessions);
              await Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => TerminalScreen(
                    title: name ?? 'herdr',
                    prefix: prefix,
                    theme: themeNotifier.value,
                    openSession: (terminal) => _openPty(activeConn, cmd, terminal),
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
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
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

  Future<void> _newMachine() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => Padding(
        padding: EdgeInsets.only(
          left: 16,
          right: 16,
          bottom: MediaQuery.of(context).viewInsets.bottom + 16,
        ),
        child: _MachineForm(
          onConnect: _connect,
          host: _host,
          user: _user,
          port: _port,
          password: _password,
          keyPem: _keyPem,
          busy: _busy,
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
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Text('Suas máquinas', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, letterSpacing: -0.66)),
            const SizedBox(height: 4),
            Text('2 online \u00b7 1 offline', style: TextStyle(fontFamily: 'JetBrains Mono', fontSize: 10.5, color: c.textDim)),
            const SizedBox(height: 16),
            if (_error != null)
              _ErrorCard(message: _error!, onRetry: _newMachine),
            if (_error != null) const SizedBox(height: 12),
            const HostCard(
              name: 'desktop-home',
              state: AgentState.working,
              latency: '12ms',
              address: 'richizo@192.168.1.10:22',
              tags: ['Herdr', 'Tailscale', '2 sessões'],
              selected: true,
            ),
            const SizedBox(height: 10),
            const HostCard(
              name: 'laptop-lab',
              state: AgentState.offline,
              latency: '—',
              address: 'richizo@100.64.0.10:22',
              tags: ['Tailscale'],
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
          ],
        ),
      ),
    );
  }
}

class _ErrorCard extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;
  const _ErrorCard({required this.message, required this.onRetry});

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
              const Text('Algo falhou aqui', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
            ],
          ),
          const SizedBox(height: 6),
          Text(message, style: TextStyle(fontSize: 12, color: c.textDim), maxLines: 2, overflow: TextOverflow.ellipsis),
          const SizedBox(height: 4),
          Text('Confira a conexão e tente de novo.', style: TextStyle(fontSize: 12, color: c.textDim)),
          const SizedBox(height: 10),
          SizedBox(
            height: 44,
            width: double.infinity,
            child: OutlinedButton(onPressed: onRetry, child: const Text('Tentar de novo')),
          ),
        ],
      ),
    );
  }
}

class _MachineForm extends StatelessWidget {
  final VoidCallback onConnect;
  final TextEditingController host;
  final TextEditingController user;
  final TextEditingController port;
  final TextEditingController password;
  final TextEditingController keyPem;
  final bool busy;

  const _MachineForm({
    required this.onConnect,
    required this.host,
    required this.user,
    required this.port,
    required this.password,
    required this.keyPem,
    required this.busy,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.lc;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Nova máquina', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, letterSpacing: -0.66)),
        const SizedBox(height: 4),
        Text('SSH ou Tailscale host', style: TextStyle(fontSize: 12, color: c.textDim)),
        const SizedBox(height: 16),
        TextFormField(
          controller: host,
          decoration: const InputDecoration(labelText: 'Host (IP, tailnet IP or MagicDNS)'),
          validator: (v) => (v == null || v.trim().isEmpty) ? 'Required' : null,
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(child: TextFormField(controller: user, decoration: const InputDecoration(labelText: 'User'))),
            const SizedBox(width: 12),
            SizedBox(width: 90, child: TextFormField(controller: port, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Port'))),
          ],
        ),
        const SizedBox(height: 12),
        TextFormField(
          controller: password,
          obscureText: true,
          decoration: const InputDecoration(labelText: 'Password (leave empty for key auth)'),
        ),
        const SizedBox(height: 12),
        TextFormField(
          controller: keyPem,
          maxLines: 5,
          style: const TextStyle(fontFamily: 'JetBrains Mono', fontSize: 12),
          decoration: const InputDecoration(labelText: 'Private key PEM (optional)', alignLabelWithHint: true),
        ),
        const SizedBox(height: 16),
        SizedBox(
          height: 44,
          width: double.infinity,
          child: FilledButton(
            onPressed: busy ? null : onConnect,
            child: busy ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator()) : const Text('Conectar'),
          ),
        ),
      ],
    );
  }
}
