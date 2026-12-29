import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/icons/fmp_icons.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/platform/form_factor.dart';
import 'package:fmp/playback/play_history.dart';
import 'package:fmp/ui/common/cover.dart';
import 'package:fmp/ui/common/empty_state.dart';
import 'package:fmp/ui/common/motion.dart';
import 'package:fmp/ui/shell/shell_page.dart';
import 'package:material_ui/material_ui.dart';

/// 音樂庫：還沒有歌單功能，現在只有空的樣子（根目錄 `DESIGN.md` 第 12 節）。
/// 「建立歌單」要等票 064，按了沒有作用的按鈕不先放。
class LibraryPage extends ConsumerWidget {
  const LibraryPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final recent = ref.watch(playHistoryProvider);
    final touch = FormFactor.of(context).density == Density.touch;
    return ShellPage(
      title: context.t.shell.nav.library,
      empty: EmptyState(
        // `ShellPage` 的標題下面已經有 16。
        gap: touch ? 80 : 104,
        // 疊起來的是最近聽的三張封面；聽過的不到三首時是灰色的卡片。
        picture: PreservedSwitcher(
          child: recent.length < 3
              ? const _StackedCards()
              : _StackedCards(
                  key: const ValueKey('covers'),
                  tracks: recent.take(3).toList(),
                ),
        ),
        title: context.t.shell.library.empty,
      ),
    );
  }
}

/// 三張疊起來的卡片：[tracks] 的封面，最近聽的在中間、再來左邊、右邊；沒給時是
/// 灰色的，中間放音樂庫圖示。
class _StackedCards extends StatelessWidget {
  const _StackedCards({super.key, this.tracks});

  final List<Track>? tracks;

  static const _size = 128.0;
  static const _radius = 12.0;
  static const _shift = 56.0;
  static const _tilt = 7 * math.pi / 180;

  /// 兩側的封面壓暗到 62%。
  static const _shade = Color(0x61000000);

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final front = dark ? const Color(0xFF26282A) : const Color(0xFFE9EBEB);
    final back = dark ? const Color(0xFF18191A) : const Color(0xFFF4F5F5);
    final tracks = this.tracks;

    Widget card(String name, {Color? color, Widget? child}) => DecoratedBox(
      key: Key('empty-library-$name'),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(_radius),
        boxShadow: [
          BoxShadow(
            color: Color.fromRGBO(0, 0, 0, dark ? .35 : .10),
            offset: const Offset(0, 10),
            blurRadius: 28,
          ),
        ],
      ),
      child: SizedBox.square(dimension: _size, child: child),
    );
    Widget cover(Track track) => ExcludeSemantics(
      child: Cover(
        url: track.largestCoverUrl,
        previewUrl: track.coverUrl,
        size: _size,
        radius: _radius,
        crossFade: true,
      ),
    );
    Widget side(String name, double way, int index) => Transform.translate(
      offset: Offset(way * _shift, 0),
      child: Transform.scale(
        scale: .82,
        child: Transform.rotate(
          angle: way * _tilt,
          child: tracks == null
              ? card(name, color: back)
              : card(
                  name,
                  child: DecoratedBox(
                    position: DecorationPosition.foreground,
                    decoration: BoxDecoration(
                      color: _shade,
                      borderRadius: BorderRadius.circular(_radius),
                    ),
                    child: cover(tracks[index]),
                  ),
                ),
        ),
      ),
    );

    return Stack(
      clipBehavior: Clip.none,
      children: [
        side('left', -1, 1),
        side('right', 1, 2),
        if (tracks != null)
          card('front', child: cover(tracks[0]))
        else
          card(
            'front',
            color: front,
            child: Center(
              child: FmpIcon(
                FmpIcons.library,
                size: 44,
                strokeWidth: 1.6,
                color: context.fmpColors.label2,
              ),
            ),
          ),
      ],
    );
  }
}
