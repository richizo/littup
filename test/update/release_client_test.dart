import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:littup/update/release_client.dart';
import 'package:littup/update/release_info.dart';
import 'package:littup/update/update_error.dart';

final _now = DateTime.utc(2026, 12, 24, 12);

HttpReply reply(
  int status, {
  Stream<List<int>>? body,
  List<int> bytes = const [],
  Map<String, String> headers = const {},
  int? contentLength,
  List<String>? closed,
}) => HttpReply(
  status: status,
  headers: headers,
  contentLength: contentLength ?? (body == null ? bytes.length : -1),
  body: body ?? Stream.value(bytes),
  close: () => closed?.add('closed'),
);

String releaseJson({int? size, String? digest}) => jsonEncode({
  'tag_name': 'v0.1.10',
  'draft': false,
  'prerelease': false,
  'published_at': '2026-12-24T01:27:17Z',
  'body': 'notes',
  'assets': [
    {
      'name': 'app-release.apk',
      'state': 'uploaded',
      'size': size ?? 4,
      'digest': digest ?? 'sha256:${sha256.convert([1, 2, 3, 4])}',
    },
  ],
});

ReleaseInfo info({List<int> content = const [1, 2, 3, 4]}) =>
    ReleaseInfo.parse(
      jsonDecode(
        releaseJson(
          size: content.length,
          digest: 'sha256:${sha256.convert(content)}',
        ),
      ),
    );

