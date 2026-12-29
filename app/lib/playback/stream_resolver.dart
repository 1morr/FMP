import 'package:fmp/core/errors/app_error.dart';
import 'package:fmp/domain/audio_stream.dart';
import 'package:fmp/domain/track.dart';

/// 向音源要串流，盡量少要：太頻繁帳號會被風控。同一首正在要的時候不再要
/// 一次，要過、知道有效期而且還沒快過期的直接用。只記在記憶體（architecture
/// 〈快取〉）。接到別人先問的那次而它連不上時，自己再問一次：那是更早的網路。
///
/// 每次都給新的物件：音訊後端以物件身分認串流，同一首再播一次要從頭開。
class StreamResolver {
  StreamResolver({required this._ask, required this._now});

  final Future<AudioStream> Function(Track track) _ask;
  final DateTime Function() _now;

  /// 記得幾首，最近的在最後。
  static const kept = 32;

  final _known = <TrackRef, AudioStream>{};
  final _asking = <TrackRef, Future<AudioStream>>{};

  /// [track] 的串流。
  Future<AudioStream> resolve(Track track) async {
    final known = _known[track.ref];
    if (known != null && !known.expiresSoon(_now())) return known.copy();
    return renew(track);
  }

  /// 記得的那條壞了或過期了：換一條新的。
  Future<AudioStream> renew(Track track) async {
    final id = track.ref;
    _known.remove(id);
    if (_asking[id] case final earlier?) {
      try {
        return (await earlier).copy();
      } on NetworkError {
        // 連不上的是先前那一次，那時可能沒有網路：現在要的再問一次。
      }
    }
    return (await (_asking[id] ??= _askAndKeep(track))).copy();
  }

  /// 正在要的那次不等了（沒有網路，連線要很久才逾時）：下一次重新要。
  void giveUpAsking(Track track) => _asking.remove(track.ref);

  Future<AudioStream> _askAndKeep(Track track) {
    final id = track.ref;
    late final Future<AudioStream> asking;
    return asking = () async {
      try {
        final stream = await _ask(track);
        if (stream.expiresAt != null) {
          _known[id] = stream;
          if (_known.length > kept) _known.remove(_known.keys.first);
        }
        return stream;
      } finally {
        // 先讓出一次：同步就丟錯時 [_asking] 還沒記下這一次。
        await null;
        if (identical(_asking[id], asking)) _asking.remove(id)?.ignore();
      }
    }();
  }
}
