import 'package:flutter_test/flutter_test.dart';
import 'package:kya_bro_booking/models.dart';
import 'package:kya_bro_booking/roles.dart';
import 'package:kya_bro_booking/urgency.dart';

void main() {
  group('roleFor', () {
    test('allowlist uid is Super Admin even with a creator doc', () {
      expect(
        roleFor(isSuperAdmin: true, hasCreatorDoc: true),
        AppRole.superAdmin,
      );
    });

    test('allowlist uid without a creator doc is Super Admin', () {
      expect(
        roleFor(isSuperAdmin: true, hasCreatorDoc: false),
        AppRole.superAdmin,
      );
    });

    test('creator doc without allowlist is Creator', () {
      expect(
        roleFor(isSuperAdmin: false, hasCreatorDoc: true),
        AppRole.creator,
      );
    });

    test('signed-in user with neither is Public', () {
      expect(
        roleFor(isSuperAdmin: false, hasCreatorDoc: false),
        AppRole.public,
      );
    });
  });

  group('Slot.docIdFor', () {
    test('slots are scoped per creator, not global', () {
      final day = DateTime(2026, 12, 12);
      expect(
        Slot.docIdFor('creator-a', day, '09:00'),
        'creator-a_2026-12-12_09:00',
      );
      expect(
        Slot.docIdFor('creator-b', day, '09:00'),
        'creator-b_2026-12-12_09:00',
      );
      expect(
        Slot.docIdFor('creator-a', day, '09:00'),
        isNot(Slot.docIdFor('creator-b', day, '09:00')),
      );
    });
  });

  group('urgent pricing', () {
    test('an urgent booking costs 3x the base price', () {
      expect(urgentMultiplier, 3.0);
    });
  });
}
