import 'package:web/web.dart' as web;
import 'package:diffstate/dashboard_page.dart';
import 'package:diffstate/demo_review.dart';
import 'package:diffstate/review_page.dart';

const _dashboardOwner = 'akhilsrivatsa';
const _dashboardRepo = 'diffstate';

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

  final owner = params['owner'];
  final repo = params['repo'];
  final prNumber = int.tryParse(params['pr'] ?? '');

  if (owner == null || repo == null || prNumber == null) {
    DashboardPage(
      owner: _dashboardOwner,
      repo: _dashboardRepo,
      outputElement: outputElement,
    ).load();
    return;
  }

  ReviewPage(
    owner: owner,
    repo: repo,
    prNumber: prNumber,
    outputElement: outputElement,
    persistReviewState: params['preview'] != '1',
  ).load();
}
