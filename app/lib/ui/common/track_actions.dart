import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/app/glass/glass.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/icons/fmp_icons.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/core/errors/app_error.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/platform/form_factor.dart';
import 'package:fmp/platform/web_links.dart';
import 'package:fmp/platform/window_chrome.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/plugins/plugins.dart';
import 'package:fmp/search/parts.dart';
import 'package:fmp/ui/common/cover.dart';
import 'package:fmp/ui/common/glass_menu.dart';
import 'package:fmp/ui/common/source_mark.dart';
import 'package:fmp/ui/playlist/playlist_picker.dart';
import 'package:fmp/ui/toast/toast.dart';
import 'package:fmp/ui/track_info/track_info.dart';
import 'package:material_ui/material_ui.dart';
import 'package:fmp/ui/common/motion.dart';

/// 一首曲目的「更多」能做的事（`docs/design/search.html`〈更多與多選〉）。
/// 還沒有的功能（匹配歌詞）不出現。
enum TrackAction {
  play,
  playNext,
  addToQueue,

  /// 挑一張自己的歌單（[PlaylistPicker]）。
  addToPlaylist,

  /// 手機的歌單頁：開始選好幾首。
  select,

  /// 打開曲目資訊（播放頁的 ⋮）。
  trackInfo,
  copyLink,
  openInBrowser,

  /// 把佇列裡正在播的那首移掉（右側面板與播放頁的 ⋮）。
  removeFromQueue,

  /// 從正在看的歌單移掉。
  removeFromPlaylist,
}

/// [track] 的動作：曲目有網址才有複製連結與在瀏覽器開啟（ADR 0039）。
List<TrackAction> trackActionsFor(Track track) => [
  TrackAction.play,
  TrackAction.playNext,
  TrackAction.addToQueue,
  TrackAction.addToPlaylist,
  if (track.url != null) ...[TrackAction.copyLink, TrackAction.openInBrowser],
];

/// 打開 [tracks] 的「更多」，選了就做；多首時（照畫面由上到下）標頭寫選了幾首，只有
/// 佇列的兩個動作與加入歌單，沒有歌時什麼都不做。手機（窄、觸控）從底部升起 sheet，
/// 平板是從按鈕長出的選單，桌面是右鍵選單（設計稿〈待確認〉20、31）。[at]
/// 是選單的錨點（全域座標）。多 P 影片的摘要寫明動作套用到全部分 P。
/// [actions] 換掉預設的那幾項（[trackActionsFor]），例如播放頁不放佇列的
/// 動作。[queueEntryId] 是 [TrackAction.removeFromQueue] 要移掉的那個位置。在自己的
/// 歌單裡給 [onRemove]，多一項「從歌單移除」；[onSelect] 是手機的「選取」。
Future<void> showTrackActions(
  BuildContext context,
  WidgetRef ref,
  List<Track> tracks, {
  required Offset at,
  List<TrackAction>? actions,
  int? queueEntryId,
  VoidCallback? onRemove,
  VoidCallback? onSelect,
}) async {
  if (tracks.isEmpty) return;
  final form = FormFactor.of(context);
  final phone =
      form.widthClass == WidthClass.narrow && form.density == Density.touch;
  // 選單開著時畫面可能換掉（例如新的搜尋），先拿好要用的東西。
  final run = trackActionRunner(context, ref, queueEntryId: queueEntryId);
  if (tracks.length > 1) {
    final chosen = await showGlassMenu<TrackAction>(
      context: context,
      at: at,
      header: SelectionSummary(count: tracks.length),
      entries: _menuEntries(
        context,
        [
          TrackAction.playNext,
          TrackAction.addToQueue,
          TrackAction.addToPlaylist,
          if (onRemove != null) TrackAction.removeFromPlaylist,
        ],
        tracks,
        pointer: form.density == Density.pointer,
      ),
    );
    if (chosen == TrackAction.removeFromPlaylist) return onRemove!();
    if (chosen != null) await run(chosen, tracks);
    return;
  }
  final track = tracks.single;
  actions = [
    ...actions ?? trackActionsFor(track),
    if (onSelect != null) TrackAction.select,
    if (onRemove != null) TrackAction.removeFromPlaylist,
  ];
  final note =
      hasParts(track, ref.read(pluginManifestProvider(track.ref.pluginId)))
      ? context.t.search.parts.appliesToAll(count: track.partCount!)
      : null;
  final TrackAction? chosen;
  if (phone) {
    chosen = await _showSheet(context, track, actions, note);
  } else {
    chosen = await showGlassMenu<TrackAction>(
      context: context,
      at: at,
      header: TrackSummary(
        track: track,
        touch: form.density == Density.touch,
        note: note,
      ),
      entries: _menuEntries(
        context,
        actions,
        tracks,
        pointer: form.density == Density.pointer,
      ),
    );
  }
  switch (chosen) {
    case null:
      break;
    case TrackAction.removeFromPlaylist:
      onRemove!();
    case TrackAction.select:
      onSelect!();
    default:
      await run(chosen, [track]);
  }
}

