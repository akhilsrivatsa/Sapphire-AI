enum GitHubGateState { success, pending, failure, neutral, skipped }

class GitHubPullRequestGate {
  final String name;
  final GitHubGateState state;
  final String? description;
  final String? detailsUrl;
  final bool? required;

  const GitHubPullRequestGate({
    required this.name,
    required this.state,
    required this.description,
    required this.detailsUrl,
    required this.required,
  });

  bool get isBlocking =>
      required == true &&
      (state == GitHubGateState.failure || state == GitHubGateState.pending);
}

class GitHubPullRequestReview {
  final String login;
  final String? avatarUrl;
  final String state;
  final DateTime? submittedAt;

  const GitHubPullRequestReview({
    required this.login,
    required this.avatarUrl,
    required this.state,
    required this.submittedAt,
  });
}

class GitHubRequestedReviewer {
  final String login;
  final String? avatarUrl;

  const GitHubRequestedReviewer({required this.login, required this.avatarUrl});
}

class GitHubAssignableReviewer {
  final String login;
  final String? avatarUrl;

  const GitHubAssignableReviewer({
    required this.login,
    required this.avatarUrl,
  });
}

class GitHubStackPullRequest {
  final int number;
  final String title;
  final bool draft;
  final String url;
  final String headRef;
  final String baseRef;
  final String relation;
  final int depth;

  const GitHubStackPullRequest({
    required this.number,
    required this.title,
    required this.draft,
    required this.url,
    required this.headRef,
    required this.baseRef,
    required this.relation,
    required this.depth,
  });
}

class GitHubPullRequestIdentity {
  final int number;
  final String title;
  final String url;
  final String state;
  final bool draft;
  final bool merged;
  final String authorLogin;
  final String headSha;
  final String headRef;
  final String baseRef;
  final bool? mergeable;
  final String mergeableState;
  final bool? rebaseable;
  final bool autoMergeEnabled;
  final DateTime updatedAt;

  const GitHubPullRequestIdentity({
    required this.number,
    required this.title,
    required this.url,
    required this.state,
    required this.draft,
    required this.merged,
    required this.authorLogin,
    required this.headSha,
    required this.headRef,
    required this.baseRef,
    required this.mergeable,
    required this.mergeableState,
    required this.rebaseable,
    required this.autoMergeEnabled,
    required this.updatedAt,
  });
}

class GitHubPullRequestRepository {
  final bool isPrivate;
  final String url;
  final List<String> mergeMethods;

  const GitHubPullRequestRepository({
    required this.isPrivate,
    required this.url,
    required this.mergeMethods,
  });
}

enum GitHubWriteAccess { granted, missing, unknown }

class GitHubPullRequestViewer {
  final String login;
  final String permission;
  final GitHubWriteAccess writeAccess;
  final bool writeScopeGranted;
  final bool canReview;
  final bool canRequestReview;
  final bool canMerge;
  final bool canUpdateBranch;

  const GitHubPullRequestViewer({
    required this.login,
    required this.permission,
    required this.writeAccess,
    required this.writeScopeGranted,
    required this.canReview,
    required this.canRequestReview,
    required this.canMerge,
    required this.canUpdateBranch,
  });
}

class GitHubReviewRequirements {
  final int? requiredApprovals;
  final int approvalCount;
  final int changesRequestedCount;
  final bool? dismissStaleReviews;
  final bool? requireCodeOwnerReviews;

  const GitHubReviewRequirements({
    required this.requiredApprovals,
    required this.approvalCount,
    required this.changesRequestedCount,
    required this.dismissStaleReviews,
    required this.requireCodeOwnerReviews,
  });
}

class GitHubPullRequestSnapshot {
  final GitHubPullRequestIdentity pullRequest;
  final GitHubPullRequestRepository repository;
  final GitHubPullRequestViewer viewer;
  final List<GitHubPullRequestGate> gates;
  final bool gateRequirementsKnown;
  final List<GitHubPullRequestReview> reviews;
  final List<GitHubRequestedReviewer> requestedReviewers;
  final List<GitHubAssignableReviewer> assignableReviewers;
  final GitHubReviewRequirements reviewRequirements;
  final List<GitHubStackPullRequest> stack;
  final List<String> blockedReasons;
  final String installUrl;
  final DateTime fetchedAt;

