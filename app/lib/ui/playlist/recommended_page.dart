import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/app/i18n/strings.g.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:fmp/platform/form_factor.dart';
import 'package:fmp/platform/interface_scale.dart';
import 'package:fmp/remote_playlists/remote_playlists.dart';
import 'package:fmp/ui/common/cover_shelf.dart';
import 'package:fmp/ui/common/empty_state.dart';
import 'package:fmp/ui/common/fmp_button.dart';
import 'package:fmp/ui/playlist/recommended_section.dart';
import 'package:fmp/ui/shell/shell_controls.dart';
import 'package:fmp/ui/shell/shell_page.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

/// 推薦歌單的「看全部」：封面牆。
class RecommendedPage extends ConsumerWidget {
  const RecommendedPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = context.t;
    final touch = FormFactor.of(context).density == Density.touch;
    final phone = FormFactor.of(context).widthClass == WidthClass.narrow;
    final insets = ShellInsets.of(context);
    final bar = ShellInsets.topBarOf(context);
    final playlists = ref.watch(recommendationsProvider).interleaved;
    void back() {
      final router = GoRouter.of(context);
      router.canPop() ? router.pop() : router.go('/home');
    }

    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): back},
      child: Focus(
        autofocus: true,
        skipTraversal: true,
        includeSemantics: false,
        child: ColoredBox(
          color: context.fmpColors.bg,
          child: Stack(
            children: [
              NotificationListener<FocusMovedNotification>(
                onNotification: (moved) {
                  revealInPage(moved.target);
                  return true;
                },
                child: LayoutBuilder(
                  builder: (context, box) {
                    final width = box.maxWidth - insets.horizontal;
                    final count = phone
                        ? 2
                        : coverGrid(
                            width,
                            slack: InterfaceScale.slackOf(context),
                          ).count;
                    const gap = CoverShelf.gap;
                    final size = (width - gap * (count - 1)) / count;
                    return CustomScrollView(
                      slivers: [
                        SliverPadding(
                          padding: EdgeInsets.fromLTRB(
                            insets.left,
                            bar.top + bar.height + FmpSpace.s4,
                            insets.right,
                            FmpSpace.s4,
                          ),
                          sliver: SliverToBoxAdapter(
                            child: Semantics(
                              header: true,
                              child: Text(
                                t.playlist.recommended,
                                style: context.fmpText.large,
                              ),
                            ),
                          ),
                        ),
                        if (playlists.isEmpty)
                          EmptyState(
                            gap: 72,
                            title: t.playlist.offline,
                            action: FmpButton(
                              label: t.search.error.retry,
                              touchTarget: true,
                              onTap: () => unawaited(
                                ref
                                    .read(recommendationsProvider.notifier)
                                    .refresh(),
                              ),
                            ),
                          )
                        else
                          SliverPadding(
                            padding: EdgeInsets.only(
                              left: insets.left,
                              right: insets.right,
                            ),
                            sliver: SliverGrid.builder(
                              itemCount: playlists.length,
                              gridDelegate:
                                  SliverGridDelegateWithFixedCrossAxisCount(
                                    crossAxisCount: count,
                                    crossAxisSpacing: gap,
                                    mainAxisSpacing: FmpSpace.s6,
                                    mainAxisExtent: CoverCard.heightOf(
                                      size,
                                      textScaler: MediaQuery.textScalerOf(
                                        context,
                                      ),
                                      touch: touch,
                                    ),
                                  ),
                              itemBuilder: (context, i) => PlaylistCard(
                                playlist: playlists[i],
                                size: size,
                              ),
                            ),
                          ),
                        SliverToBoxAdapter(
                          child: SizedBox(height: insets.bottom),
                        ),
                      ],
                    );
                  },
                ),
              ),
              Positioned(
                top: bar.top,
                left: bar.left,
                height: bar.height,
                child: Center(
                  child: ShellTopBarArea(
                    child: BackRoundButton(
                      tooltip: t.playlist.back,
                      onTap: back,
                    ),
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
