import 'package:diffstate/adapters/github_adapter.dart';
import 'package:test/test.dart';

void main() {
  test('converts GitHub raw redirects into CORS-enabled URLs', () {
    final result = corsSafeGitHubRawUrl(
      'https://github.com/acme/review/raw/abc123/.diffstate%2Fagent-context.json',
    );

    expect(
      result,
      'https://raw.githubusercontent.com/acme/review/abc123/.diffstate/agent-context.json',
    );
  });

  test('leaves non-GitHub URLs unchanged', () {
    const url = 'https://example.com/source.dart';
    expect(corsSafeGitHubRawUrl(url), url);
  });
}
