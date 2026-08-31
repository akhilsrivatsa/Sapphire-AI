/// One repository selected for the dashboard and review routes.
class RepositoryTarget {
  final String owner;
  final String repo;

  const RepositoryTarget({required this.owner, required this.repo});

  String get slug => '$owner/$repo';

  /// Reads a repository from query parameters, only when both components
  /// are present -- partial or blank input is treated as absent entirely,
  /// avoiding a mixed target built from one real component and a guess.
  ///
  /// Returns null rather than falling back to any hardcoded repository:
  /// a hardcoded default inevitably goes stale (wrong on day one, or
  /// correct until whatever it pointed at gets renamed) -- an explicit
  /// "no repository selected" state that prompts for one is more honest
  /// than silently guessing.
  static RepositoryTarget? fromQuery(Map<String, String> params) {
    final owner = params['owner']?.trim();
    final repo = params['repo']?.trim();
    if (owner == null || owner.isEmpty || repo == null || repo.isEmpty) {
      return null;
    }
    return RepositoryTarget(owner: owner, repo: repo);
  }
}
