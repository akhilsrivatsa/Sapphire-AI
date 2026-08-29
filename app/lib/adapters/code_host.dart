/// One changed file in a pull/merge request, in a shape that doesn't
/// depend on which platform it came from — no GitHub or GitLab specific
/// field names here.
class ChangedFile {
  /// Path to the file within the repo, e.g. "lib/main.dart".
  final String path;

  /// The unified-diff text for this file (null if the platform didn't
  /// return one, e.g. for a binary file).
  final String? diffText;

  ChangedFile({required this.path, this.diffText});
}

/// What every code-hosting platform has to implement in order to be
/// supported. GitHub is the only implementation right now; GitLab later
/// just means writing a second class that implements this same interface.
///
/// Nothing outside of one specific adapter file should ever depend on
/// GitHub or GitLab details directly — only on this interface.
abstract class CodeHostAdapter {
  /// Fetches every changed file for a given pull/merge request.
  Future<List<ChangedFile>> fetchPullRequestFiles(String owner, String repo, int number);
}

/// Thrown when a repo/PR can't be found through a given fetch path —
/// could mean it genuinely doesn't exist, or that it's private and this
/// particular path doesn't have permission to see it. A caller with
/// another way to check (e.g. a private-repo path) should try that next
/// rather than treat this as a real failure.
class RepoNotFoundOrPrivate implements Exception {
  const RepoNotFoundOrPrivate();
}
