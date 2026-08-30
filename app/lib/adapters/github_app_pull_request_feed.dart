import 'package:supabase/supabase.dart';

import '../supabase_client.dart';
import 'code_host.dart';
import 'pull_request_feed_contract.dart';

/// The frontend contract for the private-repository PR feed is present, but
/// its Edge Function has not been deployed yet.
class PrivatePullRequestFeedUnavailable implements Exception {
  final String? installUrl;

  const PrivatePullRequestFeedUnavailable({this.installUrl});
}

/// Loads private-repository pull requests through the SapphireAI GitHub App.
///
/// The matching backend function is intentionally a separate deployment from
/// this frontend. Once `github-app-pull-requests` returns the contract parsed
/// by [parsePrivatePullRequestFeed], the dashboard will start using it without
/// another UI change.
class GitHubAppPullRequestFeed implements PullRequestFeed {
  @override
  Future<List<PullRequestSummary>> fetchOpenPullRequests({
    required String owner,
    required String repo,
  }) async {
    try {
      final response = await supabase.functions.invoke(
        'github-app-pull-requests',
        body: {'owner': owner, 'repo': repo},
      );
      return parsePrivatePullRequestFeed(response.data);
    } on FunctionException catch (error) {
      if (error.status == 404) {
        final details = error.details;
        if (details is Map && details['error'] == 'not_installed') {
          final installUrl = details['installUrl'];
          throw PrivatePullRequestFeedUnavailable(
            installUrl: installUrl is String ? installUrl : null,
          );
        }
        throw const PrivatePullRequestFeedUnavailable();
      }
      rethrow;
    } on FormatException {
      rethrow;
    } catch (_) {
      throw const PrivatePullRequestFeedUnavailable();
    }
  }
}
