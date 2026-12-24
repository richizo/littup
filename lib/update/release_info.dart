import 'package:littup/update/app_version.dart';

const releaseRepo = 'richizo/littup';
const apkAssetName = 'app-release.apk';
const maxApkBytes = 200 * 1024 * 1024;

final _digestPattern = RegExp(r'^sha256:([0-9a-f]{64})$');

/// The APK of a release, with the integrity data GitHub computed at upload.
class ApkAsset {
  final int size;
  final String sha256;

  const ApkAsset({required this.size, required this.sha256});
}

class ReleaseInfo {
  final AppVersion version;
  final DateTime publishedAt;
  final String changelog;

  /// Null when the release has no usable APK asset (missing, duplicated or
  /// without digest): the app then only offers to open the release page.
  final ApkAsset? apk;

  const ReleaseInfo({
    required this.version,
    required this.publishedAt,
    required this.changelog,
    required this.apk,
  });

  String get tag => version.tag;

  // URLs are built here from the validated tag; `browser_download_url` and
  // `html_url` from the JSON are never used.
  Uri get pageUri =>
      Uri.parse('https://github.com/$releaseRepo/releases/tag/$tag');

  Uri get apkUri => Uri.parse(
    'https://github.com/$releaseRepo/releases/download/$tag/$apkAssetName',
  );

  /// Throws [FormatException] when the payload is not an acceptable release.
  factory ReleaseInfo.parse(Object? json) {
    if (json is! Map<String, dynamic>) {
      throw const FormatException('release is not an object');
    }
    if (json case {'draft': true} || {'prerelease': true}) {
      throw const FormatException('draft or prerelease');
    }
    if (json['draft'] is! bool || json['prerelease'] is! bool) {
      throw const FormatException('missing draft/prerelease flags');
    }
    final tag = json['tag_name'];
    final version = tag is String ? AppVersion.parseTag(tag) : null;
    if (version == null) throw const FormatException('invalid tag');
    final published = json['published_at'];
    final publishedAt = published is String
        ? DateTime.tryParse(published)
        : null;
    if (publishedAt == null) throw const FormatException('invalid date');
    final body = json['body'];
    return ReleaseInfo(
      version: version,
      publishedAt: publishedAt,
      changelog: plainChangelog(body is String ? body : ''),
      apk: _apkOf(json['assets']),
    );
  }

  static ApkAsset? _apkOf(Object? assets) {
    if (assets is! List<Object?>) return null;
    final matches = <Map<String, dynamic>>[];
    for (final a in assets) {
      if (a is Map<String, dynamic> && a['name'] == apkAssetName) {
        matches.add(a);
      }
    }
    if (matches.length != 1) return null;
    final a = matches.single;
    if (a case {
      'state': 'uploaded',
      'size': final int size,
      'digest': final String digest,
    }) {
      final m = _digestPattern.firstMatch(digest);
      if (m == null || size <= 0 || size > maxApkBytes) return null;
      return ApkAsset(size: size, sha256: m.group(1)!);
    }
    return null;
  }
}

const _maxBodyChars = 64 * 1024;
const _maxChangelogChars = 8000;

// `[ \t]*` instead of `\s*`: with multiLine, `\s*` at every line start is
// quadratic on a body made of newlines.
final _fullChangelog = RegExp(r'^[ \t]*\*\*Full Changelog\*\*:.*$', multiLine: true);
final _prLink = RegExp(
  r' by @[\w\-\[\]]+ in https://github\.com/richizo/littup/pull/(\d+)',
);
final _heading = RegExp(r'^[ \t]*#{1,3}[ \t]+', multiLine: true);
final _bullet = RegExp(r'^([ \t]*)[*-][ \t]+', multiLine: true);
// C0/C1 controls except \n, bidirectional overrides/isolates/marks that could
// reorder the displayed text, and zero-width or separator characters that
// could hide content.
final _unsafe = RegExp(
  '[\u0000-\u0009\u000B-\u001F\u007F-\u009F\u061C\u200B-\u200F'
  '\u2028\u2029\u202A-\u202E\u2066-\u2069\uFEFF]',
);
final _blankRuns = RegExp(r'\n{3,}');

/// Turns a release body into plain text. It is shown in a `Text`, so nothing
/// here is rendered or clickable: the cleanup only keeps it readable.
String plainChangelog(String body) {
  var s = body.length > _maxBodyChars ? body.substring(0, _maxBodyChars) : body;
  s = s.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  s = _stripComments(s);
  final verify = s.indexOf('## Verify the Android APK');
  if (verify >= 0) s = s.substring(0, verify);
  s = s.replaceAll(_fullChangelog, '');
  s = s.replaceAllMapped(_prLink, (m) => ' (#${m.group(1)})');
  s = s.replaceAll(_heading, '');
  s = s.replaceAllMapped(_bullet, (m) => '${m.group(1)}\u2022 ');
  s = s.replaceAll('**', '').replaceAll('`', '');
  s = s.replaceAll(_unsafe, '');
  s = s.split('\n').map((l) => l.trimRight()).join('\n');
  s = s.replaceAll(_blankRuns, '\n\n').trim();
  if (s.length > _maxChangelogChars) {
    var end = _maxChangelogChars;
    // Do not cut a surrogate pair in half.
    if (s.codeUnitAt(end - 1) >= 0xD800 && s.codeUnitAt(end - 1) <= 0xDBFF) {
      end--;
    }
    s = '${s.substring(0, end).trimRight()}\u2026';
  }
  return s;
}

/// Linear scan: a regex for `<!-- ... -->` backtracks badly on many openers.
/// An unclosed comment drops the rest of the text.
String _stripComments(String s) {
  final out = StringBuffer();
  var i = 0;
  while (true) {
    final start = s.indexOf('<!--', i);
    if (start < 0) {
      out.write(s.substring(i));
      break;
    }
    out.write(s.substring(i, start));
    final end = s.indexOf('-->', start + 4);
    if (end < 0) break;
    i = end + 3;
  }
  return out.toString();
}
