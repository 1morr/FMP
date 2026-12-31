import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/core/errors/app_error.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/data/database.dart' show describeDatabaseError;
import 'package:fmp/data/remote_playlist_store.dart';
import 'package:fmp/domain/remote_playlist.dart';
import 'package:fmp/plugins/plugins.dart';
import 'package:fmp/remote_playlists/src/source_access.dart';

/// 一個音源最多要幾張。
const recommendedPlaylistLimit = 30;

/// 一個音源的推薦歌單：各自抓、各自失敗。
class SourceRecommendations {
  const SourceRecommendations({
    required this.manifest,
    this.recommended,
    this.loading = false,
    this.error,
  });

  final PluginManifest manifest;

  /// 最後一批抓到的；從沒抓到過是 null。
  final RecommendedPlaylists? recommended;
  final bool loading;

  /// 最近一次抓失敗的原因，抓到時清掉；[recommended] 照樣留著。
  final AppError? error;

  SourceRecommendations _copyWith({
    RecommendedPlaylists? recommended,
    bool? loading,
    AppError? Function()? error,
  }) => SourceRecommendations(
    manifest: manifest,
    recommended: recommended ?? this.recommended,
    loading: loading ?? this.loading,
    error: error == null ? this.error : error(),
  );
}

/// 每個現在給得出推薦歌單的插件一份（[PluginManifest.offers]），依插件的順序。要登入
/// 而沒登入的不在裡面：不問，存著的也不顯示。
class RecommendationsState {
  const RecommendationsState({this.sources = const []});

  final List<SourceRecommendations> sources;

  /// [ref] 那一張；不在推薦裡是 null。
  RemotePlaylist? find(RemotePlaylistRef ref) {
    for (final source in sources) {
      for (final playlist in source.recommended?.playlists ?? const []) {
        if (playlist.ref == ref) return playlist;
      }
    }
    return null;
  }

  /// 只留 [pluginId] 這個音源的；null 是全部。
  RecommendationsState only(String? pluginId) => pluginId == null
      ? this
      : RecommendationsState(
          sources: [
            for (final source in sources)
              if (source.manifest.id == pluginId) source,
          ],
        );

  /// 各音源輪流各取一張（決定 0170）；空的就整排不出現。
  List<RemotePlaylist> get interleaved {
    final lists = [
      for (final s in sources) s.recommended?.playlists ?? const [],
    ];
    final longest = lists.fold(0, (n, l) => l.length > n ? l.length : n);
    return [
      for (var i = 0; i < longest; i++)
        for (final list in lists)
          if (i < list.length) list[i],
    ];
  }
}

final recommendationsProvider =
    NotifierProvider<Recommendations, RecommendationsState>(
      Recommendations.new,
    );

/// 推薦歌單與它的快取，形狀同 `charts/`：先給上次的，過期才在背景重抓。
class Recommendations extends Notifier<RecommendationsState> {
  Future<void> _restored = Future.value();

  /// 每次 [build] 加一；上一輪留下的非同步結果不寫進這一輪的狀態。
  int _generation = 0;
  final _inFlight = <String, Future<void>>{};

  @override
  RecommendationsState build() {
    final generation = ++_generation;
    _inFlight.clear();
    _restored = Future.value();
    final host = ref.watch(pluginHostProvider).value;
    if (host == null) return const RecommendationsState();
    final signedIn = ref.watch(signedInSourcesProvider);
    final sources = [
      for (final plugin in host.plugins)
        if (plugin.manifest.offers(
          PluginCapability.recommendedPlaylists,
          signedIn: signedIn.contains(plugin.manifest.id),
        ))
          SourceRecommendations(manifest: plugin.manifest, loading: true),
    ];
    _restored = _restore(generation);
    return RecommendationsState(sources: sources);
  }

  Future<void> _restore(int generation) async {
    // 先讓 build 回傳，下面才能讀 state。
    await Future<void>.value();
    var saved = const <String, RecommendedPlaylists>{};
    try {
      saved =
          await ref.read(remotePlaylistStoreProvider)?.loadRecommended() ??
          saved;
    } on Object catch (error) {
      // 快取讀不懂就當沒有；例外的內文帶著歌單的文字，不寫。
      ref
          .read(logProvider)
          .warning(
            'Loading the saved playlists failed: '
            '${describeDatabaseError(error)}',
          );
    }
    if (!ref.mounted || generation != _generation) return;
    state = RecommendationsState(
      sources: [
        for (final s in state.sources)
          SourceRecommendations(
            manifest: s.manifest,
            recommended: saved[s.manifest.id],
          ),
      ],
    );
    // 首頁可能在插件載入完之前就叫過 [refreshStale]。
    unawaited(_fetchStale());
  }

  /// 首頁每次出現時叫：沒有或過期的音源在背景抓，正在抓與被限流的不抓。
  Future<void> refreshStale() async {
    await _restored;
    await _fetchStale();
  }

  Future<void> _fetchStale() {
    final now = ref.read(remotePlaylistsClockProvider)();
    return _fetchWhere(
      (s) => switch (s.recommended) {
        null => true,
        final r => now.difference(r.fetchedAt) > remotePlaylistStaleAfter,
      },
      byUser: false,
    );
  }

  /// 使用者按重試或下拉：不管新舊都抓，限流的也試一次。
  Future<void> refresh({String? only}) async {
    await _restored;
    await _fetchWhere(
      (s) => only == null || s.manifest.id == only,
      byUser: true,
    );
  }

  Future<void> _fetchWhere(
    bool Function(SourceRecommendations) which, {
    required bool byUser,
  }) {
    final generation = _generation;
    return Future.wait([
      for (final s in state.sources.where(which))
        _inFlight[s.manifest.id] ??= _fetch(s.manifest.id, generation, byUser)
            .whenComplete(() {
              if (generation == _generation) _inFlight.remove(s.manifest.id);
            }),
    ]);
  }

  Future<void> _fetch(String pluginId, int generation, bool byUser) async {
    _update(pluginId, (s) => s._copyWith(loading: true));
    final RecommendedPlaylists recommended;
    try {
      final playlists = await ref.read(sourceAccessProvider).run(
        pluginId,
        () async {
          final host = await ref.read(pluginHostProvider.future);
          return host.plugins
              .firstWhere((p) => p.manifest.id == pluginId)
              .recommendedPlaylists(limit: recommendedPlaylistLimit);
        },
        byUser: byUser,
      );
      if (!ref.mounted || generation != _generation) return;
      recommended = RecommendedPlaylists(
        playlists: playlists,
        fetchedAt: ref.read(remotePlaylistsClockProvider)(),
      );
    } on AppError catch (error) {
      if (!ref.mounted || generation != _generation) return;
      _update(pluginId, (s) => s._copyWith(loading: false, error: () => error));
      return;
    }
    _update(
      pluginId,
      (s) => s._copyWith(
        recommended: recommended,
        loading: false,
        error: () => null,
      ),
    );
    try {
      await ref
          .read(remotePlaylistStoreProvider)
          ?.saveRecommended(pluginId, recommended);
    } on Object catch (error) {
      if (!ref.mounted) return;
      ref
          .read(logProvider)
          .warning(
            'Saving the playlists of $pluginId failed: '
            '${describeDatabaseError(error)}',
          );
    }
  }

  void _update(
    String pluginId,
    SourceRecommendations Function(SourceRecommendations) f,
  ) {
    state = RecommendationsState(
      sources: [
        for (final s in state.sources) s.manifest.id == pluginId ? f(s) : s,
      ],
    );
  }
}
