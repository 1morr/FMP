import 'package:fmp/domain/queue.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/mix/mix.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';

import 'fakes.dart';
import 'world.dart';

/// 可以做的一件事。做不了的階段（例如空佇列按下一首）照做，該是什麼都不發生。
class Operation {
  const Operation(this.name, this.run, {this.second = false});

  final String name;
  final void Function(World) run;

  /// 兩步的組合裡當第二步。
  final bool second;
}

Track song(String source, String id) => Track(
  ref: TrackRef(pluginId: source, trackId: id),
  title: id,
  author: 'A',
  duration: songLength,
);

/// 預設的佇列：三個音源混著排。
final songs = [
  song('bili', 'b1'),
  song('tube', 't1'),
  song('netease', 'n1'),
  song('bili', 'b2'),
  song('tube', 't2'),
  song('netease', 'n2'),
];
final parts = [
  for (final id in ['p1', 'p2', 'p3']) song('bili', id),
];
final single = song('tube', 'x1');
final added = song('netease', 'a1');
final inserted = song('bili', 'i1');

/// 一張歌單：第一頁三首，後面還有兩頁。
final listed = [
  for (final id in ['l1', 'l2', 'l3']) song('netease', id),
];
final listedLater = [
  for (final id in ['l4', 'l5']) song('tube', id),
];

/// 每個 [World] 正在讀的那一張。
final _fills = Expando<QueueFill>();

void _playList(World w, String name, {bool shuffle = false}) {
  _go(w, name, () async {
    _fills[w] = w.controller.playSource('list')
      ..start(listed, shuffle: shuffle);
  });
}

/// 換到別的一首：從頭播。
void _go(World w, String name, Future<void> Function() press) =>
    w.press(name, press, wants: true, place: Duration.zero);

/// 試聽走出組外：回到佇列目前那首，或說好要停住的就停在它的開頭。
void _leaveTemporary(World w, String name, Future<void> Function() press) {
  final current = w.queue.current;
  if (current == null) return w.press(name, press);
  w.press(
    name,
    press,
    wants: !w.temporary!.stopsAt(current),
    place: Duration.zero,
  );
}

void _next(World w) {
  final t = w.temporary;
  if (t != null && t.next == null) {
    return _leaveTemporary(w, '下一首', w.controller.next);
  }
  if (t != null || w.queue.hasNext) return _go(w, '下一首', w.controller.next);
  w.press('下一首', w.controller.next);
}

void _previous(World w) {
  final t = w.temporary;
  if (t != null && t.previous == null) {
    return _leaveTemporary(w, '上一首', w.controller.previous);
  }
  if (t != null || w.queue.hasPrevious) {
    return _go(w, '上一首', w.controller.previous);
  }
  w.press('上一首', w.controller.previous);
}

void _seek(World w, Duration to) {
  final s = w.state;
  final works = s != null && s.status != PlaybackStatus.failed;
  if (works) w.parkedMovesTo(to);
  w.press(
    '拖到 ${to.inMinutes} 分',
    () => w.playback.seek(to),
    // 播完的拖回去會接著播；其他的照舊。
    wants: s?.status == PlaybackStatus.completed ? true : null,
    place: works ? to : null,
  );
}

void _insert(World w, String name, Future<void> Function() press) =>
    w.queue.current == null && w.temporary == null
    ? _go(w, name, press)
    : w.press(name, press);

void _remove(World w, String name, int index) {
  void press({bool? wants, Duration? place}) => w.press(
    name,
    () => w.controller.remove(index),
    wants: wants,
    place: place,
  );
  if (index != w.queue.currentIndex || w.temporary != null) return press();
  final playing = w.state?.playing ?? false;
  press(
    wants:
        playing &&
        w.queue.entries.length > 1 &&
        !w.queue.stepsBackOnRemove(index),
    place: Duration.zero,
  );
}

void _playAt(World w, String name, int index) {
  // 停著還沒載入的那首，點它從停著的位置接續；其他的從頭。
  final same = index == w.queue.currentIndex && w.temporary == null;
  w.press(
    name,
    () => w.controller.playAt(index),
    wants: true,
    place: same ? w.parkedAt ?? Duration.zero : Duration.zero,
  );
}

void _toggleShuffle(World w) {
  final before = w.queue;
  // 排到前面的（不在原順序裡）後面，第一首原本就在佇列裡的。
  QueueEntry? resumesAt(Queue queue, Set<int> original) => queue.entries
      .skip(queue.currentIndex ?? 0)
      .where((e) => original.contains(e.id))
      .firstOrNull;
  final original = before.originalOrder?.toSet();
  w.press('隨機', () {
    w.controller.toggleShuffle();
    return null;
  });
  if (original == null || w.temporary == null) return;
  final interrupted = w.interrupted;
  if (interrupted == null || !original.contains(interrupted)) return;
  if (resumesAt(before, original)?.id != interrupted) return;
  final after = resumesAt(w.queue, original);
  if (after?.id == interrupted) return;
  w.violate(
    Rule.keepsOrder,
    '排到前面的播完，接 ${before.entries.firstWhere((e) => e.id == interrupted).track.title}',
    '接 ${after?.track.title}：${World.describe(w.queue, w.temporary)}',
  );
}

