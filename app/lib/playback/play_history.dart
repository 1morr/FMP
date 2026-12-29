import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/data/database.dart';
import 'package:fmp/data/play_history_store.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/playback/playback.dart';

/// 啟動時讀回的最近聽的，`main` 在 `runApp` 前讀好再 override 進來：第一個
/// 畫面就有，不會晚一拍才把版面往下推。
final savedPlayHistoryProvider = Provider<List<Track>>((ref) => const []);

/// 最近聽的 [PlayHistory.length] 首，新到舊，同一首只出現一次。沒有資料庫時
/// 只在記憶體裡。
final playHistoryProvider = NotifierProvider<PlayHistory, List<Track>>(
  PlayHistory.new,
);

/// 播放紀錄（決定 0136）。只有 [Playback] 叫 [record]：每次開始播、真的出聲時
/// 一次。狀態先更新再寫入；寫不進去只記 log，不影響播放。
class PlayHistory extends Notifier<List<Track>> {
  /// 首頁最多用到幾首：四欄、每欄 2 首（根目錄 `DESIGN.md` 第 11 節）。
  static const length = 8;

  /// 寫入依序進行。
  Future<void> _last = Future.value();

  @override
  List<Track> build() => ref.read(savedPlayHistoryProvider);

  void record(Track track) {
    state = [
      track,
      for (final other in state)
        if (other.ref != track.ref) other,
    ].take(length).toList();
    final at = ref.read(playbackClockProvider)();
    _write((store) => store.record(track, at));
  }

  /// 清掉全部紀錄。
  Future<void> clear() {
    state = const [];
    _write((store) => store.clear());
    return idle;
  }

  /// 目前排著的寫入都做完。
  Future<void> get idle => _last;

  void _write(Future<void> Function(PlayHistoryStore store) write) {
    final store = ref.read(playHistoryStoreProvider);
    if (store == null) return;
    final log = ref.read(logProvider);
    _last = _last.then((_) => write(store)).catchError((Object error) {
      // 例外的內文有曲名與網址，只記型別與錯誤碼。
      log.error(
        'Saving the play history failed (${describeDatabaseError(error)})',
      );
    });
  }
}
