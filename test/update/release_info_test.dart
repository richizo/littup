import 'package:flutter_test/flutter_test.dart';

import 'package:littup/update/release_info.dart';

const _digest =
    'sha256:02ced9cec5e8c9df871e2b8148b061c848297b7200f3dfe3601930118c55500b';

// Trimmed from the real GET /releases/latest of v0.1.9.
const _realBody =
    "<!-- Release notes generated using configuration in .github/release.yml at v0.1.9 -->\n\n## What's Changed\n### Features\n* Move to package:material_ui by @richizo in https://github.com/richizo/littup/pull/53\n\n\n**Full Changelog**: https://github.com/richizo/littup/compare/v0.1.8...v0.1.9\n\n## Verify the Android APK\n\n```sh\ngh attestation verify app-release.apk \\\n  -R richizo/littup \\\n  --signer-workflow richizo/littup/.github/workflows/release.yml \\\n  --source-digest b0bc1e21954566c3237ec2eea8d0a965f3b8aeef\n```\n";

Map<String, dynamic> apkAsset({
  Object? name = 'app-release.apk',
  Object? state = 'uploaded',
  Object? size = 57713337,
  Object? digest = _digest,
}) => {'name': name, 'state': state, 'size': size, 'digest': digest};

Map<String, dynamic> release({
  Object? tag = 'v0.1.9',
  Object? draft = false,
  Object? prerelease = false,
  Object? published = '2026-12-24T01:27:17Z',
  Object? body = _realBody,
  Object? assets,
}) => {
  'tag_name': tag,
  'draft': draft,
  'prerelease': prerelease,
  'published_at': published,
  'body': body,
  'assets': assets ?? [apkAsset()],
};

