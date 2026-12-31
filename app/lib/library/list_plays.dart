import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/data/database.dart' show describeDatabaseError;
import 'package:fmp/data/list_play_store.dart';
import 'package:fmp/domain/played_list.dart';

/// 現在幾點；記最後一次播的時間用。測試換成假的時鐘。
final listPlaysClockProvider = Provider<DateTime Function()>(
  (ref) => DateTime.now,
);

/// 整份播過的歌單與榜，常播的在前（[PlayedList.byUse]）；還沒讀回來是 null。
final listPlaysProvider = NotifierProvider<ListPlays, List<PlayedList>?>(
  ListPlays.new,
);

/// 整份播的次數（決定 0170）：按了播、第一批歌進了佇列才算一次，暫停與繼續不算。
/// 狀態先更新再寫入；讀不了、寫不進去只記 log。
class ListPlays extends Notifier<List<PlayedList>?> {
  /// 讀回與寫入依序進行。
  Future<void> _last = Future.value();

  /// 讀回來之前就有的變動，讀回來時照順序補上。
  final _early = <List<PlayedList> Function(List<PlayedList>)>[];

  @override
  List<PlayedList>? build() {
    final store = ref.watch(listPlayStoreProvider);
    if (store == null) return const [];
    _last = _load(store);
    return null;
  }

  Future<void> _load(ListPlayStore store) async {
    var saved = const <PlayedList>[];
    try {
      saved = await store.load(
        onUnreadable: (rows) => ref
            .read(logProvider)
            .warning('Left out $rows unreadable list play rows'),
      );
    } on Object catch (error) {
      _failed('Loading', error);
    }
    if (!ref.mounted) return;
    for (final change in _early) {
      saved = change(saved);
    }
    state = [...saved]..sort(PlayedList.byUse);
    _early.clear();
  }

  /// [list]（`ChartRef`、`RemotePlaylistRef` 或 `LocalPlaylistRef`）開始整份播。
  void record(
    Object list, {
    required String title,
    String? coverUrl,
    String? coverLargeUrl,
  }) {
    final played = PlayedList(
      list: list,
      title: title,
      coverUrl: coverUrl,
      coverLargeUrl: coverLargeUrl,
      lastPlayedAt: ref.read(listPlaysClockProvider)(),
    );
    _change((all) => _counted(all, played), (store) => store.record(played));
  }

  /// [list] 在音源上不在了：次數拿掉，捷徑不再有它。
  void forget(Object list) => _change(
    (all) => [
      for (final played in all)
        if (played.list != list) played,
    ],
    (store) => store.forget(list),
  );

  void _change(
    List<PlayedList> Function(List<PlayedList>) change,
    Future<void> Function(ListPlayStore) write,
  ) {
    if (state case final now?) {
      state = change(now)..sort(PlayedList.byUse);
    } else {
      _early.add(change);
    }
    final store = ref.read(listPlayStoreProvider);
    if (store == null) return;
    _last = _last
        .then((_) => write(store))
        .catchError((Object error) => _failed('Saving', error));
  }

  /// 目前排著的讀寫都做完。
  Future<void> get idle => _last;

  static List<PlayedList> _counted(List<PlayedList> all, PlayedList played) {
    final before = all.where((p) => p.list == played.list).firstOrNull;
    return [
      for (final other in all)
        if (other.list != played.list) other,
      PlayedList(
        list: played.list,
        title: played.title,
        coverUrl: played.coverUrl,
        coverLargeUrl: played.coverLargeUrl,
        lastPlayedAt: played.lastPlayedAt,
        plays: (before?.plays ?? 0) + 1,
      ),
    ];
  }

  // 例外的內文有名稱與網址，只記型別與錯誤碼。
  void _failed(String what, Object error) {
    if (!ref.mounted) return;
    ref
        .read(logProvider)
        .error('$what the list plays failed (${describeDatabaseError(error)})');
  }
}
