import 'dart:math' as math;

import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/icons/fmp_icons.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/platform/form_factor.dart';
import 'package:fmp/ui/common/empty_state.dart';
import 'package:fmp/ui/shell/shell_page.dart';
import 'package:material_ui/material_ui.dart';

/// 音樂庫：還沒有歌單功能，現在只有空的樣子（根目錄 `DESIGN.md` 第 12 節）。
/// 「建立歌單」要等票 064，按了沒有作用的按鈕不先放。
class LibraryPage extends StatelessWidget {
  const LibraryPage({super.key});

  @override
  Widget build(BuildContext context) {
    final touch = FormFactor.of(context).density == Density.touch;
    return ShellPage(
      title: context.t.shell.nav.library,
      empty: EmptyState(
        // `ShellPage` 的標題下面已經有 16。
        gap: touch ? 80 : 104,
        picture: const _BlankCovers(),
        title: context.t.shell.library.empty,
      ),
    );
  }
}

/// 三張疊起來的灰色卡片，代替還沒有的封面。
class _BlankCovers extends StatelessWidget {
  const _BlankCovers();

  static const _size = 128.0;
  static const _shift = 56.0;
  static const _tilt = 7 * math.pi / 180;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final front = dark ? const Color(0xFF26282A) : const Color(0xFFE9EBEB);
    final back = dark ? const Color(0xFF18191A) : const Color(0xFFF4F5F5);

    Widget card(String name, Color color, {Widget? child}) => DecoratedBox(
      key: Key('empty-library-$name'),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(12),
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
    Widget side(String name, double way) => Transform.translate(
      offset: Offset(way * _shift, 0),
      child: Transform.scale(
        scale: .82,
        child: Transform.rotate(angle: way * _tilt, child: card(name, back)),
      ),
    );

    return Stack(
      clipBehavior: Clip.none,
      children: [
        side('left', -1),
        side('right', 1),
        card(
          'front',
          front,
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
