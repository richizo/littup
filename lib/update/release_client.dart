import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'package:littup/update/release_info.dart';
import 'package:littup/update/update_error.dart';

const _apiHosts = {'api.github.com'};
// The download is served from github.com through a redirect to
// release-assets.githubusercontent.com (objects.githubusercontent.com was the
// previous host). Anything else is refused.
const _downloadHosts = {
  'github.com',
  'release-assets.githubusercontent.com',
  'objects.githubusercontent.com',
};

const _maxRedirects = 3;
const _maxJsonBytes = 1024 * 1024;
const _defaultRetry = Duration(hours: 1);
const _maxRetry = Duration(hours: 24);

final _latestUri = Uri.parse(
  'https://api.github.com/repos/$releaseRepo/releases/latest',
);

class HttpReply {
  final int status;

  /// Header names in lower case.
  final Map<String, String> headers;
  final int contentLength;
  final Stream<List<int>> body;
  final void Function() close;

  const HttpReply({
    required this.status,
    required this.headers,
    required this.contentLength,
    required this.body,
    required this.close,
  });
}

typedef HttpTransport =
    Future<HttpReply> Function(Uri uri, Map<String, String> headers, CancelToken abort);

/// The only place of the feature that touches `HttpClient`. It follows no
/// redirect and uses the default TLS validation; the caller vets every URL.
/// Cancelling [abort] closes the client, which also cuts a connection that
/// never answers.
Future<HttpReply> dartHttpTransport(
  Uri uri,
  Map<String, String> headers,
  CancelToken abort,
) async {
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 10)
    ..autoUncompress = false
    ..userAgent = 'littup';
  final unlink = abort.listen(() => client.close(force: true));
  try {
    final request = await client.getUrl(uri);
    request.followRedirects = false;
    // GitHub's API gzips responses to clients that accept it, and the body is
    // decoded as plain UTF-8 here.
    final sent = {'accept-encoding': 'identity', ...headers};
    sent.forEach(request.headers.set);
    final response = await request.close();
    final received = <String, String>{};
    response.headers.forEach((name, values) => received[name] = values.join(','));
    return HttpReply(
      status: response.statusCode,
      headers: received,
      contentLength: response.contentLength,
      body: response,
      close: () {
        unlink();
        client.close(force: true);
      },
    );
  } catch (_) {
    unlink();
    client.close(force: true);
    rethrow;
  }
}

class CancelToken {
  bool _cancelled = false;
  final _listeners = <void Function()>[];

  bool get isCancelled => _cancelled;

  /// Runs [f] on cancel (at once if already cancelled); returns the remover.
  void Function() listen(void Function() f) {
    if (_cancelled) {
      f();
      return () {};
    }
    _listeners.add(f);
    return () => _listeners.remove(f);
  }

  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    final pending = List.of(_listeners);
    _listeners.clear();
    for (final f in pending) {
      f();
    }
  }
}

class _DigestSink implements Sink<Digest> {
  Digest? value;
  @override
  void add(Digest data) => value = data;
  @override
  void close() {}
}

class ReleaseClient {
  final HttpTransport _transport;
  final DateTime Function() _now;
  final Duration _fetchDeadline;
  final Duration _hopTimeout;
  final Duration _idleTimeout;
  final Duration _downloadDeadline;

  ReleaseClient({
    HttpTransport? transport,
    DateTime Function()? now,
    Duration fetchDeadline = const Duration(seconds: 15),
    Duration hopTimeout = const Duration(seconds: 30),
    Duration idleTimeout = const Duration(seconds: 30),
    Duration downloadDeadline = const Duration(minutes: 20),
  }) : _transport = transport ?? dartHttpTransport,
       _now = now ?? DateTime.now,
       _fetchDeadline = fetchDeadline,
       _hopTimeout = hopTimeout,
       _idleTimeout = idleTimeout,
       _downloadDeadline = downloadDeadline;

