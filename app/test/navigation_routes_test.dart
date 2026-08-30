import 'package:diffstate/navigation_routes.dart';
import 'package:test/test.dart';

void main() {
  final current = Uri.parse(
    'http://127.0.0.1:8080/?owner=old&repo=old&pr=9&preview=1#file-2',
  );

  test('dashboard route removes PR state and preserves preview mode', () {
    final route = dashboardRoute(
      current: current,
      owner: 'akhilsrivatsa',
      repo: 'diffstate',
      previewMode: true,
    );

    expect(
      route.toString(),
      'http://127.0.0.1:8080/?owner=akhilsrivatsa&repo=diffstate&preview=1',
    );
  });

  test('hosted dashboard route does not leak preview mode', () {
    final route = dashboardRoute(
      current: current,
      owner: 'akhilsrivatsa',
      repo: 'diffstate',
      previewMode: false,
    );

    expect(
      route.toString(),
      'http://127.0.0.1:8080/?owner=akhilsrivatsa&repo=diffstate',
    );
  });

  test('review route keeps preview mode through queue navigation', () {
    final route = reviewRoute(
      current: current,
      owner: 'akhilsrivatsa',
      repo: 'diffstate',
      prNumber: 13,
      previewMode: true,
    );

    expect(
      route.toString(),
      'http://127.0.0.1:8080/?owner=akhilsrivatsa&repo=diffstate&pr=13&preview=1',
    );
  });
}
