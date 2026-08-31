import 'dart:convert';

String? providerTokenFromSessionJson(String source) {
  try {
    final value = jsonDecode(source);
    if (value is! Map<String, dynamic>) return null;
    final token = value['provider_token'];
    if (token is! String || token.trim().isEmpty) return null;
    return token.trim();
  } catch (_) {
    return null;
  }
}

String sessionJsonWithProviderToken(String source, String? providerToken) {
  final token = providerToken?.trim();
  if (token == null || token.isEmpty) return source;
  try {
    final value = jsonDecode(source);
    if (value is! Map<String, dynamic>) return source;
    final existing = value['provider_token'];
    if (existing is! String || existing.trim().isEmpty) {
      value['provider_token'] = token;
    }
    return jsonEncode(value);
  } catch (_) {
    return source;
  }
}
