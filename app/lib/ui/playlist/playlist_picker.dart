import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/app/glass/glass.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/icons/fmp_icons.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/domain/playlist.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/library/playlists.dart';
import 'package:fmp/platform/form_factor.dart';
import 'package:fmp/ui/common/glass_menu.dart';
import 'package:fmp/ui/common/hairline.dart';
import 'package:fmp/ui/common/motion.dart';
import 'package:fmp/ui/common/name_field.dart';
import 'package:fmp/ui/playlist/edit_playlist.dart';
import 'package:fmp/ui/playlist/playlist_cover.dart';
import 'package:fmp/ui/playlist/playlist_routes.dart';
import 'package:fmp/ui/shell/shell_controls.dart';
import 'package:material_ui/material_ui.dart';

/// 多 P 影片換成它的每一個分 P；列不出來、已經提示過時是 null。
typedef ExpandTracks = Future<List<Track>?> Function(List<Track> tracks);

/// 選單旁邊展開的「加入歌單」。
GlassSubmenu playlistPickerPanel(
  ProviderContainer container,
  List<Track> tracks, {
  required ExpandTracks expand,
  VoidCallback? onPicked,
}) => GlassSubmenu(
  width: 272,
  builder: (context) => PlaylistPicker(
    tracks: tracks,
    onPick: (playlist, {required created}) {
      onPicked?.call();
      final root = Navigator.of(context, rootNavigator: true);
      root.pop();
      unawaited(_add(root, container, tracks, playlist, expand, created));
    },
  ),
);

/// 直接打開「加入歌單」：電腦從 [from] 上面長出來，手機從底部升起。回傳有沒有挑一張。
Future<bool> showPlaylistPicker(
  BuildContext context,
  ProviderContainer container,
  List<Track> tracks, {
  required ExpandTracks expand,
  Rect? from,
}) async {
  var picked = false;
  final panel = playlistPickerPanel(
    container,
    tracks,
    expand: expand,
    onPicked: () => picked = true,
  );
  if (from != null && FormFactor.of(context).widthClass != WidthClass.narrow) {
    await showGlassPanel(context, from: from, panel: panel);
  } else {
    await showBottomSheetRoute<void>(
      context,
      builder: (_) => _PickerSheet(child: Builder(builder: panel.builder)),
    );
  }
  return picked;
}

Future<void> _add(
  NavigatorState root,
  ProviderContainer container,
  List<Track> tracks,
  LocalPlaylistRef playlist,
  ExpandTracks expand,
  bool created,
) async {
  final all = await expand(tracks);
  if (all == null) return;
  await PlaylistEdits(container).add(
    playlist,
    all,
    open: created
        ? () {
            if (root.mounted) openLocalPlaylist(root.context, playlist);
          }
        : null,
  );
}

