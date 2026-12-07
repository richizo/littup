import 'package:flutter_test/flutter_test.dart';

import 'package:littup/herdr/herdr_service.dart';
import 'package:littup/hooks/deep_link.dart';

void main() {
  const sessions = [
    HerdrSessionInfo(name: 'work', isDefault: false, running: true),
  ];

  test('only littup://herdr links are accepted', () {
    for (final link in [
      'https://herdr?session=work',
      'littup://other?session=work',
      'littup:///?session=work',
    ]) {
      expect(
        () => deepLinkToCommand(Uri.parse(link), sessions),
        throwsFormatException,
        reason: link,
      );
    }
  });

  test('repeated or empty parameters are rejected', () {
    for (final link in [
      'littup://herdr?session=work&session=work',
      'littup://herdr?workspace=a&workspace=b',
      'littup://herdr?workspace=',
    ]) {
      expect(
        () => deepLinkToCommand(Uri.parse(link), sessions),
        throwsFormatException,
        reason: link,
      );
    }
  });

  test('a session that is not running is refused', () {
    expect(
      () => deepLinkToCommand(Uri.parse('littup://herdr?session=gone'), sessions),
      throwsArgumentError,
    );
  });

  test('a workspace on its own opens the default session', () {
    expect(
      deepLinkToCommand(Uri.parse('littup://herdr?workspace=w1'), sessions),
      'herdr',
    );
  });

  test('a workspace always maps to the same notification id', () {
    expect(workspaceNotifyId('wD'), workspaceNotifyId('wD'));
    expect(workspaceNotifyId('wD'), isNot(workspaceNotifyId('wF')));
  });
}
