import 'dart:async';
import 'dart:io';

import 'package:dartssh2/dartssh2.dart' show SSHAuthAbortError, SSHAuthFailError, SSHSession;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:littup/herdr/herdr_service.dart';
import 'package:littup/hosts/host_connector.dart';
import 'package:littup/hosts/host_repository.dart';
import 'package:littup/hosts/saved_host.dart';
import 'package:littup/main.dart';
import 'package:littup/ssh/ssh_connection.dart';
import 'package:littup/ui/session_picker.dart';
import 'package:littup/ui/terminal_screen.dart';

const authFailure = 'SSH authentication failed. Check the password or private key.';
const passwordLabel = 'Password (optional)';
const keyLabel = 'Private key PEM (optional)';

const savedHost = SavedHost(
  id: 'a',
  name: 'My machine (copy)',
  hostname: '127.0.0.1',
  port: 22,
  username: 'user',
);

final class _OfflineProbes extends IOOverrides {
  @override
  Future<Socket> socketConnect(
    dynamic host,
    int port, {
    Object? sourceAddress,
    int sourcePort = 0,
    Duration? timeout,
  }) async =>
      throw const SocketException('No network in widget tests');
}

class _SshConnection implements SshConnection {
  var workspaceQueries = 0;
  final ptyCommands = <String>[];
  final events = <String>[];
  String workspaces = '{"workspaces":[]}';
  bool rejectFocus = false;
  Completer<void>? focusGate;
  final bool missingHerdr;

  _SshConnection({required this.missingHerdr});
  var closed = false;

  @override
  bool get isClosed => closed;

  @override
  Future<void> ping() async {}

  @override
  Future<String> execute(String command) async {
    if (missingHerdr) throw StateError('raw remote diagnostic');
    expect(closed, isFalse);
    if (command == HerdrClient.remoteCommand('herdr workspace focus wM')) {
      if (rejectFocus) throw const SshExitError(1);
      await focusGate?.future;
      events.add('focus wM');
      return '';
    }
    expect(command, HerdrClient.remoteCommand('herdr workspace list'));
    workspaceQueries++;
    return workspaces;
  }

  @override
  Future<SSHSession> openPty({
    required String command,
    required int width,
    required int height,
  }) async {
    ptyCommands.add(command);
    events.add('attach');
    throw StateError('no PTY in widget tests');
  }

  @override
  Future<void> close() async => closed = true;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Connector extends HostConnector {
  final connections = <_SshConnection>[];
  var redials = 0;

  @override
  Future<SshConnection> redial({
    required SshHost host,
    String? password,
    String? privateKeyPem,
  }) async {
    redials++;
    final connection = _SshConnection(missingHerdr: false)
      ..workspaces = workspaces;
    connections.add(connection);
    return connection;
  }
  final credentials = <HostSecret>[];
  bool rejectConnection = false;
  Object? connectError;
  List<HerdrSessionInfo> sessions = const [];
  String workspaces = '{"workspaces":[]}';
  bool rejectFocus = false;
  Completer<void>? focusGate;
  bool missingHerdr = false;
  HostKeyMismatchError? mismatch;

  @override
  Future<ConnectResult> connect({
    required String hostname,
    required int port,
    required String username,
    String? password,
    String? privateKeyPem,
    HostKeyStore? hostKeyStore,
  }) async {
    credentials.add(HostSecret(password: password, privateKey: privateKeyPem));
    if (rejectConnection) throw SSHAuthFailError('Authentication rejected');
    if (mismatch case final error?) throw error;
    if (connectError case final error?) throw error;
    final connection = _SshConnection(missingHerdr: missingHerdr);
    connection
      ..workspaces = workspaces
      ..rejectFocus = rejectFocus
      ..focusGate = focusGate;
    connections.add(connection);
    if (missingHerdr) {
      try {
        await HerdrClient(connection).listRunning();
      } finally {
        await connection.close();
      }
    }
    return ConnectResult(
      connection: connection,
      prefix: const HerdrPrefix(),
      sessions: sessions,
    );
  }
}

class _Repository extends InMemoryHostRepository {
  bool rejectNextSecretWrite = false;

