import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kya_bro_booking/marketplace_models.dart';

Campaign _campaign({
  required String status,
  DateTime? deliveryDue,
  DateTime? deliveredAt,
}) =>
    Campaign.fromMap('c1', {
      'creatorId': 'kya-bro',
      'creatorName': 'Kya Bro',
      'clientName': 'client',
      'title': 't',
      'type': 'Video',
      'status': status,
      'deliveryDue':
          deliveryDue == null ? null : Timestamp.fromDate(deliveryDue),
      'deliveredAt':
          deliveredAt == null ? null : Timestamp.fromDate(deliveredAt),
      'paymentStatus': 'pending_payment',
    });

void main() {
  group('Campaign.effectiveStatus', () {
    test('delivered is final even past the due date', () {
      final c = _campaign(
        status: 'delivered',
        deliveryDue: DateTime(2026, 12, 1),
        deliveredAt: DateTime(2026, 12, 2),
      );
      expect(c.effectiveStatus(DateTime(2026, 12, 9)), 'delivered');
    });

    test('anything else past its due date shows delayed', () {
      final c = _campaign(
        status: 'in_progress',
        deliveryDue: DateTime(2026, 12, 1, 18),
      );
      expect(c.effectiveStatus(DateTime(2026, 12, 2)), 'delayed');
      final fresh = _campaign(
        status: 'new',
        deliveryDue: DateTime(2026, 12, 1, 18),
      );
      expect(fresh.effectiveStatus(DateTime(2026, 12, 2)), 'delayed');
    });

    test('before the due date the stored status stands', () {
      final c = _campaign(
        status: 'waiting_client',
        deliveryDue: DateTime(2026, 12, 10, 18),
      );
      expect(c.effectiveStatus(DateTime(2026, 12, 9)), 'waiting_client');
    });

    test('no due date never shows delayed', () {
      final c = _campaign(status: 'in_progress');
      expect(c.effectiveStatus(DateTime(2026, 12, 9)), 'in_progress');
    });
  });

  group('campaignStatusLabel', () {
    test('maps every stored status to its chip label', () {
      expect(campaignStatusLabel('new'), 'In progress');
      expect(campaignStatusLabel('in_progress'), 'In progress');
      expect(campaignStatusLabel('waiting_creator'), 'Waiting on creator');
      expect(campaignStatusLabel('waiting_client'), 'Waiting on client');
      expect(campaignStatusLabel('delivered'), 'Delivered');
      expect(campaignStatusLabel('delayed'), 'Delayed');
      expect(campaignStatusLabel('something_else'), 'In progress');
    });
  });
}