  /// [onResponse] runs as soon as GitHub answers, before the body is parsed,
  /// so a payload that breaks the parser still counts as the day's check.
  Future<ReleaseInfo> fetchLatest({void Function()? onResponse}) async {
    final token = CancelToken();
    try {
      return await _fetchLatest(token, onResponse).timeout(_fetchDeadline);
    } on TimeoutException {
      token.cancel();
      throw const UpdateException(UpdateError.offline);
    }
  }

  Future<ReleaseInfo> _fetchLatest(
    CancelToken token,
    void Function()? onResponse,
  ) async {
    final reply = await _open(_latestUri, _apiHosts, const {
      'accept': 'application/vnd.github+json',
      'x-github-api-version': '2022-11-28',
    }, token);
    final unlink = token.listen(reply.close);
    try {
      onResponse?.call();
      if (reply.status == 403 || reply.status == 429) {
        throw UpdateException(
          UpdateError.rateLimited,
          retryAt: _retryAt(reply.headers),
        );
      }
      if (reply.status != 200) {
        throw const UpdateException(UpdateError.invalidResponse);
      }
      if (reply.contentLength > _maxJsonBytes) {
        throw const UpdateException(UpdateError.invalidResponse);
      }
      final bytes = <int>[];
      try {
        await for (final chunk in reply.body) {
          bytes.addAll(chunk);
          if (bytes.length > _maxJsonBytes) {
            throw const UpdateException(UpdateError.invalidResponse);
          }
        }
      } on UpdateException {
        rethrow;
      } on Exception {
        throw const UpdateException(UpdateError.offline);
      }
      try {
        return ReleaseInfo.parse(jsonDecode(utf8.decode(bytes)));
      } on FormatException {
        throw const UpdateException(UpdateError.invalidResponse);
      }
    } finally {
      unlink();
      reply.close();
    }
  }

  DateTime _retryAt(Map<String, String> headers) {
    final now = _now();
    Duration? wait;
    final retryAfter = int.tryParse(headers['retry-after'] ?? '');
    final reset = int.tryParse(headers['x-ratelimit-reset'] ?? '');
    if (retryAfter != null) {
      wait = Duration(seconds: retryAfter);
    } else if (reset != null) {
      wait = DateTime.fromMillisecondsSinceEpoch(
        reset * 1000,
        isUtc: true,
      ).difference(now.toUtc());
    }
    if (wait == null || wait.isNegative) wait = _defaultRetry;
    if (wait > _maxRetry) wait = _maxRetry;
    return now.add(wait);
  }

