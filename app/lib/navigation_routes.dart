/// Builds the queue route for one repository without carrying PR-specific
/// query parameters or fragments into the destination.
Uri dashboardRoute({
  required Uri current,
  required String owner,
  required String repo,
  required bool previewMode,
}) {
  return _route(current, {
    'owner': owner,
    'repo': repo,
    if (previewMode) 'preview': '1',
  });
}

/// Builds an authenticated workspace queue route. The concrete repository is
/// retained as the review fallback while `scope` controls whether the queue
/// aggregates one owner or every authorized installation.
Uri workspaceDashboardRoute({
  required Uri current,
  required String owner,
  required String repo,
  required String scope,
  String? workspaceOwner,
}) {
  return _route(current, {
    'owner': owner,
    'repo': repo,
    if (scope != 'repository') 'scope': scope,
    if (scope == 'owner' && workspaceOwner != null)
      'workspace_owner': workspaceOwner,
  });
}

/// Builds the review route while preserving whether the queue is operating
/// as a local, non-persistent preview.
Uri reviewRoute({
  required Uri current,
  required String owner,
  required String repo,
  required int prNumber,
  required bool previewMode,
  String? returnScope,
  String? returnOwner,
}) {
  return _route(current, {
    'owner': owner,
    'repo': repo,
    'pr': '$prNumber',
    if (previewMode) 'preview': '1',
    if (!previewMode && returnScope != null && returnScope != 'repository')
      'return_scope': returnScope,
    if (!previewMode && returnScope == 'owner' && returnOwner != null)
      'return_owner': returnOwner,
  });
}

Uri _route(Uri current, Map<String, String> queryParameters) => Uri(
  scheme: current.scheme,
  userInfo: current.userInfo.isEmpty ? null : current.userInfo,
  host: current.host,
  port: current.hasPort ? current.port : null,
  path: current.path,
  queryParameters: queryParameters,
);
