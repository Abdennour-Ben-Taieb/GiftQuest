const _kShortMonths = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

/// Formats a date as e.g. "24 Dec" — used for wish unlock dates and chat
/// "hidden since" subtitles. No `intl` dependency; the app only ever needs
/// this one short form.
String formatShortDate(DateTime date) {
  return '${date.day} ${_kShortMonths[date.month - 1]}';
}

/// Formats a remaining time as e.g. "5h 12m", or just "5h" when [short].
/// Rounded up to the minute, so it never says "0m".
String formatTimeLeft(Duration left, {bool short = false}) {
  final total = (left.inSeconds / 60).ceil().clamp(1, 1 << 31);
  final hours = total ~/ 60;
  final minutes = total % 60;
  if (hours == 0) return '${minutes}m';
  return short || minutes == 0 ? '${hours}h' : '${hours}h ${minutes}m';
}