/// 點一首歌（決定 0141），每一頁都走這裡：是目前這首就暫停或繼續，不然就播。
/// [play] 是怎麼播；null 是臨時播放（多 P 影片整組播）。
Future<void> tapTrack(
  BuildContext context,
  WidgetRef ref,
  Track track, {
  Future<void> Function()? play,
}) {
  if (ref.read(playbackProvider)?.track.ref == track.ref) {
    return ref.read(playbackProvider.notifier).playPause();
  }
  if (play != null) return play();
  return trackActionRunner(context, ref)(TrackAction.play, [track]);
}

/// 目前這首的「更多」（右側面板、播放頁）：曲目資訊，曲目有網址時加複製連結
/// 與在瀏覽器開啟，最後是從佇列移除；臨時播放的不在佇列裡，沒有這一項。從 [button] 的右下角長出來。
Future<void> showCurrentTrackMenu(
  BuildContext button,
  WidgetRef ref,
  Track track,
) {
  final box = button.findRenderObject()! as RenderBox;
  final entry = ref.read(temporaryPlayProvider) == null
      ? ref.read(queueProvider).current
      : null;
  return showTrackActions(
    button,
    ref,
    [track],
    at: box.localToGlobal(box.size.bottomRight(Offset.zero)),
    actions: [
      TrackAction.trackInfo,
      TrackAction.addToPlaylist,
      if (track.url != null) ...[
        TrackAction.copyLink,
        TrackAction.openInBrowser,
      ],
      if (entry != null) TrackAction.removeFromQueue,
    ],
    queueEntryId: entry?.id,
  );
}

/// 對選到的歌做一件事（[run]），做了就 [clear] 選取。「加入歌單」要再挑一張，取消時
/// 選取還在；其他的按了就清掉。
Future<void> runOnSelection(
  TrackAction action,
  Future<bool> Function() run, {
  required VoidCallback clear,
}) async {
  final picks = action == TrackAction.addToPlaylist;
  if (!picks) clear();
  if (await run() && picks) clear();
}

/// 做 [action]，回傳做了沒有。多選時 [tracks] 依畫面上的順序。
typedef TrackActionRunner = Future<bool> Function(
  TrackAction action,
  List<Track> tracks,
);

