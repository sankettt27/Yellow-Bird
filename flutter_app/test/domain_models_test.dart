import 'package:flutter_test/flutter_test.dart';
import 'package:yellowbird/core/config/app_constants.dart';
import 'package:yellowbird/core/models/domain_models.dart';

void main() {
  group('UserRole trusted resolution', () {
    test('maps five YellowBird roles correctly', () {
      expect(UserRole.fromWire('super_admin'), UserRole.admin);
      expect(UserRole.fromWire('school_admin'), UserRole.admin);
      expect(UserRole.fromWire('admin'), UserRole.admin);
      expect(UserRole.fromWire('bus_coordinator'), UserRole.busCoordinator);
      expect(UserRole.fromWire('driver'), UserRole.driver);
      expect(UserRole.fromWire('student'), UserRole.student);
      expect(UserRole.fromWire('parent'), UserRole.student);
      expect(UserRole.fromWire('staff'), UserRole.staff);
      expect(UserRole.fromWire('unknown_role'), isNull);
      expect(UserRole.fromWire(null), isNull);
    });

    test('distinguishes operators, riders, and admin mobile support', () {
      expect(UserRole.busCoordinator.isOperator, isTrue);
      expect(UserRole.driver.isOperator, isTrue);
      expect(UserRole.student.isRider, isTrue);
      expect(UserRole.staff.isRider, isTrue);
      expect(UserRole.admin.isMobileSupported, isFalse);
    });
  });

  group('TripDirection mapping', () {
    test('maps outbound and return directions accurately', () {
      expect(TripDirection.fromWire('HOME_TO_COLLEGE'), TripDirection.homeToCollege);
      expect(TripDirection.fromWire('COLLEGE_TO_HOME'), TripDirection.collegeToHome);
      expect(TripDirection.fromWire('pickup'), TripDirection.homeToCollege);
      expect(TripDirection.fromWire('drop'), TripDirection.collegeToHome);
    });
  });

  group('AppUser initials & preserved constants', () {
    test('formats user initials safely', () {
      const twoWords = AppUser(
        id: '1',
        email: 'a@b.com',
        fullName: 'Aarav Patil',
        role: UserRole.student,
      );
      const singleWord = AppUser(
        id: '2',
        email: 's@b.com',
        fullName: 'Staff',
        role: UserRole.staff,
      );
      expect(twoWords.initials, 'AP');
      expect(singleWord.initials, 'S');
    });

    test('preserves validated Android GPS thresholds', () {
      expect(AppConstants.gpsIntervalMs, 3000);
      expect(AppConstants.gpsMinIntervalMs, 1500);
      expect(AppConstants.coarseAccuracyRejectThresholdMeters, 70.0);
      expect(AppConstants.pinpointLockThresholdMeters, 15.0);
      expect(AppConstants.stopProximityCandidateMeters, 100.0);
    });
  });
}
