import 'package:fmp/core/errors/app_error.dart';
import 'package:fmp/domain/audio_stream.dart';
import 'package:fmp/domain/track.dart';

/// 向音源要串流，盡量少要：太頻繁帳號會被風控。同一首正在要的時候不再要
/// 一次，要過、知道有效期而且還沒快過期的直接用。只記在記憶體（architecture
/// 〈快取〉）。
///
/// 連不上時可能只是網路換過了：問的時候沒有網路，回來以後那條連線也不會自己接
/// 回去，要到逾時（15 秒）才知道。這時再問一次，一次 [resolve] 或 [renew] 最多一次。
/// 不提早問：還沒回答的時候，卡住的連線和慢的音源分不出來。
///
/// 每次都給新的物件：音訊後端以物件身分認串流，同一首再播一次要從頭開。
class StreamResolver {
  StreamResolver({required this._ask, required this._now});

  final Future<AudioStream> Function(Track track, {bool refused}) _ask;
  final DateTime Function() _now;

  /// 記得幾首，最近的在最後。
  static const kept = 32;

  final _known = <TrackRef, AudioStream>{};
  final _asking = <TrackRef, Future<AudioStream>>{};

  /// [track] 的串流。給了 [askAgain] 時，連不上就由它決定要不要再問一次；它
  /// 可以丟錯來換掉原本的錯誤。沒給時只有接到別人先問的那次才再問。
  Future<AudioStream> resolve(
    Track track, {
    Future<bool> Function()? askAgain,
  }) async => _usable(track)?.copy() ?? await _renew(track, askAgain);

  /// 記得的那條壞了或過期了：換一條新的。[refused] 是媒體伺服器拒絕了它的網址，
  /// 告訴插件；接到別人先問的那次時不另外問。
  Future<AudioStream> renew(Track track, {bool refused = false}) =>
      _renew(track, null, refused: refused);

  Future<AudioStream> _renew(
    Track track,
    Future<bool> Function()? askAgain, {
    bool refused = false,
  }) async {
    final id = track.ref;
    _known.remove(id);
    final joined = _asking.containsKey(id);
    try {
      return (await _askOrJoin(track, refused: refused)).copy();
    } on NetworkError {
      if (!(await askAgain?.call() ?? joined)) rethrow;
    }
    // 這段時間別人可能已經問到了。
    return (_usable(track) ?? await _askOrJoin(track, refused: refused)).copy();
  }

  /// 記得而且還能用的；沒有是 null。
  AudioStream? _usable(Track track) {
    final known = _known[track.ref];
    return known == null || known.expiresSoon(_now()) ? null : known;
  }

  Future<AudioStream> _askOrJoin(Track track, {required bool refused}) =>
      _asking[track.ref] ??= _askAndKeep(track, refused: refused);

  /// 正在要的那次不等了（沒有網路，連線要很久才逾時）：下一次重新要。
  void giveUpAsking(Track track) => _asking.remove(track.ref);

  Future<AudioStream> _askAndKeep(Track track, {required bool refused}) {
    final id = track.ref;
    late final Future<AudioStream> asking;
    return asking = () async {
      try {
        final stream = await _ask(track, refused: refused);
        // 被拒絕後換來的不留：它再被拒絕時，之後重播要從頭問起。
        if (stream.expiresAt != null && !stream.blockedIfRefused) {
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