  const GitHubPullRequestSnapshot({
    required this.pullRequest,
    required this.repository,
    required this.viewer,
    required this.gates,
    required this.gateRequirementsKnown,
    required this.reviews,
    required this.requestedReviewers,
    required this.assignableReviewers,
    required this.reviewRequirements,
    required this.stack,
    required this.blockedReasons,
    required this.installUrl,
    required this.fetchedAt,
  });

  GitHubStackPullRequest? get nextDownstackPullRequest {
    for (final item in stack) {
      if (item.relation == 'downstack') return item;
    }
    return null;
  }

  GitHubStackPullRequest? get nextUpstackPullRequest {
    for (final item in stack) {
      if (item.relation == 'upstack') return item;
    }
    return null;
  }

  GitHubPullRequestReview? reviewBy(String login) {
    final normalized = login.toLowerCase();
    for (final review in reviews) {
      if (review.login.toLowerCase() == normalized) return review;
    }
    return null;
  }

  GitHubPullRequestReview? get viewerReview => reviewBy(viewer.login);

  bool get viewerReviewRequested {
    final normalized = viewer.login.toLowerCase();
    return requestedReviewers.any(
      (reviewer) => reviewer.login.toLowerCase() == normalized,
    );
  }
}

GitHubPullRequestSnapshot parseGitHubPullRequestSnapshot(Object? source) {
  final root = _map(source, 'GitHub pull request response');
  final snapshot = root.containsKey('snapshot')
      ? _map(root['snapshot'], 'GitHub pull request snapshot')
      : root;
  final pull = _map(snapshot['pullRequest'], 'pull request');
  final repository = _map(snapshot['repository'], 'repository');
  final viewer = _map(snapshot['viewer'], 'viewer');
  final reviewRequirements = _map(
    snapshot['reviewRequirements'],
    'review requirements',
  );

  return GitHubPullRequestSnapshot(
    pullRequest: GitHubPullRequestIdentity(
      number: _int(pull, 'number'),
      title: _string(pull, 'title'),
      url: _string(pull, 'url'),
      state: _string(pull, 'state'),
      draft: _bool(pull, 'draft'),
      merged: _bool(pull, 'merged'),
      authorLogin: _string(pull, 'authorLogin'),
      headSha: _string(pull, 'headSha'),
      headRef: _string(pull, 'headRef'),
      baseRef: _string(pull, 'baseRef'),
      mergeable: _nullableBool(pull, 'mergeable'),
      mergeableState: _string(pull, 'mergeableState'),
      rebaseable: _nullableBool(pull, 'rebaseable'),
      autoMergeEnabled: _bool(pull, 'autoMergeEnabled'),
      updatedAt: _date(pull, 'updatedAt'),
    ),
    repository: GitHubPullRequestRepository(
      isPrivate: _bool(repository, 'private'),
      url: _string(repository, 'url'),
      mergeMethods: _stringList(repository, 'mergeMethods'),
    ),
    viewer: GitHubPullRequestViewer(
      login: _string(viewer, 'login'),
      permission: _string(viewer, 'permission'),
      writeAccess: switch (viewer['writeAccess']) {
        'granted' => GitHubWriteAccess.granted,
        'missing' => GitHubWriteAccess.missing,
        'unknown' => GitHubWriteAccess.unknown,
        null =>
          _bool(viewer, 'writeScopeGranted')
              ? GitHubWriteAccess.granted
              : GitHubWriteAccess.missing,
        _ => throw const FormatException('Invalid GitHub write access.'),
      },
      writeScopeGranted: _bool(viewer, 'writeScopeGranted'),
      canReview: _bool(viewer, 'canReview'),
      canRequestReview: viewer['canRequestReview'] == true,
      canMerge: _bool(viewer, 'canMerge'),
      canUpdateBranch: _bool(viewer, 'canUpdateBranch'),
    ),
    gates: _list(snapshot, 'gates').map((raw) {
      final gate = _map(raw, 'gate');
      return GitHubPullRequestGate(
        name: _string(gate, 'name'),
        state: switch (_string(gate, 'state')) {
          'success' => GitHubGateState.success,
          'pending' => GitHubGateState.pending,
          'failure' => GitHubGateState.failure,
          'neutral' => GitHubGateState.neutral,
          'skipped' => GitHubGateState.skipped,
          _ => throw const FormatException('Invalid GitHub gate state.'),
        },
        description: _nullableString(gate, 'description'),
        detailsUrl: _nullableString(gate, 'detailsUrl'),
        required: _nullableBool(gate, 'required'),
      );
    }).toList(),
    gateRequirementsKnown: _bool(snapshot, 'gateRequirementsKnown'),
    reviews: _list(snapshot, 'reviews').map((raw) {
      final review = _map(raw, 'review');
      return GitHubPullRequestReview(
        login: _string(review, 'login'),
        avatarUrl: _nullableString(review, 'avatarUrl'),
        state: _string(review, 'state'),
        submittedAt: _nullableDate(review, 'submittedAt'),
      );
    }).toList(),
    requestedReviewers: _list(snapshot, 'requestedReviewers').map((raw) {
      final reviewer = _map(raw, 'requested reviewer');
      return GitHubRequestedReviewer(
        login: _string(reviewer, 'login'),
        avatarUrl: _nullableString(reviewer, 'avatarUrl'),
      );
    }).toList(),
    assignableReviewers: _optionalList(snapshot, 'assignableReviewers').map((
      raw,
    ) {
      final reviewer = _map(raw, 'assignable reviewer');
      return GitHubAssignableReviewer(
        login: _string(reviewer, 'login'),
        avatarUrl: _nullableString(reviewer, 'avatarUrl'),
      );
    }).toList(),
    reviewRequirements: GitHubReviewRequirements(
      requiredApprovals: _nullableInt(reviewRequirements, 'requiredApprovals'),
      approvalCount: _int(reviewRequirements, 'approvalCount'),
      changesRequestedCount: _int(reviewRequirements, 'changesRequestedCount'),
      dismissStaleReviews: _nullableBool(
        reviewRequirements,
        'dismissStaleReviews',
      ),
      requireCodeOwnerReviews: _nullableBool(
        reviewRequirements,
        'requireCodeOwnerReviews',
      ),
    ),
    stack: _list(snapshot, 'stack').map((raw) {
      final item = _map(raw, 'stack pull request');
      return GitHubStackPullRequest(
        number: _int(item, 'number'),
        title: _string(item, 'title'),
        draft: _bool(item, 'draft'),
        url: _string(item, 'url'),
        headRef: _string(item, 'headRef'),
        baseRef: _string(item, 'baseRef'),
        relation: _string(item, 'relation'),
        depth: _int(item, 'depth'),
      );
    }).toList(),
    blockedReasons: _stringList(snapshot, 'blockedReasons'),
    installUrl: _string(snapshot, 'installUrl'),
    fetchedAt: _date(snapshot, 'fetchedAt'),
  );
}

