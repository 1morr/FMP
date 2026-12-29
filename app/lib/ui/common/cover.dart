import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/platform/cover_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:fmp/ui/common/motion.dart';

/// 封面網址換成圖：預設是磁碟快取的 [coverImage]；測試與不聯網的實跑情境
/// 換成記憶體裡的圖。
final coverImageLoaderProvider = Provider<ImageProvider Function(String url)>(
  (_) => coverImage,
);

/// 封面（`.cover`）：圓角方塊，沒有封面、載入中或載入失敗時是 `--cell-2`
/// 的底；外緣一圈 0.5 的細線（`--cover-ring`）。圖載入後 out 160 淡入，已經在
/// 記憶體裡的直接出現（`DESIGN.md`〈狀態變化對照〉的圖片載入）。
class Cover extends ConsumerWidget {
  const Cover({
    super.key,
    required this.url,
    required this.size,
    required this.radius,
    this.crossFade = false,
    this.previewUrl,
  });

  final String? url;

  /// 同一首歌較小的那張封面。[url] 還沒載入時，它要是已經在記憶體裡（播放列正
  /// 畫著）就先墊著，不露出底色：視窗變寬、右側面板剛出現時大封面不會先灰一格。
  /// [url] 載入失敗時就用它；它也沒有或也失敗才是底色。
  final String? previewUrl;
  final double size;
  final double radius;

  /// 換成另一張封面時 out 280 交叉淡出（換歌時的迷你播放器、播放膠囊、
  /// 播放頁、右側面板）；減少動態效果時照樣。清單裡的列不用。
  final bool crossFade;

  static const imageFadeKey = Key('cover-image-fade');

  /// 解碼成固定幾種大小：照實際大小解碼的話，拖動視窗或面板時每一格都是
  /// 一張新的圖，會重新載入、閃一下。
  static int decodeSize(double pixels) =>
      _decodeSizes.firstWhere((s) => s >= pixels, orElse: () => 1080);
  static const _decodeSizes = [96, 160, 320, 480, 720, 1080];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.fmpColors;
    final load = ref.watch(coverImageLoaderProvider);
    final pixels = decodeSize(size * MediaQuery.devicePixelRatioOf(context));
    return SizedBox.square(
      dimension: size,
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(radius),
          border: Border.all(color: colors.coverRing, width: .5),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(radius),
          child: ColoredBox(
            color: colors.cell2,
            child: crossFade
                ? _CrossFadeCover(
                    url: url,
                    fallbackUrl: previewUrl,
                    provider: (url) => _provider(load, url, pixels),
                    image: (url) => _image(load, pixels, url: url),
                  )
                : _image(load, pixels, url: url),
          ),
        ),
      ),
    );
  }

  ImageProvider _provider(
    ImageProvider Function(String url) load,
    String url,
    int pixels,
  ) => ResizeImage(
    load(url),
    width: pixels,
    height: pixels,
    policy: ResizeImagePolicy.fit,
  );

  /// [previewUrl] 已經解碼在記憶體裡的那張，挑最大的；沒有就是 null。
  ImageProvider? _preview(
    ImageProvider Function(String url) load,
    BuildContext context,
  ) {
    final url = previewUrl;
    if (url == null) return null;
    for (final pixels in _decodeSizes.reversed) {
      final provider = _provider(load, url, pixels);
      if (_decoded(provider, context)) return provider;
    }
    return null;
  }

  Widget? _image(
    ImageProvider Function(String url) load,
    int pixels, {
    required String? url,
  }) => switch (url) {
    null => null,
    final url => Image(
      image: _provider(load, url, pixels),
      fit: BoxFit.cover,
      width: size,
      height: size,
      // 換解碼大小時先留著原本那張；換歌由 [_CrossFadeCover] 管。
      gaplessPlayback: true,
      excludeFromSemantics: true,
      frameBuilder: (context, child, frame, synchronous) => synchronous
          ? child
          : Stack(
              fit: StackFit.expand,
              children: [
                if (url == this.url)
                  if (_preview(load, context) case final preview?)
                    Image(
                      image: preview,
                      fit: BoxFit.cover,
                      excludeFromSemantics: true,
                    ),
                _FadeInOnce(url: url, ready: frame != null, child: child),
              ],
            ),
      // 有 errorBuilder 時失敗不報成 Flutter 錯誤。
      errorBuilder: (context, _, _) => url == this.url
          ? _small(load, context, pixels)
          : const SizedBox.expand(),
    ),
  };

  /// [url] 載入失敗時畫的 [previewUrl]；它也沒有時留著底色。
  Widget _small(
    ImageProvider Function(String url) load,
    BuildContext context,
    int pixels,
  ) => switch (previewUrl) {
    null => const SizedBox.expand(),
    final small => Image(
      image: _preview(load, context) ?? _provider(load, small, pixels),
      fit: BoxFit.cover,
      width: size,
      height: size,
      gaplessPlayback: true,
      excludeFromSemantics: true,
      frameBuilder: (_, child, frame, synchronous) => synchronous
          ? child
          : _FadeInOnce(url: small, ready: frame != null, child: child),
      errorBuilder: (_, _, _) => const SizedBox.expand(),
    ),
  };
}

