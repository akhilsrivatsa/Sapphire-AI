import 'package:diffstate/reviewer_identity.dart';
import 'package:diffstate/user_profile_data.dart';
import 'package:test/test.dart';

void main() {
  test('prefers the GitHub username and keeps the full name as context', () {
    final identity = ReviewerIdentity.fromMetadata(
      metadata: {
        'user_name': 'octocat',
        'full_name': 'Mona Lisa',
        'avatar_url': 'https://avatars.githubusercontent.com/u/1?v=4',
      },
      email: 'mona@example.com',
    );

    expect(identity.displayName, '@octocat');
    expect(identity.supportingText, 'Mona Lisa');
    expect(identity.initials, 'ML');
    expect(identity.avatarUrl, startsWith('https://'));
  });

  test('falls back to full name when no username is available', () {
    final identity = ReviewerIdentity.fromMetadata(
      metadata: {'name': 'Grace Hopper'},
      email: 'grace@example.com',
    );

    expect(identity.displayName, 'Grace Hopper');
    expect(identity.supportingText, 'grace@example.com');
    expect(identity.initials, 'GH');
  });

  test('uses email as the final account-specific fallback', () {
    final identity = ReviewerIdentity.fromMetadata(
      metadata: const {},
      email: 'reviewer@example.com',
    );

    expect(identity.displayName, 'reviewer@example.com');
    expect(identity.supportingText, 'Signed in with GitHub');
    expect(identity.initials, 'R');
  });

  test('rejects non-web avatar URLs', () {
    final identity = ReviewerIdentity.fromMetadata(
      metadata: {'user_name': 'octocat', 'avatar_url': 'javascript:alert(1)'},
      email: null,
    );

    expect(identity.avatarUrl, isNull);
  });

  test('uses the persisted SapphireAI profile when it is customized', () {
    final identity = ReviewerIdentity.fromProfile(
      UserProfile(
        id: 'user-1',
        githubLogin: 'octocat',
        displayName: 'Mona Reviewer',
        avatarUrl: 'https://avatars.githubusercontent.com/u/1',
        roleTitle: 'Staff Engineer',
        company: 'Acme',
        reviewFocus: ReviewFocus.correctness,
        plan: 'trial',
        trialEndsAt: DateTime.utc(2026, 9, 14),
        createdAt: DateTime.utc(2026, 8, 30),
        updatedAt: DateTime.utc(2026, 8, 31),
      ),
    );

    expect(identity.displayName, 'Mona Reviewer');
    expect(identity.supportingText, 'Staff Engineer at Acme');
    expect(identity.initials, 'MR');
  });
}
