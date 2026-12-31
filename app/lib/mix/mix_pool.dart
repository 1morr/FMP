import 'dart:math';

import 'package:fmp/domain/track.dart';

/// 隨心聽只挑這麼長的歌（含兩端）；不知道長度的照挑。榜上有十幾秒的片段，也有好幾個
/// 小時的合輯。
const mixShortest = Duration(minutes: 1);
const mixLongest = Duration(minutes: 10);

/// 一批挑幾首。
const mixBatch = 20;

/// 後面剩這麼少就再補一批。
const mixLowWater = 5;

/// 佇列裡走過的只留最近這幾首，更早的在補歌時拿掉；使用者自己加的不拿。
const mixKeepPlayed = 50;

/// 最近聽的這幾首、這段時間內聽過的先不挑。
const mixAvoidLatest = 30;
const mixAvoidWithin = Duration(hours: 24);

/// 聽過的一首，與最近一次聽的時間。
typedef Heard = ({Track track, DateTime at});

/// 隨心聽可以挑的歌，和怎麼挑。只算手上有的，不問音源，也不知道佇列。
///
/// 一批一半是聽過的、一半是沒聽過的；沒聽過的一半來自榜、一半來自推薦歌單，各音源
/// 機會一樣。哪邊不夠由另一邊補。都不夠時才放寬：先是最近聽過的，最久沒聽的在前，一首
/// 都沒有時才把使用者按「換一首」跳掉的放回來。
class MixPool {
  MixPool({
    required List<Heard> heard,
    required Iterable<Track> charts,
    required Iterable<Track> playlists,
    required bool Function(Track track) allowed,
    required DateTime now,
  }) {
    // 榜或歌單現在說聽不到的，以前聽過也不挑。
    for (final track in charts.followedBy(playlists)) {
      if (track.access != null) _others.add(track.ref);
    }
    var latest = 0;
    for (final (:track, :at) in heard) {
      if (_all.containsKey(track.ref)) continue;
      final locked = _others.contains(track.ref);
      final recent =
          latest++ < mixAvoidLatest ||
          now.difference(at).abs() < mixAvoidWithin;
      if (locked || !_fits(track) || !allowed(track)) {
        _others.add(track.ref);
        continue;
      }
      _all[track.ref] = track;
      (recent ? _recent : _familiar).add(track);
    }
    void addNew(Iterable<Track> tracks, Map<String, List<Track>> bySource) {
      for (final track in tracks) {
        if (_others.contains(track.ref) || _all.containsKey(track.ref)) {
          continue;
        }
        if (!_fits(track) || !allowed(track)) continue;
        _all[track.ref] = track;
        (bySource[track.ref.pluginId] ??= []).add(track);
      }
    }

    addNew(charts, _charts);
    addNew(playlists, _playlists);
  }

  static bool _fits(Track track) => switch (track.duration) {
    null => true,
    final length => length >= mixShortest && length <= mixLongest,
  };

  final _all = <TrackRef, Track>{};

  /// 聽不到的，與聽過但不挑的（在榜上也不算沒聽過的）。
  final _others = <TrackRef>{};

  /// 新到舊。
  final _recent = <Track>[];
  final _familiar = <Track>[];
  final _charts = <String, List<Track>>{};
  final _playlists = <String, List<Track>>{};

  /// 一共有幾首可以挑。
  int get size => _all.length;

  /// 有沒有還沒聽過的推薦歌單的歌；[except] 不算。
  bool hasNewFromPlaylists(Set<TrackRef> except) =>
      _playlists.values.any((l) => l.any((t) => !except.contains(t.ref)));

  /// 後面至少要排著幾首，[skipped] 是使用者跳掉的。歌很少時少排一點，才輪得過來、不連播
  /// 同一首；只有一首時排它自己。
  int lowWater(Set<TrackRef> skipped) {
    final left = _all.keys.where((ref) => !skipped.contains(ref)).length;
    return min(mixLowWater + 1, max(1, left - 1));
  }

  /// 挑最多 [count] 首，不重複。[queued] 是還排著、與正在播的，不挑；[skipped] 是使用者
  /// 跳掉的，別的都沒有了才挑。一共只有一首時重播它。
  List<Track> pick(
    int count, {
    required Random random,
    Set<TrackRef> queued = const {},
    Set<TrackRef> skipped = const {},
  }) {
    if (count <= 0) return const [];
    final taken = {...queued, ...skipped};
    final picked = <Track>[];
    bool take(Track? track) {
      if (track == null) return false;
      taken.add(track.ref);
      picked.add(track);
      return true;
    }

    Track? one(List<Track> from) {
      final left = [
        for (final track in from)
          if (!taken.contains(track.ref)) track,
      ];
      return left.isEmpty ? null : left[random.nextInt(left.length)];
    }

    /// 先隨機挑一個音源，再從它的裡面挑；沒有了換下一個。
    Track? oneOf(Map<String, List<Track>> bySource) {
      for (final source in bySource.keys.toList()..shuffle(random)) {
        if (one(bySource[source]!) case final track?) return track;
      }
      return null;
    }

    // 單數時多的那首給誰是隨機的。
    var familiar = (count + random.nextInt(2)) ~/ 2;
    var fromChart = random.nextBool();
    while (picked.length < count) {
      if (familiar > 0) {
        familiar--;
        if (take(one(_familiar))) continue;
      }
      final (first, second) = fromChart
          ? (_charts, _playlists)
          : (_playlists, _charts);
      fromChart = !fromChart;
      if (take(oneOf(first) ?? oneOf(second) ?? one(_familiar))) continue;
      break;
    }
    picked.shuffle(random);
    for (final track in _recent.reversed) {
      if (picked.length >= count) break;
      if (!taken.contains(track.ref)) picked.add(track);
    }
    if (picked.isNotEmpty) return picked;
    final back = [
      for (final ref in skipped)
        if (!queued.contains(ref)) ?_all[ref],
    ];
    if (back.isNotEmpty) return back.take(count).toList();
    return size == 1 ? [_all.values.single] : const [];
  }
}
