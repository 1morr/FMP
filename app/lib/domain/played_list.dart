/// 整份播過的一張歌單或榜。
class PlayedList {
  const PlayedList({
    required this.list,
    required this.title,
    required this.lastPlayedAt,
    this.coverUrl,
    this.coverLargeUrl,
    this.plays = 1,
  });

  /// 是哪一份：`ChartRef`、`RemotePlaylistRef` 或 `LocalPlaylistRef`，也是它在佇列裡的身分。
  final Object list;

  /// 最後一次播時的名稱與封面。
  final String title;
  final String? coverUrl;
  final String? coverLargeUrl;

  final int plays;
  final DateTime lastPlayedAt;

  /// 播得多的在前，一樣多時最近播的在前。
  static int byUse(PlayedList a, PlayedList b) {
    final plays = b.plays.compareTo(a.plays);
    return plays == 0 ? b.lastPlayedAt.compareTo(a.lastPlayedAt) : plays;
  }
}
