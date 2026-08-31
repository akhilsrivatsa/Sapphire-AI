import 'dart:convert';

import 'package:diffstate/auth_session_data.dart';
import 'package:test/test.dart';

void main() {
  test('extracts a GitHub provider token from a stored session', () {
    expect(
      providerTokenFromSessionJson(
        jsonEncode({'access_token': 'session', 'provider_token': ' github '}),
      ),
      'github',
    );
  });

  test('hydrates a refreshed session with the retained provider token', () {
    final hydrated = jsonDecode(
      sessionJsonWithProviderToken(
        jsonEncode({'access_token': 'refreshed'}),
        'github-token',
      ),
    ) as Map<String, dynamic>;

    expect(hydrated['access_token'], 'refreshed');
    expect(hydrated['provider_token'], 'github-token');
  });

  test('does not overwrite a provider token returned by Supabase', () {
    final hydrated = jsonDecode(
      sessionJsonWithProviderToken(
        jsonEncode({'provider_token': 'new-token'}),
        'old-token',
      ),
    ) as Map<String, dynamic>;

    expect(hydrated['provider_token'], 'new-token');
  });

  test('leaves malformed session data unchanged', () {
    expect(providerTokenFromSessionJson('not-json'), isNull);
    expect(
      sessionJsonWithProviderToken('not-json', 'github-token'),
      'not-json',
    );
  });
}
