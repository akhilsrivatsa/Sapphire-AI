import 'package:diffstate/repository_target.dart';
import 'package:test/test.dart';

void main() {
  const fallback = RepositoryTarget(
    owner: 'default-owner',
    repo: 'default-repo',
  );

  test('uses the complete repository supplied by the dashboard URL', () {
    final target = RepositoryTarget.fromQuery({
      'owner': 'acme',
      'repo': 'payments',
    }, fallback: fallback);

    expect(target.owner, 'acme');
    expect(target.repo, 'payments');
    expect(target.slug, 'acme/payments');
  });

  test('does not mix a partial query with the default repository', () {
    final target = RepositoryTarget.fromQuery({
      'owner': 'acme',
    }, fallback: fallback);

    expect(target.owner, fallback.owner);
    expect(target.repo, fallback.repo);
  });

  test('ignores blank repository query values', () {
    final target = RepositoryTarget.fromQuery({
      'owner': ' ',
      'repo': 'payments',
    }, fallback: fallback);

    expect(target.slug, fallback.slug);
  });
}
