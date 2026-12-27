import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yellowbird/core/config/app_constants.dart';
import 'package:yellowbird/core/models/domain_models.dart';
import 'package:yellowbird/core/services/service_contracts.dart';
import 'package:yellowbird/features/auth/auth_controller.dart';
import 'package:yellowbird/features/auth/login_screen.dart';
import 'package:yellowbird/main.dart';

class _SessionTestAuthRepository implements AuthRepository {
  _SessionTestAuthRepository();

  AppUser? activeUser;
  final StreamController<AppUser?> _sessionController = StreamController<AppUser?>.broadcast();
  final StreamController<AppUser?> watchController = StreamController<AppUser?>.broadcast();

  @override
  Stream<AppUser?> get sessionStream => _sessionController.stream;

  @override
  Stream<AppUser?> watchUserSession(String uid) => watchController.stream;

  @override
  Future<AppUser> signIn({required String email, required String password}) async {
    return activeUser!;
  }

  @override
  Future<void> sendPasswordReset(String email) async {}

  @override
  Future<AppUser?> verifyActiveSession() async => activeUser;

  @override
  Future<void> signOut() async {
    activeUser = null;
    _sessionController.add(null);
  }
  Future<void> close() async {
    await _sessionController.close();
    await watchController.close();
  }
}

