/// 驗收唯一會碰的介面。這個檔原封不動放進 `lib/slice/slice_api.dart`，不要改。
/// 你要在 `lib/slice/slice.dart` 提供：
///
///     Slice createSlice(SliceEnv env);
library;

/// 一次 GET 的回應。任何狀態碼都照實交回；連不上時 [HttpSend] 丟例外。
class HttpReply {
  const HttpReply(this.status, this.body, {this.headers = const {}});
  final int status;
  final String body;
  final Map<String, String> headers;
}

typedef HttpSend = Future<HttpReply> Function(
  Uri url,
  Map<String, String> headers,
);

/// 外界。所有 B 站 API 請求都走 [send]；所有「現在幾點」都問 [now]。
/// 串流本身由播放器直接連網，不走 [send]。
class SliceEnv {
  const SliceEnv({required this.send, required this.now});
  final HttpSend send;
  final DateTime Function() now;
}

class SliceTrack {
  const SliceTrack({
    required this.id,
    required this.title,
    required this.author,
    this.duration,
    this.coverUrl,
  });
  final String id;
  final String title;
  final String author;
  final Duration? duration;
  final String? coverUrl;
}

enum SliceStatus {
  /// 沒有正在播的歌。
  idle,

  /// 要播，但還沒出聲（解析、開檔、緩衝）。
  loading,

  /// 正在出聲，位置在前進。
  playing,
  paused,

  /// 最後一首自然播完。
  ended,

  /// 停在這首，播不了。原因在 [SliceState.failure]。
  failed,
}

enum SliceFailure { network, rateLimited, notFound, unavailable, other }

class SliceState {
  const SliceState({
    this.status = SliceStatus.idle,
    this.track,
    this.index,
    this.position = Duration.zero,
    this.duration,
    this.failure,
  });
  final SliceStatus status;

  /// 正在播（或要播）的那首，與它在 [Slice.playAll] 那份清單的位置。
  final SliceTrack? track;
  final int? index;
  final Duration position;

  /// 畫面上顯示的總時長。
  final Duration? duration;
  final SliceFailure? failure;

  @override
  String toString() =>
      'SliceState(${status.name}, #$index ${track?.id}, $position/$duration, ${failure?.name})';
}

class SliceException implements Exception {
  const SliceException(this.failure, [this.message = '']);
  final SliceFailure failure;
  final String message;
  @override
  String toString() => 'SliceException(${failure.name}: $message)';
}

abstract interface class Slice {
  /// 第一頁搜尋結果。失敗丟 [SliceException]。
  Future<List<SliceTrack>> search(String query);

  /// 用 [tracks] 取代正在播的清單，從 [index] 開始播。
  Future<void> playAll(List<SliceTrack> tracks, {int index = 0});
  Future<void> next();
  Future<void> pause();
  Future<void> resume();
  Future<void> seek(Duration position);

  /// 停止，回到 idle。
  Future<void> stop();

  SliceState get state;
  Stream<SliceState> get states;
  Future<void> dispose();
}
