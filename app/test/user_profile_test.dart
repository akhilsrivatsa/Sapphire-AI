import 'package:diffstate/user_profile_data.dart';
import 'package:test/test.dart';

void main() {
  test('maps GitHub metadata into an app profile', () {
    final profile = userProfilePayload(
      userId: 'user-1',
      metadata: {
        'user_name': 'octocat',
        'full_name': 'The Octocat',
        'avatar_url': 'https://avatars.githubusercontent.com/u/1',
      },
    );

    expect(profile['id'], 'user-1');
    expect(profile['github_login'], 'octocat');
    expect(profile['display_name'], 'The Octocat');
    expect(profile['avatar_url'], 'https://avatars.githubusercontent.com/u/1');
    expect(profile['updated_at'], isA<String>());
  });

  test('keeps optional profile fields nullable', () {
    final profile = userProfilePayload(userId: 'user-2', metadata: const {});

    expect(profile['github_login'], isNull);
    expect(profile['display_name'], isNull);
    expect(profile['avatar_url'], isNull);
  });

  test('provider sync preserves a customized display name', () {
    final profile = providerProfileUpdatePayload(
      metadata: const {
        'user_name': 'octocat',
        'full_name': 'GitHub Name',
        'avatar_url': 'https://avatars.githubusercontent.com/u/1',
      },
      existingDisplayName: 'Sapphire Reviewer',
    );

    expect(profile['github_login'], 'octocat');
    expect(profile['avatar_url'], 'https://avatars.githubusercontent.com/u/1');
    expect(profile.containsKey('display_name'), isFalse);
  });

  test('editable profile normalizes optional fields and review focus', () {
    final profile = editableProfilePayload(
      displayName: '  The Octocat  ',
      roleTitle: ' Staff Engineer ',
      company: '  ',
      reviewFocus: ReviewFocus.security,
    );

    expect(profile['display_name'], 'The Octocat');
    expect(profile['role_title'], 'Staff Engineer');
    expect(profile['company'], isNull);
    expect(profile['review_focus'], 'security');
  });

  test('parses persisted profile settings', () {
    final profile = parseUserProfile({
      'id': 'user-1',
      'github_login': 'octocat',
      'display_name': 'The Octocat',
      'avatar_url': 'https://avatars.githubusercontent.com/u/1',
      'role_title': 'Staff Engineer',
      'company': 'GitHub',
      'review_focus': 'maintainability',
      'plan': 'trial',
      'trial_ends_at': '2026-09-14T00:00:00Z',
      'created_at': '2026-08-30T00:00:00Z',
      'updated_at': '2026-08-31T00:00:00Z',
    });

    expect(profile.displayName, 'The Octocat');
    expect(profile.reviewFocus, ReviewFocus.maintainability);
    expect(profile.roleTitle, 'Staff Engineer');
  });
}
