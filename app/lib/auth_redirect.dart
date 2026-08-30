const _authCallbackParameters = {
  'code',
  'error',
  'error_code',
  'error_description',
};

/// Returns the current app route without one-time OAuth callback state.
Uri sanitizedAuthRedirectUri(Uri current) {
  final queryParameters = Map<String, String>.from(current.queryParameters)
    ..removeWhere((key, _) => _authCallbackParameters.contains(key));

  return Uri(
    scheme: current.scheme,
    userInfo: current.userInfo.isEmpty ? null : current.userInfo,
    host: current.host,
    port: current.hasPort ? current.port : null,
    path: current.path,
    queryParameters: queryParameters.isEmpty ? null : queryParameters,
  );
}
