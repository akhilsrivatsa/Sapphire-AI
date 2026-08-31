import 'dart:convert';

import 'package:http/http.dart' as http;

import 'code_host.dart';

const _githubCacheLifetime = Duration(minutes: 2);
final Map<String, _TimedGitHubValue<List<PullRequestSummary>>>
_pullRequestCache = {};
final Map<String, Future<List<PullRequestSummary>>> _pullRequestLoads = {};
final Map<String, _TimedGitHubValue<List<ChangedFile>>> _changedFileCache = {};
final Map<String, Future<List<ChangedFile>>> _changedFileLoads = {};

/// The only file in the app that's allowed to know GitHub's specific API
/// shape (URLs, JSON field names). Everything else talks to this through
/// the plain [CodeHostAdapter] interface instead.
class GitHubAdapter implements CodeHostAdapter, PullRequestFeed {
  /// Fetches every changed file for a pull request from GitHub's public
  /// REST API. Works unauthenticated for public repos, at GitHub's lower
  /// unauthenticated rate limit.
  ///
  /// GitHub returns at most 100 files per request, so this loops through
  /// pages until it gets a page with fewer than 100 (meaning there are no
  /// more left).
  @override
  Future<List<ChangedFile>> fetchPullRequestFiles(
    String owner,
    String repo,
    int number,
  ) {
    final key = '${owner.toLowerCase()}/${repo.toLowerCase()}#$number';
    final cached = _changedFileCache[key];
    if (cached != null && cached.isFresh) return Future.value(cached.value);
    final pending = _changedFileLoads[key];
    if (pending != null) return pending;
    final load = _fetchPullRequestFiles(owner, repo, number).then((files) {
      final stableFiles = List<ChangedFile>.unmodifiable(files);
      _changedFileCache[key] = _TimedGitHubValue(stableFiles);
      return stableFiles;
    });
    _changedFileLoads[key] = load;
    return load.whenComplete(() {
      if (identical(_changedFileLoads[key], load)) {
        _changedFileLoads.remove(key);
      }
    });
  }

  Future<List<ChangedFile>> _fetchPullRequestFiles(
    String owner,
    String repo,
    int number,
  ) async {
    final files = <ChangedFile>[];
    var page = 1;

    while (true) {
      final uri = Uri.parse(
        'https://api.github.com/repos/$owner/$repo/pulls/$number/files?per_page=100&page=$page',
      );
      final res = await http.get(
        uri,
        headers: {'Accept': 'application/vnd.github+json'},
      );
      if (res.statusCode == 404) {
        // Unauthenticated requests get a 404 both for a repo that truly
        // doesn't exist and for one that exists but is private — GitHub
        // doesn't distinguish, to avoid confirming private repos exist.
        throw const RepoNotFoundOrPrivate();
      }
      if (res.statusCode != 200) {
        throw Exception('GitHub API error ${res.statusCode}: ${res.body}');
      }

      final filesInThisPage = (jsonDecode(res.body) as List)
          .cast<Map<String, dynamic>>();
      files.addAll(
        filesInThisPage.map(
          (f) => ChangedFile(
            path: f['filename'] as String,
            diffText: f['patch'] as String?,
            rawContentUrl: corsSafeGitHubRawUrl(f['raw_url'] as String?),
          ),
        ),
      );

      if (filesInThisPage.length < 100) break; // last page
      page += 1;
    }

    return files;
  }

  /// Fetches every open pull request in one repo, newest-updated first,
  /// including who opened it and who's currently asked to review it --
  /// enough to filter the list down every way the dashboard needs
  /// (assigned to you, opened by you, or everything) without a separate
  /// API call per filter. Works unauthenticated for public repos, same as
  /// [fetchPullRequestFiles].
  @override
  Future<List<PullRequestSummary>> fetchOpenPullRequests({
    required String owner,
    required String repo,
  }) {
    final key = '${owner.toLowerCase()}/${repo.toLowerCase()}';
    final cached = _pullRequestCache[key];
    if (cached != null && cached.isFresh) return Future.value(cached.value);
    final pending = _pullRequestLoads[key];
    if (pending != null) return pending;
    final load = _fetchOpenPullRequests(owner: owner, repo: repo).then((prs) {
      final stablePullRequests = List<PullRequestSummary>.unmodifiable(prs);
      _pullRequestCache[key] = _TimedGitHubValue(stablePullRequests);
      return stablePullRequests;
    });
    _pullRequestLoads[key] = load;
    return load.whenComplete(() {
      if (identical(_pullRequestLoads[key], load)) {
        _pullRequestLoads.remove(key);
      }
    });
  }

  Future<List<PullRequestSummary>> _fetchOpenPullRequests({
    required String owner,
    required String repo,
  }) async {
    final pullRequests = <PullRequestSummary>[];
    var page = 1;

    while (true) {
      final uri = Uri.parse('https://api.github.com/repos/$owner/$repo/pulls')
          .replace(
            queryParameters: {
              'state': 'open',
              'sort': 'updated',
              'direction': 'desc',
              'per_page': '100',
              'page': '$page',
            },
          );
      final res = await http.get(
        uri,
        headers: {'Accept': 'application/vnd.github+json'},
      );
      if (res.statusCode == 404) {
        throw const RepoNotFoundOrPrivate();
      }
      if (res.statusCode != 200) {
        throw Exception('GitHub API error ${res.statusCode}: ${res.body}');
      }

      final pageItems = (jsonDecode(res.body) as List)
          .cast<Map<String, dynamic>>();
      pullRequests.addAll(
        pageItems.map(
          (item) => PullRequestSummary(
            repositoryOwner: owner,
            repositoryName: repo,
            number: item['number'] as int,
            title: item['title'] as String,
            updatedAt: DateTime.parse(item['updated_at'] as String),
            authorLogin: item['user']['login'] as String,
            requestedReviewerLogins: (item['requested_reviewers'] as List)
                .cast<Map<String, dynamic>>()
                .map((reviewer) => reviewer['login'] as String)
                .toList(),
          ),
        ),
      );

      if (pageItems.length < 100) break; // last page
      page += 1;
    }

    return pullRequests;
  }
}

class _TimedGitHubValue<T> {
  final T value;
  final DateTime storedAt;

  _TimedGitHubValue(this.value) : storedAt = DateTime.now();

  bool get isFresh =>
      DateTime.now().difference(storedAt) < _githubCacheLifetime;
}

/// Converts GitHub's redirecting raw URL into its CORS-enabled equivalent.
String? corsSafeGitHubRawUrl(String? rawUrl) {
  if (rawUrl == null) return null;
  final uri = Uri.tryParse(rawUrl);
  if (uri == null || uri.host != 'github.com') return rawUrl;

  final segments = uri.pathSegments;
  if (segments.length < 5 || segments[2] != 'raw') return rawUrl;
  final owner = segments[0];
  final repo = segments[1];
  final ref = segments[3];
  final filePath = segments.skip(4).join('/');
  return Uri.https(
    'raw.githubusercontent.com',
    '$owner/$repo/$ref/$filePath',
  ).toString();
}
