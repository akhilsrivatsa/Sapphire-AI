import 'package:diffstate/auth_redirect.dart';
import 'package:test/test.dart';

void main() {
  test('returns a clean production root URL', () {
    final redirect = sanitizedAuthRedirectUri(
      Uri.parse('https://sapphire-ai-review.vercel.app/?code=one#token'),
    );

    expect(redirect.toString(), 'https://sapphire-ai-review.vercel.app/');
  });

  test('preserves the requested review route', () {
    final redirect = sanitizedAuthRedirectUri(
      Uri.parse(
        'https://sapphire-ai-review.vercel.app/?owner=acme&repo=api&pr=42&error=stale',
      ),
    );

    expect(
      redirect.toString(),
      'https://sapphire-ai-review.vercel.app/?owner=acme&repo=api&pr=42',
    );
  });
}
