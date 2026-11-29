/// The release-state badge for a title, worked out from its release date
/// (TMDB `release_date` / `first_air_date`, or an AniList year).
///
/// Returns `'Upcoming'` when the date is still in the future, [releasedLabel]
/// once it has passed, and `null` when there's no usable date, so callers can
/// leave the badge off rather than guess.
///
/// [date] may be a full `YYYY-MM-DD` date or just a year (`YYYY`). A bare year
/// counts as upcoming only when it's after the current year.
String? releaseStatusLabel(
  String? date, {
  required String releasedLabel,
  DateTime? now,
}) {
  final raw = date?.trim() ?? '';
  if (raw.isEmpty) return null;

  final today = now ?? DateTime.now();

  final full = DateTime.tryParse(raw.length >= 10 ? raw.substring(0, 10) : '');
  if (full != null) {
    final todayDate = DateTime(today.year, today.month, today.day);
    final releaseDate = DateTime(full.year, full.month, full.day);
    return releaseDate.isAfter(todayDate) ? 'Upcoming' : releasedLabel;
  }

  final year = raw.length >= 4 ? int.tryParse(raw.substring(0, 4)) : null;
  if (year == null) return null;
  return year > today.year ? 'Upcoming' : releasedLabel;
}
