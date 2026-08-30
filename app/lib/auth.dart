import 'dart:convert';

import 'package:supabase/supabase.dart';
import 'package:web/web.dart' as web;

import 'supabase_client.dart';

const _sessionStorageKey = 'diffstate.session';

/// Restores a previously signed-in session from local storage, and keeps
/// local storage in sync with whatever the session becomes next (a fresh
/// sign-in, a token refresh, signing out).
///
/// The plain `package:supabase` client (unlike `supabase_flutter`) only
/// keeps the session in memory for the current page load -- it doesn't
/// persist it anywhere on its own. That's invisible as long as every page
/// is its own fresh tab (true of every page in this app until the
/// dashboard), but breaks the moment one page does a same-tab navigation
/// into another, e.g. clicking a PR row and landing back on a sign-in
/// prompt despite having just signed in.
///
/// Safe to call on every page load, including ones with no stored session
/// yet. Call before [handleAuthRedirect] and before checking
/// `supabase.auth.currentSession`.
Future<void> restoreSession() async {
  supabase.auth.onAuthStateChange.listen((data) {
    final session = data.session;
    if (session == null) {
      web.window.localStorage.removeItem(_sessionStorageKey);
    } else {
      web.window.localStorage.setItem(
        _sessionStorageKey,
        jsonEncode(session.toJson()),
      );
    }
  });

  final stored = web.window.localStorage.getItem(_sessionStorageKey);
  if (stored == null) return;

  try {
    await supabase.auth.recoverSession(stored);
  } catch (_) {
    // Stored session was invalid or expired and couldn't be refreshed --
    // fall through to the normal sign-in prompt, same as never having
    // signed in.
    web.window.localStorage.removeItem(_sessionStorageKey);
  }
}

/// Sends the browser to GitHub's consent screen to sign in. Requests zero
/// scopes — this only proves who someone is, it does not grant any
/// access to their repos.
Future<void> signInWithGitHub() async {
  final redirectUri = Uri.base.replace(
    queryParameters: Map<String, String>.from(Uri.base.queryParameters)
      ..remove('code')
      ..remove('error')
      ..remove('error_code')
      ..remove('error_description'),
    fragment: '',
  );
  final response = await supabase.auth.getOAuthSignInUrl(
    provider: OAuthProvider.github,
    redirectTo: redirectUri.toString(),
  );
  web.window.location.href = response.url;
}

/// Call once when the app loads. If the browser just arrived back from
/// GitHub's consent screen (the URL has a one-time code attached), this
/// exchanges it for a real signed-in session and cleans the code out of
/// the URL. Does nothing if there's no such code present, which is the
/// normal case on every other page load.
Future<void> handleAuthRedirect() async {
  final uri = Uri.parse(web.window.location.href);
  final authError =
      uri.queryParameters['error_description'] ?? uri.queryParameters['error'];
  if (authError != null) {
    _removeAuthParameters(uri);
    throw Exception(authError);
  }
  if (!uri.queryParameters.containsKey('code')) return;

  await supabase.auth.getSessionFromUrl(uri);

  _removeAuthParameters(uri);
}

/// Removes one-time OAuth values so refresh cannot repeat a completed flow.
void _removeAuthParameters(Uri uri) {
  final remainingParams = {
    for (final entry in uri.queryParameters.entries)
      if (!const {
        'code',
        'error',
        'error_code',
        'error_description',
      }.contains(entry.key))
        entry.key: entry.value,
  };
  final cleanUrl = uri.replace(
    queryParameters: remainingParams.isEmpty ? null : remainingParams,
  );
  web.window.history.replaceState(null, '', cleanUrl.toString());
}

/// Clears the saved SapphireAI session on this browser.
Future<void> signOutOfSapphireAI() => supabase.auth.signOut();
