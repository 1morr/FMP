import 'dart:math' as math;

import 'package:fmp/domain/track.dart';

/// 哪一張榜：插件 id 加榜在那個插件裡的 id。
typedef ChartRef = ({String pluginId, String chartId});

/// 一份排行榜（`GLOSSARY.md`〈排行榜〉）：依名次的曲目，和抓到它的時間。
class Chart {
  const Chart({
    required this.tracks,
    required this.fetchedAt,
    this.outdated = false,
  });

  /// 依名次，第一個是第 1 名。
  final List<Track> tracks;

  final DateTime fetchedAt;

  /// 以前的版本存的：只有前 20 首，也不知道哪些聽不到。不管多新都該重抓。
  final bool outdated;
}

/// 「今日熱門」在佇列裡的身分；[source] 是首頁只看哪個音源，null 是全部。
class TodayHot {
  const TodayHot(this.source);

  final String? source;

  @override
  bool operator ==(Object other) => other is TodayHot && other.source == source;

  @override
  int get hashCode => Object.hash(TodayHot, source);
}

/// 「今日熱門」（決定 0170）：[lists] 輪流各取一首，混成一份，最多 [limit] 首。
/// 同一首只留第一次出現的，那一份這一輪改取它的下一首。
List<Track> mixedChart(Iterable<Iterable<Track>> lists, {int limit = 100}) {
  final left = [for (final tracks in lists) tracks.iterator];
  final mixed = <TrackRef, Track>{};
  while (left.isNotEmpty && mixed.length < limit) {
    left.removeWhere((tracks) {
      while (tracks.moveNext()) {
        if (mixed.containsKey(tracks.current.ref)) continue;
        mixed[tracks.current.ref] = tracks.current;
        return false;
      }
      return true;
    });
  }
  return mixed.values.take(math.max(0, limit)).toList();
}