/// 綁好 [ref] 的 [TrackActionRunner]：選單與多選的動作列都用它。多 P 影片
/// 先列出分 P：播放是整組臨時播放，佇列的動作拆成每個分 P。列不出來就提示
/// 原因：播放退回只播這首（它就是第一個分 P），佇列的動作不做。加入歌單也拆成分 P。
/// [from] 是按下的那顆按鈕（全域座標），「加入歌單」從它上面長出來。
TrackActionRunner trackActionRunner(
  BuildContext context,
  WidgetRef ref, {
  int? queueEntryId,
  Rect? from,
}) {
  final t = context.t;
  final container = ProviderScope.containerOf(context, listen: false);
  final queue = ref.read(queueProvider.notifier);
  final toasts = ref.read(toastProvider.notifier);
  final links = ref.read(webLinksProvider);
  // 選單收起時按下它的那一列可能已經不在了。
  final root = Navigator.of(context, rootNavigator: true);

  final expand = partsExpander(context, container);

  return (action, tracks) async {
    switch (action) {
      case TrackAction.play:
        final group = await expand([tracks.first]) ?? [tracks.first];
        if (group.length == 1) {
          await queue.playTemporarily(group.single);
        } else {
          await queue.playGroupTemporarily(group);
        }
      case TrackAction.playNext:
        final all = await expand(tracks);
        if (all == null) return false;
        await queue.playNext(all);
      case TrackAction.addToQueue:
        final all = await expand(tracks);
        if (all == null) return false;
        await queue.add(all);
      case TrackAction.addToPlaylist:
        return root.mounted &&
            await showPlaylistPicker(
              root.context,
              container,
              tracks,
              from: from,
              expand: expand,
            );
      case TrackAction.select || TrackAction.removeFromPlaylist:
        // 由打開選單的那一頁做（[showTrackActions]）。
        return false;
      case TrackAction.trackInfo:
        if (context.mounted) await showTrackInfo(context, tracks.first);
      case TrackAction.copyLink:
        await Clipboard.setData(ClipboardData(text: tracks.first.url!));
        toasts.show(
          ToastMessage(t.search.actions.linkCopied, icon: FmpIcons.check),
        );
      case TrackAction.removeFromQueue:
        await queue.removeEntry(queueEntryId!);
      case TrackAction.openInBrowser:
        if (!await links.open(Uri.parse(tracks.first.url!))) {
          toasts.show(ToastMessage(t.search.actions.openFailed));
          return false;
        }
    }
    return true;
  };
}

/// 選單裡「加入歌單」旁邊展開的那一塊。窄的視窗放不下，是 null：點了改從底部升起
/// （[showPlaylistPicker]）。
GlassSubmenu? playlistSubmenu(BuildContext context, List<Track> tracks) {
  if (FormFactor.of(context).widthClass == WidthClass.narrow) return null;
  final container = ProviderScope.containerOf(context, listen: false);
  final run = partsExpander(context, container);
  return playlistPickerPanel(container, tracks, expand: run);
}

/// 多 P 影片換成它的全部分 P，其他照原樣、順序不變；列不出來就提示原因、回 null。
Future<List<Track>?> Function(List<Track> tracks) partsExpander(
  BuildContext context,
  ProviderContainer container,
) {
  final t = context.t;
  return (tracks) async {
    final all = <Track>[];
    for (final track in tracks) {
      final manifest = container.read(
        pluginManifestProvider(track.ref.pluginId),
      );
      if (!hasParts(track, manifest)) {
        all.add(track);
        continue;
      }
      try {
        all.addAll(await readParts(container, track));
      } on AppError catch (error) {
        container
            .read(toastProvider.notifier)
            .show(partsFailedToast(t, track, error, manifest?.name ?? ''));
        return null;
      }
    }
    return all;
  };
}

String _label(Translations t, TrackAction action) => switch (action) {
  TrackAction.play => t.search.actions.play,
  TrackAction.playNext => t.queue.actions.playNext,
  TrackAction.addToQueue => t.queue.actions.addToQueue,
  TrackAction.addToPlaylist => t.playlist.addTo.title,
  TrackAction.select => t.playlist.select,
  TrackAction.removeFromPlaylist => t.playlist.remove,
  TrackAction.trackInfo => t.trackInfo.title,
  TrackAction.copyLink => t.search.actions.copyLink,
  TrackAction.openInBrowser => t.search.actions.openInBrowser,
  TrackAction.removeFromQueue => t.queue.remove,
};

FmpIcons _icon(TrackAction action) => switch (action) {
  TrackAction.play => FmpIcons.play,
  TrackAction.playNext => FmpIcons.nextUp,
  TrackAction.addToQueue => FmpIcons.queue,
  TrackAction.addToPlaylist => FmpIcons.plus,
  TrackAction.select => FmpIcons.select,
  TrackAction.removeFromPlaylist => FmpIcons.trash,
  TrackAction.trackInfo => FmpIcons.info,
  TrackAction.copyLink => FmpIcons.link,
  TrackAction.openInBrowser => FmpIcons.external,
  TrackAction.removeFromQueue => FmpIcons.close,
};