int? _at(World w, int offset) {
  final index = (w.queue.currentIndex ?? -1) + offset;
  return index >= 0 && index < w.queue.entries.length ? index : null;
}

/// 使用者按的。
final presses = [
  Operation('播放鈕', (w) => w.pressPlay('播放鈕'), second: true),
  Operation('暫停', (w) {
    final playing = w.state?.playing ?? false;
    w.press('暫停', w.playback.pause, wants: playing ? false : null);
  }, second: true),
  Operation('繼續', (w) {
    if (w.state?.playing ?? true) return w.press('繼續', w.playback.resume);
    w.pressPlay('繼續');
  }),
  Operation('提示上的重試', (w) {
    final failed = w.failure?.state;
    if (failed == null || w.status != PlaybackStatus.failed) return;
    w.press('重試', () => w.playback.retry(failed), wants: true);
  }),
  Operation('拖到後面', (w) => _seek(w, const Duration(minutes: 5)), second: true),
  Operation('拖到前面', (w) => _seek(w, const Duration(minutes: 1)), second: true),
  Operation('拖出去馬上拖回來', (w) {
    // 兩次存檔疊在一起：前一次還在寫。
    final from = w.state?.position;
    if (from == null) return;
    _seek(w, const Duration(minutes: 5));
    w.run(const Duration(milliseconds: 10));
    _seek(w, from);
  }),
  const Operation('下一首', _next, second: true),
  const Operation('上一首', _previous, second: true),
  Operation('點別首', (w) {
    if (_at(w, 2) ?? _at(w, -1) case final index?) _playAt(w, '點別首', index);
  }),
  Operation('點同一首', (w) {
    if (_at(w, 0) case final index?) _playAt(w, '點同一首', index);
  }),
  Operation('加入佇列', (w) {
    _insert(w, '加入佇列', () => w.controller.add([added]));
  }, second: true),
  Operation('插到下一首', (w) {
    _insert(w, '插到下一首', () => w.controller.playNext([inserted]));
  }),
  Operation('把第二首再插到下一首', (w) {
    _insert(w, '插同一首', () => w.controller.playNext([songs[1]]));
  }),
  Operation('試聽', (w) {
    w.willInterrupt();
    _go(w, '試聽', () => w.controller.playTemporarily(single));
  }, second: true),
  Operation('試聽佇列目前那首', (w) {
    final current = w.queue.current;
    if (current == null) return;
    w.willInterrupt();
    _go(w, '試聽同一首', () => w.controller.playTemporarily(current.track));
  }),
  Operation('試聽一組分 P', (w) {
    w.willInterrupt();
    _go(w, '試聽分 P', () => w.controller.playGroupTemporarily(parts, start: 1));
  }),
  Operation('移除目前那首', (w) {
    if (_at(w, 0) case final index?) _remove(w, '移除目前那首', index);
  }, second: true),
  Operation('移除下一首', (w) {
    if (_at(w, 1) case final index?) _remove(w, '移除下一首', index);
  }),
  Operation('把第一首拖到最後', (w) {
    final last = w.queue.entries.length - 1;
    if (last < 1) return;
    w.press('拖動排序', () {
      w.controller.move(0, last);
      return null;
    });
  }),
  Operation('把最後一首排到最前面', (w) {
    final last = w.queue.entries.length - 1;
    if (last < 1) return;
    w.press('排到最前面', () {
      w.controller.moveToNext(last);
      return null;
    });
  }),
  const Operation('隨機開關', _toggleShuffle, second: true),
  Operation('循環', (w) {
    w.press('循環', () {
      w.controller.cycleRepeat();
      return null;
    });
  }),
  Operation('清空', (w) {
    w.press('清空', w.controller.clear, wants: false, place: Duration.zero);
  }),
  restarts,
];

