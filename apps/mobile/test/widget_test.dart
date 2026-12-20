import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vela_mobile/core/theme/vela_theme.dart';
import 'package:vela_mobile/features/auth/presentation/welcome_screen.dart';

void main() {
  testWidgets('WelcomeScreen renders core branding and auth actions', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: VelaTheme.light(),
        home: const WelcomeScreen(),
      ),
    );

    expect(find.text('Create Account'), findsOneWidget);
    expect(find.text('Sign In'), findsOneWidget);
    expect(find.text('Zero-Knowledge Secure Vault'), findsOneWidget);
  });
}
