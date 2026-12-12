import 'package:flutter_test/flutter_test.dart';
import 'package:kya_bro_booking/marketplace_models.dart';
import 'package:kya_bro_booking/marketplace_service.dart';

Campaign _campaign({bool clientMessaged = false}) => Campaign(
      id: 'c1',
      bookingId: 'b1',
      creatorId: 'creator-uid',
      creatorName: 'Creator',
      clientName: 'Client',
      clientUid: 'client-uid',
      title: 'Video',
      type: 'video',
      status: 'new',
      paymentStatus: 'pending_payment',
      clientMessaged: clientMessaged,
    );

void main() {
  group('Campaign.fromMap clientMessaged', () {
    test('defaults to false when absent', () {
      expect(Campaign.fromMap('c1', {}).clientMessaged, isFalse);
    });

    test('reads true when present', () {
      expect(
        Campaign.fromMap('c1', {'clientMessaged': true}).clientMessaged,
        isTrue,
      );
    });
  });

  group('MarketplaceService.senderForUser', () {
    test('creator uid chats as creator', () {
      expect(
        MarketplaceService.senderForUser(
          uid: 'creator-uid',
          campaign: _campaign(),
          fallback: 'client',
        ),
        'creator',
      );
    });

    test('client uid chats as client', () {
      expect(
        MarketplaceService.senderForUser(
          uid: 'client-uid',
          campaign: _campaign(),
          fallback: 'creator',
        ),
        'client',
      );
    });

    test('anyone else keeps the fallback side', () {
      expect(
        MarketplaceService.senderForUser(
          uid: 'admin-uid',
          campaign: _campaign(),
          fallback: 'client',
        ),
        'client',
      );
    });
  });

  group('MarketplaceService.creatorMaySend', () {
    test('false before the client has messaged', () {
      expect(MarketplaceService.creatorMaySend(_campaign()), isFalse);
    });

    test('true once the client has messaged', () {
      expect(
        MarketplaceService.creatorMaySend(_campaign(clientMessaged: true)),
        isTrue,
      );
    });
  });
}
