// Pure creator-registration logic: username rules, monthly-views parsing,
// insights math, booking split, verification badges. No Firebase, no UI —
// every function here is covered by test/creator_logic_test.dart.

import 'models.dart';

/// Monthly-average-views preset options shown on the registration form,
/// with the representative value stored when a preset is picked.
const viewsPresetOptions = <String, int>{
  'Under 10k': 5000,
  '10k–50k': 30000,
  '50k–100k': 75000,
  '100k–500k': 300000,
  '500k–1M': 750000,
  '1M+': 1000000,
};

/// Username as stored: lowercase, no leading '@', no surrounding spaces.
String normalizeUsername(String raw) =>
    raw.trim().toLowerCase().replaceAll(RegExp(r'^@+'), '');

/// 3–30 chars, letters/digits/dot/underscore, no leading/trailing dot,
/// no two dots in a row. Same rule is enforced again by the username
/// claim transaction and by firestore.rules.
bool isValidUsername(String username) {
  final u = normalizeUsername(username);
  if (u.length < 3 || u.length > 30) return false;
  if (u.startsWith('.') || u.endsWith('.') || u.contains('..')) {
    return false;
  }
  return RegExp(r'^[a-z0-9._]+$').hasMatch(u);
}

/// Free-form views input: "25000", "25k", "1.5M", "12,500". Null when the
/// text is empty or not a number.
int? parseViewsInput(String raw) {
  var s = raw.trim().toLowerCase().replaceAll(',', '').replaceAll(' ', '');
  if (s.isEmpty) return null;
  var multiplier = 1;
  if (s.endsWith('k')) {
    multiplier = 1000;
    s = s.substring(0, s.length - 1);
  } else if (s.endsWith('m')) {
    multiplier = 1000000;
    s = s.substring(0, s.length - 1);
  }
  final value = double.tryParse(s);
  if (value == null || value < 0) return null;
  return (value * multiplier).round();
}

/// Monthly views from daily insight values (reach or impressions over the
/// last 30 days). Null entries (days Meta reports no data for) count as 0.
int sumDailyInsights(List<num?> daily) =>
    daily.fold(0, (sum, v) => sum + (v ?? 0).round());

/// Growth over a daily series: last real value minus first real value.
/// Null days are skipped; null when fewer than two real values exist.
/// (Followers/subscribers growth: the daily totals Meta/YouTube report
/// are snapshots, so end minus start is the honest growth.)
int? seriesGrowth(List<num?> values) {
  final real = values.whereType<num>().toList();
  if (real.length < 2) return null;
  return (real.last - real.first).round();
}

/// +1.2K / -300 / 0, for growth numbers next to a total.
String formatSignedCompact(int v) {
  if (v == 0) return '0';
  return '${v > 0 ? '+' : '-'}${formatCompact(v.abs())}';
}

/// 90 -> 1h 30m, 45 -> 45m. Watch time from YouTube Analytics.
String formatWatchTime(int minutes) {
  if (minutes < 60) return '${minutes}m';
  return '${minutes ~/ 60}h ${minutes % 60}m';
}

const _shortMonths = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

/// '2026-12-11' -> '11 Dec'. Falls back to the raw string when it does
/// not parse, never throws on a bad stored date.
String formatDayLabel(String isoDate) {
  final d = DateTime.tryParse(isoDate);
  if (d == null) return isoDate;
  return '${d.day} ${_shortMonths[d.month - 1]}';
}

/// Upcoming vs past for the creator dashboard. Past = done, or the slot
/// day is before today. Everything else is upcoming. Sorted by slot day,
/// soonest first for upcoming, newest first for past.
class BookingSplit {
  final List<Booking> upcoming;
  final List<Booking> past;
  const BookingSplit(this.upcoming, this.past);
}

BookingSplit splitBookings(List<Booking> bookings, DateTime now) {
  final today = DateTime(now.year, now.month, now.day);
  final upcoming = <Booking>[];
  final past = <Booking>[];
  for (final b in bookings) {
    final day = DateTime.tryParse(b.slotDate);
    if (b.status == 'done' || (day != null && day.isBefore(today))) {
      past.add(b);
    } else {
      upcoming.add(b);
    }
  }
  int byDay(Booking a, Booking b) => a.slotDate.compareTo(b.slotDate);
  upcoming.sort(byDay);
  past.sort((a, b) => byDay(b, a));
  return BookingSplit(upcoming, past);
}

/// What the public profile shows next to a number, so a self-reported
/// number is never presented as verified.
String viewsBadgeLabel({int? verified, int? selfReported}) {
  if (verified != null) return 'Verified via Meta';
  if (selfReported != null) return 'Self-reported, unverified';
  return 'Not set';
}

/// 1234 -> 1.2K, 2500000 -> 2.5M. Same shape as the browse grid.
String formatCompact(int v) {
  if (v >= 1000000) return '${(v / 1000000).toStringAsFixed(1)}M';
  if (v >= 1000) return '${(v / 1000).toStringAsFixed(1)}K';
  return '$v';
}
