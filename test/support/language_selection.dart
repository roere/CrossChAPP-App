import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Select through the real language control, including its multi-language menu.
Future<void> selectLanguage(WidgetTester tester, String code) async {
  final selector = find.byKey(const ValueKey('languageSelection'));
  await tester.ensureVisible(selector);
  if (tester.widget(selector) is SegmentedButton<String>) {
    await tester.tap(find.text(code.toUpperCase()));
  } else {
    await tester.tap(selector);
    await tester.pumpAndSettle();
    await tester.tap(
      find
          .text({'de': 'Deutsch', 'en': 'English', 'es': 'Español'}[code]!)
          .last,
    );
  }
  await tester.pumpAndSettle();
}
