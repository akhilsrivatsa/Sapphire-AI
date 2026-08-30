import 'package:web/web.dart' as web;
import 'package:diffstate/dashboard_page.dart';
import 'package:diffstate/demo_review.dart';
import 'package:diffstate/repository_target.dart';
import 'package:diffstate/review_page.dart';

const _defaultRepository = RepositoryTarget(
  owner: 'akhilsrivatsa',
  repo: 'diffstate',
);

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

  final repository = RepositoryTarget.fromQuery(
    params,
    fallback: _defaultRepository,
  );
  final prNumber = int.tryParse(params['pr'] ?? '');

  if (prNumber == null) {
    DashboardPage(
      owner: repository.owner,
      repo: repository.repo,
      outputElement: outputElement,
      previewMode: params['preview'] == '1',
    ).load();
    return;
  }

  ReviewPage(
    owner: repository.owner,
    repo: repository.repo,
    prNumber: prNumber,
    outputElement: outputElement,
    persistReviewState: params['preview'] != '1',
  ).load();
}