/// 外面發生的。
final events = [
  Operation('自然播完', (w) {
    // 拖動還沒跳完的不算：播放器會先跳過去。
    if (w.player.audible && w.status == PlaybackStatus.playing) {
      w.player.finish();
    }
  }, second: true),
  Operation('斷網', (w) => w.outside.networkUp = false, second: true),
  Operation('網路回來', (w) {
    w.outside
      ..networkUp = true
      ..slow = false;
  }, second: true),
  Operation('網路很慢', (w) => w.outside.slow = true),
  Operation('音源有一次連不上', (w) => w.outside.sourceGlitch = true),
  Operation('這首的網址壞了', (w) {
    if (w.state?.track.ref case final ref?) w.outside.dead.add(ref);
  }),
  Operation('伺服器拒絕網址一次', (w) {
    if (w.outside.networkUp) w.serverRefuses();
  }),
  Operation('整個音源說被擋', (w) {
    if (w.state?.track.ref case final ref?) {
      w.outside.blocked.add(ref.pluginId);
      w.outside.everBlocked.add(ref.pluginId);
    }
  }),
  Operation('換來的網址也被拒', (w) {
    final ref = w.state?.track.ref;
    if (ref == null || !w.outside.networkUp) return;
    w.outside.refusing.add(ref.pluginId);
    w.outside.everBlocked.add(ref.pluginId);
    if (w.player.playingRef == ref) w.serverRefuses();
  }),
  Operation('播放器自己出錯', (w) => w.playerBreaks()),
  Operation('系統暫停', (w) => w.systemPauses()),
  Operation('系統繼續', (w) => w.systemResumes()),
  Operation('過了 11 分鐘', (w) {
    // 只有等網路時有上限；在播的過 1 分鐘就看得出來。
    final playing = w.status == PlaybackStatus.playing;
    w.run(Duration(minutes: playing ? 1 : 11));
  }),
  Operation('背景時間用完', (w) => w.backgroundTimeRunsOut()),
  savingFails,
];

/// 收尾會先播一陣子，存錯的會被之後的進度蓋掉；當第二步才看得到馬上關掉的。
final restarts = Operation('關掉再開', (w) => w.restart(), second: true);

/// 前後差一點就不一樣：兩步的組合裡每種間隔都跑。
final savingFails = Operation('存檔失敗一次', (w) => w.store.failNext = true);

/// 整份播（票 087）。
final listOperations = [
  Operation('播放全部', (w) => _playList(w, '播放全部'), second: true),
  Operation('隨機播放整張', (w) => _playList(w, '隨機播放整張', shuffle: true)),
  Operation('播放全部，第一頁都要會員', (w) {
    _fills[w] = w.controller.playSource('members first');
  }, second: true),
  Operation('整份播的下一頁也都要會員', (w) => _fills[w]?.add(const [])),
  Operation('整份播的下一頁讀到了', (w) {
    final fill = _fills[w];
    if (fill != null && fill.live && w.startingSource != null) {
      // 前面幾頁沒有能放的，找到了才真的開始。
      return _go(w, '找到能播的', () async => fill.start(listedLater));
    }
    _goesOnAfterEnd(w, more: true);
    _fills[w]?.add(listedLater);
  }, second: true),
  Operation('整份播的後面讀不到', (w) {
    _goesOnAfterEnd(w, more: false);
    _fills[w]?.finish();
  }),
];

/// 隨心聽（票 088）。
final mixOperations = [
  const Operation('隨心聽', _mix, second: true),
  const Operation('隨心聽換一首', _skipMix, second: true),
];

/// 隨心聽的大卡現在指著佇列裡的哪一格；它不在佇列裡時是 null。
int? _onMixCard(World w) {
  final source = w.queueSource;
  final current = w.queue.currentIndex;
  if (source?.id != const Mix(null) || current == null) return null;
  final at = w.queue.entries.indexWhere(
    (e) => source!.entries.contains(e.id),
    current,
  );
  return at < 0 ? null : at;
}

void _mix(World w) {
  void press({required bool wants, Duration? place}) => w.press(
    '隨心聽',
    () {
      w.mix.playOrPause(null);
      return null;
    },
    wants: wants,
    place: place,
  );
  if (w.playingSource == const Mix(null)) {
    final s = w.state!;
    return press(
      wants: !s.playing,
      place: s.status == PlaybackStatus.completed ? Duration.zero : null,
    );
  }
  press(wants: true, place: Duration.zero);
}

void _skipMix(World w) {
  Future<void>? skip() {
    w.mix.skip(null);
    return null;
  }

  final at = _onMixCard(w);
  final playing = w.state?.playing ?? false;
  if (at == null || at != w.queue.currentIndex || w.temporary != null) {
    return w.press('換一首', skip);
  }
  // 在播就播下一首，停著就停在下一首的開頭。
  w.press('換一首', skip, wants: playing, place: Duration.zero);
}

/// 讀到的最後一首播完或播不了、還在等後面的：讀到了就自己接著播，讀不到而列表循環就
/// 繞回去。
void _goesOnAfterEnd(World w, {required bool more}) {
  final queue = w.queue;
  final waits = switch (w.status) {
    PlaybackStatus.completed => queue.repeat != Repeat.one,
    PlaybackStatus.failed =>
      w.failure?.outcome == FailureOutcome.waitingForMore,
    _ => false,
  };
  if ((_fills[w]?.live ?? false) &&
      waits &&
      w.temporary == null &&
      queue.currentIndex == queue.entries.length - 1 &&
      (more || queue.repeat == Repeat.all)) {
    w.wants = true;
  }
}

/// 沒有整份播的；隨機的那批用它，加了新操作時原本的序列不會跟著變。
final baseOperations = [...presses, ...events];

final operations = [...baseOperations, ...listOperations, ...mixOperations];