/// 選單的項目：佇列的動作在上，連結的兩項隔一條細線放在下面（擁有者
/// 2026-11-19 同意三種寬度都放）。桌面的「播放」帶 ↩ 提示。
List<GlassMenuEntry<TrackAction>> _menuEntries(
  BuildContext context,
  List<TrackAction> actions,
  List<Track> tracks, {
  required bool pointer,
}) {
  final t = context.t;
  GlassMenuItem<TrackAction> item(TrackAction a) => GlassMenuItem(
    value: a,
    label: a == TrackAction.removeFromPlaylist && tracks.length > 1
        ? t.playlist.removeCount(count: tracks.length)
        : _label(t, a),
    icon: _icon(a),
    submenu: a == TrackAction.addToPlaylist
        ? playlistSubmenu(context, tracks)
        : null,
    shortcut: pointer && a == TrackAction.play
        ? WindowChrome.enterKeyLabel
        : null,
    destructive: _destructive(a),
  );
  final (:main, :links, :last) = _grouped(actions);
  return [
    for (final a in main) item(a),
    for (final group in [links, last])
      if (group.isNotEmpty) ...[
        const GlassMenuDivider(),
        for (final a in group) item(a),
      ],
  ];
}

bool _destructive(TrackAction action) =>
    action == TrackAction.removeFromQueue ||
    action == TrackAction.removeFromPlaylist;

/// 中間隔線的三組：主要的、連結的兩項、從佇列或歌單移除。
({List<TrackAction> main, List<TrackAction> links, List<TrackAction> last})
_grouped(List<TrackAction> actions) {
  const links = {TrackAction.copyLink, TrackAction.openInBrowser};
  const last = {TrackAction.removeFromQueue, TrackAction.removeFromPlaylist};
  return (
    main: [
      for (final a in actions)
        if (!links.contains(a) && !last.contains(a)) a,
    ],
    links: actions.where(links.contains).toList(),
    last: actions.where(last.contains).toList(),
  );
}

/// 列不出 [track] 的分 P 的提示：網路與限流說得出原因，其他的不多說。
/// [source] 是音源名稱（manifest 的 `name`）。
ToastMessage partsFailedToast(
  Translations t,
  Track track,
  AppError error,
  String source,
) => ToastMessage(
  t.search.parts.failed(
    title: track.title,
    reason: switch (error) {
      RateLimited() => t.search.error.rateLimited(source: source),
      NetworkError() => t.search.error.network,
      _ => '',
    },
  ),
  icon: FmpIcons.warn,
);

/// 選單與 sheet 頂端的曲目摘要（`.gmenu .mh`、`.tsheet .th`）：封面、曲名、
/// 音源符號＋簡稱 · 作者，讓人確認動作作用在哪一首。
class TrackSummary extends ConsumerWidget {
  const TrackSummary({
    super.key,
    required this.track,
    required this.touch,
    this.large = false,
    this.note,
  });

  final Track track;
  final bool touch;

  /// 補充，例如多 P 影片的「3 個分 P 全部套用」：手機 sheet 接在作者後面，
  /// 選單放不下就取代作者（照稿）。
  final String? note;

