import 'package:web/web.dart' as web;
import 'package:diffstate/dashboard_page.dart';
import 'package:diffstate/review_page.dart';

/// The repo the dashboard shows assigned PRs for -- hardcoded for now,
/// since the dashboard is deliberately scoped to one repo (see
/// dashboard_page.dart's doc comment).
const _dashboardOwner = 'akhilsrivatsa';
const _dashboardRepo = 'diffstate';

void main() {
  final outputElement = web.document.querySelector('#output') as web.HTMLDivElement;
  final params = Uri.base.queryParameters;

  final owner = params['owner'];
  final repo = params['repo'];
  final prNumber = int.tryParse(params['pr'] ?? '');

  if (owner != null && repo != null && prNumber != null) {
    ReviewPage(owner: owner, repo: repo, prNumber: prNumber, outputElement: outputElement).load();
    return;
  }

  DashboardPage(owner: _dashboardOwner, repo: _dashboardRepo, outputElement: outputElement).load();
}
