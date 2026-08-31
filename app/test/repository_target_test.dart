import 'package:diffstate/repository_target.dart';
import 'package:test/test.dart';

void main() {
  test('uses the complete repository supplied by the dashboard URL', () {
    final target = RepositoryTarget.fromQuery({
      'owner': 'acme',
      'repo': 'payments',
    });

    expect(target?.owner, 'acme');
    expect(target?.repo, 'payments');
    expect(target?.slug, 'acme/payments');
  });

  test('returns null for a partial query rather than guessing a repository', () {
    final target = RepositoryTarget.fromQuery({'owner': 'acme'});

    expect(target, isNull);
  });

  test('treats a blank repository value the same as a missing one', () {
    final target = RepositoryTarget.fromQuery({
      'owner': ' ',
      'repo': 'payments',
    });

    expect(target, isNull);
  });
}
