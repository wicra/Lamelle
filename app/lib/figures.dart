// Figures as people write them.

String formatDuration(Duration d) {
  final h = d.inHours, m = d.inMinutes % 60, s = d.inSeconds % 60;
  if (h >= 24) return '${h ~/ 24}\u00A0j\u00A0${h % 24}\u00A0h';
  if (h > 0) return '$h\u00A0h\u00A0${m.toString().padLeft(2, '0')}';
  if (m > 0) return m < 10 && s > 0 ? '$m\u00A0min\u00A0$s\u00A0s' : '$m\u00A0min';
  return '$s\u00A0s';
}

String formatNumber(double v, [int digits = 1]) {
  var text = v.toStringAsFixed(digits);
  if (text.contains('.')) text = text.replaceFirst(RegExp(r'\.?0+$'), '');
  return (text == '-0' ? '0' : text).replaceFirst('.', ',');
}

/// As typed in a field.
String fieldNumber(double v, [int digits = 2]) => formatNumber(v, digits).replaceFirst(',', '.');

String formatBytes(int bytes) => switch (bytes) {
  < 1000000 => '${(bytes / 1000).ceil()} ko',
  < 1000000000 => '${formatNumber(bytes / 1000000)} Mo',
  _ => '${formatNumber(bytes / 1000000000)} Go',
};

/// "14 h 05", or "demain à 6 h 20": when something that takes this long would be over.
String formatEnd(Duration d, {DateTime? now}) {
  final start = now ?? DateTime.now(), end = start.add(d);
  final days = DateTime(end.year, end.month, end.day).difference(DateTime(start.year, start.month, start.day)).inHours / 24;
  final hour = '${end.hour}\u00A0h\u00A0${end.minute.toString().padLeft(2, '0')}';
  const names = ['lundi', 'mardi', 'mercredi', 'jeudi', 'vendredi', 'samedi', 'dimanche'];
  return switch (days.round()) {
    0 => hour,
    1 => 'demain à $hour',
    < 7 => '${names[end.weekday - 1]} à $hour',
    _ => 'le ${end.day}/${end.month.toString().padLeft(2, '0')}',
  };
}
