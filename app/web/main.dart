import 'dart:js_interop';

import 'package:web/web.dart' as web;
import 'package:diffstate/app_router.dart';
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

late final web.HTMLDivElement _outputElement;
Future<void>? _authInitialization;
int _routeRenderCount = 0;

Future<void> main() async {
  _outputElement = web.document.querySelector('#output') as web.HTMLDivElement;
  initializeAppRouter(_renderCurrentRoute);
  _renderBootstrapShell(Uri.base.queryParameters);
  await _renderCurrentRoute();
}

Future<void> _renderCurrentRoute() async {
  _routeRenderCount += 1;
  _outputElement.setAttribute('data-route-render-count', '$_routeRenderCount');
  var params = Uri.base.queryParameters;

  if (params['demo'] == 'agent-context') {
    final demo = buildAgentContextDemo();
    ReviewPage(
      owner: demo.owner,
      repo: demo.repo,
      prNumber: demo.prNumber,
      outputElement: _outputElement,
      persistReviewState: false,
    ).loadDemo(demo);
    return;
  }

  String? authError;
  try {
    await (_authInitialization ??= initializeAuth());
  } catch (error) {
    authError = _readableAuthError(error);
  }
  params = Uri.base.queryParameters;

  final repository = RepositoryTarget.fromQuery(params);
  final prNumber = int.tryParse(params['pr'] ?? '');
  final previewMode = params['preview'] == '1';

  if (params['view'] == 'profile') {
    if (authError != null) {
      _renderAuthFailure(_outputElement, authError);
    } else if (supabase.auth.currentSession == null) {
      LandingPage(outputElement: _outputElement).render();
    } else {
      await ProfilePage(outputElement: _outputElement).load();
    }
    return;
  }

  if (repository == null) {
    if (supabase.auth.currentSession == null) {
      LandingPage(outputElement: _outputElement, authError: authError).render();
    } else {
      await OnboardingPage(outputElement: _outputElement).load();
    }
    return;
  }

  if (authError != null) {
    _renderAuthFailure(_outputElement, authError);
    return;
  }

  if (prNumber == null) {
    DashboardPage(
      owner: repository.owner,
      repo: repository.repo,
      outputElement: _outputElement,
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
    outputElement: _outputElement,
    persistReviewState: !previewMode,
  ).load();
}

void _renderBootstrapShell(Map<String, String> params) {
  final repository = RepositoryTarget.fromQuery(params);
  final prNumber = int.tryParse(params['pr'] ?? '');
  if (repository != null && prNumber != null) {
    ReviewPage(
      owner: repository.owner,
      repo: repository.repo,
      prNumber: prNumber,
      outputElement: _outputElement,
      persistReviewState: params['preview'] != '1',
    ).renderLoadingShell('Restoring review');
    return;
  }
  final destination = params['view'] == 'profile' ? 'Profile' : 'Review queue';
  _outputElement.innerHTML =
      '''
<div class="dashboard-shell route-bootstrap-shell">
  <aside class="dashboard-rail">
    <div class="dashboard-brand">$sapphireMarkHtml$sapphireBrandLockupHtml</div>
    <nav class="dashboard-rail-nav"><span class="dashboard-rail-label">Workspace</span><span class="route-skeleton route-skeleton-nav"></span><span class="route-skeleton route-skeleton-nav route-skeleton-short"></span></nav>
    <div class="route-bootstrap-account"><span class="route-skeleton route-skeleton-avatar"></span><span class="route-skeleton route-skeleton-account"></span></div>
  </aside>
  <main class="dashboard-main">
    <header class="dashboard-topbar"><div class="dashboard-breadcrumb"><span>Workspace</span><i></i><strong>$destination</strong></div><span class="dashboard-source"><i></i>Restoring session</span></header>
    <div class="route-bootstrap-content" role="status" aria-label="Loading $destination"><span class="route-skeleton route-skeleton-kicker"></span><span class="route-skeleton route-skeleton-title"></span><span class="route-skeleton route-skeleton-copy"></span><div class="route-skeleton-panel"><span class="route-skeleton route-skeleton-row"></span><span class="route-skeleton route-skeleton-row"></span><span class="route-skeleton route-skeleton-row route-skeleton-short"></span></div></div>
  </main>
</div>
'''
          .toJS;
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
