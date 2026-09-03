import 'package:diffstate/reminder.dart';
import 'package:diffstate/reminder_digest.dart';
import 'package:test/test.dart';

void main() {
  group('buildReminderDigest', () {
    test('buckets reminders into overdue, due today, and upcoming', () {
      final now = DateTime(2026, 1, 1, 9);
      final reminders = [
        Reminder(id: 'overdue', title: 'Overdue', dueAt: DateTime(2026, 1, 1, 8)),
        Reminder(id: 'today', title: 'Today', dueAt: DateTime(2026, 1, 1, 18)),
        Reminder(id: 'later', title: 'Later', dueAt: DateTime(2026, 1, 5)),
      ];

      final digest = buildReminderDigest(reminders, now);

      expect(digest.overdue.map((r) => r.id), ['overdue']);
      expect(digest.dueToday.map((r) => r.id), ['today']);
      expect(digest.upcoming.map((r) => r.id), ['later']);
    });

    test('drops done reminders entirely', () {
      final now = DateTime(2026, 1, 1, 9);
      final done = Reminder(
        id: 'done',
        title: 'Done',
        dueAt: DateTime(2026, 1, 1, 8),
        done: true,
      );

      final digest = buildReminderDigest([done], now);

      expect(digest.overdue, isEmpty);
      expect(digest.dueToday, isEmpty);
      expect(digest.upcoming, isEmpty);
    });
  });
}
