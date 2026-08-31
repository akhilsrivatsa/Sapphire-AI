import 'package:diffstate/trial_entitlement_data.dart';
import 'package:test/test.dart';

void main() {
  final startedAt = DateTime.utc(2026, 8, 30, 12);
  final endsAt = DateTime.utc(2026, 9, 13, 12);

  test('parses an active trial and selected repository', () {
    final entitlement = parseTrialEntitlement({
      'plan': 'trial',
      'trial_started_at': startedAt.toIso8601String(),
      'trial_ends_at': endsAt.toIso8601String(),
      'selected_repository_owner': 'acme',
      'selected_repository_name': 'api',
    });

    expect(entitlement.isActiveAt(DateTime.utc(2026, 9, 1)), isTrue);
    expect(entitlement.daysRemainingAt(DateTime.utc(2026, 9, 1)), 13);
    expect(entitlement.selectedRepositorySlug, 'acme/api');
  });

  test('expires a trial at its exact end time', () {
    final entitlement = parseTrialEntitlement({
      'plan': 'trial',
      'trial_started_at': startedAt.toIso8601String(),
      'trial_ends_at': endsAt.toIso8601String(),
      'selected_repository_owner': null,
      'selected_repository_name': null,
    });

    expect(entitlement.isActiveAt(endsAt), isFalse);
    expect(entitlement.daysRemainingAt(endsAt), 0);
  });

  test('keeps a paid team workspace active after the trial window', () {
    final entitlement = parseTrialEntitlement({
      'plan': 'team',
      'trial_started_at': startedAt.toIso8601String(),
      'trial_ends_at': endsAt.toIso8601String(),
      'selected_repository_owner': null,
      'selected_repository_name': null,
    });

    expect(entitlement.isPaid, isTrue);
    expect(entitlement.isActiveAt(DateTime.utc(2027)), isTrue);
  });

  test('rejects a partial repository selection', () {
    expect(
      () => parseTrialEntitlement({
        'plan': 'trial',
        'trial_started_at': startedAt.toIso8601String(),
        'trial_ends_at': endsAt.toIso8601String(),
        'selected_repository_owner': 'acme',
        'selected_repository_name': null,
      }),
      throwsFormatException,
    );
  });
}