void main() {
  testWidgets('BUS_COORDINATOR sees shared OperatorShell with Coordinator Tools', (tester) async {
    final repo = _SessionTestAuthRepository()
      ..activeUser = const AppUser(
        id: 'coord-1',
        email: 'coord@sapkal.edu.in',
        fullName: 'Coordinator User',
        role: UserRole.busCoordinator,
        schoolId: 'school-1',
      );
    final controller = AuthController(repository: repo);
    addTearDown(() async {
      controller.dispose();
      await repo.close();
    });
    await controller.restoreSession();

    await tester.pumpWidget(YellowBirdApp(authController: controller));
    await tester.pump();

    expect(find.text('Operator workspace'), findsOneWidget);
    expect(find.text('No bus assigned'), findsOneWidget);
    expect(find.text('Open Live Route Builder'), findsNothing);
    expect(find.text('Bus'), findsOneWidget);
    expect(find.text('Passengers'), findsOneWidget);
    expect(find.text('Profile'), findsOneWidget);
  });

  testWidgets('DRIVER sees shared OperatorShell without Coordinator Tools', (tester) async {
    final repo = _SessionTestAuthRepository()
      ..activeUser = const AppUser(
        id: 'drv-1',
        email: 'driver@sapkal.edu.in',
        fullName: 'Driver User',
        role: UserRole.driver,
        schoolId: 'school-1',
      );
    final controller = AuthController(repository: repo);
    addTearDown(() async {
      controller.dispose();
      await repo.close();
    });
    await controller.restoreSession();

    await tester.pumpWidget(YellowBirdApp(authController: controller));
    await tester.pump();

    expect(find.text('Operator workspace'), findsOneWidget);
    expect(find.text('Coordinator Tools'), findsNothing);
    expect(find.text('OFF DUTY'), findsOneWidget);
  });

  testWidgets('STAFF shares RiderShell tracking tabs with Staff identity', (tester) async {
    final repo = _SessionTestAuthRepository()
      ..activeUser = const AppUser(
        id: 'staff-1',
        email: 'staff@sapkal.edu.in',
        fullName: 'Prof. Deshpande',
        role: UserRole.staff,
        schoolId: 'school-1',
      );
    final controller = AuthController(repository: repo);
    addTearDown(() async {
      controller.dispose();
      await repo.close();
    });
    await controller.restoreSession();

    await tester.pumpWidget(YellowBirdApp(authController: controller));
    await tester.pump();

    expect(find.text('Staff workspace'), findsOneWidget);
    expect(find.text('STAFF'), findsOneWidget);
    expect(find.text('Home'), findsOneWidget);
    expect(find.text('Tracking'), findsOneWidget);
    expect(find.text('Alerts'), findsOneWidget);
    expect(find.text('Profile'), findsOneWidget);
    expect(find.text('Coordinator Tools'), findsNothing);

    await tester.tap(find.text('Tracking'));
    await tester.pumpAndSettle();
    expect(find.text('No Trip Selected'), findsOneWidget);
  });

  testWidgets('Live disabled-account snapshot revokes session and returns to LoginScreen', (tester) async {
    final repo = _SessionTestAuthRepository()
      ..activeUser = const AppUser(
        id: 'stu-1',
        email: 'student@sapkal.edu.in',
        fullName: 'Riya Patil',
        role: UserRole.student,
        schoolId: 'school-1',
      );
    final controller = AuthController(repository: repo);
    addTearDown(() async {
      controller.dispose();
      await repo.close();
    });
    await controller.restoreSession();

    await tester.pumpWidget(YellowBirdApp(authController: controller));
    await tester.pump();
    expect(find.text('Student workspace'), findsOneWidget);

    repo.watchController.add(null);
    await tester.pump();
    await tester.pumpAndSettle();

    expect(find.byType(LoginScreen), findsOneWidget);
    expect(find.text('Account disabled or role changed. Please sign in again.'), findsOneWidget);
  });

  testWidgets('App resume revocation clears session back to LoginScreen', (tester) async {
    final repo = _SessionTestAuthRepository()
      ..activeUser = const AppUser(
        id: 'stu-2',
        email: 'student2@sapkal.edu.in',
        fullName: 'Sanket Joshi',
        role: UserRole.student,
        schoolId: 'school-1',
      );
    final controller = AuthController(repository: repo);
    addTearDown(() async {
      controller.dispose();
      await repo.close();
    });
    await controller.restoreSession();

    await tester.pumpWidget(YellowBirdApp(authController: controller));
    await tester.pump();
    expect(find.text('Student workspace'), findsOneWidget);

    repo.activeUser = null;
    await controller.refreshSessionOnResume();
    await tester.pumpAndSettle();

    expect(find.byType(LoginScreen), findsOneWidget);
    expect(find.text('Your session has ended. Please sign in again.'), findsOneWidget);
  });

  testWidgets('Profile About button opens AboutScreen with project details, team credits, and current version for all mobile roles', (tester) async {
    for (final role in [
      UserRole.student,
      UserRole.staff,
      UserRole.driver,
      UserRole.busCoordinator,
    ]) {
      final repo = _SessionTestAuthRepository()
        ..activeUser = AppUser(
          id: 'usr-${role.wireValue}',
          email: '${role.wireValue}@sapkal.edu.in',
          fullName: 'Test ${role.displayLabel}',
          role: role,
          schoolId: 'school-1',
        );
      final controller = AuthController(repository: repo);
      await controller.restoreSession();

      await tester.pumpWidget(
        YellowBirdApp(
          key: ValueKey<UserRole>(role),
          authController: controller,
        ),
      );
      await tester.pump();

      await tester.tap(find.text('Profile'));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.byKey(const ValueKey<String>('profile_about_btn')),
        150,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(find.byKey(const ValueKey<String>('profile_about_btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey<String>('profile_about_btn')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey<String>('profile_about_btn')));
      await tester.pumpAndSettle();

      expect(find.text('Smart School & College Transportation Management System'), findsOneWidget);
      expect(find.text('Version ${AppConstants.appVersion}'), findsWidgets);

      final aboutList = find.byType(Scrollable).last;
      await tester.scrollUntilVisible(find.text('Sanket D. Zinjurke'), 200, scrollable: aboutList);
      expect(find.text('Vinod S. Wagh'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('Prof. Seema R. Baji'), 200, scrollable: aboutList);
      expect(find.text('Prof. Seema R. Baji'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('Prof. Ramesh K. Admane'), 200, scrollable: aboutList);
      expect(find.text('Prof. Ramesh K. Admane'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('Sanketzinjurke83@gmail.com'),
        200,
        scrollable: aboutList,
      );
      expect(find.text('Sanketzinjurke83@gmail.com'), findsOneWidget);
      expect(find.text('waghv4339@gmail.com'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('Connecting People. Simplifying Journeys.'),
        200,
        scrollable: aboutList,
      );
      expect(find.text('© 2026 YellowBird. All Rights Reserved.'), findsOneWidget);

      controller.dispose();
      await repo.close();
    }
  });
}
