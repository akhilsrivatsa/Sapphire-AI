import 'reminder.dart';

/// A reminder list split into three buckets, for a daily-digest view.
/// Built on top of [Reminder] -- the third and final layer of the
/// feature, added after the store.
class ReminderDigest {
  final List<Reminder> overdue;
  final List<Reminder> dueToday;
  final List<Reminder> upcoming;

  const ReminderDigest({
    required this.overdue,
    required this.dueToday,
    required this.upcoming,
  });
}

/// Buckets [reminders] relative to [now] -- overdue (open and past due),
/// due today (open and due before the end of today), or upcoming
/// (everything else open). Done reminders are dropped entirely; a digest
/// is about what still needs attention, not a full history.
ReminderDigest buildReminderDigest(List<Reminder> reminders, DateTime now) {
  final endOfToday = DateTime(now.year, now.month, now.day, 23, 59, 59);
  final overdue = <Reminder>[];
  final dueToday = <Reminder>[];
  final upcoming = <Reminder>[];

  for (final reminder in reminders) {
    if (reminder.done) continue;
    if (reminder.dueAt.isBefore(now)) {
      overdue.add(reminder);
    } else if (!reminder.dueAt.isAfter(endOfToday)) {
      dueToday.add(reminder);
    } else {
      upcoming.add(reminder);
    }
  }

  return ReminderDigest(
    overdue: overdue,
    dueToday: dueToday,
    upcoming: upcoming,
  );
}
