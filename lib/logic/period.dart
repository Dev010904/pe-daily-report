import 'package:intl/intl.dart';

import '../util/dates.dart';

/// A stretch of dates for a report: one month, a business year (April -
/// March), any From - To dates, or everything.
///
/// [from] / [to] are day keys (2026-11-01); null means from the very start /
/// up to today. A month or year that is still running ends today (the days
/// after today have nothing in them yet).
class Period {
  final String? from;
  final String? to;

  /// How it is called on the screen and in the PDF, e.g. "November 2026".
  final String label;

  const Period(this.from, this.to, this.label);

  static const Period all = Period(null, null, 'All dates');

  bool get isAll => from == null && to == null;

  factory Period.month(DateTime m, {DateTime? now}) {
    final first = DateTime(m.year, m.month, 1);
    final last = DateTime(m.year, m.month + 1, 0);
    return Period(
      dayKey(first),
      dayKey(_notAfterToday(last, now)),
      DateFormat('MMMM yyyy').format(first),
    );
  }

  /// Business year [y]: 1 April [y] to 31 March [y] + 1.
  factory Period.businessYear(int y, {DateTime? now}) => Period(
    dayKey(DateTime(y, 4, 1)),
    dayKey(_notAfterToday(DateTime(y + 1, 3, 31), now)),
    'April $y - March ${y + 1}',
  );

  factory Period.dates(DateTime a, DateTime b) =>
      Period(dayKey(a), dayKey(b), '${fmtDmy(a)} to ${fmtDmy(b)}');

  /// The dates it covers, e.g. "01-11-2026 to 30-11-2026" (up to today
  /// when it has no end).
  String rangeText({DateTime? now}) {
    final end = to == null ? (now ?? today()) : parseDayKey(to!);
    final start = from == null ? 'Start' : fmtDmy(parseDayKey(from!));
    return '$start to ${fmtDmy(end)}';
  }

  /// "November 2026  (01-11-2026 to 30-11-2026)"; for everything:
  /// "All dates up to 30-11-2026".
  String longText({DateTime? now}) {
    if (isAll) return 'All dates up to ${fmtDmy(now ?? today())}';
    final r = rangeText(now: now);
    return r == label ? label : '$label  ($r)';
  }

  @override
  bool operator ==(Object other) =>
      other is Period && other.from == from && other.to == to;

  @override
  int get hashCode => Object.hash(from, to);

  @override
  String toString() => 'Period($from, $to, $label)';
}

DateTime _notAfterToday(DateTime d, DateTime? now) {
  final t = now ?? today();
  return d.isAfter(t) ? t : d;
}

/// Business year that contains [d]: it starts on 1 April.
int businessYearOfDate(DateTime d) => d.month >= 4 ? d.year : d.year - 1;
