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

/// Builds the review route while preserving whether the queue is operating
/// as a local, non-persistent preview.
Uri reviewRoute({
  required Uri current,
  required String owner,
  required String repo,
  required int prNumber,
  required bool previewMode,
}) {
  return _route(current, {
    'owner': owner,
    'repo': repo,
    'pr': '$prNumber',
    if (previewMode) 'preview': '1',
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
