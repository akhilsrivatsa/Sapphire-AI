import 'package:diffstate/reminder.dart';
import 'package:test/test.dart';

void main() {
  group('Reminder', () {
    test('markDone sets done to true', () {
      final reminder = Reminder(
        id: '1',
        title: 'Water plants',
        dueAt: DateTime(2026, 1, 1),
      );
      reminder.markDone();

      expect(reminder.done, isTrue);
    });

    test('isOverdue is true for an open reminder in the past', () {
      final reminder = Reminder(
        id: '1',
        title: 'Pay rent',
        dueAt: DateTime(2026, 1, 1),
      );

      expect(reminder.isOverdue(DateTime(2026, 1, 2)), isTrue);
    });

    test('isOverdue is false once marked done', () {
      final reminder = Reminder(
        id: '1',
        title: 'Pay rent',
        dueAt: DateTime(2026, 1, 1),
      );
      reminder.markDone();

      expect(reminder.isOverdue(DateTime(2026, 1, 2)), isFalse);
    });

    test('isOverdue is false for a reminder still in the future', () {
      final reminder = Reminder(
        id: '1',
        title: 'Pay rent',
        dueAt: DateTime(2026, 1, 10),
      );

      expect(reminder.isOverdue(DateTime(2026, 1, 2)), isFalse);
    });
  });
}
