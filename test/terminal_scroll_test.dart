import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xterm/xterm.dart';

import 'package:littup/l10n/l10n.dart';
import 'package:littup/theme/littup_themes.dart';
import 'package:littup/ui/terminal_screen.dart';

void main() {
  testWidgets('swiping a full-screen app sends standard wheel codes', (
    tester,
  ) async {
    final sent = <String>[];
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: littupThemes.first.toThemeData(),
      home: TerminalScreen(
        title: 'herdr',
        openSession: (terminal) async {
          // Alternate screen with SGR mouse reporting, as Herdr sets it up.
          terminal.write('\x1b[?1049h\x1b[?1002h\x1b[?1006h');
          return TerminalBridge(write: (b) => sent.add(utf8.decode(b)));
        },
      ),
    ));
    await tester.pumpAndSettle();

    Future<Set<String>> swipe(double dy) async {
      sent.clear();
      await tester.fling(find.byType(TerminalView), Offset(0, dy), 900);
      await tester.pumpAndSettle();
      return {for (final s in sent) s.split(';').first};
    }

    expect(await swipe(200), {'\x1b[<64'});
    expect(await swipe(-200), {'\x1b[<65'});
  });

  test('wheel codes are fixed in every report mode, clicks untouched', () {
    String report(String mode, TerminalMouseButton button) {
      final out = <String>[];
      final terminal = Terminal(mouseHandler: const WheelFixMouseHandler())
        ..onOutput = out.add
        ..write('\x1b[?1002h$mode');
      terminal.mouseInput(
          button, TerminalMouseButtonState.down, const CellOffset(0, 0));
      return out.single;
    }

    expect(report('\x1b[?1006h', TerminalMouseButton.wheelUp), '\x1b[<64;1;1M');
    expect(report('\x1b[?1006h', TerminalMouseButton.left), '\x1b[<0;1;1M');
    expect(report('\x1b[?1015h', TerminalMouseButton.wheelDown), '\x1b[97;1;1M');
    expect(report('', TerminalMouseButton.wheelUp).substring(0, 4), '\x1b[M`');
  });
}
