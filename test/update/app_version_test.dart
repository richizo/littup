import 'package:flutter_test/flutter_test.dart';

import 'package:littup/update/app_version.dart';

void main() {
  test('compares numerically, not as text', () {
    final a = AppVersion.parseTag('v0.1.10')!;
    final b = AppVersion.parseInstalled('0.1.9')!;
    expect(a > b, isTrue);
    expect(b > a, isFalse);
    expect(AppVersion.parseTag('v1.0.0')! > AppVersion.parseTag('v0.99.99')!,
        isTrue);
    expect(AppVersion.parseTag('v0.1.9'), AppVersion.parseInstalled('0.1.9'));
    expect(AppVersion.parseTag('v0.1.9').hashCode,
        AppVersion.parseInstalled('0.1.9').hashCode);
    expect('${AppVersion.parseTag('v2.10.3')}', '2.10.3');
    expect(const AppVersion(1, 2, 3).tag, 'v1.2.3');
  });

  test('compareTo orders by minor and patch', () {
    expect(const AppVersion(1, 2, 0).compareTo(const AppVersion(1, 1, 9)), 1);
    expect(const AppVersion(1, 2, 3).compareTo(const AppVersion(1, 2, 4)), -1);
  });

  for (final tag in [
    'v1.2',
    'v1.2.3-beta',
    '1.2.3',
    'v1.2.3\n',
    ' v1.2.3',
    'v1.2.3.4',
    'v123456.0.0',
    'v99999999999999999999.0.0',
    'v1.2.3+4',
    'V1.2.3',
    '',
  ]) {
    test('rejects tag ${tag.replaceAll('\n', r'\n')}', () {
      expect(AppVersion.parseTag(tag), isNull);
    });
  }

  for (final v in ['v1.2.3', '1.2', '1.2.3+4', '1.2.3-x', '1.2.3\n', '']) {
    test('rejects installed ${v.replaceAll('\n', r'\n')}', () {
      expect(AppVersion.parseInstalled(v), isNull);
    });
  }
}
