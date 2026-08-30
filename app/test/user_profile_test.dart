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
}
