import 'package:diffstate/reminder.dart';
import 'package:diffstate/reminder_store.dart';
import 'package:test/test.dart';

void main() {
  group('ReminderStore', () {
    test('add then all returns the added reminder', () {
      final store = ReminderStore();
      store.add(
        Reminder(id: '1', title: 'Water plants', dueAt: DateTime(2026, 1, 1)),
      );

      expect(store.all, hasLength(1));
      expect(store.all.first.title, 'Water plants');
    });

    test('complete marks the matching reminder done', () {
      final store = ReminderStore();
      store.add(
        Reminder(id: '1', title: 'Water plants', dueAt: DateTime(2026, 1, 1)),
      );
      store.complete('1');

      expect(store.all.first.done, isTrue);
    });

    test('complete does nothing for an unknown id', () {
      final store = ReminderStore();

      store.complete('missing'); // should not throw

      expect(store.all, isEmpty);
    });

    test(
      'upcoming returns only open reminders due within the window, soonest first',
      () {
        final store = ReminderStore();
        final now = DateTime(2026, 1, 1);
        store.add(
          Reminder(
            id: 'late',
            title: 'Later',
            dueAt: now.add(const Duration(hours: 20)),
          ),
        );
        store.add(
          Reminder(
            id: 'soon',
            title: 'Soon',
            dueAt: now.add(const Duration(hours: 2)),
          ),
        );
        store.add(
          Reminder(
            id: 'past',
            title: 'Past',
            dueAt: now.subtract(const Duration(hours: 1)),
          ),
        );
        store.add(
          Reminder(
            id: 'far',
            title: 'Far',
            dueAt: now.add(const Duration(days: 5)),
          ),
        );

        final upcoming = store.upcoming(now);

        expect(upcoming.map((r) => r.id), ['soon', 'late']);
      },
    );
  });
}
