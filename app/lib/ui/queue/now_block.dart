import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/app/glass/glass.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/icons/fmp_icons.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/ui/common/cover.dart';
import 'package:fmp/ui/common/source_mark.dart';
import 'package:fmp/ui/common/track_actions.dart';
import 'package:fmp/ui/shell/shell_controls.dart';
import 'package:material_ui/material_ui.dart';

/// 右側面板最上面正在播的那首：封面 [cover] 見方、曲名、作者；[beside] 時封面
/// 在曲名左邊。它不在佇列裡時多一顆 [KeepButton]，這是畫面上唯一的差別
/// （決定 0138）。
class NowBlock extends ConsumerWidget {
  const NowBlock({super.key, required this.cover, this.beside = false});

  final double cover;
  final bool beside;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final track = ref.watch(playbackProvider.select((s) => s?.track));
    if (track == null) return const SizedBox.shrink();
    final touch = context.fmpMetrics.minTarget >= 44;
    final button = touch ? 44.0 : 32.0;
    final art = Cover(
      url: track.largestCoverUrl,
      previewUrl: track.coverUrl,
      size: cover,
      radius: beside ? 10 : context.fmpMetrics.radii.coverLarge,
      crossFade: true,
    );
    final text = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: _Title(track)),
        const SizedBox(width: FmpSpace.s2),
        if (ref.watch(temporaryPlayProvider.select((t) => t != null)))
          KeepButton(track: track, size: button),
        Builder(
          builder: (context) => PlainIconButton(
            icon: FmpIcons.more,
            tooltip: context.t.queue.more,
            size: button,
            focusable: true,
            onTap: () => unawaited(showCurrentTrackMenu(context, ref, track)),
          ),
        ),
      ],
    );
    if (beside) {
      return Row(
        children: [
          art,
          const SizedBox(width: FmpSpace.s3),
          Expanded(child: text),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        art,
        const SizedBox(height: FmpSpace.s4),
        text,
      ],
    );
  }
}

class _Title extends StatelessWidget {
  const _Title(this.track);

  final Track track;

  @override
  Widget build(BuildContext context) {
    final colors = context.fmpColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          track.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 16,
            height: 21 / 16,
            fontWeight: FontWeight.w700,
            letterSpacing: 0,
            color: colors.label,
          ),
        ),
        const SizedBox(height: FmpSpace.s1),
        Row(
          children: [
            SourceMarkIcon(pluginId: track.ref.pluginId, size: 14),
            const SizedBox(width: FmpSpace.s1),
            Expanded(
              child: Text(
                track.author,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  height: 17 / 13,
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

/// 臨時播放的這首要留下來：排到佇列最後，不動正在播的，也不動等一下要接著播
/// 的（決定 0138）。已經在後面了就變成勾。[glass] 是播放頁頂列上的樣子。
class KeepButton extends ConsumerWidget {
  const KeepButton({
    super.key,
    required this.track,
    required this.size,
    this.glass = false,
  });

  final Track track;
  final double size;
  final bool glass;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final kept = ref.watch(
      queueProvider.select(
        // 臨時播放時目前那首也還沒播，算在後面。
        (queue) => queue.entries
            .skip(queue.currentIndex ?? 0)
            .any((entry) => entry.track.ref == track.ref),
      ),
    );
    final icon = kept ? FmpIcons.check : FmpIcons.plus;
    final label = kept
        ? context.t.queue.alreadyQueued
        : context.t.queue.actions.addToQueue;
    void keep() {
      if (!kept) unawaited(ref.read(queueProvider.notifier).add([track]));
    }

    return glass
        ? GlassIconButton(
            key: const Key('keep-track'),
            icon: icon,
            tooltip: label,
            touch: size >= 44,
            variant: GlassVariant.clear,
            onTap: keep,
          )
        : PlainIconButton(
            key: const Key('keep-track'),
            icon: icon,
            tooltip: label,
            size: size,
            focusable: true,
            onTap: keep,
          );
  }
}
