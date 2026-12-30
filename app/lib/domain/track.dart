/// 曲目（`GLOSSARY.md`）的身分：提供它的插件 id 加曲目 id，可以當 map 的鍵。
/// 找插件、寫 log 都從它來，不單獨傳插件 id。
class TrackRef {
  const TrackRef({required this.pluginId, required this.trackId});

  /// 提供這首曲目的插件的 id（manifest 的 `id`）。
  final String pluginId;

  /// 曲目在音源內的識別碼；格式由插件決定，宿主不解讀，只交回同一個插件。
  final String trackId;

  /// log 用的 `<插件 id>/<曲目 id>`。
  String get logId => '$pluginId/$trackId';

  @override
  bool operator ==(Object other) =>
      other is TrackRef &&
      other.pluginId == pluginId &&
      other.trackId == trackId;

  @override
  int get hashCode => Object.hash(pluginId, trackId);

  @override
  String toString() => logId;
}

/// 存取等級（`GLOSSARY.md`）裡聽不到整首的：現在的身分要先成為會員、要買下，或音源不給
/// 聽而沒說清楚原因。
enum TrackAccess {
  membership,
  purchase,
  unavailable;

  /// [name] 對到的；認不得的（較新的插件）是 null，當成不知道。
  static TrackAccess? named(String? name) =>
      values.where((a) => a.name == name).firstOrNull;
}

/// 曲目（`GLOSSARY.md`）：音源上的一首可播放音訊，由 [ref] 確定。
class Track {
  const Track({
    required this.ref,
    required this.title,
    required this.author,
    this.duration,
    this.coverUrl,
    this.coverLargeUrl,
    this.playCount,
    this.partCount,
    this.url,
    this.access,
  });

  final TrackRef ref;

  final String title;

  /// 作者（`GLOSSARY.md`）：曲目在音源上掛名的人或頻道，由插件決定放哪個。
  final String author;

  /// 插件不知道時是 null。
  final Duration? duration;

  /// 封面圖的 http(s) 網址；插件沒給時是 null。
  final String? coverUrl;

  /// 播放頁用的大封面的 http(s) 網址；插件沒給時是 null。
  final String? coverLargeUrl;

  /// 最大的那張封面：有大封面用它，沒有用縮圖（ADR 0039）。
  String? get largestCoverUrl => coverLargeUrl ?? coverUrl;

  /// 播放數；插件不知道時是 null。
  final int? playCount;

  /// 這首曲目所屬影片的分 P 數（正整數）；插件不知道時是 null。
  final int? partCount;

  /// 曲目在音源網站上的頁面（http(s) 絕對網址）；插件沒給時是 null。
  final String? url;

  /// 讀到它時的身分為什麼聽不到整首；聽得到或不知道是 null。登入、登出或會員變了就作廢，
  /// 要重讀歌單。
  final TrackAccess? access;

  @override
  bool operator ==(Object other) =>
      other is Track &&
      other.ref == ref &&
      other.title == title &&
      other.author == author &&
      other.duration == duration &&
      other.coverUrl == coverUrl &&
      other.coverLargeUrl == coverLargeUrl &&
      other.playCount == playCount &&
      other.partCount == partCount &&
      other.url == url &&
      other.access == access;

  @override
  int get hashCode => Object.hash(
    ref,
    title,
    author,
    duration,
    coverUrl,
    coverLargeUrl,
    playCount,
    partCount,
    url,
    access,
  );

  @override
  String toString() =>
      'Track($ref, $title, $author, $duration, $coverUrl, $coverLargeUrl, $playCount, $partCount, $url)';
}
