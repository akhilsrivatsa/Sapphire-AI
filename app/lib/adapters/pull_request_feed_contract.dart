import 'code_host.dart';

/// Validates the private-feed backend response before it reaches rendering.
/// Kept browser-neutral so the contract can run in the Dart VM test suite.
List<PullRequestSummary> parsePrivatePullRequestFeed(Object? source) {
  if (source is! Map || source['pullRequests'] is! List) {
    throw const FormatException(
      'Private pull request feed must contain pullRequests.',
    );
  }

  return (source['pullRequests'] as List).map((rawItem) {
    if (rawItem is! Map) {
      throw const FormatException('Pull request feed item must be an object.');
    }

    final number = rawItem['number'];
    final title = rawItem['title'];
    final updatedAt = rawItem['updatedAt'];
    final authorLogin = rawItem['authorLogin'];
    final requestedReviewers = rawItem['requestedReviewerLogins'];
    final repositoryOwner = rawItem['owner'];
    final repositoryName = rawItem['repo'];
    if (number is! int ||
        title is! String ||
        title.trim().isEmpty ||
        updatedAt is! String ||
        authorLogin is! String ||
        authorLogin.trim().isEmpty ||
        requestedReviewers is! List ||
        requestedReviewers.any((reviewer) => reviewer is! String)) {
      throw const FormatException('Invalid pull request feed item.');
    }

    return PullRequestSummary(
      repositoryOwner: repositoryOwner is String
          ? repositoryOwner.trim()
          : null,
      repositoryName: repositoryName is String ? repositoryName.trim() : null,
      number: number,
      title: title.trim(),
      updatedAt: DateTime.parse(updatedAt),
      authorLogin: authorLogin.trim(),
      requestedReviewerLogins: requestedReviewers.cast<String>(),
    );
  }).toList();
}
