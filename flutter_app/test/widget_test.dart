import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yellowbird/core/theme/yb_theme.dart';
import 'package:yellowbird/core/widgets/yb_widgets.dart';
import 'package:yellowbird/features/design_preview/design_system_preview_screen.dart';

void main() {
  testWidgets('Phase 2 Design System preview renders navigation tabs, badges, and states', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: YbTheme.lightTheme,
        home: const DesignSystemPreviewScreen(),
      ),
    );

    expect(find.text('SKH TRANSIT'), findsOneWidget);
    expect(find.text('Design system preview'), findsOneWidget);
    expect(find.text('SKH Transit UI Tokens'), findsOneWidget);

    await tester.tap(find.text('Badges'));
    await tester.pumpAndSettle();
    expect(find.text('Home to College'), findsOneWidget);
    expect(find.text('College to Home'), findsOneWidget);
    expect(find.text('Live'), findsOneWidget);
    expect(find.text('GPS Lost'), findsOneWidget);
    expect(find.text('Arriving'), findsOneWidget);
    expect(find.text('At Stop'), findsOneWidget);
    expect(find.text('Covered'), findsOneWidget);
    expect(find.text('Missed'), findsOneWidget);

    await tester.tap(find.text('States'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('State: loading'), findsOneWidget);

    await tester.tap(find.text('ERROR'));
    await tester.pumpAndSettle();
    expect(find.text('State: error'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);

    await tester.tap(find.text('OFFLINE'));
    await tester.pumpAndSettle();
    expect(find.text('State: offline'), findsOneWidget);
  });

  testWidgets('YbPrimaryButton shows spinner and blocks taps while loading', (tester) async {
    var tapCount = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: YbPrimaryButton(
            label: 'Start Trip',
            isLoading: true,
            onPressed: () => tapCount++,
          ),
        ),
      ),
    );

    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await tester.tap(find.byType(YbPrimaryButton));
    expect(tapCount, 0);
  });
}
