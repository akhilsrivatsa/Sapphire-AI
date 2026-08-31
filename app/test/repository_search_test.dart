import 'package:diffstate/repository_search.dart';
import 'package:test/test.dart';

void main() {
  int? score(
    String query, {
    String owner = 'akhilsrivatsa',
    String name = 'Sapphire-AI',
  }) {
    return repositorySearchScore(
      owner: owner,
      name: name,
      access: 'Private',
      query: query,
    );
  }

  test('ranks an exact repository name ahead of a partial match', () {
    final exact = score('Sapphire-AI');
    final partial = score('sapphire');

    expect(exact, isNotNull);
    expect(partial, isNotNull);
    expect(exact!, lessThan(partial!));
  });

  test('matches repository names without punctuation', () {
    expect(score('sapphireai'), isNotNull);
  });

  test('supports ordered fuzzy character matches', () {
    expect(score('sphai'), isNotNull);
  });

  test('matches multiple terms across owner and repository name', () {
    expect(score('akhil sapphire'), isNotNull);
  });

  test('rejects unrelated searches', () {
    expect(score('payments'), isNull);
  });

  test('prefers a name prefix over an owner-only match', () {
    final nameMatch = score('sap');
    final ownerMatch = score(
      'sap',
      owner: 'sap-team',
      name: 'unrelated-repository',
    );

    expect(nameMatch, isNotNull);
    expect(ownerMatch, isNotNull);
    expect(nameMatch!, lessThan(ownerMatch!));
  });
}