/// [provider] 已經解碼在記憶體裡（key 是同步拿到的），畫它不用等。
bool _decoded(ImageProvider provider, BuildContext context) {
  var decoded = false;
  provider.obtainKey(createLocalImageConfiguration(context)).then((key) {
    decoded = PaintingBinding.instance.imageCache.statusForKey(key).keepAlive;
  });
  return decoded;
}

/// 同一張封面只在第一次出現時淡入；之後換解碼大小不再淡。
class _FadeInOnce extends StatefulWidget {
  const _FadeInOnce({
    required this.url,
    required this.ready,
    required this.child,
  });
  final String url;
  final bool ready;
  final Widget child;
  @override
  State<_FadeInOnce> createState() => _FadeInOnceState();
}

class _FadeInOnceState extends State<_FadeInOnce> {
  late bool _shown = widget.ready;
  @override
  void didUpdateWidget(_FadeInOnce old) {
    super.didUpdateWidget(old);
    _shown = widget.ready || (_shown && old.url == widget.url);
  }

  @override
  Widget build(BuildContext context) => PreservedFade(
    key: Cover.imageFadeKey,
    opacity: _shown ? 1 : 0,
    duration: FmpMotion.fast,
    child: widget.child,
  );
}

/// 換歌時的封面：新封面解碼出第一個 frame 才 out 280 交叉淡出（之前舊封面
/// 完整留著，不先淡到底色）；已經在記憶體裡的直接換；新封面載入失敗就換成
/// [fallbackUrl]，連它也沒有才淡到底色。減少動態效果時照樣。
class _CrossFadeCover extends StatefulWidget {
  const _CrossFadeCover({
    required this.url,
    required this.fallbackUrl,
    required this.provider,
    required this.image,
  });

  final String? url;

  /// 同一首歌較小的那張（[Cover.previewUrl]）。
  final String? fallbackUrl;
  final ImageProvider Function(String url) provider;
  final Widget? Function(String? url) image;

  @override
  State<_CrossFadeCover> createState() => _CrossFadeCoverState();
}

class _CrossFadeCoverState extends State<_CrossFadeCover> {
  /// 畫面上的那張；等新的那張的第一個 frame 時還是舊的。
  late String? _shown = widget.url;

  /// 每換一次網址加一；等到的結果不是最新那次的就丟掉。
  int _generation = 0;

  @override
  void didUpdateWidget(_CrossFadeCover old) {
    super.didUpdateWidget(old);
    if (widget.url != old.url) _wait(widget.url);
  }

  void _wait(String? url) {
    final generation = ++_generation;
    if (url == null) {
      _shown = null;
      return;
    }
    final provider = widget.provider(url);
    // 已經解碼在記憶體裡：直接換，接下來的 build 就畫它。
    if (_decoded(provider, context)) {
      _shown = url;
      return;
    }
    _load(url, widget.fallbackUrl).then((loaded) {
      if (!mounted || generation != _generation) return;
      setState(() => _shown = loaded);
    });
  }

  /// 載入 [url]，失敗就載入 [fallback]；回傳載好的那張，都失敗是 null。
  Future<String?> _load(String url, String? fallback) async {
    for (final candidate in [url, ?fallback]) {
      if (!mounted) return null;
      var failed = false;
      await precacheImage(
        widget.provider(candidate),
        context,
        onError: (_, _) => failed = true,
      );
      if (!failed) return candidate;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) => PreservedSwitcher(
    key: const Key('cover-cross-fade'),
    fit: StackFit.expand,
    child: KeyedSubtree(
      key: ValueKey(_shown),
      child: widget.image(_shown) ?? const SizedBox.expand(),
    ),
  );
}