void main() {
  group('ReleaseInfo.parse', () {
    test('accepts the real v0.1.9 payload', () {
      final r = ReleaseInfo.parse(release(assets: [
        apkAsset(),
        apkAsset(name: 'app-release.apk.intoto.jsonl', size: 10682),
      ]));
      expect(r.tag, 'v0.1.9');
      expect(r.publishedAt, DateTime.utc(2026, 12, 24, 1, 27, 17));
      expect(r.apk!.size, 57713337);
      expect(r.apk!.sha256, _digest.substring(7));
      expect(r.changelog,
          "What's Changed\nFeatures\n\u2022 Move to package:material_ui (#53)");
      expect(r.apkUri.toString(),
          'https://github.com/richizo/littup/releases/download/v0.1.9/app-release.apk');
      expect(r.pageUri.toString(),
          'https://github.com/richizo/littup/releases/tag/v0.1.9');
    });

    test('ignores URLs carried by the JSON', () {
      final json = release()
        ..['html_url'] = 'https://evil.example/'
        ..['assets'] = [
          apkAsset()..['browser_download_url'] = 'https://evil.example/a.apk',
        ];
      final r = ReleaseInfo.parse(json);
      expect(r.apkUri.host, 'github.com');
      expect(r.pageUri.host, 'github.com');
    });

    for (final c in <String, Map<String, dynamic>>{
      'draft': release(draft: true),
      'prerelease': release(prerelease: true),
      'draft with wrong type': release(draft: 'no'),
      'prerelease missing flag': release()..remove('prerelease'),
      'bad tag': release(tag: 'v1.2'),
      'tag with wrong type': release(tag: 7),
      'missing date': release(published: null),
      'invalid date': release(published: 'yesterday'),
    }.entries) {
      test('rejects ${c.key}', () {
        expect(() => ReleaseInfo.parse(c.value), throwsFormatException);
      });
    }

    for (final v in <Object?>[null, 'x', 3, <Object?>[]]) {
      test('rejects non-object $v', () {
        expect(() => ReleaseInfo.parse(v), throwsFormatException);
      });
    }

    for (final c in <String, Object?>{
      'no assets list': 'nope',
      'no apk asset': [apkAsset(name: 'other.apk')],
      'duplicate apk': [apkAsset(), apkAsset()],
      'not uploaded': [apkAsset(state: 'starter')],
      'no digest': [apkAsset(digest: null)],
      'digest of another algorithm': [apkAsset(digest: 'sha1:abc')],
      'uppercase digest': [apkAsset(digest: _digest.toUpperCase())],
      'short digest': [apkAsset(digest: 'sha256:abcd')],
      'size zero': [apkAsset(size: 0)],
      'size negative': [apkAsset(size: -1)],
      'size over 200 MiB': [apkAsset(size: maxApkBytes + 1)],
      'size as string': [apkAsset(size: '5')],
      'asset of wrong type': ['x', 3],
    }.entries) {
      test('still offers the release without apk: ${c.key}', () {
        final r = ReleaseInfo.parse(release(assets: c.value));
        expect(r.apk, isNull);
        expect(r.tag, 'v0.1.9');
      });
    }

    test('accepts exactly 200 MiB', () {
      final r = ReleaseInfo.parse(release(assets: [apkAsset(size: maxApkBytes)]));
      expect(r.apk!.size, maxApkBytes);
    });

    test('null body gives an empty changelog', () {
      expect(ReleaseInfo.parse(release(body: null)).changelog, '');
    });
  });

  group('plainChangelog', () {
    test('drops comments, closed or not', () {
      expect(plainChangelog('a<!-- x\ny -->b'), 'ab');
      expect(plainChangelog('keep<!-- never closed\nsecret'), 'keep');
    });

    test('cuts the verification section', () {
      expect(plainChangelog('notes\n\n## Verify the Android APK\nsh'), 'notes');
    });

    test('drops the Full Changelog line', () {
      expect(plainChangelog('a\n**Full Changelog**: https://x/y\nb'), 'a\n\nb');
    });

    test('shortens PR attributions', () {
      expect(
        plainChangelog(
            '* Fix it by @some-user in https://github.com/richizo/littup/pull/12'),
        '\u2022 Fix it (#12)',
      );
    });

    test('keeps foreign URLs as inert text', () {
      expect(plainChangelog('see https://evil.example/x'),
          'see https://evil.example/x');
    });

    test('flattens headings, bullets and emphasis', () {
      expect(
        plainChangelog('# One\n## Two\n### Three\n#### Four\n- a\n  * b\n**bold** `code`'),
        'One\nTwo\nThree\n#### Four\n\u2022 a\n  \u2022 b\nbold code',
      );
    });

    test('leaves literal HTML untouched', () {
      expect(plainChangelog('<img src=x onerror=alert(1)>'),
          '<img src=x onerror=alert(1)>');
    });

    test('removes control and bidirectional characters', () {
      expect(plainChangelog('a\u0000b\u0007c\u202Ed\u2066e\u200Ff\u009Fg\td'),
          'abcdefgd');
    });

    test('normalizes line endings and blank runs', () {
      expect(plainChangelog('a\r\n\r\n\r\n\r\nb\rc  \n'), 'a\n\nb\nc');
    });

    test('truncates at 8000 characters with an ellipsis', () {
      final out = plainChangelog('x' * 9000);
      expect(out.length, 8001);
      expect(out.endsWith('\u2026'), isTrue);
    });

    test('does not split a surrogate pair when truncating', () {
      final out = plainChangelog('${'x' * 7999}\u{1F600}${'y' * 50}');
      expect(out, '${'x' * 7999}\u2026');
    });

    test('ignores everything past 64 KiB', () {
      final out = plainChangelog('${'a' * (64 * 1024)}## Verify the Android APK');
      expect(out.length, 8001);
    });

    test('a body of 64 KiB of newlines is linear', () {
      final sw = Stopwatch()..start();
      expect(plainChangelog('\n' * (64 * 1024)), '');
      expect(sw.elapsedMilliseconds, lessThan(2000));
    });

    test('64 KiB of comment openers is linear', () {
      final sw = Stopwatch()..start();
      expect(plainChangelog('<!--' * (16 * 1024)), '');
      expect(sw.elapsedMilliseconds, lessThan(2000));
    });

    test('64 KiB of spaces before Full Changelog is linear', () {
      final sw = Stopwatch()..start();
      plainChangelog('${' \n' * 30000}**Full Changelog**: x');
      expect(sw.elapsedMilliseconds, lessThan(2000));
    });

    test('removes zero-width and separator characters', () {
      expect(
        plainChangelog('a\u061Cb\u200Bc\u200Dd\u2028e\u2029f\uFEFFg'),
        'abcdefg',
      );
    });

    test('several comments and text between them', () {
      expect(plainChangelog('a<!--1-->b<!--2-->c'), 'abc');
    });

    test('empty input stays empty', () {
      expect(plainChangelog(''), '');
    });
  });
}
