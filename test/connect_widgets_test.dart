import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:littup/hosts/host_repository.dart';
import 'package:littup/hosts/saved_host.dart';
import 'package:littup/main.dart';

void main() {
  testWidgets('empty submit shows validation and does not throw', (tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(LittupApp(repository: InMemoryHostRepository()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    await tester.tap(find.text('New machine'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    await tester.ensureVisible(find.text('Connect'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text('Connect'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('Required'), findsWidgets);
    expect(find.text('Connect'), findsOneWidget);
  });

  testWidgets('seeded host renders', (tester) async {
    final repo = InMemoryHostRepository();
    await repo.upsert(const SavedHost(id: 'a', name: 'desktop-home', hostname: '10.0.0.1', port: 22, username: 'u'));
    await repo.upsert(const SavedHost(id: 'b', name: 'laptop-lab', hostname: '10.0.0.2', port: 22, username: 'u'));
    await tester.pumpWidget(LittupApp(repository: repo));
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pump();
    // Let the 3s TCP probes time out (no network in tests).
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(seconds: 4));
    expect(find.text('desktop-home'), findsOneWidget);
    expect(find.text('laptop-lab'), findsOneWidget);
  });
}
