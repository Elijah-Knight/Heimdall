String formatDuration(Duration? value) {
  if (value == null) return 'Unknown duration';
  final seconds = value.inSeconds.clamp(0, 999999999);
  final hours = seconds ~/ 3600;
  final minutes = (seconds % 3600) ~/ 60;
  if (hours > 0) return '${hours}h ${minutes}m';
  if (minutes > 0) return '${minutes}m ${seconds % 60}s';
  return '${seconds}s';
}

String formatTime(DateTime? value) {
  if (value == null) return 'Time unknown';
  final local = value.toLocal();
  String pad(int n) => n.toString().padLeft(2, '0');
  return '${local.month}/${local.day}/${local.year} · ${pad(local.hour)}:${pad(local.minute)}:${pad(local.second)}';
}

Duration? elapsed(DateTime? start, DateTime end) =>
    start == null ? null : end.difference(start);
