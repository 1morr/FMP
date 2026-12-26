import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/ui/common/cover.dart';
import 'package:fmp/ui/common/source_mark.dart';
import 'package:fmp/ui/player/player_controls.dart';
import 'package:fmp/ui/player/player_page.dart';
import 'package:fmp/app/icons/fmp_icons.dart';
import 'package:fmp/ui/queue/up_next.dart';
import 'package:fmp/ui/shell/shell_controls.dart';
import 'package:material_ui/material_ui.dart';
import 'package:fmp/ui/common/motion.dart';

/// 左右滑的畫面，依序排（決定 0139）；歌詞做好之前沒有那一頁。
enum PlayerPane { queue, cover }

/// 手機與平板直向的播放頁（`plPhone`、`plMid` 直向）：頂列與音源膠囊之間的
/// 那一塊在「佇列 ← 封面」之間左右滑，打開在封面；音源膠囊、進度、控制列與
/// 底部的頁面點點不動。封面不能左右滑切歌，換歌只靠控制列。往下拉收起。
/// 系統開「減少動態效果」時換畫面改成淡入淡出（`DESIGN.md`〈動態〉）。
class PlayerSwipe extends ConsumerStatefulWidget {
  const PlayerSwipe({
    super.key,
    required this.track,
    required this.tablet,
    required this.topBar,
    required this.onClose,
  });

  final Track track;

  /// 平板直向：手機的版面放進一條置中、最寬 560 的欄（`.pl-mp`）。
  final bool tablet;
  final PlayerTopButtons topBar;
  final VoidCallback onClose;

  @override
  ConsumerState<PlayerSwipe> createState() => _PlayerSwipeState();
}

class _PlayerSwipeState extends ConsumerState<PlayerSwipe> {
  /// 打開在封面；為了看佇列而打開時（[playerQueueRequestProvider]）在佇列。
  late final _opensOn = ref.read(playerQueueRequestProvider)
      ? PlayerPane.queue
      : PlayerPane.cover;
  late final _pages = PageController(initialPage: _opensOn.index);

  /// 減少動態效果時（沒有 [PageView]）目前的畫面。
  late PlayerPane _pane = _opensOn;

  /// 往下拉收起：手指拉了多遠；放開時回去或收起。
  double _pull = 0;
  bool _pulling = false;

  @override
  void initState() {
    super.initState();
    _pages;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(playerQueueRequestProvider.notifier).done();
    });
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _goTo(PlayerPane pane, {required bool reduce}) {
    if (reduce) {
      setState(() => _pane = pane);
      return;
    }
    _pages.animateToPage(
      pane.index,
      duration: FmpMotion.morph,
      curve: FmpMotion.morphCurve,
    );
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final width = media.size.width;
    final reduce = FmpMotion.reduced(context);
    // 已經開著時才要看佇列：換過去。
    ref.listen(playerQueueRequestProvider, (_, wanted) {
      if (!wanted) return;
      _goTo(PlayerPane.queue, reduce: reduce);
      ref.read(playerQueueRequestProvider.notifier).done();
    });
    const density = PlayerDensity(touch: true);
    final tablet = widget.tablet;
    // 平板：一條置中的欄，寬度上限 560（`.pl-mcol`）。
    final columnWidth = tablet ? math.min(560.0, width - 64) : width;
    final side = (width - columnWidth) / 2;
    final top = media.viewPadding.top;
    // 頁面點點下面留到畫面底邊。
    final bottom = 31.0 + media.viewPadding.bottom;
    final more = widget.topBar.more(context, ref);
    final topBar = SizedBox(
      height: 56,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: tablet ? side : 16),
        child: Row(
          children: [
            widget.topBar.collapse(context),
            const Spacer(),
            if (widget.topBar.keep(ref) case final keep?) ...[
              keep,
              const SizedBox(width: FmpSpace.s2),
            ],
            more,
          ],
        ),
      ),
    );
    Widget pane(PlayerPane which) => switch (which) {
      PlayerPane.queue => _QueuePane(
        track: widget.track,
        tablet: tablet,
        side: side,
      ),
      PlayerPane.cover => _CoverPane(
        track: widget.track,
        tablet: tablet,
        side: side,
      ),
    };
    final Widget panes;
    if (reduce) {
      panes = GestureDetector(
        behavior: HitTestBehavior.translucent,
        onHorizontalDragEnd: (details) {
          final v = details.primaryVelocity ?? 0;
          if (v > 200 && _pane == PlayerPane.cover) {
            _goTo(PlayerPane.queue, reduce: true);
          } else if (v < -200 && _pane == PlayerPane.queue) {
            _goTo(PlayerPane.cover, reduce: true);
          }
        },
        child: PreservedSwitcher(
          key: const Key('player-panes-fade'),
          child: KeyedSubtree(key: ValueKey(_pane), child: pane(_pane)),
        ),
      );
    } else {
      panes = PageView(
        key: const Key('player-pages'),
        controller: _pages,
        children: [for (final p in PlayerPane.values) pane(p)],
      );
    }
    final body = Column(
      children: [
        SizedBox(height: top),
        topBar,
        Expanded(child: panes),
        Padding(
          padding: EdgeInsets.only(left: tablet ? side : 26, right: side + 26),
          child: const Align(
            alignment: Alignment.centerLeft,
            child: SignatureCapsule(density: density),
          ),
        ),
        const SizedBox(height: 4),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: tablet ? side : 28),
          child: const PlayerProgress(density: density),
        ),
        const SizedBox(height: 8),
        // 控制列比上面的內容寬一點，圖示才和兩側對齊。
        Padding(
          padding: EdgeInsets.symmetric(horizontal: tablet ? side - 6 : 22),
          child: const PlayerControls(density: density),
        ),
        const SizedBox(height: 2),
        _PageDots(
          controller: reduce ? null : _pages,
          pane: _pane,
          onSelect: (p) => _goTo(p, reduce: reduce),
        ),
        SizedBox(height: bottom),
      ],
    );
    return GestureDetector(
      onVerticalDragStart: (_) => setState(() => _pulling = true),
      onVerticalDragUpdate: (details) =>
          setState(() => _pull = math.max(0, _pull + details.delta.dy)),
      onVerticalDragEnd: (details) {
        final close = _pull > 120 || (details.primaryVelocity ?? 0) > 800;
        setState(() {
          _pulling = false;
          if (!close) _pull = 0;
        });
        if (close) widget.onClose();
      },
      child: AnimatedContainer(
        duration: _pulling || reduce ? Duration.zero : FmpMotion.mid,
        curve: FmpMotion.outCurve,
        transform: Matrix4.translationValues(0, _pull, 0),
        child: body,
      ),
    );
  }
}

