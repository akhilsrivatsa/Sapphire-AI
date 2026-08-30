import 'package:supabase/supabase.dart';

import '../supabase_client.dart';
import 'code_host.dart';

/// Thrown when the SapphireAI GitHub App isn't installed on the requested
/// repo — the caller should prompt to install it via [installUrl], rather
/// than treat this as a generic failure.
class GitHubAppNotInstalled implements Exception {
  final String installUrl;
  const GitHubAppNotInstalled(this.installUrl);
}

/// Fetches PR files through SapphireAI's GitHub App instead of GitHub's
/// public API directly — this is what makes private repos work. The
/// App's private key never reaches this code or the browser at all; it
/// only exists inside the Supabase Edge Function this calls
/// (`supabase/functions/github-app-pr-files`), which does the real
/// GitHub-side handshake and hands back just the file data.
class GitHubAppAdapter implements CodeHostAdapter {
  @override
  Future<List<ChangedFile>> fetchPullRequestFiles(
    String owner,
    String repo,
    int number,
  ) async {
    final FunctionResponse response;
    try {
      response = await supabase.functions.invoke(
        'github-app-pr-files',
        body: {'owner': owner, 'repo': repo, 'number': number},
      );
    } on FunctionException catch (e) {
      final details = e.details;
      if (e.status == 404 &&
          details is Map &&
          details['error'] == 'not_installed') {
        throw GitHubAppNotInstalled(details['installUrl'] as String);
      }
      rethrow;
    }

    final files = (response.data['files'] as List).cast<Map<String, dynamic>>();
    return files
        .map(
          (f) => ChangedFile(
            path: f['path'] as String,
            diffText: f['diffText'] as String?,
            rawContent: f['rawContent'] as String?,
          ),
        )
        .toList();
  }
}
