import 'dart:convert';

import 'package:littup/ssh/ssh_connection.dart';

// Herdr integration via SSH exec + PTY attach.

class HerdrSessionInfo {
  final String name;
  final bool isDefault;
  final bool running;
  final String? sessionDir;
  final String? socketPath;

  const HerdrSessionInfo({
    required this.name,
    required this.isDefault,
    required this.running,
    this.sessionDir,
    this.socketPath,
  });

  factory HerdrSessionInfo.fromJson(Map<String, dynamic> json) {
    final name = json['name'];
    if (name is! String || name.isEmpty) {
      throw FormatException('Session missing name: $json');
    }
    final isDefault = json['default'];
    final running = json['running'];
    if ((isDefault != null && isDefault is! bool) ||
        (running != null && running is! bool)) {
      throw const FormatException('Session flags must be booleans');
    }
    final sessionDir = json['session_dir'];
    final socketPath = json['socket_path'];
    return HerdrSessionInfo(
      name: name,
      isDefault: isDefault == true,
      running: running == true,
      sessionDir: sessionDir is String ? sessionDir : null,
      socketPath: socketPath is String ? socketPath : null,
    );
  }
}

/// Parses `herdr session list --json` output.
/// Schema: {"sessions":[{name,default,running,session_dir,socket_path}]}
List<HerdrSessionInfo> parseSessionsJson(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return const [];
  final decoded = jsonDecode(trimmed);
  if (decoded is! Map) {
    throw FormatException('Expected JSON object, got ${decoded.runtimeType}');
  }
  final sessions = decoded['sessions'];
  if (sessions == null) return const [];
  if (sessions is! List) {
    throw const FormatException('Expected "sessions" array');
  }
  final result = <HerdrSessionInfo>[];
  for (final e in sessions) {
    if (e is! Map) throw FormatException('Session entry is not an object: $e');
    result.add(HerdrSessionInfo.fromJson(Map<String, dynamic>.from(e)));
  }
  return result;
}

/// Only running servers are shown; the always-emitted stopped "default"
/// entry is filtered, same as Moshi.
List<HerdrSessionInfo> runningSessions(String raw) =>
    parseSessionsJson(raw).where((s) => s.running).toList();


enum HerdrAgentState { blocked, working, done, unknown }

HerdrAgentState agentStateFromHerdr(String? raw) {
  switch (raw?.toLowerCase()) {
    case 'blocked':
      return HerdrAgentState.blocked;
    case 'working':
      return HerdrAgentState.working;
    case 'idle':
      return HerdrAgentState.done;
    default:
      return HerdrAgentState.unknown;
  }
}

class HerdrWorkspaceInfo {
  final String id;
  final String name;
  final int tabCount;
  final HerdrAgentState state;

  const HerdrWorkspaceInfo({
    required this.id,
    required this.name,
    required this.tabCount,
    required this.state,
  });

  factory HerdrWorkspaceInfo.fromJson(Map<String, dynamic> json) {
    final id = json['workspace_id'];
    final label = json['label'];
    final tabs = json['tab_count'];
    final status = json['agent_status'];
    if (id is! String || label is! String) {
      throw FormatException('Workspace missing id/label: $json');
    }
    if (tabs is num && !tabs.isFinite) {
      throw const FormatException('Workspace tab count must be finite');
    }
    return HerdrWorkspaceInfo(
      id: id,
      name: label,
      tabCount: tabs is num ? tabs.toInt() : 0,
      state: agentStateFromHerdr(status is String ? status : null),
    );
  }
}

