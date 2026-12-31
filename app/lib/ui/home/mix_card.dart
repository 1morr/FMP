import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/icons/fmp_icons.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/mix/mix.dart';
import 'package:fmp/platform/form_factor.dart';
import 'package:fmp/ui/common/loading_ring.dart';
import 'package:fmp/ui/common/motion.dart';
import 'package:fmp/ui/common/now_state.dart';
import 'package:fmp/ui/common/source_mark.dart';
import 'package:fmp/ui/home/mix_cover_stack.dart';
import 'package:fmp/ui/playlist/playlist_header.dart';
import 'package:fmp/ui/shell/shell_controls.dart';
import 'package:material_ui/material_ui.dart';

/// 首頁最上面的「隨心聽」大卡（決定 0170）：看得到第一首，按播放就從它開始一直播，
/// 「換一首」換成下一首。底色取自第一首的封面。
class MixCardView extends ConsumerStatefulWidget {
  const MixCardView({super.key, required this.source, required this.card});

  /// 只挑哪個音源；null 是全部。
  final String? source;

  /// null 是還不知道有沒有歌：先畫一塊灰的佔位置。
  final MixCard? card;

  static const _phoneHeight = 212.0;
  static const _height = 228.0;

  @override
  ConsumerState<MixCardView> createState() => _MixCardViewState();
}

class _MixCardViewState extends ConsumerState<MixCardView> {
  /// 整疊換掉時加一：第一首換成原本沒排著的（切換音源、重新挑過）。
  var _stack = 0;

  /// 畫著的那張。切換音源、隨心聽剛結束時，下一張還在挑，先留著原來的，不閃一下灰底。
  late MixCard? _card = widget.card;

  @override
  void didUpdateWidget(MixCardView old) {
    super.didUpdateWidget(old);
    final next = widget.card;
    if (next == null) return;
    final now = next.tracks.firstOrNull;
    if (now != null &&
        (_card?.tracks ?? const []).every((t) => t.ref != now.ref)) {
      _stack++;
    }
    _card = next;
  }

