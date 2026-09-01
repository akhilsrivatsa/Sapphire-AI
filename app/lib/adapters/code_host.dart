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
  ///
  /// Only ever set by the public (unauthenticated) path -- GitHub hands
  /// back a plain URL a browser can fetch directly. The private-repo path
  /// can't do this: its access token can't safely reach the browser, so
  /// it has to fetch content itself and return it inline via
  /// [rawContent] instead.
  final String? rawContentUrl;

  /// This file's full content (at the PR's head commit), already
  /// fetched -- set only by the private-repo path, for the reason above.
  /// Null means "not available this way," same meaning as a null
  /// [rawContentUrl].
  final String? rawContent;

  ChangedFile({
    required this.path,
    this.diffText,
    this.rawContentUrl,
    this.rawContent,
  });
}

/// Just enough about one pull/merge request to list it and link to it --
/// not the full detail `ChangedFile` carries, since a list of many PRs
/// shouldn't need to fetch every file in every one of them.
class PullRequestSummary {
  /// Repository identity is populated for organization/workspace feeds. The
  /// single-repository adapters also set it so rendering never has to infer a
  /// repository from a PR number when several repositories are visible.
  final String? repositoryOwner;
  final String? repositoryName;
  final int number;
  final String title;
  final DateTime updatedAt;

  /// The GitHub username of whoever opened this PR.
  final String authorLogin;

  /// Usernames of everyone currently asked to review this PR.
  final List<String> requestedReviewerLogins;

  /// Latest effective GitHub review per reviewer. Assignments and completed
  /// reviews are separate concepts: GitHub commonly removes an assignment
  /// after that person submits a review.
  final List<PullRequestReviewSummary> reviews;

  /// False when the feed could list the PR but could not load its reviews.
  /// Rendering must not turn missing review data into "awaiting reviewer".
  final bool reviewSyncComplete;

  PullRequestSummary({
    this.repositoryOwner,
    this.repositoryName,
    required this.number,
    required this.title,
    required this.updatedAt,
    required this.authorLogin,
    required this.requestedReviewerLogins,
    required this.reviews,
    required this.reviewSyncComplete,
  });

  PullRequestReviewSummary? reviewBy(String? login) {
    if (login == null) return null;
    final normalized = login.toLowerCase();
    for (final review in reviews) {
      if (review.login.toLowerCase() == normalized) return review;
    }
    return null;
  }

  int get approvalCount =>
      reviews.where((review) => review.state == 'approved').length;

  int get changesRequestedCount =>
      reviews.where((review) => review.state == 'changes_requested').length;

  bool needsReviewFrom(String? login) {
    if (login == null) return false;
    final normalized = login.toLowerCase();
    return requestedReviewerLogins.any(
      (reviewer) => reviewer.toLowerCase() == normalized,
    );
  }
}

class PullRequestReviewSummary {
  final String login;
  final String state;

  const PullRequestReviewSummary({required this.login, required this.state});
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

/// Gets a changed file's full content regardless of which path provided
/// it -- already-fetched inline content (the private-repo path) is
/// returned as-is; a URL (the public path) is fetched. Null if neither
/// is available. The one place callers (tree-sitter analysis, the agent
/// context manifest) need to check to get real source text, without each
/// needing to know which adapter fetched the file.
Future<String?> resolveRawContent(ChangedFile file) {
  if (file.rawContent != null) return Future.value(file.rawContent);
  if (file.rawContentUrl != null) return fetchRawContent(file.rawContentUrl!);
  return Future.value(null);
}

/// Thrown when a repo/PR can't be found through a given fetch path —
/// could mean it genuinely doesn't exist, or that it's private and this
/// particular path doesn't have permission to see it. A caller with
/// another way to check (e.g. a private-repo path) should try that next
/// rather than treat this as a real failure.
class RepoNotFoundOrPrivate implements Exception {
  const RepoNotFoundOrPrivate();
}
