import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/charts/charts.dart';
import 'package:fmp/domain/chart.dart';
import 'package:fmp/domain/played_list.dart';
import 'package:fmp/domain/playlist.dart';
import 'package:fmp/domain/remote_playlist.dart';
import 'package:fmp/library/list_plays.dart';
import 'package:fmp/library/playlists.dart';
import 'package:fmp/mix/mix.dart';
import 'package:fmp/platform/form_factor.dart';
import 'package:fmp/platform/interface_scale.dart';
import 'package:fmp/plugins/plugins.dart';
import 'package:fmp/remote_playlists/remote_playlists.dart';
import 'package:fmp/ui/common/cover_hero.dart';
import 'package:fmp/ui/common/motion.dart';
import 'package:fmp/ui/common/now_state.dart';
import 'package:fmp/ui/home/chart_play.dart';
import 'package:fmp/ui/home/mix_card.dart';
import 'package:fmp/ui/home/shortcut_grid.dart';
import 'package:fmp/ui/playlist/edit_playlist.dart';
import 'package:fmp/ui/playlist/play_playlist.dart';
import 'package:fmp/ui/playlist/playlist_routes.dart';

/// 捷徑的一格是哪一份；[id] 是它在佇列裡的身分。
sealed class Shortcut {
  const Shortcut();

  Object get id;
}

class TodayShortcut extends Shortcut {
  const TodayShortcut(this.id, this.coverUrl);

  @override
  final TodayHot id;
  final String? coverUrl;
}

class ChartShortcut extends Shortcut {
  const ChartShortcut(this.chart, this.coverUrl);

  final SourceChart chart;
  final String? coverUrl;

  @override
  ChartRef get id => chart.ref;
}

class PlaylistShortcut extends Shortcut {
  const PlaylistShortcut(this.playlist);

  final RemotePlaylist playlist;

  @override
  RemotePlaylistRef get id => playlist.ref;
}

/// 自己的歌單；名稱與封面是現在的，不是播的時候記下的。
class LocalShortcut extends Shortcut {
  const LocalShortcut(this.playlist);

  final LocalPlaylist playlist;

  @override
  LocalPlaylistRef get id => playlist.ref;
}

/// 首頁的捷徑（決定 0170）：第一格是「今日熱門」，再來是常播的（[played] 已經照次數
/// 排好），不夠 [ShortcutGrid.most] 格用榜和推薦歌單輪流補。
///
/// [charts] 與 [recommended] 只有現在看的那個音源（[source]，null 是全部）的。
/// 榜或音源的插件不在了、榜在這個地區不提供的不放。自己的歌單（[mine]）裡有那個音源的
/// 歌才放。
List<Shortcut> shortcutsOf({
  required String? source,
  required ChartsState charts,
  required List<RemotePlaylist> recommended,
  required List<PlayedList> played,
  required List<LocalPlaylist> mine,
  required bool Function(String pluginId) installed,
}) {
  final shortcuts = <Object, Shortcut>{};
  void add(Shortcut shortcut) {
    if (shortcuts.length < ShortcutGrid.most) {
      shortcuts.putIfAbsent(shortcut.id, () => shortcut);
    }
  }

  final today = charts.todayHot;
  if (today.isNotEmpty) {
    add(TodayShortcut(TodayHot(source), todayCoverOf(today)?.coverUrl));
  }
  for (final PlayedList(:list, :title, :coverUrl, :coverLargeUrl) in played) {
    switch (list) {
      case final ChartRef ref:
        if (charts.find(ref) case final chart? when !chart.notHere) {
          add(ChartShortcut(chart, chartCoverOf(chart)?.coverUrl ?? coverUrl));
        }
      case final LocalPlaylistRef ref:
        if (mine.where((p) => p.ref == ref).firstOrNull case final playlist?
            when playlist.trackCount > 0 &&
                (source == null || playlist.sources.contains(source))) {
          add(LocalShortcut(playlist));
        }
      case final RemotePlaylistRef ref:
        if (installed(ref.pluginId) &&
            (source == null || ref.pluginId == source)) {
          add(
            PlaylistShortcut(
              RemotePlaylist(
                ref: ref,
                title: title,
                coverUrl: coverUrl,
                coverLargeUrl: coverLargeUrl,
              ),
            ),
          );
        }
    }
  }
  final fetched = [
    for (final chart in charts.interleaved)
      if (chart.chart != null) chart,
  ];
  for (var i = 0; i < ShortcutGrid.most; i++) {
    if (fetched.elementAtOrNull(i) case final chart?) {
      add(ChartShortcut(chart, chartCoverOf(chart)?.coverUrl));
    }
    if (recommended.elementAtOrNull(i) case final playlist?) {
      add(PlaylistShortcut(playlist));
    }
  }
  return shortcuts.values.toList();
}

