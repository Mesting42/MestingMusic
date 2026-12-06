import 'platform_session.dart';

/// Public profile media returned by get_ta_multi_bg. Video and its still cover
/// are separate URLs, so a failed video can keep displaying the real cover.
class KugouProfileBackground {
  const KugouProfileBackground({this.image = '', this.video = ''});

  final String image;
  final String video;

  factory KugouProfileBackground.fromJson(Map<String, dynamic> data) {
    final video = data['video'];
    final image = data['pics'];
    final videoFields = video is Map ? video : const {};
    final pictures = image is List ? image.whereType<Map>() : const <Map>[];
    final cover = PlatformSession.picture(videoFields['cover']);
    return KugouProfileBackground(
      image: cover.isNotEmpty
          ? cover
          : pictures
                    .map((row) => PlatformSession.picture(row['img_url']))
                    .where((url) => url.isNotEmpty)
                    .firstOrNull ??
                '',
      video: PlatformSession.picture(videoFields['url']),
    );
  }
}
