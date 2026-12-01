import 'dart:math';

class SavedHost {
  final String id;
  final String name;
  final String hostname;
  final int port;
  final String username;

  const SavedHost({
    required this.id,
    required this.name,
    required this.hostname,
    required this.port,
    required this.username,
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'hostname': hostname,
    'port': port,
    'username': username,
  };

  factory SavedHost.fromJson(Map<String, dynamic> json) => SavedHost(
    id: json['id'] as String,
    name: ((json['name'] as String?) ?? (json['hostname'] as String))!,
    hostname: json['hostname'] as String,
    port: (json['port'] as num?)?.toInt() ?? 22,
    username: json['username'] as String,
  );

  SavedHost copyWith({String? name, int? port}) => SavedHost(
    id: id,
    name: name ?? this.name,
    hostname: hostname,
    port: port ?? this.port,
    username: username,
  );
}

String newHostId() {
  final now = DateTime.now().millisecondsSinceEpoch.toRadixString(36);
  final rand = Random().nextInt(1 << 32).toRadixString(36);
  return '${now}_$rand';
}
