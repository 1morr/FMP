import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/data/settings_store.dart';

/// App 自己的音量（決定 0149）：滑桿在 [level]（0–1），[muted] 時沒有聲音、
/// 但記得原本的位置。
class Volume {
  const Volume(this.level, {this.muted = false});

  final double level;
  final bool muted;

  /// 滑桿該畫在哪裡、圖示看哪個大小：靜音是 0。
  double get shown => muted ? 0 : level;

  /// 波形要乘上的倍數（`AudioBackend.setVolume`）。滑桿的位置三次方，拉到一半
  /// 聽起來才像一半（mpv、VLC、PulseAudio 都是這條曲線）。之後的響度平衡乘在
  /// 這上面，不改它。
  double get gain => math.pow(shown, 3).toDouble();

  @override
  bool operator ==(Object other) =>
      other is Volume && other.level == level && other.muted == muted;

  @override
  int get hashCode => Object.hash(level, muted);

  @override
  String toString() => 'Volume($level${muted ? ', muted' : ''})';
}

final volumeProvider = NotifierProvider<VolumeSetting, Volume>(
  VolumeSetting.new,
);

/// 重開 App 還在。
class VolumeSetting extends SavedSetting<Volume> {
  static const _muted = 'muted ';

  /// 正在寫進資料庫；拖動時一直變，寫完再寫最後的那個，不一格寫一次。
  bool _writing = false;

  /// 最近一次的寫入。
  Future<void> _last = Future.value();

  /// 改過的都寫進資料庫了（寫不進去的不算）；App 結束前等它。
  Future<void> get idle => _last;

  @override
  String get key => 'playback.volume';

  @override
  Volume get fallback => const Volume(1);

  @override
  ({Volume value})? decode(String raw) {
    final muted = raw.startsWith(_muted);
    final level = double.tryParse(muted ? raw.substring(_muted.length) : raw);
    if (level == null || !(level > 0 && level <= 1)) return null;
    return (value: Volume(level, muted: muted));
  }

  @override
  String encode(Volume value) => '${value.muted ? _muted : ''}${value.level}';

  @override
  Future<void> set(Volume value) {
    if (value == state) return _last;
    state = value;
    // 正在寫的那一次會接著寫這個。
    return _writing ? _last : _last = _write();
  }

  Future<void> _write() async {
    _writing = true;
    try {
      Volume written;
      do {
        written = state;
        await save(written);
      } while (ref.mounted && state != written);
    } finally {
      _writing = false;
    }
  }

  /// 拉到 [level]。拉到底是靜音，還原時回到 [before]（開始拉的時候在哪裡；沒給
  /// 就是現在的位置）。
  Future<void> setLevel(double level, {double? before}) {
    final to = (level.clamp(0.0, 1.0) * 100).round() / 100;
    return set(
      to == 0 ? Volume(before ?? state.level, muted: true) : Volume(to),
    );
  }

  /// 大聲或小聲一點；靜音時大聲一點從 0 開始。
  Future<void> changeBy(double by) => setLevel(state.shown + by);

  Future<void> toggleMute() => set(Volume(state.level, muted: !state.muted));
}