List<HerdrWorkspaceInfo> parseWorkspacesJson(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return const [];
  final decoded = jsonDecode(trimmed);
  if (decoded is! Map) {
    throw FormatException('Expected JSON object, got ${decoded.runtimeType}');
  }
  final result = decoded['result'];
  final workspaces = result is Map ? result['workspaces'] : null;
  final items = workspaces ?? decoded['workspaces'] ?? decoded['sessions'];
  if (items == null) return const [];
  if (items is! List) throw const FormatException('Expected workspaces array');
  final list = <HerdrWorkspaceInfo>[];
  for (final e in items) {
    if (e is! Map) throw const FormatException('Workspace entry is not an object');
    list.add(HerdrWorkspaceInfo.fromJson(Map<String, dynamic>.from(e)));
  }
  // Blocked first, then working, done, unknown. Decorate with the
  // original index to keep ties in input order (stable sort).
  final decorated = list.indexed.toList()
    ..sort((a, b) {
      final cmp = a.$2.state.index.compareTo(b.$2.state.index);
      if (cmp != 0) return cmp;
      return a.$1.compareTo(b.$1);
    });
  return decorated.map((e) => e.$2).toList();
}

class HerdrPrefix {
  // Reads ~/.config/herdr/config.toml: [keys] prefix = "ctrl+b"
  // or prefix = ["ctrl+space", "ctrl+s"].
  final List<String> prefixes;
  const HerdrPrefix({this.prefixes = const ['ctrl+b']});

  /// First prefix as raw bytes for a chord: 'ctrl+b' -> [0x02].
  List<int> get firstPrefixBytes => _prefixToBytes(prefixes.first);

  static List<int> _prefixToBytes(String prefix) {
    final p = prefix.toLowerCase().trim();
    if (p.startsWith('ctrl+')) {
      final key = p.substring(5);
      if (key.length == 1) {
        // Ctrl-A..Ctrl-Z = 0x01..0x1A
        final code = key.codeUnitAt(0) - 0x60;
        if (code < 0 || code > 0x1A) {
          throw FormatException('Unsupported prefix: $prefix');
        }
        return [code];
      }
      if (key == 'space') return [0x00];
    }
    throw FormatException('Unsupported prefix: $prefix');
  }
}

/// Parses prefix from `~/.config/herdr/config.toml` content.
/// Supports `prefix = "ctrl+b"` and `prefix = ["ctrl+space","ctrl+s"]`.
/// Returns default `["ctrl+b"]` when absent/unparseable.
List<String> parsePrefixFromConfig(String toml) {
  final match = RegExp(
    r'prefix\s*=\s*(\[[^\]]*\]|"[^"]*")',
  ).firstMatch(toml);
  if (match == null) return const ['ctrl+b'];
  final value = match.group(1)!.trim();
  if (value.startsWith('[')) {
    final items = RegExp(r'"([^"]+)"').allMatches(value).map((m) => m.group(1)!);
    if (items.isEmpty) return const ['ctrl+b'];
    return items.toList();
  }
  if (value.startsWith('"')) {
    final single = RegExp(r'"([^"]+)"').firstMatch(value)?.group(1);
    if (single != null) return [single];
  }
  return const ['ctrl+b'];
}

class HerdrShortcuts {
  // Only Herdr-indexed jumps 1..9 exist (switch_tab=prefix+1..9).
  static const Map<String, String> defaults = {
    'newTab': 'C-b c',
    'nextTab': 'C-b n',
    'prevTab': 'C-b p',
    'workspaceNav': 'C-b w',
    'goto': 'C-b g',
    'zoom': 'C-b z',
    'killPane': 'C-b x',
    'detach': 'C-b q',
  };
}

class HerdrException implements Exception {
  final String message;
  HerdrException(this.message);
  @override
  String toString() => message;
}

class HerdrClient {
  final SshConnection connection;
  final HerdrPrefix prefix;

  HerdrClient(this.connection, {this.prefix = const HerdrPrefix()});

  static const detectionCommand = 'herdr session list --json';
  static const fallbackPaths = ['herdr', '~/.local/bin/herdr', '/usr/local/bin/herdr'];

  /// Non-interactive SSH shells often miss the install directories probed by
  /// [fallbackPaths]. Wrapped in `sh -c` because the login shell may be csh,
  /// which has no `VAR=value command` syntax.
  /// [command] goes inside single quotes unescaped: pass only constants, the
  /// result of [buildAttachCommand] or ids checked by [focusWorkspace].
  static String remoteCommand(String command) =>
      'sh -c \'PATH="\$PATH:\$HOME/.local/bin:/usr/local/bin" $command\'';

