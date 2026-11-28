import 'package:flutter/material.dart';

void main() => runApp(const LittupApp());

class LittupApp extends StatelessWidget {
  const LittupApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'littup',
      theme: ThemeData.dark(),
      home: const HomeScreen(),
    );
  }
}

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('littup')),
      body: const Center(
        child: Text(
          'Connect SSH/Tailscale\nto a Herdr host\n\n(see ARCHITECTURE.md)',
          textAlign: TextAlign.center,
        ),
      ),
    );
  }
}
