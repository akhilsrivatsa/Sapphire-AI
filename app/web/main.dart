import 'dart:js_interop';
import 'package:web/web.dart' as web;
import 'package:diffstate/review_page.dart';

void main() {
  final outputElement = web.document.querySelector('#output') as web.HTMLDivElement;
  final params = Uri.base.queryParameters;

  final owner = params['owner'];
  final repo = params['repo'];
  final prNumber = int.tryParse(params['pr'] ?? '');

  if (owner == null || repo == null || prNumber == null) {
    outputElement.innerHTML =
        '<p>Open this page with <code>?owner=...&amp;repo=...&amp;pr=...</code> in the URL.</p>'
            .toJS;
    return;
  }

  ReviewPage(owner: owner, repo: repo, prNumber: prNumber, outputElement: outputElement).load();
}
