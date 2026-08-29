/// One repository selected for the dashboard and review routes.
class RepositoryTarget {
  final String owner;
  final String repo;

  const RepositoryTarget({required this.owner, required this.repo});

  String get slug => '$owner/$repo';

  /// Uses query parameters only when both repository components are present.
  /// Partial or blank input falls back as one unit, avoiding mixed targets.
  factory RepositoryTarget.fromQuery(
    Map<String, String> params, {
    required RepositoryTarget fallback,
  }) {
    final owner = params['owner']?.trim();
    final repo = params['repo']?.trim();
    if (owner == null || owner.isEmpty || repo == null || repo.isEmpty) {
      return fallback;
    }
    return RepositoryTarget(owner: owner, repo: repo);
  }
}
