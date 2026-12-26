import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/ui/common/cover.dart';
import 'package:material_ui/material_ui.dart';

/// OKLCH 的一個顏色：明度 [l]（0–1）、彩度 [c]、色相 [h]（度，0–360）。
@immutable
class Oklch {
  const Oklch(this.l, this.c, this.h);

  factory Oklch.fromColor(Color color) {
    double linear(double v) =>
        v <= .04045 ? v / 12.92 : math.pow((v + .055) / 1.055, 2.4).toDouble();
    double cbrt(double v) => math.pow(v, 1 / 3).toDouble();
    final r = linear(color.r), g = linear(color.g), b = linear(color.b);
    final l = cbrt(.4122214708 * r + .5363325363 * g + .0514459929 * b);
    final m = cbrt(.2119034982 * r + .6806995451 * g + .1073969566 * b);
    final s = cbrt(.0883024619 * r + .2817188376 * g + .6299787005 * b);
    final x = 1.9779984951 * l - 2.4285922050 * m + .4505937099 * s;
    final y = .0259040371 * l + .7827717662 * m - .8086757660 * s;
    final hue = math.atan2(y, x) * 180 / math.pi;
    return Oklch(
      .2104542553 * l + .7936177850 * m - .0040720468 * s,
      math.sqrt(x * x + y * y),
      hue < 0 ? hue + 360 : hue,
    );
  }

  final double l;
  final double c;
  final double h;