  @override
  Widget build(BuildContext context) {
    final phone = FormFactor.of(context).widthClass == WidthClass.narrow;
    final size = _Size.of(context, phone: phone);
    final track = _card?.tracks.firstOrNull;
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: track == null ? null : context.t.home.mix.title,
      // 自己一組：播放鈕在卡片下面，不然鍵盤會先走到右邊的捷徑。
      child: FocusTraversalGroup(
        child: ClipRRect(
          borderRadius: BorderRadius.circular(phone ? 18 : 14),
          child: SizedBox(
            height: size.height,
            child: PreservedSwitcher(
              fit: StackFit.expand,
              child: track == null
                  ? ColoredBox(color: context.fmpColors.fill)
                  : KeyedSubtree(
                      key: const ValueKey('mix'),
                      child: PlaylistField(
                        coverUrl: track.coverUrl ?? track.coverLargeUrl,
                        duration: const Duration(milliseconds: 500),
                        child: _content(context, track, size, phone: phone),
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _content(
    BuildContext context,
    Track track,
    _Size size, {
    required bool phone,
  }) {
    final colors = context.fmpColors;
    final cover = phone ? 132.0 : 156.0;
    // 封面離右邊；左邊那張露出來的一截之外才是字。
    final right = phone ? 24.0 : 46.0;
    return Stack(
      children: [
        Positioned(
          right: right,
          top: (size.height - cover) / 2,
          width: cover,
          height: cover,
          child: PreservedSwitcher(
            fit: StackFit.expand,
            child: MixCoverStack(
              key: ValueKey(_stack),
              tracks: _card!.tracks,
              size: cover,
              shift: phone ? 20 : 34,
            ),
          ),
        ),
        Positioned(
          left: FmpSpace.s4,
          top: FmpSpace.s4,
          bottom: FmpSpace.s4,
          // 左邊那張轉過之後的左緣，再隔 12。
          right: (phone ? 172 : 231) + FmpSpace.s3,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                header: true,
                child: Text(
                  context.t.home.mix.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 26,
                    height: 32 / 26,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0,
                    color: colors.label,
                  ),
                ),
              ),
              SizedBox(height: _Size.titleGap(phone: phone)),
              PreservedSwitcher(
                alignment: Alignment.topLeft,
                child: _Song(
                  key: ValueKey(track.ref),
                  track: track,
                  lines: size.titleLines,
                  phone: phone,
                ),
              ),
            ],
          ),
        ),
        // 不受字的右邊界限制：卡片最窄時按鈕比字那一欄寬幾個像素。
        Positioned(
          left: FmpSpace.s4,
          bottom: FmpSpace.s4,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: FmpSpace.s3,
            children: [
              _PlayButton(source: widget.source),
              if (_card!.canSkip)
                PlaylistRoundButton(
                  icon: FmpIcons.refresh,
                  size: phone ? null : 40,
                  tooltip: context.t.home.mix.skip,
                  onTap: (_) =>
                      ref.read(mixProvider.notifier).skip(widget.source),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// 卡片多高、歌名幾行：高度固定，系統的字放得很大時歌名先退成一行，還放不下才長高。
class _Size {
  const _Size(this.height, this.titleLines);

  factory _Size.of(BuildContext context, {required bool phone}) {
    final scaler = MediaQuery.textScalerOf(context);
    double line(double font, double height) =>
        (scaler.scale(font) * height / font).ceilToDouble();
    double needed(int lines) =>
        2 * FmpSpace.s4 +
        line(26, 32) +
        titleGap(phone: phone) +
        lines * (phone ? line(15.5, 20) : line(13, 17)) +
        FmpSpace.half +
        (phone ? line(13, 17) : line(12, 16)) +
        FmpSpace.s2 +
        _PlayButton.size;
    final base = phone ? MixCardView._phoneHeight : MixCardView._height;
    return needed(2) <= base
        ? _Size(base, 2)
        : _Size(math.max(base, needed(1)), 1);
  }

  final double height;
  final int titleLines;

  static double titleGap({required bool phone}) =>
      phone ? FmpSpace.s2 : FmpSpace.s3;
}

/// 歌名與作者。
class _Song extends StatelessWidget {
  const _Song({
    super.key,
    required this.track,
    required this.lines,
    required this.phone,
  });

  final Track track;
  final int lines;
  final bool phone;

  @override
  Widget build(BuildContext context) {
    final colors = context.fmpColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      spacing: FmpSpace.half,
      children: [
        Tooltip(
          message: track.title,
          excludeFromSemantics: true,
          child: Text(
            track.title,
            maxLines: lines,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: phone ? 15.5 : 13,
              height: phone ? 20 / 15.5 : 17 / 13,
              fontWeight: FontWeight.w600,
              letterSpacing: 0,
              color: colors.label,
            ),
          ),
        ),
        Row(
          spacing: FmpSpace.s1,
          children: [
            SourceMarkIcon(pluginId: track.ref.pluginId, size: 13),
            Flexible(
              child: Text(
                track.author,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: phone ? 13 : 12,
                  height: phone ? 17 / 13 : 16 / 12,
                  letterSpacing: 0,
                  color: colors.label2,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// 反白的大播放鈕；要播、還沒出聲時外面一圈轉動的線。
class _PlayButton extends ConsumerStatefulWidget {
  const _PlayButton({required this.source});

  final String? source;

  static const size = 52.0;

  @override
  ConsumerState<_PlayButton> createState() => _PlayButtonState();
}

class _PlayButtonState extends ConsumerState<_PlayButton> {
  bool _pressed = false;

  void _press(bool pressed) => setState(() => _pressed = pressed);

  @override
  Widget build(BuildContext context) {
    final colors = context.fmpColors;
    final now = ref.watch(sourceStateProvider(Mix(widget.source)));
    // 還沒出聲時再按是暫停。
    final playing = now == NowState.playing || now == NowState.loading;
    final label = playing
        ? context.t.nowPlaying.pause
        : context.t.home.mix.play;
    return Listener(
      onPointerDown: (_) => _press(true),
      onPointerUp: (_) => _press(false),
      onPointerCancel: (_) => _press(false),
      child: ShellButton(
        onTap: () => ref.read(mixProvider.notifier).playOrPause(widget.source),
        tooltip: label,
        label: label,
        focusRadius: 999,
        builder: (context, hovered) => AnimatedScale(
          scale: _pressed
              ? FmpMotion.pressScale
              : hovered
              ? 1.06
              : 1,
          duration: FmpMotion.reduced(context) ? Duration.zero : FmpMotion.fast,
          curve: FmpMotion.springCurve,
          child: SizedBox.square(
            dimension: _PlayButton.size,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: colors.accentFill,
                shape: BoxShape.circle,
              ),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  FmpIcon(
                    playing ? FmpIcons.pause : FmpIcons.play,
                    size: 24,
                    color: colors.accentInk,
                  ),
                  if (now == NowState.loading)
                    LoadingRing(
                      size: _PlayButton.size - 4,
                      color: colors.accentInk,
                      stroke: 2.5,
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