/// 手機從底部升起的「加入歌單」。
class _PickerSheet extends StatelessWidget {
  const _PickerSheet({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        FmpSpace.s2,
        media.viewPadding.top + FmpSpace.s2,
        FmpSpace.s2,
        // 打名字時讓出螢幕鍵盤。
        FmpSpace.s2 +
            (media.viewInsets.bottom > 0
                ? media.viewInsets.bottom
                : media.viewPadding.bottom),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: media.size.height * .78),
        child: Glass(
          variant: GlassVariant.thick,
          radius: 36,
          child: Material(
            type: MaterialType.transparency,
            child: Semantics(
              scopesRoute: true,
              namesRoute: true,
              explicitChildNodes: true,
              label: context.t.playlist.addTo.title,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  FmpSpace.s3,
                  FmpSpace.s5,
                  FmpSpace.s3,
                  FmpSpace.s3,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ExcludeSemantics(
                      child: Text(
                        context.t.playlist.addTo.title,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 17,
                          height: 22 / 17,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0,
                          color: context.fmpColors.glassInk,
                        ),
                      ),
                    ),
                    const SizedBox(height: FmpSpace.s4),
                    Flexible(child: child),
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

/// 挑一張歌單：最上面是「新歌單」，下面照最近用過的排，超過 [findFrom] 張多一個找的
/// 欄位。已經有這些歌的打勾，照樣可以按（只提示已經在裡面）。
class PlaylistPicker extends ConsumerStatefulWidget {
  const PlaylistPicker({super.key, required this.tracks, required this.onPick});

  final List<Track> tracks;

  /// 挑好了；created 是剛建的。
  final void Function(LocalPlaylistRef playlist, {required bool created})
  onPick;

  static const findFrom = 9;

  @override
  ConsumerState<PlaylistPicker> createState() => _PlaylistPickerState();
}

class _PlaylistPickerState extends ConsumerState<PlaylistPicker> {
  final _name = GlobalKey<NameFieldState>();
  final _find = TextEditingController();

  /// 打開時的順序：挑的途中不換位置。
  late final List<LocalPlaylist> _all = [
    ...ref.read(playlistsProvider) ?? const <LocalPlaylist>[],
  ]..sort((a, b) => b.usedAt.compareTo(a.usedAt));
  Set<LocalPlaylistRef> _there = const {};

  /// 正在打新歌單的名字；一張都沒有時一打開就是。
  late bool _naming = _all.isEmpty;

  @override
  void initState() {
    super.initState();
    _find.addListener(() => setState(() {}));
    unawaited(
      ref
          .read(playlistsProvider.notifier)
          .containing([for (final track in widget.tracks) track.ref])
          .then((there) {
            if (mounted) setState(() => _there = there);
          })
          // 讀不到只是少了打勾，加的時候照樣會說已經在裡面。
          .catchError((Object _) {}),
    );
  }

  @override
  void dispose() {
    _find.dispose();
    super.dispose();
  }

  Future<void> _create(String? name) async {
    if (name == null) {
      setState(() => _naming = false);
      return;
    }
    final made = await PlaylistEdits.of(context).create(name);
    if (!mounted) return;
    if (made == null) {
      setState(() => _naming = false);
    } else {
      widget.onPick(made, created: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t.playlist.addTo;
    final colors = context.fmpColors;
    final touch = FormFactor.of(context).density == Density.touch;
    final query = _find.text.trim().toLowerCase();
    final shown = [
      for (final playlist in _all)
        if (query.isEmpty || playlist.name.toLowerCase().contains(query))
          playlist,
    ];
    final size = _PickRow.coverOf(touch: touch);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_all.length >= PlaylistPicker.findFrom)
          _FindField(controller: _find, hint: t.find, touch: touch),
        if (_naming)
          // 打勾鈕算在欄位裡：點它不算點到外面。
          TextFieldTapRegion(
            child: SizedBox(
              height: _PickRow.heightOf(touch: touch),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: FmpSpace.s2),
                child: Row(
                  spacing: FmpSpace.s2,
                  children: [
                    SmallPlaylistCover(url: null, size: size),
                    Expanded(
                      child: NameField(
                        key: _name,
                        hint: t.newHint,
                        onGlass: true,
                        onDone: (name) => unawaited(_create(name)),
                      ),
                    ),
                    ConfirmNameButton(
                      label: t.confirm,
                      size: touch ? 36 : 28,
                      onTap: () => _name.currentState?.submit(),
                    ),
                  ],
                ),
              ),
            ),
          )
        else
          _PickRow(
            label: t.kNew,
            cover: SmallPlaylistCover(
              url: null,
              size: size,
              icon: FmpIcons.plus,
              color: colors.glassInk,
            ),
            touch: touch,
            onTap: () => setState(() => _naming = true),
          ),
        if (_all.isNotEmpty) ...[
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: FmpSpace.s2,
              vertical: FmpSpace.s1,
            ),
            child: Hairline(
              thickness: 1,
              color: colors.glassInk.withValues(alpha: .14),
            ),
          ),
          Flexible(
            child: ListView.builder(
              shrinkWrap: true,
              padding: EdgeInsets.zero,
              itemExtent: _PickRow.heightOf(touch: touch),
              itemCount: shown.length,
              itemBuilder: (context, i) => _PickRow(
                key: ValueKey(shown[i].ref),
                label: shown[i].name,
                cover: SmallPlaylistCover(url: shown[i].coverUrl, size: size),
                checked: _there.contains(shown[i].ref),
                touch: touch,
                onTap: () => widget.onPick(shown[i].ref, created: false),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// 一列：封面、名稱，已經在裡面的打勾。↑ ↓ 換一列。
class _PickRow extends StatelessWidget {
  const _PickRow({
    super.key,
    required this.label,
    required this.cover,
    required this.touch,
    required this.onTap,
    this.checked = false,
  });

  final String label;
  final Widget cover;
  final bool touch;
  final bool checked;
  final VoidCallback onTap;

  static double heightOf({required bool touch}) => touch ? 60 : 40;
  static double coverOf({required bool touch}) => touch ? 44 : 28;

  @override
  Widget build(BuildContext context) {
    final colors = context.fmpColors;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
            FocusManager.instance.primaryFocus?.nextFocus(),
        const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
            FocusManager.instance.primaryFocus?.previousFocus(),
      },
      child: ShellButton(
        onTap: onTap,
        label: checked ? '$label，${context.t.playlist.addTo.there}' : label,
        focusRadius: 10,
        focusInset: true,
        builder: (context, hovered) => AnimatedContainer(
          duration: FmpMotion.fast,
          height: heightOf(touch: touch),
          padding: const EdgeInsets.symmetric(horizontal: FmpSpace.s2),
          decoration: BoxDecoration(
            color: hovered && !touch ? colors.glassPress : null,
            borderRadius: BorderRadius.circular(10),
          ),
          child: ExcludeSemantics(
            child: Row(
              spacing: touch ? FmpSpace.s3 : FmpSpace.s2,
              children: [
                cover,
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: touch ? 15.5 : 13,
                      letterSpacing: 0,
                      color: colors.glassInk,
                    ),
                  ),
                ),
                if (checked)
                  FmpIcon(FmpIcons.check, size: 16, color: colors.glassInk),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _FindField extends StatelessWidget {
  const _FindField({
    required this.controller,
    required this.hint,
    required this.touch,
  });

  final TextEditingController controller;
  final String hint;
  final bool touch;

  @override
  Widget build(BuildContext context) {
    final colors = context.fmpColors;
    final style = TextStyle(
      fontSize: touch ? 16 : 13,
      letterSpacing: 0,
      color: colors.glassInk,
    );
    final height = touch ? 44.0 : 32.0;
    return Padding(
      padding: EdgeInsets.only(bottom: touch ? FmpSpace.s2 : FmpSpace.s1),
      child: Container(
        height: height,
        padding: EdgeInsets.symmetric(
          horizontal: touch ? FmpSpace.s4 : FmpSpace.s2,
        ),
        decoration: BoxDecoration(
          color: colors.glassInk.withValues(alpha: .08),
          borderRadius: BorderRadius.circular(touch ? 999 : 10),
        ),
        child: Row(
          spacing: FmpSpace.s2,
          children: [
            FmpIcon(FmpIcons.search, size: 15, color: colors.glassInk2),
            Expanded(
              child: TextField(
                controller: controller,
                style: style,
                cursorColor: colors.glassInk,
                textInputAction: TextInputAction.search,
                textAlignVertical: TextAlignVertical.center,
                decoration: InputDecoration(
                  isCollapsed: true,
                  border: InputBorder.none,
                  prefixIcon: SizedBox(height: height),
                  prefixIconConstraints: const BoxConstraints(),
                  hintText: hint,
                  hintStyle: style.copyWith(color: colors.glassInk2),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
