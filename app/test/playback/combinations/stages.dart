import 'package:fmp/playback/playback.dart';

import 'fakes.dart';
import 'operations.dart';
import 'world.dart';

/// 播放走到的一個階段。[enter] 用公開的操作走過去，[reached] 是走到了的樣子。
class Stage {
  const Stage(this.name, this.enter, this.reached, {this.beforeAsking = false});

  final String name;
  final void Function(World) enter;
  final bool Function(World) reached;

  /// 沒有網路的那一半，要在 [enter] 之前就斷：問音源時就沒有網路。
  final bool beforeAsking;
}

const _ms = Duration(milliseconds: 1);

/// 排好佇列、從第二首開始播（前後都還有歌）。
void _start(World w) {
  w.press('加入', () => w.controller.add(songs), wants: true);
  w.press(
    '點第二首',
    () => w.controller.playAt(1),
    wants: true,
    place: Duration.zero,
  );
}

/// 播到 1 分多，下一首也準備好了。
void _play(World w) {
  _start(w);
  w.run(second * 3);
  w.press(
    '拖',
    () => w.playback.seek(const Duration(minutes: 1)),
    place: const Duration(minutes: 1),
  );
  w.run(second * 7);
}

void _cut(World w) => w.outside.networkUp = false;
bool _is(World w, PlaybackStatus status) => w.status == status;

/// 斷網、手上的播完。
void _runDry(World w) {
  _play(w);
  _cut(w);
  w.run(second * 14);
}

void _pause(World w) => w.press('暫停', w.playback.pause, wants: false);

final stages = [
  Stage('還沒播過', (w) {}, (w) => w.state == null, beforeAsking: true),
  Stage(
    '重開後還原',
    (w) {
      _play(w);
      w.restart();
    },
    (w) =>
        _is(w, PlaybackStatus.paused) &&
        w.state!.position > const Duration(minutes: 1),
  ),
  Stage(
    '試聽佇列目前那首時重開',
    (w) {
      _play(w);
      _temporary(w, () => w.controller.playTemporarily(songs[1]));
      const to = Duration(minutes: 2);
      w.press('拖', () => w.playback.seek(to), place: to, seekTo: to);
      w.run(second);
      w.restart();
    },
    (w) =>
        _is(w, PlaybackStatus.paused) &&
        w.temporary?.track == w.queue.current?.track &&
        w.state!.position >= const Duration(minutes: 2),
  ),
  Stage(
    '正在取得網址',
    (w) {
      _start(w);
      w.run(_ms * 100);
    },
    (w) => _is(w, PlaybackStatus.resolving),
    beforeAsking: true,
  ),
  Stage('載入中', (w) {
    _start(w);
    w.run(_ms * 400);
  }, (w) => _is(w, PlaybackStatus.loading)),
  Stage('播放中、下一首還沒準備好', (w) {
    _start(w);
    w.run(_ms * 600);
  }, (w) => _is(w, PlaybackStatus.playing) && w.player.preparedRef == null),
  Stage(
    '播放中、下一首準備好了',
    _play,
    (w) => _is(w, PlaybackStatus.playing) && w.player.preparedRef != null,
  ),
  Stage('緩衝中', (w) {
    _play(w);
    w.outside.cdnStallsUntil = w.elapsed + second * 16;
    w.run(second * 12);
  }, (w) => _is(w, PlaybackStatus.buffering)),
  Stage('暫停', (w) {
    _play(w);
    _pause(w);
    w.run(second);
  }, (w) => _is(w, PlaybackStatus.paused)),
  Stage('系統暫停', (w) {
    _play(w);
    w.systemPauses();
    w.run(second);
  }, (w) => _is(w, PlaybackStatus.paused)),
  Stage('拖動還沒跳完', (w) {
    _play(w);
    w.press(
      '拖',
      () => w.playback.seek(const Duration(minutes: 3)),
      place: const Duration(minutes: 3),
      seekTo: const Duration(minutes: 3),
    );
    w.run(_ms * 50);
  }, (w) => _is(w, PlaybackStatus.buffering)),
  Stage('等網路', _runDry, (w) => _is(w, PlaybackStatus.waitingForNetwork)),
  Stage('等網路時按了暫停', (w) {
    _runDry(w);
    _pause(w);
    w.run(second);
  }, (w) => _is(w, PlaybackStatus.paused)),
  Stage(
    '取得網址時按了暫停',
    (w) {
      _start(w);
      w.run(_ms * 100);
      _pause(w);
    },
    (w) => _is(w, PlaybackStatus.paused),
    beforeAsking: true,
  ),
  Stage('出錯後正在看有沒有網路', (w) {
    _play(w);
    w.outside.dead.add(w.state!.track.ref);
    // 手上的播完、再等 19 秒才放棄；快到了才走細步。
    w.run(second * 27);
    for (var i = 0; i < 100 && !_is(w, PlaybackStatus.resolving); i++) {
      w.run(_ms * 90);
    }
  }, (w) => _is(w, PlaybackStatus.resolving)),
  Stage('播不了而停住', (w) {
    w.outside.blocked.add(songs[1].ref.pluginId);
    w.outside.everBlocked.add(songs[1].ref.pluginId);
    _start(w);
    w.run(second);
  }, (w) => _is(w, PlaybackStatus.failed)),
  Stage('佇列播完', (w) {
    _start(w);
    w.press(
      '點最後一首',
      () => w.controller.playAt(songs.length - 1),
      wants: true,
      place: Duration.zero,
    );
    w.run(second * 3);
    w.player.finish();
    w.run(second);
  }, (w) => _is(w, PlaybackStatus.completed)),
  Stage('試聽', (w) {
    _play(w);
    _temporary(w, () => w.controller.playTemporarily(single));
  }, _playingTemporary),
  Stage('隨機時試聽', (w) {
    _play(w);
    w.press('隨機', () {
      w.controller.toggleShuffle();
      return null;
    });
    _temporary(w, () => w.controller.playTemporarily(single));
  }, (w) => _playingTemporary(w) && w.queue.shuffled),
  Stage('試聽一組分 P 的中間', (w) {
    _play(w);
    _temporary(w, () => w.controller.playGroupTemporarily(parts, start: 1));
  }, (w) => _playingTemporary(w) && w.temporary!.next != null),
];

bool _playingTemporary(World w) =>
    w.temporary != null && _is(w, PlaybackStatus.playing);

void _temporary(World w, Future<void> Function() press) {
  w.willInterrupt();
  w.press('試聽', press, wants: true, place: Duration.zero);
  w.run(second * 3);
}
