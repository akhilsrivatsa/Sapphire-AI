/// A single reminder: something to do by a certain time.
class Reminder {
  final String id;
  final String title;
  final DateTime dueAt;
  bool done;

  Reminder({
    required this.id,
    required this.title,
    required this.dueAt,
    this.done = false,
  });

  /// Marks this reminder done -- idempotent, calling it again has no
  /// further effect.
  void markDone() {
    done = true;
  }

  /// Whether this reminder is still open and its due time has passed.
  bool isOverdue(DateTime now) => !done && dueAt.isBefore(now);
}