  /// 手機 sheet 的大號（封面 52、曲名 17）。
  final bool large;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.fmpColors;
    final short = ref
        .watch(pluginManifestProvider(track.ref.pluginId))
        ?.mark
        ?.short;
    final cover = large ? 52.0 : (touch ? 40.0 : 32.0);
    final titleSize = large ? 17.0 : 14.0;
    final subSize = large ? 13.0 : 12.0;
    return Row(
      children: [
        Cover(url: track.coverUrl, size: cover, radius: large ? 8 : 7),
        SizedBox(width: large ? 12 : 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                track.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: titleSize,
                  height: (large ? 22 : 18) / titleSize,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0,
                  color: colors.glassInk,
                ),
              ),
              SizedBox(height: large ? 3 : 1),
              Row(
                children: [
                  SourceMarkIcon(pluginId: track.ref.pluginId, size: 14),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      [
                        ?short,
                        if (note == null || large) track.author,
                        ?note,
                      ].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: subSize,
                        height: (large ? 17 : 16) / subSize,
                        letterSpacing: 0,
                        color: colors.glassInk2,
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
  }
}

/// 多選時選單的標頭：選了幾首。
class SelectionSummary extends StatelessWidget {
  const SelectionSummary({super.key, required this.count});

  final int count;

  @override
  Widget build(BuildContext context) => Text(
    context.t.search.selection.selected(count: count),
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: TextStyle(
      fontSize: 14,
      height: 18 / 14,
      fontWeight: FontWeight.w600,
      letterSpacing: 0,
      color: context.fmpColors.glassInk,
    ),
  );
}

/// 手機的曲目 sheet（`FMP.trackSheet`，`.sheet.lg.tsheet`）：浮動的厚玻璃，
/// 照 [showBottomSheetRoute] 從底部升起，背後 `--scrim`。點外面或往下滑收起。
Future<TrackAction?> _showSheet(
  BuildContext context,
  Track track,
  List<TrackAction> actions,
  String? note,
) => showBottomSheetRoute<TrackAction>(
  context,
  builder: (_) => _TrackSheet(track: track, actions: actions, note: note),
);

class _TrackSheet extends StatelessWidget {
  const _TrackSheet({required this.track, required this.actions, this.note});

  final Track track;
  final List<TrackAction> actions;
  final String? note;

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final colors = context.fmpColors;
    final bottom = MediaQuery.viewPaddingOf(context).bottom;
    String? hint(TrackAction a) => switch (a) {
      TrackAction.play => t.search.actions.playHint,
      TrackAction.addToQueue => t.search.actions.addToQueueHint,
      _ => null,
    };
    Widget item(TrackAction a) => _SheetItem(
      icon: _icon(a),
      label: _label(t, a),
      hint: hint(a),
      destructive: _destructive(a),
      onTap: () => Navigator.of(context).pop(a),
    );
    final separator = Container(
      height: .5,
      margin: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
      color: colors.glassInk.withValues(alpha: .14),
    );
    final (:main, :links, :last) = _grouped(actions);
    return GestureDetector(
      onVerticalDragEnd: (details) {
        if ((details.primaryVelocity ?? 0) > 200) Navigator.of(context).pop();
      },
      child: Padding(
        padding: EdgeInsets.fromLTRB(8, 0, 8, 8 + bottom),
        child: Semantics(
          scopesRoute: true,
          namesRoute: true,
          explicitChildNodes: true,
          label: track.title,
          child: Glass(
            variant: GlassVariant.thick,
            radius: 34,
            child: Material(
              type: MaterialType.transparency,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: Container(
                        width: 36,
                        height: 5,
                        margin: const EdgeInsets.only(top: 6),
                        decoration: BoxDecoration(
                          color: colors.label4,
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(18, 12, 18, 14),
                      child: TrackSummary(
                        track: track,
                        touch: true,
                        large: true,
                        note: note,
                      ),
                    ),
                    for (final a in main) item(a),
                    for (final group in [links, last])
                      if (group.isNotEmpty) ...[
                        separator,
                        for (final a in group) item(a),
                      ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// sheet 的一列（`.tsheet .ti`）：圖示 22 在左，右邊小字補後果。
class _SheetItem extends StatefulWidget {
  const _SheetItem({
    required this.icon,
    required this.label,
    required this.onTap,
    this.hint,
    this.destructive = false,
  });

  final FmpIcons icon;
  final String label;
  final String? hint;

  /// 會拿掉東西的動作：`--danger` 字色，同桌面的選單。
  final bool destructive;
  final VoidCallback onTap;

  @override
  State<_SheetItem> createState() => _SheetItemState();
}

class _SheetItemState extends State<_SheetItem> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.fmpColors;
    final ink = widget.destructive ? colors.danger : colors.glassInk;
    return Semantics(
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => _pressed = true),
        onTapCancel: () => setState(() => _pressed = false),
        onTapUp: (_) => setState(() => _pressed = false),
        onTap: widget.onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 52),
          padding: const EdgeInsets.symmetric(horizontal: 20),
          color: _pressed ? colors.glassPress : null,
          child: Row(
            children: [
              FmpIcon(widget.icon, size: 22, color: ink),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  widget.label,
                  style: TextStyle(fontSize: 16, letterSpacing: 0, color: ink),
                ),
              ),
              if (widget.hint case final hint?)
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: MediaQuery.sizeOf(context).width * .4,
                  ),
                  child: Text(
                    hint,
                    textAlign: TextAlign.right,
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 16 / 12.5,
                      letterSpacing: 0,
                      color: colors.glassInk2,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