Map _map(Object? value, String label) {
  if (value is! Map) throw FormatException('Invalid $label.');
  return value;
}

List _list(Map source, String key) {
  final value = source[key];
  if (value is! List) throw FormatException('Invalid $key.');
  return value;
}

List _optionalList(Map source, String key) {
  final value = source[key];
  if (value == null) return const [];
  if (value is! List) throw FormatException('Invalid $key.');
  return value;
}

String _string(Map source, String key) {
  final value = source[key];
  if (value is! String) throw FormatException('Invalid $key.');
  return value;
}

String? _nullableString(Map source, String key) {
  final value = source[key];
  if (value != null && value is! String) throw FormatException('Invalid $key.');
  return value as String?;
}

bool _bool(Map source, String key) {
  final value = source[key];
  if (value is! bool) throw FormatException('Invalid $key.');
  return value;
}

bool? _nullableBool(Map source, String key) {
  final value = source[key];
  if (value != null && value is! bool) throw FormatException('Invalid $key.');
  return value as bool?;
}

int _int(Map source, String key) {
  final value = source[key];
  if (value is! int) throw FormatException('Invalid $key.');
  return value;
}

int? _nullableInt(Map source, String key) {
  final value = source[key];
  if (value != null && value is! int) throw FormatException('Invalid $key.');
  return value as int?;
}

DateTime _date(Map source, String key) {
  final value = DateTime.tryParse(_string(source, key));
  if (value == null) throw FormatException('Invalid $key.');
  return value;
}

DateTime? _nullableDate(Map source, String key) {
  final value = _nullableString(source, key);
  if (value == null) return null;
  final parsed = DateTime.tryParse(value);
  if (parsed == null) throw FormatException('Invalid $key.');
  return parsed;
}

List<String> _stringList(Map source, String key) {
  final value = _list(source, key);
  if (value.any((item) => item is! String)) {
    throw FormatException('Invalid $key.');
  }
  return value.cast<String>();
}
