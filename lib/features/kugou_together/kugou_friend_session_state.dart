/// The native heartbeat calls listen_with_ts a seconds counter. It is not
/// a Unix timestamp, and the separate duration field describes another scope.
/// Keep this contract outside presentation so recovery uses the same decoder.
class KugouFriendHeartbeat {
  const KugouFriendHeartbeat({this.dressId, this.togetherTime});

  final int? dressId;
  final Duration? togetherTime;

  factory KugouFriendHeartbeat.decode(Map<String, dynamic> data) {
    final seconds = int.tryParse(data['listen_with_ts'].toString());
    return KugouFriendHeartbeat(
      dressId: int.tryParse(data['dress_id'].toString()),
      togetherTime: seconds != null && seconds >= 0
          ? Duration(seconds: seconds)
          : null,
    );
  }
}

String formatKugouTogetherTime(Duration value) {
  if (value.inMinutes == 0) return '不到1分钟';
  final hours = value.inHours;
  final minutes = value.inMinutes % 60;
  if (hours == 0) return '$minutes分钟';
  return minutes == 0 ? '$hours小时' : '$hours小时$minutes分钟';
}
