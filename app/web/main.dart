import 'dart:js_interop';

import 'package:web/web.dart' as web;
import 'package:diffstate/brand.dart';
import 'package:diffstate/dashboard_page.dart';
import 'package:diffstate/demo_review.dart';
import 'package:diffstate/navigation_routes.dart';
import 'package:diffstate/repository_target.dart';
import 'package:diffstate/review_page.dart';
import 'package:diffstate/workspace_scope.dart';

void main() {
  final outputElement =
      web.document.querySelector('#output') as web.HTMLDivElement;
  final params = Uri.base.queryParameters;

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

  final repository = RepositoryTarget.fromQuery(params);
  final prNumber = int.tryParse(params['pr'] ?? '');
  final previewMode = params['preview'] == '1';

  if (repository == null) {
    _renderRepositoryPrompt(outputElement, previewMode: previewMode);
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

/// Shown whenever the URL doesn't name a repository -- no hardcoded
/// default is guessed instead, since any hardcoded repo eventually goes
/// stale (wrong from the start, or correct until it's renamed). Reuses
/// the same query-param convention `dashboardRoute` already builds
/// elsewhere, so submitting this form behaves exactly like the picker
/// already on the dashboard itself.
void _renderRepositoryPrompt(
  web.HTMLElement outputElement, {
  required bool previewMode,
}) {
  outputElement.innerHTML =
      '<div class="centered-screen">'
              '<div class="sign-in-card">'
              '$sapphireMarkHtml'
              '<h1>Choose a repository</h1>'
              '<p>Enter a repository to see its pull request queue.</p>'
              '<form class="repository-picker" id="repository-picker">'
              '<label for="repository-slug">Repository</label>'
              '<input id="repository-slug" name="repository" placeholder="owner/repo" '
              'autocomplete="off" spellcheck="false" aria-describedby="repository-error">'
              '<button type="submit">Load</button>'
              '<span id="repository-error" class="repository-error" role="alert"></span>'
              '</form>'
              '</div>'
              '</div>'
          .toJS;

  final form = outputElement.querySelector('#repository-picker');
  final input =
      outputElement.querySelector('#repository-slug') as web.HTMLInputElement?;
  final error = outputElement.querySelector('#repository-error');
  if (form == null || input == null || error == null) return;

  form.addEventListener(
    'submit',
    ((web.Event event) {
      event.preventDefault();
      final parts = input.value
          .trim()
          .split('/')
          .where((part) => part.isNotEmpty)
          .toList();
      if (parts.length != 2) {
        error.textContent = 'Use owner/repository.';
        return;
      }
      final target = dashboardRoute(
        current: Uri.base,
        owner: parts[0],
        repo: parts[1],
        previewMode: previewMode,
      );
      web.window.location.href = target.toString();
    }).toJS,
  );
}
