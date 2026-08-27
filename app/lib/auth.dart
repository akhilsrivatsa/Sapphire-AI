import 'package:supabase/supabase.dart';
import 'package:web/web.dart' as web;
import 'supabase_client.dart';

/// Sends the browser to GitHub's consent screen to sign in. Requests zero
/// scopes — this only proves who someone is, it does not grant any
/// access to their repos.
Future<void> signInWithGitHub() async {
  final response = await supabase.auth.getOAuthSignInUrl(
    provider: OAuthProvider.github,
    redirectTo: web.window.location.href,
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
  if (!uri.queryParameters.containsKey('code')) return;

  await supabase.auth.getSessionFromUrl(uri);

  // Remove the one-time code from the URL so refreshing the page doesn't
  // try to reuse it (it's already been spent).
  final remainingParams = {
    for (final entry in uri.queryParameters.entries)
      if (entry.key != 'code') entry.key: entry.value,
  };
  final cleanUrl = uri.replace(queryParameters: remainingParams);
  web.window.history.replaceState(null, '', cleanUrl.toString());
}
