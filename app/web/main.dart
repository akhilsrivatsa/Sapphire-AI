import 'dart:js_interop';

import 'package:web/web.dart' as web;
import 'package:diffstate/auth.dart';
import 'package:diffstate/brand.dart';
import 'package:diffstate/dashboard_page.dart';
import 'package:diffstate/demo_review.dart';
import 'package:diffstate/landing_page.dart';
import 'package:diffstate/onboarding_page.dart';
import 'package:diffstate/profile_page.dart';
import 'package:diffstate/repository_target.dart';
import 'package:diffstate/review_page.dart';
import 'package:diffstate/supabase_client.dart';
import 'package:diffstate/workspace_scope.dart';

Future<void> main() async {
  final outputElement =
      web.document.querySelector('#output') as web.HTMLDivElement;
  var params = Uri.base.queryParameters;

  if (params['demo'] == 'agent-context') {
    final demo = buildAgentContextDemo();
    ReviewPage(
      owner: demo.owner,
      repo: demo.repo,
      prNumber: demo.prNumber,
      outputElement: outputElement,
      persistReviewState: false,
    ).loadDemo(demo);
    return;
  }

  outputElement.innerHTML =
      '<div class="onboarding-state">$sapphireMarkHtml<div class="spinner"></div></div>'
          .toJS;
  String? authError;
  try {
    await initializeAuth();
  } catch (error) {
    authError = _readableAuthError(error);
  }
  params = Uri.base.queryParameters;

  final repository = RepositoryTarget.fromQuery(params);
  final prNumber = int.tryParse(params['pr'] ?? '');
  final previewMode = params['preview'] == '1';

  if (params['view'] == 'profile') {
    if (authError != null) {
      _renderAuthFailure(outputElement, authError);
    } else if (supabase.auth.currentSession == null) {
      LandingPage(outputElement: outputElement).render();
    } else {
      await ProfilePage(outputElement: outputElement).load();
    }
    return;
  }

  if (repository == null) {
    if (supabase.auth.currentSession == null) {
      LandingPage(outputElement: outputElement, authError: authError).render();
    } else {
      await OnboardingPage(outputElement: outputElement).load();
    }
    return;
  }

  if (authError != null) {
    _renderAuthFailure(outputElement, authError);
    return;
  }

  if (prNumber == null) {
    DashboardPage(
      owner: repository.owner,
      repo: repository.repo,
      outputElement: outputElement,
      previewMode: previewMode,
      workspaceScope: workspaceScopeFromQuery(params['scope']),
      workspaceOwner: params['workspace_owner'],
    ).load();
    return;
  }

  ReviewPage(
    owner: repository.owner,
    repo: repository.repo,
    prNumber: prNumber,
    outputElement: outputElement,
    persistReviewState: !previewMode,
  ).load();
}

String _readableAuthError(Object error) {
  final text = error.toString().replaceFirst('Exception: ', '').trim();
  if (text.isEmpty) return 'GitHub sign-in could not be completed.';
  return text;
}

void _renderAuthFailure(web.HTMLElement outputElement, String message) {
  outputElement.innerHTML =
      '<div class="onboarding-state">$sapphireMarkHtml<h1>GitHub sign-in did not complete</h1><p>${_escapeHtml(message)}</p><a href="/">Return home</a></div>'
          .toJS;
}

String _escapeHtml(String value) => value
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&#39;');