/// 首頁最上面：隨心聽的大卡與捷徑。寬的並排，內容寬 [_stackedTo] 以下與手機是大卡在上、
/// 捷徑在下；沒有歌可以挑時大卡不出現，捷徑佔滿。還在讀的先佔好位置，什麼都沒有時整塊
/// 不出現。
class HomeTop extends ConsumerStatefulWidget {
  const HomeTop({
    super.key,
    required this.source,
    required this.charts,
    required this.padding,
  });

  final String? source;

  /// 現在看的那個音源的榜。
  final ChartsState charts;
  final EdgeInsets padding;

  static const _stackedTo = 720.0;

  @override
  ConsumerState<HomeTop> createState() => _HomeTopState();
}

class _HomeTopState extends ConsumerState<HomeTop> {
  /// 首頁打開時的次數：看著首頁播一張時，格子不會在手底下換位置。音源說不在了的
  /// （[ListPlays.forget]）照樣拿掉。
  List<PlayedList>? _played;

  @override
  void initState() {
    super.initState();
    _showMix();
  }

  @override
  void didUpdateWidget(HomeTop old) {
    super.didUpdateWidget(old);
    if (old.source != widget.source) _showMix();
  }

  void _showMix() => ref.read(mixProvider.notifier).show(widget.source);

  @override
  Widget build(BuildContext context) {
    final now = ref.watch(listPlaysProvider);
    final kept = {for (final p in now ?? const <PlayedList>[]) p.list};
    final played = _played = now == null
        ? _played
        : [
            for (final p in _played ?? now)
              if (kept.contains(p.list)) p,
          ];
    final recommended = ref
        .watch(recommendationsProvider)
        .only(widget.source)
        .interleaved;
    final charts = widget.charts;
    final waiting =
        played == null ||
        charts.starting ||
        charts.charts.isNotEmpty &&
            charts.charts.every((c) => c.chart == null && c.loading);
    final shortcuts = waiting
        ? const <Shortcut>[]
        : shortcutsOf(
            source: widget.source,
            charts: charts,
            recommended: recommended,
            played: played,
            mine: ref.watch(playlistsProvider) ?? const [],
            installed: (id) => ref.watch(pluginManifestProvider(id)) != null,
          );
    final mix = ref.watch(mixCardProvider(widget.source));
    final hasMix = mix == null || mix.tracks.isNotEmpty;
    final hasShortcuts = waiting || shortcuts.isNotEmpty;
    if (!hasMix && !hasShortcuts) return const SizedBox.shrink();
    ShortcutGrid grid(({int columns, bool wide})? layout) => ShortcutGrid(
      layout: layout,
      tiles: [
        if (waiting)
          for (var i = 0; i < ShortcutGrid.most; i++)
            const PreservedSwitcher(child: _Waiting())
        else
          for (final shortcut in shortcuts)
            PreservedSwitcher(
              child: KeyedSubtree(
                key: ValueKey(shortcut.id),
                child: _tile(shortcut),
              ),
            ),
      ],
    );
    return Padding(
      padding: widget.padding,
      child: PreservedSwitcher(
        child: KeyedSubtree(
          key: ValueKey((hasMix, hasShortcuts)),
          child: hasMix
              ? _withMix(
                  MixCardView(source: widget.source, card: mix),
                  hasShortcuts ? grid : null,
                  few: !waiting && shortcuts.length < 4,
                )
              : grid(null),
        ),
      ),
    );
  }

