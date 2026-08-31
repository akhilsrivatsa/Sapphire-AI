/// Returns a relevance score for a repository search, where lower is better.
///
/// Matching is forgiving of separators (for example, `sapphireai` matches
/// `Sapphire-AI`) and supports ordered character matches for short queries.
/// Every query token must match at least one repository field.
int? repositorySearchScore({
  required String owner,
  required String name,
  required String access,
  required String query,
}) {
  final normalizedQuery = query.trim().toLowerCase();
  if (normalizedQuery.isEmpty) return 0;

  final normalizedOwner = owner.toLowerCase();
  final normalizedName = name.toLowerCase();
  final normalizedAccess = access.toLowerCase();
  final slug = '$normalizedOwner/$normalizedName';
  final compactQuery = _compact(normalizedQuery);
  final compactName = _compact(normalizedName);
  final compactSlug = _compact(slug);

  if (normalizedQuery == normalizedName) return 0;
  if (normalizedQuery == slug) return 1;
  if (compactQuery == compactName) return 2;
  if (compactQuery == compactSlug) return 3;
  if (normalizedName.startsWith(normalizedQuery)) {
    return 8 + normalizedName.length - normalizedQuery.length;
  }
  if (slug.startsWith(normalizedQuery)) {
    return 14 + slug.length - normalizedQuery.length;
  }
  final nameIndex = normalizedName.indexOf(normalizedQuery);
  if (nameIndex >= 0) return 24 + nameIndex;
  final slugIndex = slug.indexOf(normalizedQuery);
  if (slugIndex >= 0) return 32 + slugIndex;

  final tokens = normalizedQuery
      .split(RegExp(r'[^a-z0-9]+'))
      .where((token) => token.isNotEmpty)
      .toList();
  if (tokens.isEmpty) return null;

  var total = 40;
  for (final token in tokens) {
    final score = _bestTokenScore(
      token: token,
      owner: normalizedOwner,
      name: normalizedName,
      access: normalizedAccess,
      slug: slug,
    );
    if (score == null) return null;
    total += score;
  }
  return total;
}

int? _bestTokenScore({
  required String token,
  required String owner,
  required String name,
  required String access,
  required String slug,
}) {
  final candidates = <int>[];

  void addTextMatch(String value, int weight) {
    if (value == token) {
      candidates.add(weight);
      return;
    }
    if (value.startsWith(token)) {
      candidates.add(weight + 4 + value.length - token.length);
      return;
    }
    final index = value.indexOf(token);
    if (index >= 0) candidates.add(weight + 16 + index);
  }

  addTextMatch(name, 0);
  addTextMatch(owner, 18);
  addTextMatch(slug, 24);
  addTextMatch(access, 42);

  final compactToken = _compact(token);
  final compactName = _compact(name);
  final compactSlug = _compact(slug);
  if (compactName.contains(compactToken)) {
    candidates.add(12 + compactName.indexOf(compactToken));
  }
  if (compactSlug.contains(compactToken)) {
    candidates.add(30 + compactSlug.indexOf(compactToken));
  }

  final nameSubsequence = _subsequencePenalty(compactToken, compactName);
  if (nameSubsequence != null) candidates.add(70 + nameSubsequence);
  final slugSubsequence = _subsequencePenalty(compactToken, compactSlug);
  if (slugSubsequence != null) candidates.add(90 + slugSubsequence);

  if (candidates.isEmpty) return null;
  candidates.sort();
  return candidates.first;
}

String _compact(String value) => value.replaceAll(RegExp(r'[^a-z0-9]'), '');

int? _subsequencePenalty(String query, String candidate) {
  if (query.isEmpty || query.length < 2) return null;
  var queryIndex = 0;
  var firstMatch = -1;
  var lastMatch = -1;
  for (var index = 0; index < candidate.length; index++) {
    if (candidate[index] != query[queryIndex]) continue;
    firstMatch = firstMatch < 0 ? index : firstMatch;
    lastMatch = index;
    queryIndex++;
    if (queryIndex == query.length) {
      final span = lastMatch - firstMatch + 1;
      return firstMatch + (span - query.length) * 2;
    }
  }
  return null;
}