/// 封面那頁：封面在上面那塊的正中間，曲名與作者貼著音源膠囊。封面最大 360，
/// 矮的螢幕或曲名兩行時縮小。平板的封面與曲名合成一塊置中。
class _CoverPane extends StatelessWidget {
  const _CoverPane({
    required this.track,
    required this.tablet,
    required this.side,
  });

  final Track track;
  final bool tablet;
  final double side;

  @override
  Widget build(BuildContext context) {
    final title = PlayerTitle(track: track, touch: true);
    if (tablet) {
      return Padding(
        padding: EdgeInsets.symmetric(horizontal: side),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Flexible(
              child: Center(
                heightFactor: 1,
                child: PlayerCover(track: track, maxSize: PlayerCover.largest),
              ),
            ),
            const SizedBox(height: 26),
            title,
            const SizedBox(height: 2),
          ],
        ),
      );
    }
    final width = MediaQuery.sizeOf(context).width;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 8),
        Expanded(
          child: Center(
            child: PlayerCover(
              track: track,
              maxSize: math.min(PlayerCover.largest, width * .785),
            ),
          ),
        ),
        const SizedBox(height: 14),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 28),
          child: title,
        ),
        const SizedBox(height: 2),
      ],
    );
  }
}

/// 佇列那頁：上面是正在播的小卡（封面 48、曲名、音源符號與作者），下面是接下來
/// 的曲目。
class _QueuePane extends StatelessWidget {
  const _QueuePane({
    required this.track,
    required this.tablet,
    required this.side,
  });

  final Track track;
  final bool tablet;
  final double side;

  @override
  Widget build(BuildContext context) {
    final colors = context.fmpColors;
    final mini = Row(
      children: [
        Cover(url: track.coverUrl, size: 48, radius: 8, crossFade: true),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                track.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 17,
                  height: 22 / 17,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0,
                  color: colors.label,
                ),
              ),
              Row(
                children: [
                  SourceMarkIcon(pluginId: track.ref.pluginId, size: 15),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      track.author,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        height: 19 / 14,
                        letterSpacing: 0,
                        color: colors.label2,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: tablet ? side - 24 : 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 和頂列的圓鈕隔開，小卡才不會看起來跟它們是一組。
          const SizedBox(height: 16),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: mini,
          ),
          const SizedBox(height: 24),
          const Expanded(
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: FmpSpace.s3),
              child: UpNext(inset: FmpSpace.s3, bottom: FmpSpace.s3),
            ),
          ),
        ],
      ),
    );
  }
}