  /// 大卡和捷徑怎麼排；[few] 是不到四格，並排時只排一欄。
  Widget _withMix(
    Widget card,
    Widget Function(({int columns, bool wide})? layout)? grid, {
    required bool few,
  }) {
    if (grid == null) return card;
    final phone = FormFactor.of(context).widthClass == WidthClass.narrow;
    return LayoutBuilder(
      builder: (context, box) {
        final width = box.maxWidth - InterfaceScale.slackOf(context);
        final stacked = phone || width <= HomeTop._stackedTo;
        final wide = ShortcutGrid.wideAt(width);
        // 兩種排法是同一個 Flex：按了播放、面板打開而變窄時，大卡還是同一個，鍵盤
        // 焦點才留得住。flex 0 就是照內容的高度。
        return Flex(
          direction: stacked ? Axis.vertical : Axis.horizontal,
          crossAxisAlignment: stacked
              ? CrossAxisAlignment.stretch
              : CrossAxisAlignment.start,
          spacing: FmpSpace.s4,
          children: [
            Expanded(flex: stacked ? 0 : (wide ? 100 : 104), child: card),
            Expanded(
              flex: stacked ? 0 : (wide ? 150 : 100),
              child: grid(
                stacked
                    ? null
                    : few
                    ? (columns: 1, wide: false)
                    : (columns: wide ? 3 : 2, wide: wide),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _tile(Shortcut shortcut) {
    final id = shortcut.id;
    final tag = ShortcutCoverTag(id);
    final (title, coverUrl) = switch (shortcut) {
      TodayShortcut(:final coverUrl) => (context.t.home.today, coverUrl),
      ChartShortcut(:final chart, :final coverUrl) => (
        fullChartTitleOf(context, chart),
        coverUrl,
      ),
      LocalShortcut(:final playlist) => (
        playlist.name,
        playlist.coverUrl ?? playlist.coverLargeUrl,
      ),
      PlaylistShortcut(:final playlist) => (
        playlist.title,
        playlist.coverUrl ?? playlist.coverLargeUrl,
      ),
    };
    return ShortcutTile(
      title: title,
      coverUrl: coverUrl,
      now: ref.watch(sourceStateProvider(id)),
      wrapCover: (cover) => CoverHero(tag: tag, child: cover),
      onOpen: () => switch (shortcut) {
        TodayShortcut() => openTodayHot(context),
        ChartShortcut(:final id) => openChart(context, id, coverTag: tag),
        LocalShortcut(:final id) => openLocalPlaylist(
          context,
          id,
          coverTag: tag,
        ),
        PlaylistShortcut(:final playlist) => openRemotePlaylist(
          context,
          playlist.ref,
          known: playlist,
          coverTag: tag,
        ),
      },
      onPlay: () => switch (shortcut) {
        TodayShortcut(:final id) => playOrPauseTodayHot(context, ref, id),
        ChartShortcut(:final chart) => playOrPauseChart(context, ref, chart),
        LocalShortcut(:final id) => playOrPauseLocal(ref, id),
        PlaylistShortcut(:final playlist) => playOrPausePlaylist(ref, playlist),
      },
    );
  }
}

/// 還不知道是哪一份時的灰格。
class _Waiting extends StatelessWidget {
  const _Waiting();

  @override
  Widget build(BuildContext context) => Container(
    height: ShortcutTile.heightOf(context),
    decoration: BoxDecoration(
      color: context.fmpColors.fill,
      borderRadius: BorderRadius.circular(ShortcutTile.radius),
    ),
  );
}
