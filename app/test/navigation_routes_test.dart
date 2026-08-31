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

  test('workspace route retains a concrete repository for owner scope', () {
    final route = workspaceDashboardRoute(
      current: current,
      owner: 'acme',
      repo: 'api',
      scope: 'owner',
      workspaceOwner: 'acme',
    );

    expect(
      route.toString(),
      'http://127.0.0.1:8080/?owner=acme&repo=api&scope=owner&workspace_owner=acme',
    );
  });

  test('review route preserves its originating owner queue', () {
    final route = reviewRoute(
      current: current,
      owner: 'acme',
      repo: 'api',
      prNumber: 42,
      previewMode: false,
      returnScope: 'owner',
      returnOwner: 'acme',
    );

    expect(
      route.toString(),
      'http://127.0.0.1:8080/?owner=acme&repo=api&pr=42&return_scope=owner&return_owner=acme',
    );
  });

  test('preview review routes never carry authenticated workspace state', () {
    final route = reviewRoute(
      current: current,
      owner: 'acme',
      repo: 'api',
      prNumber: 42,
      previewMode: true,
      returnScope: 'all',
    );

    expect(
      route.toString(),
      'http://127.0.0.1:8080/?owner=acme&repo=api&pr=42&preview=1',
    );
  });

  test('profile route keeps queue context and removes review state', () {
    final route = profileRoute(
      current: Uri.parse(
        'https://sapphire-ai-review.vercel.app/?owner=acme&repo=api&pr=42&scope=owner&workspace_owner=acme',
      ),
    );

    expect(
      route.toString(),
      'https://sapphire-ai-review.vercel.app/?owner=acme&repo=api&scope=owner&workspace_owner=acme&view=profile',
    );
  });

  test(
    'profile return route falls back to onboarding without a repository',
    () {
      final route = profileReturnRoute(
        current: Uri.parse(
          'https://sapphire-ai-review.vercel.app/?view=profile',
        ),
      );

      expect(route.toString(), 'https://sapphire-ai-review.vercel.app/');
    },
  );
}
