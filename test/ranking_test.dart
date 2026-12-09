import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kya_bro_booking/marketplace_models.dart';

Campaign _delivered({
  required String creatorId,
  required DateTime deliveredAt,
  required DateTime deliveryDue,
  int? rating,
}) =>
    Campaign.fromMap('c-${creatorId.hashCode}-${deliveredAt.millisecondsSinceEpoch}', {
      'creatorId': creatorId,
      'creatorName': creatorId,
      'clientName': 'client',
      'title': 't',
      'type': 'Video',
      'status': 'delivered',
      'deliveryDue': Timestamp.fromDate(deliveryDue),
      'deliveredAt': Timestamp.fromDate(deliveredAt),
      'paymentStatus': 'paid',
      'rating': rating,
    });

void main() {
  group('rankCreators', () {
    test('returns empty for no delivered campaigns', () {
      expect(rankCreators([]), isEmpty);
    });

    test('most completed bookings rank first', () {
      final due = DateTime(2026, 12, 1, 18);
      final done = DateTime(2026, 12, 1, 17);
      final ranks = rankCreators([
        _delivered(creatorId: 'a', deliveredAt: done, deliveryDue: due),
        _delivered(creatorId: 'b', deliveredAt: done, deliveryDue: due),
        _delivered(creatorId: 'b', deliveredAt: done, deliveryDue: due),
        _delivered(creatorId: 'b', deliveredAt: done, deliveryDue: due),
      ]);
      expect(ranks.map((r) => r.creatorId), ['b', 'a']);
      expect(ranks.first.completed, 3);
    });

    test('equal bookings: higher average rating ranks first', () {
      final due = DateTime(2026, 12, 1, 18);
      final done = DateTime(2026, 12, 1, 17);
      final ranks = rankCreators([
        _delivered(creatorId: 'a', deliveredAt: done, deliveryDue: due, rating: 4),
        _delivered(creatorId: 'b', deliveredAt: done, deliveryDue: due, rating: 5),
      ]);
      expect(ranks.map((r) => r.creatorId), ['b', 'a']);
      expect(ranks.first.ratingAvg, 5.0);
    });

    test('equal bookings and rating: higher on-time rate ranks first', () {
      final due = DateTime(2026, 12, 1, 18);
      final onTime = DateTime(2026, 12, 1, 17);
      final late = DateTime(2026, 12, 2, 10);
      final ranks = rankCreators([
        _delivered(creatorId: 'a', deliveredAt: late, deliveryDue: due, rating: 5),
        _delivered(creatorId: 'b', deliveredAt: onTime, deliveryDue: due, rating: 5),
      ]);
      expect(ranks.map((r) => r.creatorId), ['b', 'a']);
      expect(ranks.first.onTimeRate, 1.0);
      expect(ranks.last.onTimeRate, 0.0);
    });

    test('unrated creators average zero, not an invented score', () {
      final due = DateTime(2026, 12, 1, 18);
      final done = DateTime(2026, 12, 1, 17);
      final ranks = rankCreators([
        _delivered(creatorId: 'a', deliveredAt: done, deliveryDue: due),
      ]);
      expect(ranks.single.ratingAvg, 0.0);
      expect(ranks.single.ratings, 0);
    });
  });
}