  /// 換回 sRGB；超出色域的色版直接截斷。
  Color toColor() {
    final x = c * math.cos(h * math.pi / 180);
    final y = c * math.sin(h * math.pi / 180);
    double cube(double v) => v * v * v;
    final long = cube(l + .3963377774 * x + .2158037573 * y);
    final medium = cube(l - .1055613458 * x - .0638541728 * y);
    final short = cube(l - .0894841775 * x - 1.2914855480 * y);
    double gamma(double v) {
      final n = v.clamp(0.0, 1.0);
      return n <= .0031308
          ? n * 12.92
          : 1.055 * math.pow(n, 1 / 2.4).toDouble() - .055;
    }

    return Color.from(
      alpha: 1,
      red: gamma(
        4.0767416621 * long - 3.3077115913 * medium + .2309699292 * short,
      ),
      green: gamma(
        -1.2684380046 * long + 2.6097574011 * medium - .3413193965 * short,
      ),
      blue: gamma(
        -.0041960863 * long - .7034186147 * medium + 1.7076147010 * short,
      ),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is Oklch && other.l == l && other.c == c && other.h == h;

  @override
  int get hashCode => Object.hash(l, c, h);

  @override
  String toString() => 'Oklch($l, $c, $h)';
}

/// 播放頁背景的四個顏色（根目錄 `DESIGN.md` 5.2）：[base] 鋪底，[blobs] 是
/// 三個柔邊色團。
@immutable
class AmbientColors {
  const AmbientColors(this.base, this.blobs);

  /// 封面最常見的四個顏色 [cover] 在 [brightness] 主題下的樣子：移開紫色、
  /// 不讓藍和紅疊在一起、夾住明度與彩度，字才讀得到。
  factory AmbientColors.of(List<Oklch> cover, Brightness brightness) {
    final colors = _apart([for (final color in cover) _awayFromPurple(color)]);
    final tinted = [
      for (final (i, color) in colors.indexed)
        (brightness == Brightness.dark ? _dark(color, i) : _light(color, i))
            .toColor(),
    ];
    return AmbientColors(tinted.first, tinted.sublist(1));
  }

  final Color base;
  final List<Color> blobs;

  /// 換曲、切深淺色時從 [a] 漸變到 [b]。
  static AmbientColors lerp(AmbientColors a, AmbientColors b, double t) =>
      AmbientColors(Color.lerp(a.base, b.base, t)!, [
        for (final (i, color) in a.blobs.indexed)
          Color.lerp(color, b.blobs[i], t)!,
      ]);

  @override
  bool operator ==(Object other) =>
      other is AmbientColors &&
      other.base == base &&
      listEquals(other.blobs, blobs);

  @override
  int get hashCode => Object.hash(base, Object.hashAll(blobs));

  @override
  String toString() => 'AmbientColors($base, $blobs)';
}

/// 紫與靛紫換成沉一點的藍，洋紅幾乎變中性。
Oklch _awayFromPurple(Oklch color) => switch (color.h) {
  >= 266 && < 300 => Oklch(color.l, color.c * .62, 252),
  >= 300 && < 345 => Oklch(color.l, color.c * .22, 252),
  _ => color,
};

/// 彩度低於這個就當中性色，和誰疊都不會變紫。
const _neutral = .015;

bool _isBlue(Oklch color) =>
    color.h > 215 && color.h < 275 && color.c > _neutral;

bool _isRed(Oklch color) =>
    (color.h > 335 || color.h < 58) && color.c > _neutral;

/// 藍和紅的色團疊起來會變紫：底是紅的時藍色收成中性灰；其他時候只要有藍，
/// 紅色團就改成琥珀色。
List<Oklch> _apart(List<Oklch> colors) {
  if (_isRed(colors.first)) {
    return [
      for (final color in colors)
        _isBlue(color) ? Oklch(color.l, 0, color.h) : color,
    ];
  }
  if (!colors.any(_isBlue)) return colors;
  return [
    for (final color in colors)
      _isRed(color) ? Oklch(color.l, color.c * .72, 66) : color,
  ];
}

/// 四個顏色各自的明度範圍；底色的範圍窄，字大多在它上面。
const _darkRange = [(.255, .34), (.22, .40), (.22, .36), (.22, .38)];
const _lightFrom = [.90, .86, .88, .88];

Oklch _dark(Oklch color, int i) {
  final (from, to) = _darkRange[i];
  final l = (color.l * .62).clamp(from, to);
  // 彩度跟著明度降，不然棕色會變成血色。
  final keep = color.l <= 0 ? 0.0 : math.min(1.0, l / color.l * 1.15);
  return Oklch(l, math.min(color.c * keep, .074), color.h);
}

Oklch _light(Oklch color, int i) => Oklch(
  (.82 + color.l * .12).clamp(_lightFrom[i], .96),
  math.min(color.c * .45, .042),
  color.h,
);

/// 取不到封面色時（沒有封面、載入失敗）：深淺不一的中性灰。
const neutralCover = [
  Oklch(.45, 0, 0),
  Oklch(.62, 0, 0),
  Oklch(.35, 0, 0),
  Oklch(.55, 0, 0),
];

/// 從封面的 RGBA 像素取最常見的四個顏色，最多的排最前。先把每個色版取前 4 位元
/// 分桶，再把相近的桶合成一群才比多寡：漸層的底會散在很多桶裡，不合起來就會輸給
/// 面積小但顏色均勻的。顏色不夠時（單色封面）用最多的那個調亮、調暗補上。透明的
/// 像素不算；一個像素都沒有時回 [neutralCover]。
List<Oklch> coverColorsFromRgba(Uint8List rgba) {
  final buckets = <int, _Pixels>{};
  for (var i = 0; i + 3 < rgba.length; i += 4) {
    if (rgba[i + 3] < 128) continue;
    final r = rgba[i], g = rgba[i + 1], b = rgba[i + 2];
    final key = (r >> 4) << 8 | (g >> 4) << 4 | (b >> 4);
    buckets.putIfAbsent(key, _Pixels.new).add(1, r, g, b);
  }
  if (buckets.isEmpty) return neutralCover;
  int most(_Pixels a, _Pixels b) => b.count.compareTo(a.count);
  final groups = <_Pixels>[];
  for (final bucket in buckets.values.toList()..sort(most)) {
    final color = bucket.average;
    final near = groups.where((g) => _distance(g.seed!, color) < _groupRadius);
    if (near.isEmpty) {
      groups.add(bucket..seed = color);
    } else {
      near.first.add(bucket.count, bucket.r, bucket.g, bucket.b);
    }
  }
  groups.sort(most);
  final colors = [
    for (final group in groups.take(4)) Oklch.fromColor(group.average),
  ];
  final base = colors.first;
  for (final shift in const [.18, -.12, .09].skip(colors.length - 1)) {
    colors.add(Oklch((base.l + shift).clamp(0, 1), base.c, base.h));
  }
  return colors;
}

/// 一群相近的像素：個數與各色版的總和。
class _Pixels {
  int count = 0, r = 0, g = 0, b = 0;

  /// 成群時那一桶的顏色；拿它量距離，群才不會愈併愈偏。
  Color? seed;

  void add(int count, int r, int g, int b) {
    this.count += count;
    this.r += r;
    this.g += g;
    this.b += b;
  }

  Color get average => Color.fromARGB(255, r ~/ count, g ~/ count, b ~/ count);
}

/// 離群的中心這麼近（RGB 的歐氏距離，0–441）就算同一個顏色。
const _groupRadius = 48.0;

double _distance(Color a, Color b) {
  final dr = (a.r - b.r) * 255, dg = (a.g - b.g) * 255, db = (a.b - b.b) * 255;
  return math.sqrt(dr * dr + dg * dg + db * db);
}

/// `url` 這張封面最常見的四個顏色；沒有封面或載入失敗時是
/// [neutralCover]。
/// 縮到 32 見方再取，夠分出主色。
final coverColorsProvider = FutureProvider.family<List<Oklch>, String?>((
  ref,
  url,
) async {
  if (url == null) return neutralCover;
  final provider = ResizeImage(
    ref.read(coverImageLoaderProvider)(url),
    width: _sampleSize,
    height: _sampleSize,
  );
  try {
    final image = await _load(provider);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    image.dispose();
    if (bytes == null) return neutralCover;
    return coverColorsFromRgba(bytes.buffer.asUint8List());
  } on Object {
    // 載入失敗（網路、格式）用中性灰，不當成錯誤。
    return neutralCover;
  }
});

const _sampleSize = 32;

/// 解出 [provider] 的圖（呼叫的人負責 dispose）。
Future<ui.Image> _load(ImageProvider provider) {
  final completer = Completer<ui.Image>();
  final stream = provider.resolve(ImageConfiguration.empty);
  late final ImageStreamListener listener;
  listener = ImageStreamListener(
    (info, _) {
      stream.removeListener(listener);
      completer.complete(info.image.clone());
      info.dispose();
    },
    onError: (error, stackTrace) {
      stream.removeListener(listener);
      completer.completeError(error, stackTrace);
    },
  );
  stream.addListener(listener);
  return completer.future;
}
