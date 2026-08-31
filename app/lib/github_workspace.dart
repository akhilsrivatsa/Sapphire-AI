import 'dart:async';

import 'package:supabase/supabase.dart';

import 'auth.dart';
import 'github_workspace_contract.dart';
import 'supabase_client.dart';

export 'github_workspace_contract.dart';

class GitHubReconnectRequired implements Exception {
  const GitHubReconnectRequired();
}

class GitHubWorkspaceUnavailable implements Exception {
  const GitHubWorkspaceUnavailable();
}

class GitHubWorkspaceClient {
  const GitHubWorkspaceClient();

  Future<GitHubWorkspace> fetch() async {
    final providerToken = currentGitHubProviderToken();
    if (providerToken == null || providerToken.isEmpty) {
      throw const GitHubReconnectRequired();
    }

    try {
      final response = await supabase.functions
          .invoke(
            'github-app-workspace',
            headers: {'x-github-token': providerToken},
          )
          .timeout(const Duration(seconds: 20));
      return parseGitHubWorkspace(response.data);
    } on FunctionException catch (error) {
      if (error.status == 401) throw const GitHubReconnectRequired();
      throw const GitHubWorkspaceUnavailable();
    } on FormatException {
      rethrow;
    } catch (_) {
      throw const GitHubWorkspaceUnavailable();
    }
  }
}
