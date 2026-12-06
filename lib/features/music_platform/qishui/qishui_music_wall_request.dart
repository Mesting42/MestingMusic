/// Read-only music-wall capability flags used by the shipped official client.
/// UserRepository serializes these flags into a JSON *string*: an empty string
/// omits enable_new_music_wall and can leave listen_duration null. Qishui
/// 21.8.0 also sends listen_stats_page_style. Use its existing stats layout
/// (0) to match Mesting's summary and keep the favorited rankings disabled.
abstract final class QishuiMusicWallRequest {
  static const Map<String, Object> body = {
    // Feed recommendation context is optional and unrelated to the cumulative
    // listening DTO. Do not invent sensor, advertising or recent-play context.
    'feed_music_wall_extra': <String, Object>{},
    'ab_param':
        '{"listen_stats_page_style":0,"enable_new_music_wall":1,'
        '"enable_fav_artists":false,"enable_fav_playables":false}',
  };
}