  @override
  Future<void> putSecret(String id, String kind, String? value) async {
    if (rejectNextSecretWrite) {
      rejectNextSecretWrite = false;
      throw StateError('secure store write failed');
    }
    await super.putSecret(id, kind, value);
  }
}

Finder field(String label) => find.widgetWithText(TextFormField, label);

// Status LEDs pulse continuously, so advance the route animation by duration.
Future<void> advanceRoute(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
  await tester.pump();
}

Future<void> editHost(WidgetTester tester) async {
  await tester.tap(find.byType(PopupMenuButton<String>));
  await advanceRoute(tester);
  await tester.tap(find.text('Edit'));
  await advanceRoute(tester);
}

Future<void> tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await advanceRoute(tester);
}

Future<void> submit(WidgetTester tester) async {
  FocusManager.instance.primaryFocus?.unfocus();
  await advanceRoute(tester);
  await tapVisible(tester, find.text('Connect'));
  expect(find.byType(SessionPicker), findsOneWidget);
}

Future<void> returnToHosts(WidgetTester tester) async {
  Navigator.of(tester.element(find.byType(SessionPicker))).pop();
  await advanceRoute(tester);
  expect(find.byType(ConnectScreen), findsOneWidget);
}

void main() {
  late _Repository repo;
  late _Connector connector;

  setUp(() async {
    IOOverrides.global = _OfflineProbes();
    repo = _Repository();
    connector = _Connector();
    await repo.upsert(savedHost);
  });

  tearDown(() => IOOverrides.global = null);

  Future<void> launch(WidgetTester tester, {bool remember = true}) async {
    if (remember) {
      await repo.putSecret(savedHost.id, 'password', 'test-password');
      await repo.putSecret(savedHost.id, 'key', 'test-key');
    }
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      LittupApp(repository: repo, connector: connector),
    );
    await advanceRoute(tester);
  }

  testWidgets('saved host reconnects twice and returns to the same screen', (
    tester,
  ) async {
    await launch(tester);
    final screen = tester.element(find.byType(ConnectScreen));
    for (var attempt = 0; attempt < 2; attempt++) {
      await tapVisible(tester, find.text(savedHost.name));
      expect(find.byType(SessionPicker), findsOneWidget);
      expect(connector.credentials.last.password, 'test-password');
      expect(connector.credentials.last.privateKey, 'test-key');
      await returnToHosts(tester);
      expect(tester.element(find.byType(ConnectScreen)), same(screen));
      expect(connector.connections.last.closed, isTrue);
    }
    final secret = await repo.getSecret(savedHost.id);
    expect(secret.password, 'test-password');
    expect(secret.privateKey, 'test-key');
    expect((await repo.list()).single.id, savedHost.id);
  });

  testWidgets('new form switch changes do not clear credentials on edit', (
    tester,
  ) async {
    await launch(tester);
    await tapVisible(tester, find.text('New machine'));
    await tester.enterText(
        field('Host (IP, tailnet IP or MagicDNS)'), '127.0.0.2');
    await tester.enterText(field('User'), 'new-user');
    await tapVisible(tester, find.byType(SwitchListTile));
    await tapVisible(tester, find.byType(SwitchListTile));
    await submit(tester);
    await returnToHosts(tester);

    await tester.tap(find.byType(PopupMenuButton<String>).first);
    await advanceRoute(tester);
    await tapVisible(tester, find.text('Edit'));
    expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        isTrue);
    expect(
      tester.widget<TextFormField>(field(passwordLabel)).controller!.text,
      'test-password',
    );
    expect(
      tester.widget<TextFormField>(field(keyLabel)).controller!.text,
      isEmpty,
    );
    expect(
        find.text('Key saved. Paste another to replace it.'), findsOneWidget);
    expect(find.text('test-key'), findsNothing);
    await submit(tester);
    await returnToHosts(tester);
    expect(connector.credentials.last.privateKey, 'test-key');
    final secret = await repo.getSecret(savedHost.id);
    expect(secret.password, 'test-password');
    expect(secret.privateKey, 'test-key');
  });

  testWidgets('dismissing edit or failing SSH preserves secrets until success',
      (
    tester,
  ) async {
    await launch(tester);
    await editHost(tester);
    await tapVisible(tester, find.byType(SwitchListTile));
    Navigator.of(tester.element(find.byType(SwitchListTile))).pop();
    await advanceRoute(tester);
    expect((await repo.getSecret(savedHost.id)).password, 'test-password');

    await editHost(tester);
    expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        isTrue);
    await tapVisible(tester, find.byType(SwitchListTile));
    connector.rejectConnection = true;
    await tapVisible(tester, find.text('Connect'));
    expect(find.byType(SessionPicker), findsNothing);
    expect(
      find.descendant(
          of: find.byType(BottomSheet), matching: find.text(authFailure)),
      findsOneWidget,
    );
    expect((await repo.getSecret(savedHost.id)).privateKey, 'test-key');

    connector.rejectConnection = false;
    await submit(tester);
    await returnToHosts(tester);
    expect(connector.credentials.last.password, 'test-password');
    final secret = await repo.getSecret(savedHost.id);
    expect(secret.password, isNull);
    expect(secret.privateKey, isNull);
  });

  testWidgets('interrupted authentication does not blame the credentials', (
    tester,
  ) async {
    await launch(tester);
    connector.connectError = SSHAuthAbortError('Authentication timed out');
    await tester.tap(find.text(savedHost.name));
    await tester.pumpAndSettle();

    expect(find.textContaining('interrupted before authentication'),
        findsOneWidget);
    expect(find.text(authFailure), findsNothing);
  });

  testWidgets('Tailscale SSH timeout mentions check mode', (tester) async {
    await launch(tester);
    connector.connectError = const TailscaleSshAuthTimeout();
    await tester.tap(find.text(savedHost.name));
    await tester.pumpAndSettle();

    expect(find.textContaining('“check” mode'), findsOneWidget);
  });

  testWidgets('attaching a session finds herdr outside the SSH PATH', (
    tester,
  ) async {
    await launch(tester);
    connector.sessions = const [
      HerdrSessionInfo(name: 'default', isDefault: true, running: true),
    ];
    await tapVisible(tester, find.text(savedHost.name));
    await tapVisible(tester, find.text('default'));

    expect(connector.connections.single.ptyCommands, [
      HerdrClient.remoteCommand('herdr'),
    ]);

    // Let the terminal's pending reconnect delay fire after it is closed.
    Navigator.of(tester.element(find.byType(TerminalScreen))).pop();
    await advanceRoute(tester);
    await tester.pump(const Duration(seconds: 10));
  });

  Future<_SshConnection> openWorkspace(WidgetTester tester) async {
    await launch(tester);
    connector.sessions = const [
      HerdrSessionInfo(name: 'default', isDefault: true, running: true),
    ];
    connector.workspaces =
        '{"workspaces":[{"workspace_id":"wM","label":"littup","tab_count":1}]}';
    await tapVisible(tester, find.text(savedHost.name));
    await tapVisible(tester, find.text('littup'));
    return connector.connections.single;
  }

  Future<void> closeTerminal(WidgetTester tester) async {
    Navigator.of(tester.element(find.byType(TerminalScreen))).pop();
    await advanceRoute(tester);
    // Let the terminal's pending reconnect delay fire after it is closed.
    await tester.pump(const Duration(seconds: 10));
  }

  testWidgets('opening a workspace focuses it before attaching', (tester) async {
    final connection = await openWorkspace(tester);

    expect(connection.events.take(2), ['focus wM', 'attach']);
    await closeTerminal(tester);
  });

  testWidgets('a failed focus is reported and still attaches', (tester) async {
    connector.rejectFocus = true;
    final connection = await openWorkspace(tester);

    expect(connection.events.first, 'attach');
    expect(find.textContaining('Could not focus'), findsOneWidget);
    await closeTerminal(tester);
  });

  testWidgets('going back while focusing does not open a terminal', (
    tester,
  ) async {
    final gate = connector.focusGate = Completer<void>();
    final connection = await openWorkspace(tester);

    Navigator.of(tester.element(find.byType(SessionPicker))).pop();
    await advanceRoute(tester);
    gate.complete();
    await advanceRoute(tester);

    expect(find.byType(TerminalScreen), findsNothing);
    expect(connection.ptyCommands, isEmpty);
  });

  testWidgets('Herdr PATH error is actionable and can be dismissed',
      (tester) async {
    await launch(tester);
    connector.missingHerdr = true;
    await tapVisible(tester, find.text(savedHost.name));
    expect(find.textContaining('~/.local/bin'), findsOneWidget);
    expect(find.textContaining('raw remote diagnostic'), findsNothing);

    await tapVisible(tester, find.byTooltip('Dismiss error'));
    expect(find.textContaining('~/.local/bin'), findsNothing);
    expect(find.text(savedHost.name), findsOneWidget);
  });

  testWidgets('changed host key warns in the sheet and requires confirmation', (
    tester,
  ) async {
    const endpoint = '127.0.0.1:22 (ssh-ed25519)';
    const otherEndpoint = '127.0.0.2:22 (ssh-ed25519)';
    const otherType = '127.0.0.1:22 (ecdsa-sha2-nistp256)';
    FlutterSecureStorage.setMockInitialValues({
      'known_host:$endpoint': 'SHA256:old',
      'known_host:$otherType': 'SHA256:old-ecdsa',
      'known_host:$otherEndpoint': 'SHA256:other',
    });
    final store = SecureHostKeyStore();
    await launch(tester);
    connector.mismatch = HostKeyMismatchError(
      hostKey: endpoint,
      pinned: 'SHA256:old',
      presented: 'SHA256:new',
    );

    await editHost(tester);
    await tapVisible(tester, find.text('Connect'));
    expect(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.textContaining('The SSH host key changed.'),
      ),
      findsOneWidget,
    );
    expect(find.byType(SessionPicker), findsNothing);

    await tapVisible(tester, find.text('Forget host key'));
    expect(find.textContaining('SHA256:old'), findsOneWidget);
    expect(find.textContaining('SHA256:new'), findsOneWidget);
    await tapVisible(tester, find.text('Cancel'));
    expect(await store.get(endpoint), 'SHA256:old');
    expect(await store.get(otherType), 'SHA256:old-ecdsa');

    await tapVisible(tester, find.text('Forget host key'));
    await tapVisible(tester, find.text('Forget key'));
    expect(await store.get(endpoint), isNull);
    expect(await store.get(otherType), isNull);
    expect(await store.get(otherEndpoint), 'SHA256:other');
    expect(connector.credentials, hasLength(1));
  });

  testWidgets(
      'storage failure is distinguished from SSH failure and retry reuses the id',
      (
    tester,
  ) async {
    await launch(tester);
    await tapVisible(tester, find.text('New machine'));
    await tester.enterText(
        field('Host (IP, tailnet IP or MagicDNS)'), '127.0.0.2');
    await tester.enterText(field('User'), 'new-user');
    await tester.enterText(field(passwordLabel), 'new-password');
    await tapVisible(tester, find.byType(SwitchListTile));

    repo.rejectNextSecretWrite = true;
    await tapVisible(tester, find.text('Connect'));
    expect(find.textContaining('SSH connected, but the machine data could not be saved'),
        findsOneWidget);
    expect(find.byType(SessionPicker), findsNothing);
    expect(connector.connections.single.closed, isTrue);
    final saved =
        (await repo.list()).singleWhere((host) => host.id != savedHost.id);

    await submit(tester);
    await returnToHosts(tester);
    expect(await repo.list(), hasLength(2));
    expect((await repo.getSecret(saved.id)).password, 'new-password');
  });

  testWidgets('retry after saved connection failure opens the same host', (
    tester,
  ) async {
    await launch(tester);
    connector.rejectConnection = true;
    await tapVisible(tester, find.text(savedHost.name));
    expect(find.text(authFailure), findsOneWidget);

    await tapVisible(
        tester, find.widgetWithText(OutlinedButton, 'Edit machine'));
    expect(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('Edit machine'),
      ),
      findsOneWidget,
    );
    expect(
      tester
          .widget<TextFormField>(field('Host (IP, tailnet IP or MagicDNS)'))
          .controller!
          .text,
      savedHost.hostname,
    );
    await tester.enterText(field(passwordLabel), 'corrected-password');
    connector.rejectConnection = false;
    await submit(tester);
    await returnToHosts(tester);
    expect((await repo.list()).single.id, savedHost.id);
    expect((await repo.getSecret(savedHost.id)).password, 'corrected-password');
  });

  testWidgets('switching between password and PEM removes unused credentials', (
    tester,
  ) async {
    await repo.putSecret(savedHost.id, 'password', 'old-password');
    await launch(tester, remember: false);
    await editHost(tester);
    await tester.enterText(field(passwordLabel), '');
    await tester.enterText(field(keyLabel), 'replacement-key');
    await submit(tester);
    await returnToHosts(tester);
    expect(connector.credentials.last.password, isNull);
    expect(connector.credentials.last.privateKey, 'replacement-key');
    var stored = await repo.getSecret(savedHost.id);
    expect(stored.password, isNull);
    expect(stored.privateKey, 'replacement-key');

    await editHost(tester);
    await tester.enterText(field(keyLabel), 'rotated-key');
    await submit(tester);
    await returnToHosts(tester);
    expect(connector.credentials.last.privateKey, 'rotated-key');
    expect((await repo.getSecret(savedHost.id)).privateKey, 'rotated-key');

    await editHost(tester);
    await tapVisible(tester, find.text('Remove saved key'));
    await tester.enterText(field(passwordLabel), 'replacement-password');
    await submit(tester);
    await returnToHosts(tester);
    expect(connector.credentials.last.privateKey, isNull);
    stored = await repo.getSecret(savedHost.id);
    expect(stored.password, 'replacement-password');
    expect(stored.privateKey, isNull);
  });

  testWidgets('saved Tailscale SSH host reconnects without credentials', (
    tester,
  ) async {
    await launch(tester, remember: false);
    await tapVisible(tester, find.text(savedHost.name));

    expect(find.byType(SessionPicker), findsOneWidget);
    expect(find.byType(BottomSheet), findsNothing);
    expect(connector.credentials.single.password, isNull);
    expect(connector.credentials.single.privateKey, isNull);
    await returnToHosts(tester);
  });

  testWidgets('Tailscale SSH rejection does not prompt for credentials', (
    tester,
  ) async {
    await launch(tester, remember: false);
    connector.connectError = TailscaleSshAuthError(SSHAuthFailError('Denied'));
    await tapVisible(tester, find.text(savedHost.name));

    expect(find.textContaining('Check the tailnet SSH policy'), findsOneWidget);
    expect(find.textContaining('reach the server another way'), findsOneWidget);
    expect(find.byType(BottomSheet), findsNothing);
    expect(connector.credentials, hasLength(1));
  });

  testWidgets('OpenSSH prompts when a saved host has no credentials', (
    tester,
  ) async {
    await launch(tester, remember: false);
    connector.rejectConnection = true;
    await tapVisible(tester, find.text(savedHost.name));
    expect(find.byType(BottomSheet), findsOneWidget);
    expect(connector.credentials.single.password, isNull);
    expect(connector.credentials.single.privateKey, isNull);

    connector.rejectConnection = false;
    await tester.enterText(field('Port'), '2222');
    await tester.enterText(field(passwordLabel), 'new-password');
    await tapVisible(tester, find.byType(SwitchListTile));
    await submit(tester);
    await returnToHosts(tester);
    final edited = (await repo.list()).single;
    expect(edited.id, savedHost.id);
    expect(edited.name, savedHost.name);
    expect(edited.port, 2222);
    expect((await repo.getSecret(edited.id)).password, 'new-password');
    expect(connector.credentials.last.password, 'new-password');

    await tapVisible(tester, find.text('New machine'));
    await tester.enterText(
        field('Host (IP, tailnet IP or MagicDNS)'), '127.0.0.2');
    await tester.enterText(field('User'), 'other-user');
    await submit(tester);
    await returnToHosts(tester);
    final hosts = await repo.list();
    expect(hosts.map((host) => host.name), [savedHost.name, '127.0.0.2']);
    expect(hosts.map((host) => host.id).toSet(), hasLength(2));
  });

  testWidgets('connection pauses its hook in background and stops on back', (
    tester,
  ) async {
    await launch(tester);
    await tapVisible(tester, find.text(savedHost.name));
    final connection = connector.connections.single;
    // Initial picker snapshot and the hook's immediate poll.
    expect(connection.workspaceQueries, 2);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump(const Duration(seconds: 30));
    expect(connection.workspaceQueries, 2);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await advanceRoute(tester);
    expect(connection.workspaceQueries, 3);

    await returnToHosts(tester);
    await tester.pump(const Duration(seconds: 30));
    expect(connection.workspaceQueries, 3);
    expect(connection.closed, isTrue);
  });

  testWidgets('a dropped connection is dialed again on the next action', (
    tester,
  ) async {
    await launch(tester);
    await tapVisible(tester, find.text(savedHost.name));
    connector.connections.single.closed = true;

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await advanceRoute(tester);

    expect(connector.redials, 1);
    await returnToHosts(tester);
    expect(connector.connections.last.closed, isTrue);
  });
}
