import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mesting_music/features/music_platform/presentation/platform_avatar.dart';
import 'package:mesting_music/shared/widgets/artwork_image.dart';

void main() {
  testWidgets('avatar falls back only for its current account', (tester) async {
    const primary = 'assets/branding/mesting-app-icon.png';
    const fallback = 'assets/branding/mesting-windows-icon.png';
    Future<void> showAvatar(String owner) => tester.pumpWidget(
      MaterialApp(
        home: PlatformAvatar(url: primary, fallbackUrl: fallback, owner: owner),
      ),
    );
    ArtworkImage artwork() => tester.widget(find.byType(ArtworkImage));

    await showAvatar('qishui:first');
    expect(artwork().uri, primary);
    expect(
      artwork().persistentNetworkCacheKey,
      'account-avatar-v1:qishui:first',
    );
    final previousFailure = artwork().onLoadFailure!;
    previousFailure();
    await tester.pump();
    expect(artwork().uri, fallback);
    expect(artwork().onLoadFailure, isNull);

    await showAvatar('qishui:second');
    previousFailure();
    await tester.pump();
    expect(artwork().uri, primary);
    expect(
      artwork().persistentNetworkCacheKey,
      'account-avatar-v1:qishui:second',
    );
    artwork().onLoadFailure!();
    await tester.pump();
    expect(artwork().uri, fallback);
  });
}