/// 最下面換頁的一排：佇列是圖示，封面是一個點，在那一頁時點拉長成 20 的膠囊、
/// 圖示變亮；滑動時跟著手指在兩頁之間變，點一個換頁時寬度用 spring 拉長（減少
/// 動態效果時 out 280、不彈跳）。不是玻璃。螢幕閱讀器讀「封面，第 2 頁，
/// 共 2 頁」。
class _PageDots extends StatefulWidget {
  const _PageDots({
    required this.controller,
    required this.pane,
    required this.onSelect,
  });

  /// 有 [PageView] 時跟著它的位置；減少動態效果時是 null，看 [pane]。
  final PageController? controller;
  final PlayerPane pane;
  final ValueChanged<PlayerPane> onSelect;

  @override
  State<_PageDots> createState() => _PageDotsState();
}

class _PageDotsState extends State<_PageDots>
    with SingleTickerProviderStateMixin {
  /// 點了點以後的換頁：寬度從 [_from] 照選取的動法動到 [_to]，這段時間不看
  /// 頁面的位置。
  late final _jump = AnimationController(
    vsync: this,
    value: 1,
    animationBehavior: AnimationBehavior.preserve,
  );
  Curve _curve = FmpMotion.springCurve;
  double _from = 0;
  double _to = 0;

  @override
  void dispose() {
    _jump.dispose();
    super.dispose();
  }

  double get _position {
    final controller = widget.controller;
    if (controller == null) return widget.pane.index.toDouble();
    return controller.hasClients && controller.position.haveDimensions
        ? controller.page ?? widget.pane.index.toDouble()
        : PlayerPane.cover.index.toDouble();
  }

  void _select(PlayerPane p) {
    final motion = FmpMotion.selection(context);
    _from = _jump.isAnimating ? _jumpPosition : _position;
    _to = p.index.toDouble();
    _curve = motion.curve;
    _jump
      ..duration = motion.duration
      ..forward(from: 0);
    widget.onSelect(p);
  }

  /// 換頁途中（還沒到的話）的位置，接著從這裡再動。
  double get _jumpPosition =>
      _from + (_to - _from) * _curve.transform(_jump.value).clamp(0.0, 1.0);

  /// 在 [position] 時 [p] 那個點有多「在」：1 是在這頁，0 是離它一頁以上。
  static double _onAt(double position, PlayerPane p) =>
      1 - (position - p.index).abs().clamp(0.0, 1.0);

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([_jump, ?widget.controller]),
      builder: (context, _) {
        if (!_jump.isAnimating) {
          final position = _position;
          return _dots(context, position.round(), (p) => _onAt(position, p));
        }
        // 每個點自己從原本的寬度動到目標寬度：spring 超過 1 時目標那個點拉得
        // 比 20 長一點再縮回來。
        final t = _curve.transform(_jump.value);
        return _dots(context, _to.round(), (p) {
          final from = _onAt(_from, p);
          return from + (_onAt(_to, p) - from) * t;
        });
      },
    );
  }

  /// [current] 是選取的那頁；[on] 是每個點有多「在」（spring 途中可以超過
  /// 0–1）。
  Widget _dots(
    BuildContext context,
    int current,
    double Function(PlayerPane p) on,
  ) {
    final t = context.t;
    final names = {
      PlayerPane.queue: t.player.pages.queue,
      PlayerPane.cover: t.player.pages.cover,
    };
    return SizedBox(
      height: 44,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final p in PlayerPane.values)
            _dot(
              context,
              p,
              on(p),
              label: t.player.pages.label(
                page: names[p]!,
                number: p.index + 1,
                total: PlayerPane.values.length,
              ),
              selected: current == p.index,
            ),
        ],
      ),
    );
  }

  Widget _dot(
    BuildContext context,
    PlayerPane p,
    double on, {
    required String label,
    required bool selected,
  }) {
    final colors = context.fmpColors;
    final color = Color.lerp(colors.label3, colors.label, on.clamp(0.0, 1.0))!;
    return ShellButton(
      key: Key('player-dot-${p.name}'),
      onTap: () => _select(p),
      label: label,
      selected: selected,
      focusRadius: 999,
      builder: (context, _) => SizedBox(
        width: 72,
        height: 44,
        child: Center(
          child: switch (p) {
            PlayerPane.queue => FmpIcon(FmpIcons.queue, size: 22, color: color),
            PlayerPane.cover => Container(
              width: 7 + 13 * on,
              height: 7,
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
          },
        ),
      ),
    );
  }
}
