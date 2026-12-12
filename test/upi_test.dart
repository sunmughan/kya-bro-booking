import 'package:flutter_test/flutter_test.dart';
import 'package:kya_bro_booking/upi_service.dart';

void main() {
  group('isValidUpiId', () {
    test('accepts a normal handle', () {
      expect(isValidUpiId('himanshu@okhdfcbank'), isTrue);
      expect(isValidUpiId('name@paytm'), isTrue);
    });
    test('rejects missing or double @, blanks and dotted bank handles', () {
      expect(isValidUpiId('notanupi'), isFalse);
      expect(isValidUpiId('a@b@c'), isFalse);
      expect(isValidUpiId('@bank'), isFalse);
      expect(isValidUpiId('name@'), isFalse);
      expect(isValidUpiId('name@bank.com'), isFalse);
      expect(isValidUpiId('has space@bank'), isFalse);
      expect(isValidUpiId(null), isFalse);
      expect(isValidUpiId(''), isFalse);
    });
  });

  group('buildUpiUri', () {
    test('builds a real upi://pay URI with 2-decimal amount', () {
      final uri = buildUpiUri(
        upiId: 'creator@okhdfcbank',
        amount: 499,
        note: 'हमर Creators booking abc',
      );
      expect(
        uri,
        'upi://pay?pa=creator%40okhdfcbank&pn=Kya%20Bro%20creator'
        '&am=499.00&cu=INR&tn=%E0%A4%B9%E0%A4%AE%E0%A4%B0%20Creators%20booking%20abc',
      );
    });
    test('includes the booking id as transaction ref when given', () {
      final uri = buildUpiUri(
        upiId: 'creator@okhdfcbank',
        amount: 100.5,
        note: 'note',
        transactionRef: 'booking123',
      );
      expect(uri, contains('tr=booking123'));
      expect(uri, contains('am=100.50'));
    });
    test('truncates notes longer than 80 chars', () {
      final uri = buildUpiUri(
        upiId: 'creator@okhdfcbank',
        amount: 10,
        note: 'x' * 100,
      );
      final tn = uri.split('tn=').last;
      expect(Uri.decodeComponent(tn).length, 80);
    });
    test('throws on a bad UPI ID or non-positive amount', () {
      expect(
        () => buildUpiUri(upiId: 'bad', amount: 10, note: 'n'),
        throwsArgumentError,
      );
      expect(
        () => buildUpiUri(upiId: 'a@b', amount: 0, note: 'n'),
        throwsArgumentError,
      );
      expect(
        () => buildUpiUri(upiId: 'a@b', amount: -5, note: 'n'),
        throwsArgumentError,
      );
    });
  });
}