void main() {
  late Directory dir;
  late File target;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('littup_dl');
    target = File('${dir.path}/update.apk');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Future<Object?> failure(Future<void> f) async {
    try {
      await f;
    } catch (e) {
      return e;
    }
    return null;
  }

  void expectError(Object? e, UpdateError error) {
    expect(e, isA<UpdateException>());
    expect((e as UpdateException).error, error);
  }

  group('fetchLatest', () {
    test('parses a release and sends the fixed headers', () async {
      Uri? seen;
      Map<String, String>? sentHeaders;
      final closed = <String>[];
      final client = ReleaseClient(transport: (uri, headers, abort) async {
        seen = uri;
        sentHeaders = headers;
        return reply(200, bytes: utf8.encode(releaseJson()), closed: closed);
      });
      final r = await client.fetchLatest();
      expect(r.tag, 'v0.1.10');
      expect(seen.toString(),
          'https://api.github.com/repos/richizo/littup/releases/latest');
      expect(sentHeaders!['accept'], 'application/vnd.github+json');
      expect(sentHeaders!['x-github-api-version'], '2022-11-28');
      expect(sentHeaders!.keys.where((k) => k.contains('auth')), isEmpty);
      expect(closed, isNotEmpty);
    });

    test('follows a redirect on the same host', () async {
      var calls = 0;
      final client = ReleaseClient(transport: (uri, headers, abort) async {
        calls++;
        if (calls == 1) {
          return reply(301, headers: {
            'location':
                'https://api.github.com/repositories/1/releases/latest',
          });
        }
        expect(uri.path, '/repositories/1/releases/latest');
        return reply(200, bytes: utf8.encode(releaseJson()));
      });
      expect((await client.fetchLatest()).tag, 'v0.1.10');
    });

    for (final location in [
      'https://evil.example/x',
      'http://api.github.com/x',
      'https://api.github.com:8443/x',
      'https://user@api.github.com/x',
      'https://github.com/x',
      'https://api.github.com.evil.example/x',
      'https://release-assets.githubusercontent.com/x',
    ]) {
      test('refuses a redirect to $location', () async {
        final client = ReleaseClient(
          transport: (uri, headers, abort) async =>
              reply(302, headers: {'location': location}),
        );
        expectError(
          await failure(client.fetchLatest()),
          UpdateError.invalidResponse,
        );
      });
    }

    test('refuses the fourth redirect', () async {
      var calls = 0;
      final client = ReleaseClient(transport: (uri, headers, abort) async {
        calls++;
        return reply(302, headers: {'location': 'https://api.github.com/r$calls'});
      });
      expectError(
          await failure(client.fetchLatest()), UpdateError.invalidResponse);
      expect(calls, 4);
    });

    test('accepts exactly three redirects', () async {
      var calls = 0;
      final client = ReleaseClient(transport: (uri, headers, abort) async {
        calls++;
        if (calls <= 3) {
          return reply(302, headers: {'location': '/r$calls'});
        }
        return reply(200, bytes: utf8.encode(releaseJson()));
      });
      expect((await client.fetchLatest()).tag, 'v0.1.10');
    });

    test('a redirect without location is invalid', () async {
      final client = ReleaseClient(transport: (u, h, a) async => reply(302));
      expectError(
          await failure(client.fetchLatest()), UpdateError.invalidResponse);
    });

    test('a body over 1 MiB is refused', () async {
      final client = ReleaseClient(
        transport: (u, h, a) async => reply(
          200,
          body: Stream.fromIterable([
            List.filled(600 * 1024, 32),
            List.filled(600 * 1024, 32),
          ]),
        ),
      );
      expectError(
          await failure(client.fetchLatest()), UpdateError.invalidResponse);
    });

    test('a declared length over 1 MiB is refused up front', () async {
      final client = ReleaseClient(
        transport: (u, h, a) async =>
            reply(200, bytes: const [1], contentLength: 2 * 1024 * 1024),
      );
      expectError(
          await failure(client.fetchLatest()), UpdateError.invalidResponse);
    });

    for (final bad in ['not json', '[]', '{"tag_name":"v1"}', '\xff\xfe']) {
      test('invalid JSON "$bad" is an invalid response', () async {
        final client = ReleaseClient(
          transport: (u, h, a) async => reply(200, bytes: latin1.encode(bad)),
        );
        expectError(
            await failure(client.fetchLatest()), UpdateError.invalidResponse);
      });
    }

    for (final status in [404, 500, 204]) {
      test('status $status is an invalid response', () async {
        final client =
            ReleaseClient(transport: (u, h, a) async => reply(status));
        final e = await failure(client.fetchLatest());
        expectError(e, UpdateError.invalidResponse);
        expect((e as UpdateException).gotResponse, isTrue);
      });
    }

    test('403 with Retry-After', () async {
      final client = ReleaseClient(
        now: () => _now,
        transport: (u, h, a) async => reply(403, headers: {'retry-after': '120'}),
      );
      final e = await failure(client.fetchLatest()) as UpdateException;
      expect(e.error, UpdateError.rateLimited);
      expect(e.retryAt, _now.add(const Duration(seconds: 120)));
    });

    test('429 with x-ratelimit-reset', () async {
      final reset = _now.add(const Duration(minutes: 30));
      final client = ReleaseClient(
        now: () => _now,
        transport: (u, h, a) async => reply(429, headers: {
          'x-ratelimit-reset': '${reset.millisecondsSinceEpoch ~/ 1000}',
        }),
      );
      final e = await failure(client.fetchLatest()) as UpdateException;
      expect(e.retryAt, reset);
    });

    test('403 with no signal waits one hour', () async {
      final client = ReleaseClient(
        now: () => _now,
        transport: (u, h, a) async => reply(403),
      );
      final e = await failure(client.fetchLatest()) as UpdateException;
      expect(e.error, UpdateError.rateLimited);
      expect(e.retryAt, _now.add(const Duration(hours: 1)));
    });

    test('the wait is capped at 24 hours and never negative', () async {
      var headers = {'retry-after': '999999999'};
      final client = ReleaseClient(
        now: () => _now,
        transport: (u, h, a) async => reply(403, headers: headers),
      );
      var e = await failure(client.fetchLatest()) as UpdateException;
      expect(e.retryAt, _now.add(const Duration(hours: 24)));
      headers = {'x-ratelimit-reset': '1'};
      e = await failure(client.fetchLatest()) as UpdateException;
      expect(e.retryAt, _now.add(const Duration(hours: 1)));
    });

    for (final error in <Object>[
      const SocketException('down'),
      const HandshakeException('tls'),
      const HttpException('x'),
    ]) {
      test('${error.runtimeType} from the transport is offline', () async {
        final client = ReleaseClient(transport: (u, h, a) async => throw error);
        final e = await failure(client.fetchLatest());
        expectError(e, UpdateError.offline);
        expect((e as UpdateException).gotResponse, isFalse);
      });
    }

    test('a body that breaks midway is offline', () async {
      final client = ReleaseClient(
        transport: (u, h, a) async => reply(
          200,
          body: Stream<List<int>>.error(const SocketException('cut')),
        ),
      );
      expectError(await failure(client.fetchLatest()), UpdateError.offline);
    });

    test('the overall deadline turns a stall into offline', () async {
      final never = StreamController<List<int>>();
      addTearDown(never.close);
      final client = ReleaseClient(
        fetchDeadline: const Duration(milliseconds: 50),
        transport: (u, h, a) async => reply(200, body: never.stream),
      );
      expectError(await failure(client.fetchLatest()), UpdateError.offline);
    });
  });

  group('download', () {
    HttpTransport serving(
      List<List<int>> chunks, {
      int status = 200,
      int? contentLength,
      Map<String, String> headers = const {},
      List<Uri>? uris,
      List<String>? closed,
    }) => (uri, sent, abort) async {
      uris?.add(uri);
      return reply(
        status,
        body: Stream.fromIterable(chunks),
        contentLength: contentLength,
        headers: headers,
        closed: closed,
      );
    };

    test('writes the file, reports progress and verifies the hash', () async {
      final progress = <int>[];
      final closed = <String>[];
      final uris = <Uri>[];
      Map<String, String>? sent;
      final client = ReleaseClient(transport: (uri, headers, abort) {
        sent = headers;
        return serving([
          [1, 2],
          [3, 4],
        ], contentLength: 4, uris: uris, closed: closed)(uri, headers, abort);
      });
      await client.download(info(), target, onProgress: progress.add);
      expect(target.readAsBytesSync(), [1, 2, 3, 4]);
      expect(progress, [2, 4]);
      expect(uris.single.toString(),
          'https://github.com/richizo/littup/releases/download/v0.1.10/app-release.apk');
      expect(sent!['accept-encoding'], 'identity');
      expect(closed, isNotEmpty);
    });

    test('follows the redirect to release-assets and objects hosts', () async {
      for (final host in [
        'release-assets.githubusercontent.com',
        'objects.githubusercontent.com',
      ]) {
        final hosts = <String>[];
        final client = ReleaseClient(transport: (uri, headers, abort) async {
          hosts.add(uri.host);
          if (uri.host == 'github.com') {
            return reply(302, headers: {'location': 'https://$host/a?sig=1'});
          }
          return reply(200, bytes: const [1, 2, 3, 4]);
        });
        await client.download(info(), target);
        expect(hosts, ['github.com', host]);
        target.deleteSync();
      }
    });

    for (final location in [
      'https://evil.example/a.apk',
      'http://github.com/a.apk',
      'https://api.github.com/a.apk',
      'https://github.com:444/a.apk',
      'https://u:p@github.com/a.apk',
    ]) {
      test('refuses a redirect to $location', () async {
        final client = ReleaseClient(
          transport: (u, h, a) async =>
              reply(302, headers: {'location': location}),
        );
        expectError(
            await failure(client.download(info(), target)), UpdateError.download);
        expect(target.existsSync(), isFalse);
      });
    }

    test('refuses a fourth redirect', () async {
      final client = ReleaseClient(
        transport: (u, h, a) async =>
            reply(302, headers: {'location': 'https://github.com/x'}),
      );
      expectError(
          await failure(client.download(info(), target)), UpdateError.download);
    });

    test('Content-Length different from the published size', () async {
      final client = ReleaseClient(
        transport: serving([
          [1, 2, 3, 4],
        ], contentLength: 5),
      );
      expectError(await failure(client.download(info(), target)),
          UpdateError.integrity);
      expect(target.existsSync(), isFalse);
    });

    test('a stream longer than the size aborts', () async {
      final client = ReleaseClient(
        transport: serving([
          [1, 2, 3],
          [4, 5],
        ]),
      );
      expectError(await failure(client.download(info(), target)),
          UpdateError.integrity);
      expect(target.existsSync(), isFalse);
    });

    test('a stream shorter than the size fails', () async {
      final client = ReleaseClient(
        transport: serving([
          [1, 2],
        ]),
      );
      expectError(
          await failure(client.download(info(), target)), UpdateError.download);
      expect(target.existsSync(), isFalse);
    });

    test('a hash mismatch deletes the file', () async {
      final client = ReleaseClient(
        transport: serving([
          [9, 9, 9, 9],
        ]),
      );
      expectError(await failure(client.download(info(), target)),
          UpdateError.integrity);
      expect(target.existsSync(), isFalse);
    });

    test('a stalled stream hits the idle timeout', () async {
      final controller = StreamController<List<int>>();
      addTearDown(controller.close);
      final client = ReleaseClient(
        idleTimeout: const Duration(milliseconds: 50),
        transport: (u, h, a) async => reply(200, body: controller.stream),
      );
      controller.add([1, 2]);
      expectError(
          await failure(client.download(info(), target)), UpdateError.download);
      expect(target.existsSync(), isFalse);
    });

    test('an error in the stream fails the download', () async {
      final client = ReleaseClient(
        transport: (u, h, a) async => reply(
          200,
          body: Stream<List<int>>.error(const SocketException('cut')),
        ),
      );
      expectError(
          await failure(client.download(info(), target)), UpdateError.download);
    });

    for (final status in [404, 403, 500]) {
      test('status $status fails', () async {
        final client = ReleaseClient(transport: serving(const [], status: status));
        expectError(await failure(client.download(info(), target)),
            UpdateError.download);
      });
    }

    test('offline when the connection cannot be opened', () async {
      final client = ReleaseClient(
        transport: (u, h, a) async => throw const SocketException('down'),
      );
      expectError(
          await failure(client.download(info(), target)), UpdateError.offline);
    });

    test('cancelling mid-stream aborts and removes the partial file', () async {
      final controller = StreamController<List<int>>();
      addTearDown(controller.close);
      final token = CancelToken();
      final client = ReleaseClient(
        transport: (u, h, a) async => reply(200, body: controller.stream),
      );
      final future = failure(client.download(info(), target, cancel: token));
      controller.add([1, 2]);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      token.cancel();
      expectError(await future, UpdateError.aborted);
      expect(target.existsSync(), isFalse);
    });

    test('cancelling before the stream starts aborts', () async {
      final token = CancelToken()..cancel();
      final client = ReleaseClient(
        transport: serving([
          [1, 2, 3, 4],
        ]),
      );
      expectError(
        await failure(client.download(info(), target, cancel: token)),
        UpdateError.aborted,
      );
      expect(target.existsSync(), isFalse);
    });

    test('a release without apk cannot be downloaded', () async {
      final client = ReleaseClient(transport: serving(const []));
      final noApk = ReleaseInfo.parse({
        'tag_name': 'v0.1.10',
        'draft': false,
        'prerelease': false,
        'published_at': '2026-12-24T01:27:17Z',
        'body': '',
        'assets': <Object?>[],
      });
      expectError(await failure(client.download(noApk, target)),
          UpdateError.invalidResponse);
    });

    test('a write failure is reported and cleaned up', () async {
      final client = ReleaseClient(
        transport: serving([
          [1, 2, 3, 4],
        ]),
      );
      final bad = File('${dir.path}/missing/update.apk');
      expectError(
          await failure(client.download(info(), bad)), UpdateError.download);
    });
  });

  group('dartHttpTransport', () {
    test('returns status, lower-case headers and body without redirecting',
        () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final seen = <String, String?>{};
      server.listen((req) {
        seen['path'] = req.uri.path;
        seen['ua'] = req.headers.value('user-agent');
        seen['accept'] = req.headers.value('accept');
        seen['encoding'] = req.headers.value('accept-encoding');
        if (req.uri.path == '/redirect') {
          req.response
            ..statusCode = 302
            ..headers.set('Location', '/other');
        } else {
          req.response.write('hello');
        }
        req.response.close();
      });
      final base = 'http://127.0.0.1:${server.port}';
      final ok = await dartHttpTransport(
        Uri.parse('$base/a'),
        {'accept': 'text/x'},
        CancelToken(),
      );
      expect(ok.status, 200);
      expect(utf8.decode(await ok.body.expand((c) => c).toList()), 'hello');
      expect(ok.headers.containsKey('content-type'), isTrue);
      expect(seen['ua'], 'littup');
      expect(seen['accept'], 'text/x');
      expect(seen['encoding'], 'identity');
      ok.close();

      final redirect = await dartHttpTransport(Uri.parse('$base/redirect'), {}, CancelToken());
      expect(redirect.status, 302);
      expect(redirect.headers['location'], '/other');
      redirect.close();
    });

    test('rethrows connection failures', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final port = server.port;
      await server.close(force: true);
      expect(
        dartHttpTransport(Uri.parse('http://127.0.0.1:$port/'), {}, CancelToken()),
        throwsA(isA<SocketException>()),
      );
    });
  });

  group('timeouts and cancellation', () {
    test('a server that gzips for clients that accept it is read as plain',
        () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((req) {
        final accepts = (req.headers.value('accept-encoding') ?? '').contains('gzip');
        final body = utf8.encode('{"ok":true}');
        if (accepts) {
          req.response.headers.set('content-encoding', 'gzip');
          req.response.add(gzip.encode(body));
        } else {
          req.response.add(body);
        }
        req.response.close();
      });
      final reply = await dartHttpTransport(
        Uri.parse('http://127.0.0.1:${server.port}/'),
        {},
        CancelToken(),
      );
      final text = utf8.decode(await reply.body.expand((c) => c).toList());
      reply.close();
      expect(text, '{"ok":true}');
    });

    test('a transport that never answers times out and is aborted', () async {
      CancelToken? seen;
      final client = ReleaseClient(
        fetchDeadline: const Duration(milliseconds: 50),
        transport: (u, h, a) {
          seen = a;
          return Completer<HttpReply>().future;
        },
      );
      expectError(await failure(client.fetchLatest()), UpdateError.offline);
      expect(seen!.isCancelled, isTrue);
    });

    test('the per-hop timeout fires before the overall deadline', () async {
      CancelToken? seen;
      final client = ReleaseClient(
        hopTimeout: const Duration(milliseconds: 50),
        transport: (u, h, a) {
          seen = a;
          return Completer<HttpReply>().future;
        },
      );
      expectError(await failure(client.fetchLatest()), UpdateError.offline);
      expect(seen!.isCancelled, isTrue);
    });

    test('Cancel works while waiting for the response headers', () async {
      CancelToken? seen;
      final token = CancelToken();
      final client = ReleaseClient(
        transport: (u, h, a) {
          seen = a;
          final pending = Completer<HttpReply>();
          a.listen(() => pending.completeError(const SocketException('closed')));
          return pending.future;
        },
      );
      final future = failure(client.download(info(), target, cancel: token));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      token.cancel();
      expectError(await future, UpdateError.aborted);
      expect(seen!.isCancelled, isTrue);
      expect(target.existsSync(), isFalse);
    });

    test('a download hop that never answers is offline', () async {
      final client = ReleaseClient(
        hopTimeout: const Duration(milliseconds: 50),
        transport: (u, h, a) => Completer<HttpReply>().future,
      );
      expectError(
          await failure(client.download(info(), target)), UpdateError.offline);
    });

    test('the overall download deadline ends a trickle', () async {
      final controller = StreamController<List<int>>();
      addTearDown(controller.close);
      final timer = Timer.periodic(
        const Duration(milliseconds: 10),
        (_) => controller.add([1]),
      );
      addTearDown(timer.cancel);
      final closed = <String>[];
      final client = ReleaseClient(
        downloadDeadline: const Duration(milliseconds: 80),
        transport: (u, h, a) async =>
            reply(200, body: controller.stream, closed: closed),
      );
      expectError(
        await failure(client.download(
          info(content: List.filled(100000, 1)),
          target,
        )),
        UpdateError.download,
      );
      expect(target.existsSync(), isFalse);
      expect(closed, isNotEmpty);
    });

    test('onResponse runs before the body is parsed', () async {
      var responded = 0;
      final client = ReleaseClient(
        transport: (u, h, a) async =>
            reply(200, bytes: utf8.encode('not json')),
      );
      expectError(
        await failure(client.fetchLatest(onResponse: () => responded++)),
        UpdateError.invalidResponse,
      );
      expect(responded, 1);
    });
  });
}
