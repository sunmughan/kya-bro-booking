import 'package:flutter_test/flutter_test.dart';
import 'package:kya_bro_booking/creator_logic.dart';
import 'package:kya_bro_booking/models.dart';

Booking _booking(String id, String slotDate, String status) => Booking(
      id: id,
      name: 'Client',
      purpose: 'Video',
      type: 'Video',
      status: status,
      paymentStatus: 'pending_payment',
      slotId: 's',
      slotDate: slotDate,
      slotStart: '09:00',
      slotEnd: '10:00',
    );

void main() {
  group('usernames', () {
    test('normalize strips @, spaces and case', () {
      expect(normalizeUsername('  @Kya_Bro '), 'kya_bro');
      expect(normalizeUsername('creator.name'), 'creator.name');
    });
    test('valid usernames pass', () {
      expect(isValidUsername('kya_bro'), isTrue);
      expect(isValidUsername('creator.name_1'), isTrue);
    });
    test('invalid usernames fail', () {
      expect(isValidUsername('ab'), isFalse); // too short
      expect(isValidUsername('a' * 31), isFalse); // too long
      expect(isValidUsername('.abc'), isFalse);
      expect(isValidUsername('abc.'), isFalse);
      expect(isValidUsername('a..b'), isFalse);
      expect(isValidUsername('a b'), isFalse);
      expect(isValidUsername('a-b'), isFalse);
    });
  });

  group('views input', () {
    test('plain numbers and separators', () {
      expect(parseViewsInput('25000'), 25000);
      expect(parseViewsInput('12,500'), 12500);
    });
    test('k and M suffixes', () {
      expect(parseViewsInput('25k'), 25000);
      expect(parseViewsInput('1.5M'), 1500000);
      expect(parseViewsInput('2m'), 2000000);
    });
    test('garbage returns null', () {
      expect(parseViewsInput(''), isNull);
      expect(parseViewsInput('abc'), isNull);
      expect(parseViewsInput('-5'), isNull);
    });
    test('presets carry representative values', () {
      expect(viewsPresetOptions['Under 10k'], 5000);
      expect(viewsPresetOptions['1M+'], 1000000);
      expect(viewsPresetOptions.length, 6);
    });
  });

  group('insights math', () {
    test('sums daily values, null days count as zero', () {
      expect(sumDailyInsights([100, null, 250, 0]), 350);
      expect(sumDailyInsights([]), 0);
    });
  });

  group('booking split', () {
    test('done or past-day bookings are past, the rest upcoming', () {
      final now = DateTime(2026, 12, 12);
      final split = splitBookings([
        _booking('a', '2026-12-10', 'new'),
        _booking('b', '2026-12-12', 'new'),
        _booking('c', '2026-12-20', 'confirmed'),
        _booking('d', '2026-12-20', 'done'),
      ], now);
      expect(split.past.map((b) => b.id), ['d', 'a']);
      expect(split.upcoming.map((b) => b.id), ['b', 'c']);
    });
  });

  group('growth and formatting', () {
    test('series growth is last minus first, nulls skipped', () {
      expect(seriesGrowth([5000, null, 5200, 5300]), 300);
      expect(seriesGrowth([5300, 5000]), -300);
      expect(seriesGrowth([5000]), isNull);
      expect(seriesGrowth([null, null]), isNull);
      expect(seriesGrowth([]), isNull);
    });
    test('signed compact growth', () {
      expect(formatSignedCompact(0), '0');
      expect(formatSignedCompact(300), '+300');
      expect(formatSignedCompact(2500), '+2.5K');
      expect(formatSignedCompact(-300), '-300');
    });
    test('watch time formats hours and minutes', () {
      expect(formatWatchTime(45), '45m');
      expect(formatWatchTime(90), '1h 30m');
      expect(formatWatchTime(0), '0m');
    });
    test('day labels are short dates, garbage passes through', () {
      expect(formatDayLabel('2026-12-11'), '11 Dec');
      expect(formatDayLabel('2026-01-05'), '5 Jan');
      expect(formatDayLabel('not-a-date'), 'not-a-date');
    });
  });

  group('badges and formatting', () {
    test('verified beats self-reported, self-reported is labelled so', () {
      expect(viewsBadgeLabel(verified: 100, selfReported: 50),
          'Verified via Meta');
      expect(viewsBadgeLabel(selfReported: 50),
          'Self-reported, unverified');
      expect(viewsBadgeLabel(), 'Not set');
    });
    test('compact numbers', () {
      expect(formatCompact(999), '999');
      expect(formatCompact(1234), '1.2K');
      expect(formatCompact(2500000), '2.5M');
    });
  });
}
