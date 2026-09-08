import 'reminder.dart';

/// An in-memory collection of reminders, keyed by id. Built on top of
/// [Reminder] -- this is the second layer of the feature, added after
/// the plain data model.
class ReminderStore {
  final Map<String, Reminder> _reminders = {};

  void add(Reminder reminder) {
    _reminders[reminder.id] = reminder;
  }

  /// Marks the reminder with [id] done. Does nothing if no reminder with
  /// that id exists -- callers don't need to check first.
  void complete(String id) {
    final reminder = _reminders[id];
    if (reminder == null) return;
    reminder.markDone();
  }

  List<Reminder> get all => _reminders.values.toList();

  /// Every open reminder due within [within] of [now], soonest first.
  List<Reminder> upcoming(
    DateTime now, {
    Duration within = const Duration(days: 1),
  }) {
    final cutoff = now.add(within);
    final matches = _reminders.values
        .where(
          (r) => !r.done && r.dueAt.isAfter(now) && r.dueAt.isBefore(cutoff),
        )
        .toList();
    matches.sort((a, b) => a.dueAt.compareTo(b.dueAt));
    return matches;
  }
}