  /// Loads the host's Herdr prefix from `~/.config/herdr/config.toml`
  /// over SSH. Falls back to `ctrl+b` on any error.
  Future<HerdrPrefix> loadPrefix() async {
    try {
      final toml = await connection.execute('cat ~/.config/herdr/config.toml');
      return HerdrPrefix(prefixes: parsePrefixFromConfig(toml));
    } catch (_) {
      return const HerdrPrefix();
    }
  }

  Future<List<HerdrSessionInfo>> listRunning() async {
    String? out;
    int? failedCode;
    var notExecutable = false;
    Object? clientError;
    for (final path in fallbackPaths) {
      try {
        final cmd = path == 'herdr'
            ? detectionCommand
            : '$path session list --json';
        out = await connection.execute(cmd);
        break;
      } on SshExitError catch (e) {
        // Shell convention: 127 = not found, 126 = found but not executable.
        if (e.exitCode == 126) {
          notExecutable = true;
        } else if (e.exitCode != 127) {
          failedCode = e.exitCode;
        }
      } catch (e) {
        clientError = e;
      }
    }
    if (out == null) {
      if (failedCode != null) {
        throw HerdrException(
          'O SSH conectou e o Herdr foi encontrado, mas "herdr session list --json" '
          'falhou (código $failedCode). Rode esse comando no servidor para ver o erro.',
        );
      }
      if (notExecutable) {
        throw HerdrException(
          'O SSH conectou, mas o Herdr não pôde ser executado (código 126). '
          'Confira a permissão de execução e se o binário é compatível com o servidor.',
        );
      }
      throw HerdrException(
        'O SSH conectou, mas não foi possível detectar o Herdr. Confira se o comando '
        'herdr está no PATH do SSH não interativo. Verifique se ~/.local/bin '
        'está no PATH, caso o Herdr esteja instalado ali.'
        '${clientError == null ? '' : '\n(${clientError.runtimeType})'}',
      );
    }
    try {
      return runningSessions(out);
    } on FormatException {
      throw HerdrException(
        'O SSH conectou, mas o Herdr retornou uma lista de sessões inválida.',
      );
    }
  }

  /// Lists workspaces with agent states via the socket API.
  /// `herdr workspace list` has no --session flag in Herdr 0.9.5
  /// (see ARCHITECTURE.md), so only the default session is queried.
  Future<List<HerdrWorkspaceInfo>> listWorkspaces() async {
    final out = await connection.execute(remoteCommand('herdr workspace list'));
    try {
      return parseWorkspacesJson(out);
    } on FormatException {
      throw HerdrException('O Herdr retornou uma lista de workspaces inválida.');
    }
  }

  static final _workspaceIdPattern = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._:-]*$');

  /// Moves the running server's focus, which attached clients then show.
  /// [id] is untrusted server JSON, hence the charset check.
  Future<void> focusWorkspace(String id) async {
    if (!_workspaceIdPattern.hasMatch(id)) {
      throw ArgumentError('Disallowed workspace id: $id');
    }
    await connection.execute(remoteCommand('herdr workspace focus $id'));
  }

  static final _namePattern = RegExp(r'^[A-Za-z0-9._-]+$');

  /// Builds the PTY attach command. [name] must have come from
  /// [listRunning] (allowlist check; case-sensitive) AND match a strict
  /// charset, because the list itself is untrusted server JSON.
  /// Never interpolate raw user input into a shell.
  static String buildAttachCommand(String? name, List<HerdrSessionInfo> allowed) {
    if (name == null || name.isEmpty) return 'herdr';
    final ok = allowed.any((s) => s.name == name) && _namePattern.hasMatch(name);
    if (!ok) {
      throw ArgumentError('Unknown or disallowed session: $name');
    }
    return 'herdr session attach $name';
  }

  String attachCommand(String? name, List<HerdrSessionInfo> allowed) =>
      buildAttachCommand(name, allowed);
}
