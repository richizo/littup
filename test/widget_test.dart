// This is a basic Flutter widget test.
import 'package:flutter_test/flutter_test.dart';

import 'package:littup/main.dart';

void main() {
  testWidgets('littup placeholder renders', (WidgetTester tester) async {
    await tester.pumpWidget(const LittupApp());
    expect(find.text('littup'), findsOneWidget);
    expect(find.textContaining('Connect to your machine'), findsOneWidget);
    expect(find.text('Connect'), findsOneWidget);
  });
}
