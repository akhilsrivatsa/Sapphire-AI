import 'dart:convert';
import 'package:http/http.dart' as http;
import 'code_host.dart';

/// The only file in the app that's allowed to know GitHub's specific API
/// shape (URLs, JSON field names). Everything else talks to this through
/// the plain [CodeHostAdapter] interface instead.
class GitHubAdapter implements CodeHostAdapter {
  /// Fetches every changed file for a pull request from GitHub's public
  /// REST API. Works unauthenticated for public repos, at GitHub's lower
  /// unauthenticated rate limit.
  ///
  /// GitHub returns at most 100 files per request, so this loops through
  /// pages until it gets a page with fewer than 100 (meaning there are no
  /// more left).
  @override
  Future<List<ChangedFile>> fetchPullRequestFiles(String owner, String repo, int number) async {
    final files = <ChangedFile>[];
    var page = 1;

    while (true) {
      final uri = Uri.parse(
        'https://api.github.com/repos/$owner/$repo/pulls/$number/files?per_page=100&page=$page',
      );
      final res = await http.get(uri, headers: {'Accept': 'application/vnd.github+json'});
      if (res.statusCode == 404) {
        // Unauthenticated requests get a 404 both for a repo that truly
        // doesn't exist and for one that exists but is private — GitHub
        // doesn't distinguish, to avoid confirming private repos exist.
        throw const RepoNotFoundOrPrivate();
      }
      if (res.statusCode != 200) {
        throw Exception('GitHub API error ${res.statusCode}: ${res.body}');
      }

      final filesInThisPage = (jsonDecode(res.body) as List).cast<Map<String, dynamic>>();
      files.addAll(
        filesInThisPage.map(
          (f) => ChangedFile(
            path: f['filename'] as String,
            diffText: f['patch'] as String?,
            rawContentUrl: f['raw_url'] as String?,
          ),
        ),
      );

      if (filesInThisPage.length < 100) break; // last page
      page += 1;
    }

    return files;
  }
}
