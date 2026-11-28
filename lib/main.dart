import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'package:littup/herdr/herdr_service.dart';
import 'package:littup/ssh/ssh_connection.dart';
import 'package:littup/ui/session_picker.dart';
import 'package:littup/ui/terminal_screen.dart';

void main() => runApp(const LittupApp());

class LittupApp extends StatelessWidget {
  const LittupApp({super.key});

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
    try {
      final host = SshHost(
        hostname: _host.text.trim(),
        port: int.parse(_port.text.trim()),
        username: _user.text.trim(),
      );
      final conn = await SshConnection.connect(
        host: host,
        password: _password.text.isEmpty ? null : _password.text,
        privateKeyPem: _keyPem.text.isEmpty ? null : _keyPem.text,
        hostKeyStore: InMemoryHostKeyStore(),
        onHostKeyMismatch: (presented, pinned) async {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  'Host key changed!\nPinned: $pinned\nPresented: $presented',
                ),
                duration: const Duration(seconds: 8),
              ),
            );
          }
          return false;
        },
      );
      final herdr = HerdrClient(conn);
      final sessions = await herdr.listRunning();
      if (!mounted) return;
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => SessionPicker(
            sessions: sessions,
            onAttach: (name) async {
              final cmd = HerdrClient.buildAttachCommand(name, sessions);
              await Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => TerminalScreen(
                    title: name ?? 'shell',
                    openSession: (terminal) async {
                      final session = await conn.openPty(
                        command: cmd,
                        width: terminal.viewWidth,
                        height: terminal.viewHeight,
                      );
                      session.stdout.listen(
                        (bytes) => terminal.write(
                          utf8.decode(bytes, allowMalformed: true),
                        ),
                      );
                      terminal.onOutput = (data) {
                        session.write(Uint8List.fromList(utf8.encode(data)));
                      };
                      terminal.onResize = (w, h, pw, ph) {
                        session.resizeTerminal(w, h, pw, ph);
                      };
                      return TerminalBridge(
                        write: (bytes) =>
                            session.write(Uint8List.fromList(bytes)),
                        resize: (w, h) => session.resizeTerminal(w, h),
                        close: () async => session.close(),
                      );
                    },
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
