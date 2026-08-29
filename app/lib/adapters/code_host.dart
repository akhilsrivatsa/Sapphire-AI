import 'package:http/http.dart' as http;

/// One changed file in a pull/merge request, in a shape that doesn't
/// depend on which platform it came from — no GitHub or GitLab specific
/// field names here.
class ChangedFile {
  /// Path to the file within the repo, e.g. "lib/main.dart".
  final String path;

  /// The unified-diff text for this file (null if the platform didn't
  /// return one, e.g. for a binary file).
  final String? diffText;

  /// Where to fetch this file's full content (at the PR's head commit),
  /// if this adapter knows how to provide one — null means "not
  /// available through this path," not "the file has no content." Used
  /// for real code parsing (tree-sitter), which needs actual source, not
  /// just a diff snippet with a few lines of context.
  final String? rawContentUrl;

  ChangedFile({required this.path, this.diffText, this.rawContentUrl});
}

/// Just enough about one pull/merge request to list it and link to it --
/// not the full detail `ChangedFile` carries, since a list of many PRs
/// shouldn't need to fetch every file in every one of them.
class PullRequestSummary {
  final int number;
  final String title;
  final DateTime updatedAt;

  /// The GitHub username of whoever opened this PR.
  final String authorLogin;

  /// Usernames of everyone currently asked to review this PR.
  final List<String> requestedReviewerLogins;

  PullRequestSummary({
    required this.number,
    required this.title,
    required this.updatedAt,
    required this.authorLogin,
    required this.requestedReviewerLogins,
  });
}

/// What every code-hosting platform has to implement in order to be
/// supported. GitHub is the only implementation right now; GitLab later
/// just means writing a second class that implements this same interface.
///
/// Nothing outside of one specific adapter file should ever depend on
/// GitHub or GitLab details directly — only on this interface.
abstract class CodeHostAdapter {
  /// Fetches every changed file for a given pull/merge request.
  Future<List<ChangedFile>> fetchPullRequestFiles(
    String owner,
    String repo,
    int number,
  );
}

/// Supplies the live pull request queue for one repository.
///
/// This is separate from [CodeHostAdapter] because listing a repository's
/// pull requests and fetching one pull request's files are independently
/// deployable backend capabilities.
abstract class PullRequestFeed {
  Future<List<PullRequestSummary>> fetchOpenPullRequests({
    required String owner,
    required String repo,
  });
}

/// Fetches a file's full content from a [ChangedFile.rawContentUrl]. Plain
/// HTTP GET — doesn't depend on which adapter produced the URL, so it
/// isn't part of [CodeHostAdapter] itself.
Future<String> fetchRawContent(String rawContentUrl) async {
  final res = await http.get(Uri.parse(rawContentUrl));
  if (res.statusCode != 200) {
    throw Exception('Failed to fetch file content: ${res.statusCode}');
  }
  return res.body;
}

/// Thrown when a repo/PR can't be found through a given fetch path —
/// could mean it genuinely doesn't exist, or that it's private and this
/// particular path doesn't have permission to see it. A caller with
/// another way to check (e.g. a private-repo path) should try that next
/// rather than treat this as a real failure.
class RepoNotFoundOrPrivate implements Exception {
  const RepoNotFoundOrPrivate();
}
