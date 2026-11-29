import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'package:littup/herdr/herdr_service.dart';
import 'package:littup/hooks/deep_link.dart';
import 'package:littup/ssh/ssh_connection.dart';
import 'package:littup/ui/session_picker.dart';
import 'package:littup/ui/terminal_screen.dart';
import 'package:xterm/xterm.dart' show Terminal;

void main() async {
  final notifications = await initNotifications();
  runApp(LittupApp(notifications: notifications));
}

class LittupApp extends StatelessWidget {
  final dynamic notifications;
  const LittupApp({super.key, this.notifications});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'littup',
      theme: ThemeData.dark(),
      home: const ConnectScreen(),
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
            final key = '${_host.text.trim()}:${_port.text.trim()}';
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  'Host key changed!\nPinned: $pinned\nPresented: $presented',
                ),
                duration: const Duration(seconds: 10),
                action: SnackBarAction(
                  label: 'Trust new key',
                  onPressed: () {
                    // Forget all pins for this host (match by suffix).
                    store.remove(key);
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('littup')),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Text(
              'Connect to your machine\n(SSH or Tailscale host)',
              style: TextStyle(fontSize: 16),
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _host,
              decoration: const InputDecoration(
                labelText: 'Host (IP, tailnet IP or MagicDNS)',
                border: OutlineInputBorder(),
              ),
              validator: (v) =>
                  (v == null || v.trim().isEmpty) ? 'Required' : null,
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    controller: _user,
                    decoration: const InputDecoration(
                      labelText: 'User',
                      border: OutlineInputBorder(),
                    ),
                    validator: (v) =>
                        (v == null || v.trim().isEmpty) ? 'Required' : null,
                  ),
                ),
                const SizedBox(width: 12),
                SizedBox(
                  width: 90,
                  child: TextFormField(
                    controller: _port,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Port',
                      border: OutlineInputBorder(),
                    ),
                    validator: (v) {
                      final p = int.tryParse(v ?? '');
                      return (p == null || p < 1 || p > 65535)
                          ? '1-65535'
                          : null;
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _password,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: 'Password (leave empty for key auth)',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _keyPem,
              maxLines: 5,
              decoration: const InputDecoration(
                labelText: 'Private key PEM (optional)',
                border: OutlineInputBorder(),
                alignLabelWithHint: true,
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!, style: const TextStyle(color: Colors.red)),
            ],
            const SizedBox(height: 16),
            SizedBox(
              height: 48,
              child: ElevatedButton(
                onPressed: _busy ? null : _connect,
                child: _busy
                    ? const CircularProgressIndicator()
                    : const Text('Connect'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
