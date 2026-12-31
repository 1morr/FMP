import 'package:fmp/ui/home/chart_page.dart';
import 'package:fmp/ui/home/home_page.dart';
import 'package:fmp/ui/library/library_page.dart';
import 'package:fmp/domain/playlist.dart';
import 'package:fmp/domain/remote_playlist.dart';
import 'package:fmp/ui/player/player_page.dart';
import 'package:fmp/ui/player/player_transition.dart';
import 'package:fmp/ui/playlist/local_playlist_page.dart';
import 'package:fmp/ui/playlist/playlist_routes.dart';
import 'package:fmp/ui/playlist/recommended_page.dart';
import 'package:fmp/ui/playlist/remote_playlist_page.dart';
import 'package:fmp/ui/search/search_page.dart';
import 'package:fmp/ui/settings/settings_page.dart';
import 'package:fmp/ui/shell/app_shell.dart';
import 'package:fmp/ui/shell/destination.dart';
import 'package:go_router/go_router.dart';
import 'package:fmp/app/theme/theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:fmp/ui/common/motion.dart';

/// 全螢幕播放頁的路徑：疊在外殼上面（不在 `ShellRoute` 裡），蓋住導覽與
/// 播放膠囊。
const playerPath = '/player';

/// App 的路由：頁面都在外殼的 `ShellRoute` 裡，打開在首頁
/// （`docs/design/DESIGN.md`〈手機〉）。換頁不做過場，像系統的分頁。播放頁
/// 從播放列的膠囊長大，系統開「減少動態效果」時改淡入淡出。
GoRouter buildRouter() => GoRouter(
  initialLocation: Destination.home.path,
  routes: [
    GoRoute(
      path: playerPath,
      pageBuilder: (context, state) {
        final reduced = FmpMotion.reduced(context);
        return _PreservedTransitionPage(
          key: state.pageKey,
          transitionDuration: reduced
              ? FmpMotion.playerFade
              : FmpMotion.playerOpen,
          reverseTransitionDuration: reduced
              ? FmpMotion.playerFade
              : FmpMotion.playerClose,
          child: const PlayerPage(),
          transitionsBuilder: (context, animation, _, child) =>
              PlayerReveal(animation: animation, child: child),
        );
      },
    ),
    ShellRoute(
      builder: (context, state, child) =>
          AppShell(location: state.uri.path, child: child),
      routes: [
        for (final destination in Destination.values)
          GoRoute(
            path: destination.path,
            pageBuilder: (context, state) => NoTransitionPage(
              key: state.pageKey,
              child: _pageOf(destination),
            ),
          ),
        GoRoute(
          path: recommendedPath,
          pageBuilder: (context, state) =>
              _openedPage(context, state, const RecommendedPage()),
        ),
        GoRoute(
          path: localPlaylistPath,
          pageBuilder: (context, state) => _openedPage(
            context,
            state,
            LocalPlaylistPage(
              playlist: LocalPlaylistRef(
                int.tryParse(state.pathParameters['id']!) ?? -1,
              ),
              from: switch (state.extra) {
                final LocalOpenedFrom from => from,
                _ => null,
              },
            ),
          ),
        ),
        GoRoute(
          path: remotePlaylistPath,
          pageBuilder: (context, state) => _openedPage(
            context,
            state,
            RemotePlaylistDetailPage(
              playlist: RemotePlaylistRef(
                pluginId: state.pathParameters['source']!,
                playlistId: state.pathParameters['id']!,
              ),
              from: _openedFrom(state),
            ),
          ),
        ),
        GoRoute(
          path: chartPath,
          pageBuilder: (context, state) => _openedPage(
            context,
            state,
            ChartPage(
              chart: (
                pluginId: state.pathParameters['source']!,
                chartId: state.pathParameters['id']!,
              ),
              from: _openedFrom(state),
            ),
          ),
        ),
        GoRoute(
          path: todayHotPath,
          pageBuilder: (context, state) =>
              _openedPage(context, state, const TodayHotPage()),
        ),
      ],
    ),
  ],
);

OpenedFrom? _openedFrom(GoRouterState state) => switch (state.extra) {
  final OpenedFrom from => from,
  _ => null,
};

/// 從分頁裡打開的一頁：內容淡入，封面從卡片移到標頭（`Hero`）；返回時倒過來。減少
/// 動態效果時直接換。底下那頁留著，返回時停在原來的位置。
Page<void> _openedPage(
  BuildContext context,
  GoRouterState state,
  Widget child,
) {
  final duration = FmpMotion.reduced(context)
      ? Duration.zero
      : FmpMotion.openPage;
  return _PreservedTransitionPage(
    key: state.pageKey,
    transitionDuration: duration,
    reverseTransitionDuration: duration,
    child: child,
    transitionsBuilder: (context, animation, _, child) => FadeTransition(
      opacity: CurvedAnimation(
        parent: animation,
        curve: const Interval(0, FmpMotion.openPageFade),
        // 返回時也是一開始就淡掉。
        reverseCurve: const Interval(1 - FmpMotion.openPageFade, 1),
      ),
      child: child,
    ),
  );
}

Widget _pageOf(Destination destination) => switch (destination) {
  Destination.home => const HomePage(),
  Destination.library => const LibraryPage(),
  Destination.settings => const SettingsPage(),
  Destination.search => const SearchPage(),
};

/// 過場照原本時長的頁（[PreservedRouteTransition]）：減少動態效果時播放頁照樣
/// 淡入淡出。
class _PreservedTransitionPage<T> extends CustomTransitionPage<T> {
  const _PreservedTransitionPage({
    required super.child,
    required super.transitionsBuilder,
    super.transitionDuration,
    super.reverseTransitionDuration,
    super.key,
  });

  @override
  Route<T> createRoute(BuildContext context) => _PreservedPageRoute<T>(this);
}

class _PreservedPageRoute<T> extends PageRoute<T>
    with PreservedRouteTransition<T> {
  _PreservedPageRoute(_PreservedTransitionPage<T> page) : super(settings: page);

  _PreservedTransitionPage<T> get _page =>
      settings as _PreservedTransitionPage<T>;

  @override
  bool get barrierDismissible => _page.barrierDismissible;

  @override
  Color? get barrierColor => _page.barrierColor;

  @override
  String? get barrierLabel => _page.barrierLabel;

  @override
  Duration get transitionDuration => _page.transitionDuration;

  @override
  Duration get reverseTransitionDuration => _page.reverseTransitionDuration;

  @override
  bool get maintainState => _page.maintainState;

  @override
  bool get fullscreenDialog => _page.fullscreenDialog;

  @override
  bool get opaque => _page.opaque;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => Semantics(
    scopesRoute: true,
    explicitChildNodes: true,
    child: _page.child,
  );

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => _page.transitionsBuilder(context, animation, secondaryAnimation, child);
}