  /// Streams the release APK into [target], deleting it on any failure.
  /// Verifies the size and the SHA-256 published by GitHub.
  Future<void> download(
    ReleaseInfo release,
    File target, {
    void Function(int received)? onProgress,
    CancelToken? cancel,
  }) async {
    final apk = release.apk;
    if (apk == null) throw const UpdateException(UpdateError.invalidResponse);
    // One token for the user's cancel and the overall deadline; it is armed
    // before the first connection so Cancel also works while waiting for
    // headers.
    final run = CancelToken();
    var timedOut = false;
    final unlinkCancel = cancel?.listen(run.cancel);
    final deadline = Timer(_downloadDeadline, () {
      timedOut = true;
      run.cancel();
    });
    RandomAccessFile? file;
    HttpReply? reply;
    UpdateException mapped(UpdateException e) =>
        e.error == UpdateError.aborted && timedOut
        ? const UpdateException(UpdateError.download)
        : e;
    try {
      try {
        reply = await _open(release.apkUri, _downloadHosts, const {
          'accept': 'application/octet-stream',
          'accept-encoding': 'identity',
        }, run);
      } on UpdateException catch (e) {
        throw e.error == UpdateError.invalidResponse
            ? const UpdateException(UpdateError.download)
            : e;
      }
      final opened = reply;
      run.listen(opened.close);
      if (opened.status != 200) {
        throw const UpdateException(UpdateError.download);
      }
      if (opened.contentLength >= 0 && opened.contentLength != apk.size) {
        throw const UpdateException(UpdateError.integrity);
      }
      if (run.isCancelled) throw const UpdateException(UpdateError.aborted);
      file = await target.open(mode: FileMode.write);
      final digestOut = _DigestSink();
      final hasher = sha256.startChunkedConversion(digestOut);
      var received = 0;
      final done = Completer<void>();
      late final StreamSubscription<List<int>> sub;
      void fail(Object error) {
        if (!done.isCompleted) done.completeError(error);
        unawaited(sub.cancel());
      }

      sub = opened.body
          .timeout(_idleTimeout)
          .listen(
            (chunk) {
              try {
                received += chunk.length;
                if (received > apk.size) {
                  throw const UpdateException(UpdateError.integrity);
                }
                file!.writeFromSync(chunk);
                hasher.add(chunk);
                onProgress?.call(received);
              } catch (e) {
                fail(e);
              }
            },
            onError: fail,
            onDone: () {
              if (!done.isCompleted) done.complete();
            },
            cancelOnError: true,
          );
      run.listen(() => fail(const UpdateException(UpdateError.aborted)));
      await done.future;
      hasher.close();
      if (received != apk.size) {
        throw const UpdateException(UpdateError.download);
      }
      if (digestOut.value.toString() != apk.sha256) {
        throw const UpdateException(UpdateError.integrity);
      }
    } on UpdateException catch (e) {
      await _discard(file, target);
      file = null;
      throw mapped(e);
    } on FileSystemException catch (e) {
      await _discard(file, target);
      file = null;
      throw UpdateException(
        e.osError?.errorCode == 28 ? UpdateError.storage : UpdateError.download,
      );
    } catch (_) {
      await _discard(file, target);
      file = null;
      throw const UpdateException(UpdateError.download);
    } finally {
      deadline.cancel();
      unlinkCancel?.call();
      reply?.close();
      await file?.close();
    }
  }

  Future<void> _discard(RandomAccessFile? file, File target) async {
    try {
      await file?.close();
    } catch (_) {}
    try {
      if (await target.exists()) await target.delete();
    } catch (_) {}
  }

  bool _allowed(Uri uri, Set<String> hosts) =>
      uri.scheme == 'https' &&
      uri.port == 443 &&
      uri.userInfo.isEmpty &&
      hosts.contains(uri.host);

  /// Opens [start] following at most [_maxRedirects] redirects by hand,
  /// vetting every URL against [hosts]. Each hop has its own timeout, and
  /// [cancel] aborts the connection in flight.
  Future<HttpReply> _open(
    Uri start,
    Set<String> hosts,
    Map<String, String> headers,
    CancelToken cancel,
  ) async {
    var uri = start;
    for (var hop = 0; hop <= _maxRedirects; hop++) {
      if (!_allowed(uri, hosts)) {
        throw const UpdateException(UpdateError.invalidResponse);
      }
      if (cancel.isCancelled) throw const UpdateException(UpdateError.aborted);
      final hopToken = CancelToken();
      final unlink = cancel.listen(hopToken.cancel);
      final HttpReply reply;
      try {
        reply = await _transport(uri, headers, hopToken).timeout(
          _hopTimeout,
          onTimeout: () {
            hopToken.cancel();
            throw TimeoutException('no response');
          },
        );
      } on UpdateException {
        rethrow;
      } on Exception {
        throw UpdateException(
          cancel.isCancelled ? UpdateError.aborted : UpdateError.offline,
        );
      } finally {
        unlink();
      }
      if (!const {301, 302, 303, 307, 308}.contains(reply.status)) return reply;
      final location = reply.headers['location'];
      reply.close();
      if (location == null) {
        throw const UpdateException(UpdateError.invalidResponse);
      }
      try {
        uri = uri.resolve(location);
      } on FormatException {
        throw const UpdateException(UpdateError.invalidResponse);
      }
    }
    throw const UpdateException(UpdateError.invalidResponse);
  }
}
