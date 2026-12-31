import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/charts/charts.dart';
import 'package:fmp/core/errors/app_error.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/data/database.dart' show describeDatabaseError;
import 'package:fmp/data/play_history_store.dart';
import 'package:fmp/data/remote_playlist_store.dart';
import 'package:fmp/data/settings_store.dart';
import 'package:fmp/domain/queue.dart';
import 'package:fmp/domain/remote_playlist.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/mix/mix_pool.dart';
import 'package:fmp/playback/play_history.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/plugins/plugins.dart';
import 'package:fmp/remote_playlists/remote_playlists.dart';

/// 「隨心聽」（`GLOSSARY.md`）在佇列裡的身分；[source] 是只挑哪個音源，null 是全部。
class Mix {
  const Mix(this.source);

  final String? source;

  @override
  bool operator ==(Object other) => other is Mix && other.source == source;

  @override
  int get hashCode => Object.hash(Mix, source);
}

/// 現在幾點；避開最近聽過的看它。測試換成假的時鐘。
final mixClockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

/// 挑歌用的亂數；測試換成固定種子的。
final mixRandomProvider = Provider<Random>((ref) => Random());

/// 首頁的大卡要畫的。
class MixCard {
  const MixCard({this.tracks = const [], this.canSkip = false});

  /// 第一首是按播放會播的（正在播隨心聽時是現在這首），後面最多兩首是接下來的。
  final List<Track> tracks;

  /// 只有一首可以挑時沒有得換。
  final bool canSkip;
}

/// [Mix.source] 是 `source` 的那張大卡；還不知道有沒有歌時是 null，沒有歌可以挑時
/// [MixCard.tracks] 是空的。
final mixCardProvider = Provider.family<MixCard?, String?>((ref, source) {
  final mix = Mix(source);
  final state = ref.watch(mixProvider);
  final active = ref.watch(queueSourceProvider.select((s) => s?.id == mix));
  final List<Track> tracks;
  if (active) {
    final queue = ref.watch(queueProvider);
    final from = _nextOf(queue, ref.watch(queueSourceProvider)!);
    // 後面都是使用者自己加的，馬上就會補；真的沒有歌可以挑才是空的。
    if (from == null && state.sizes[source] != 0) return null;
    tracks = from == null
        ? const []
        : _distinct([
            for (final entry in queue.entries.skip(from).take(_cardTracks))
              entry.track,
          ]);
  } else {
    final previewed = state.previews[source];
    if (previewed == null) return null;
    tracks = previewed;
  }
  return MixCard(tracks: tracks, canSkip: (state.sizes[source] ?? 0) > 1);
});

/// 大卡上看得到幾首。
const _cardTracks = 3;

/// 隨心聽在佇列裡從哪個位置接著播：目前那首，它不是隨心聽的就是後面第一首是的。
int? _nextOf(Queue queue, QueueSource source) {
  final current = queue.currentIndex;
  if (current == null) return null;
  for (var i = current; i < queue.entries.length; i++) {
    if (source.entries.contains(queue.entries[i].id)) return i;
  }
  return null;
}

List<Track> _distinct(List<Track> tracks) =>
    {for (final track in tracks) track.ref: track}.values.toList();

class MixState {
  const MixState({this.previews = const {}, this.sizes = const {}});

  /// 還沒開始播時，各音源（null 是全部）的大卡上排著的；沒有那一格是還在讀。
  final Map<String?, List<Track>> previews;

  /// 各有幾首可以挑。
  final Map<String?, int> sizes;
}

final mixProvider = NotifierProvider<MixController, MixState>(
  MixController.new,
);

/// 隨心聽：從手上的榜、歌單與播放紀錄裡隨機挑（[MixPool]），排進佇列，快播完就再補。
/// 不為了它多抓榜；補歌時手上沒有推薦歌單的歌，才在背景讀一張的第一頁。
///
/// 播放全在佇列（`QueueFill`），這裡只決定放哪些歌進去。使用者自己加的歌不會被一直往後
/// 推：補的接在整個佇列最後。App 開著就一直在（`app.dart`），離開首頁照樣補。
class MixController extends Notifier<MixState> {
  /// 正在播或還排在佇列裡的那一份；別的整份播取代它、佇列清空後就不算數。
  QueueFill? _fill;

  /// 新到舊，同一首只有最近的一次；還沒讀回來是 null。
  List<Heard>? _heard;

  /// 讀回來之前就聽了的，新到舊。
  final _early = <Heard>[];

  /// 各音源存著的歌單裡的歌，與這次讀到的；還沒讀回來是 null。
  Map<String, List<Track>>? _stored;

  /// 存著的歌單標了聽不到的。
  var _locked = const <TrackRef>{};
  final _read = <RemotePlaylistRef, List<Track>>{};

  /// 讀過（讀不到也算）的推薦歌單，不再讀。
  final _tried = <RemotePlaylistRef>{};
  bool _reading = false;

  /// 上一次讀不到，或讀到的都不能挑；過 [_readAgainAfter] 才再試。
  DateTime? _readInVain;
  static const _readAgainAfter = Duration(minutes: 10);

  /// 使用者跳掉的，先跳的在前；播到才知道聽不到的。都只到這次關掉 App。
  final _skipped = <TrackRef>{};
  final _broken = <TrackRef>{};

  /// 畫面要的那幾種（[show]）。
  final _wanted = <String?>{};
  bool _checking = false;

  Random get _random => ref.read(mixRandomProvider);
  QueueController get _queue => ref.read(queueProvider.notifier);

  @override
  MixState build() {
    ref
      ..listen(queueProvider, (_, _) => _checkSoon())
      ..listen(queueSourceProvider, (_, source) {
        _save(source);
        _checkSoon();
      })
      ..listen(playbackFailureProvider, (_, failure) => _onFailure(failure))
      ..listen(playHistoryProvider, (_, played) => _onPlayed(played))
      ..listen(chartsProvider, (_, _) => _checkSoon())
      ..listen(recommendationsProvider, (_, _) => _checkSoon())
      ..listen(pluginHostProvider, (_, _) => _checkSoon());
    scheduleMicrotask(() {
      if (!ref.mounted) return;
      _restore();
      unawaited(_load());
    });
    return const MixState();
  }

  /// 首頁現在看的是 [source]：準備好它的大卡。
  void show(String? source) {
    if (_wanted.add(source)) _checkSoon();
  }

  /// 按大卡的播放：正在播它就暫停或繼續；還排在佇列裡就接著播，不重排；不然取代佇列，
  /// 從大卡上那首開始。
  void playOrPause(String? source) {
    final mix = Mix(source);
    if (ref.read(playingSourceProvider) == mix) {
      final now = ref.read(playbackProvider);
      // 停在聽不到的那首：再試也一樣，換下一首。
      final stuck =
          now?.status == PlaybackStatus.failed &&
          _broken.contains(now!.track.ref);
      unawaited(
        stuck ? _queue.next() : ref.read(playbackProvider.notifier).playPause(),
      );
      return;
    }
    final active = _active;
    if (active != null && active.id == mix) {
      if (_nextOf(ref.read(queueProvider), active) == null) _fillUp();
      if (_nextOf(ref.read(queueProvider), active) case final index?) {
        unawaited(_queue.playAt(index));
        return;
      }
    }
    final pool = _pool(source);
    final shown = state.previews[source] ?? const [];
    final tracks = [
      ...shown,
      ...pool.pick(
        mixBatch - shown.length,
        random: _random,
        queued: {for (final track in shown) track.ref},
        skipped: _skipped,
      ),
    ];
    if (tracks.isEmpty) return;
    _setPreview(source, null);
    _fill = _queue.playSource(mix)..start(_distinct(tracks));
  }

  /// 換一首：正在播隨心聽時是下一首，聲音也換；沒在出聲時只換大卡上的。
  void skip(String? source) {
    final mix = Mix(source);
    final active = _active;
    if (active != null && active.id == mix) {
      final queue = ref.read(queueProvider);
      final index = _nextOf(queue, active);
      if (index == null) return;
      _skip(queue.entries[index].track);
      final sounding =
          ref.read(playingSourceProvider) == mix &&
          (ref.read(playbackProvider)?.playing ?? false);
      unawaited(sounding ? _queue.next() : _queue.remove(index));
      return;
    }
    final shown = state.previews[source] ?? const [];
    if (shown.isEmpty) return;
    _skip(shown.first);
    _setPreview(source, shown.sublist(1));
    _refill(source);
  }

  void _skip(Track track) => _skipped
    ..remove(track.ref)
    ..add(track.ref);

  /// 佇列現在是隨心聽時的那一份。
  QueueSource? get _active {
    final source = ref.read(queueSourceProvider);
    return source?.id is Mix ? source : null;
  }

  // --- 挑歌 ---

  MixPool _pool(String? source) {
    final charts = ref.read(chartsProvider).only(source);
    final stored = _stored ?? const {};
    bool wanted(String pluginId) => source == null || pluginId == source;
    final now = ref.read(mixClockProvider)();
    // 佇列裡剛走過的也算剛聽過：很快按掉的還沒出聲，不在播放紀錄裡。更早的看紀錄。
    final queue = ref.read(queueProvider);
    final current = queue.currentIndex ?? 0;
    final passed = _active == null
        ? const <QueueEntry>[]
        : queue.entries.sublist(max(0, current - mixKeepPlayed), current);
    return MixPool(
      heard: [
        for (final entry in passed.reversed) (track: entry.track, at: now),
        ...?_heard,
      ],
      charts: [for (final chart in charts.charts) ...?chart.chart?.tracks],
      playlists: [
        for (final MapEntry(:key, :value) in stored.entries)
          if (wanted(key)) ...value,
        for (final MapEntry(:key, :value) in _read.entries)
          if (wanted(key.pluginId)) ...value,
      ],
      allowed: (track) =>
          wanted(track.ref.pluginId) &&
          !_broken.contains(track.ref) &&
          !_locked.contains(track.ref) &&
          ref.read(pluginManifestProvider(track.ref.pluginId)) != null,
      now: now,
    );
  }

  bool get _loaded => _heard != null && _stored != null;

  /// 手上的東西變了，或佇列往前走了：等這一輪通知送完再看要不要補。
  void _checkSoon() {
    if (_checking) return;
    _checking = true;
    scheduleMicrotask(() {
      _checking = false;
      if (!ref.mounted || !_loaded) return;
      _fillUp();
      _wanted.forEach(_refill);
    });
  }

  /// 佇列後面剩不多了，或目前那首之後沒有隨心聽的（都是使用者自己加的）就補一批。
  void _fillUp() {
    final fill = _fill;
    final active = _active;
    if (fill == null || !fill.live || active == null || !_loaded) return;
    final source = (active.id as Mix).source;
    final queue = ref.read(queueProvider);
    final current = queue.currentIndex;
    if (current == null) return;
    final pool = _pool(source);
    _setPreview(source, null, size: pool.size);
    final ahead = queue.entries.length - 1 - current;
    final upcoming = queue.entries.skip(current + 1);
    final hasNext = upcoming.any((e) => active.entries.contains(e.id));
    if (hasNext && ahead >= pool.lowWater(_skipped)) return;
    final queued = {
      for (final entry in queue.entries.skip(current)) entry.track.ref,
    };
    List<Track> pick(Set<TrackRef> queued) =>
        pool.pick(mixBatch, random: _random, queued: queued, skipped: _skipped);
    var more = pick(queued);
    // 可以挑的使用者都自己排了：重複也要有得接。
    if (more.isEmpty && !hasNext) more = pick({queue.current!.track.ref});
    if (more.isNotEmpty) {
      fill.add(more, last: true, keepPlayed: mixKeepPlayed);
    }
    // 這一批把手上的推薦歌單用完了：讀一張給下一批。
    if (!pool.hasNewFromPlaylists({...queued, for (final t in more) t.ref})) {
      unawaited(_readPlaylist(source));
    }
  }

  /// 大卡上不到 [_cardTracks] 首就補；才發現聽不到的先拿掉。
  void _refill(String? source) {
    if (_active?.id == Mix(source)) return;
    final pool = _pool(source);
    final keep = [
      for (final track in state.previews[source] ?? const <Track>[])
        if (!_broken.contains(track.ref)) track,
    ];
    final shown = [
      ...keep,
      ...pool.pick(
        min(_cardTracks, pool.size) - keep.length,
        random: _random,
        queued: {for (final track in keep) track.ref},
        skipped: _skipped,
      ),
    ];
    if (shown.isEmpty) {
      // 榜還在讀就等它；讀完了還是沒有，才靠一張推薦歌單。
      final charts = ref.read(chartsProvider);
      // 這個地區不提供的再問也多半沒有，不等。
      if (charts.starting ||
          charts.charts.any((c) => c.loading && !c.notHere)) {
        return;
      }
      if (_reading) return;
      if (_nextPlaylist(source) != null) {
        unawaited(_readPlaylist(source));
        return;
      }
    }
    _setPreview(source, shown, size: pool.size);
  }

  void _setPreview(String? source, List<Track>? tracks, {int? size}) {
    final previews = {...state.previews}..remove(source);
    if (tracks != null) previews[source] = tracks;
    final sizes = {...state.sizes, source: ?size};
    if (_same(previews[source], state.previews[source]) &&
        sizes[source] == state.sizes[source]) {
      return;
    }
    state = MixState(previews: previews, sizes: sizes);
  }

  static bool _same(List<Track>? a, List<Track>? b) =>
      a == b ||
      a != null &&
          b != null &&
          a.length == b.length &&
          [for (var i = 0; i < a.length; i++) a[i] == b[i]].every((s) => s);

  // --- 手上的歌 ---

  static const _mostHeard = 1000;
  static const _mostStored = 300;

  Future<void> _load() async {
    final history = ref.read(playHistoryStoreProvider);
    final playlists = ref.read(remotePlaylistStoreProvider);
    final now = ref.read(mixClockProvider)();
    final heard = history == null
        ? [for (final t in ref.read(playHistoryProvider)) (track: t, at: now)]
        : await _orNone('songs heard before', () => history.heard(_mostHeard));
    final plugins = <String>[];
    try {
      final host = await ref.read(pluginHostProvider.future);
      plugins.addAll(host.plugins.map((p) => p.manifest.id));
    } on Object {
      // 插件載入不了，log 由宿主那邊寫。
    }
    final stored = <String, List<Track>>{
      if (playlists != null)
        for (final id in plugins)
          id: await _orNone(
            'songs of the saved playlists',
            () => playlists.someTracks(id, _mostStored),
          ),
    };
    final locked = playlists == null
        ? const <TrackRef>[]
        : await _orNone(
            'locked songs of the saved playlists',
            playlists.lockedTracks,
          );
    if (!ref.mounted) return;
    _heard = heard;
    _early.reversed.forEach(_addHeard);
    _early.clear();
    _stored = stored;
    _locked = locked.toSet();
    _checkSoon();
  }

  /// 讀不了當成沒有。
  Future<List<T>> _orNone<T>(
    String what,
    Future<List<T>> Function() load,
  ) async {
    try {
      return await load();
    } on Object catch (error) {
      // 例外的內文有曲名與網址，只記型別與錯誤碼。
      if (ref.mounted) {
        ref
            .read(logProvider)
            .warning(
              'Loading the $what failed: ${describeDatabaseError(error)}',
            );
      }
      return [];
    }
  }

  void _addHeard(Heard heard) => _heard = [
    heard,
    for (final other in _heard!)
      if (other.track.ref != heard.track.ref) other,
  ];

  /// 真的出聲了一首（[played] 的第一首），或清掉了播放紀錄。
  void _onPlayed(List<Track> played) {
    if (played.isEmpty) {
      _early.clear();
      if (_heard != null) _heard = [];
      return;
    }
    final heard = (track: played.first, at: ref.read(mixClockProvider)());
    _heard == null ? _early.insert(0, heard) : _addHeard(heard);
    // 在別處剛聽過的，大卡上換掉。
    for (final MapEntry(key: source, value: tracks) in state.previews.entries) {
      if ((state.sizes[source] ?? 0) <= _cardTracks) continue;
      if (tracks.every((t) => t.ref != played.first.ref)) continue;
      _setPreview(source, [
        for (final track in tracks)
          if (track.ref != played.first.ref) track,
      ]);
    }
    _checkSoon();
  }

  /// 這首歌自己聽不到的才不再挑；沒有網路、被限流、音源整個壞了，不是它的錯。
  void _onFailure(PlaybackFailure? failure) {
    if (failure == null) return;
    switch (failure.state.error) {
      case Unavailable() || NotFound() || LoginRequired() || Unsupported():
        _broken.add(failure.state.track.ref);
        _checkSoon();
      case NetworkError() ||
          RateLimited() ||
          CredentialInvalid() ||
          VerificationRequired() ||
          SourceBlocked() ||
          ParseFailure() ||
          null:
        break;
    }
  }

  // --- 推薦歌單 ---

  /// 還沒讀過的一張；沒有，或不久前才白讀一次時是 null。要登入的音源不在推薦裡。
  RemotePlaylistRef? _nextPlaylist(String? source) {
    final now = ref.read(mixClockProvider)();
    if (_readInVain case final last?
        when now.difference(last).abs() < _readAgainAfter) {
      return null;
    }
    final left = [
      for (final playlist
          in ref.read(recommendationsProvider).only(source).interleaved)
        if (!_tried.contains(playlist.ref)) playlist.ref,
    ];
    return left.isEmpty ? null : left[_random.nextInt(left.length)];
  }

  /// 讀一張推薦歌單的第一頁，同時只讀一張；音源說太頻繁的期間不送請求。
  Future<void> _readPlaylist(String? source) async {
    final playlist = _nextPlaylist(source);
    if (_reading || playlist == null) return;
    _reading = true;
    var tracks = const <Track>[];
    try {
      final page = await ref
          .read(playlistPagesProvider)
          .read(playlist, null, byUser: false);
      tracks = page.tracks;
      _tried.add(playlist);
    } on AppError {
      // 用其他的歌補。
    }
    if (!ref.mounted) return;
    _reading = false;
    if (tracks.any((t) => t.access == null)) {
      _read[playlist] = tracks;
    } else {
      _readInVain = ref.read(mixClockProvider)();
    }
    _checkSoon();
  }

  // --- 重開 App ---

  void _restore() {
    final saved = ref.read(savedMixProvider);
    if (saved == null) return;
    _fill = _queue.resumeSource(Mix(saved.source), saved.entries);
    // 對不上現在的佇列，就是一般的佇列。
    if (_fill == null) _save(null);
  }

  void _save(QueueSource? source) => unawaited(
    ref
        .read(savedMixProvider.notifier)
        .set(
          source != null && source.id is Mix
              ? SavedMix((source.id as Mix).source, source.entries)
              : null,
        ),
  );
}

/// 佇列裡的隨心聽：只挑哪個音源，與佇列裡哪些位置（`QueueEntry.id`）是它放的。
class SavedMix {
  const SavedMix(this.source, this.entries);

  final String? source;
  final Set<int> entries;
}

/// 關掉再開後接得下去靠它；沒有隨心聽時是 null。讀不懂當成沒有。
final savedMixProvider = NotifierProvider<SavedMixSetting, SavedMix?>(
  SavedMixSetting.new,
);

class SavedMixSetting extends SavedSetting<SavedMix?> {
  @override
  String get key => 'playback.mix';

  @override
  SavedMix? get fallback => null;

  @override
  ({SavedMix? value})? decode(String raw) {
    if (raw.isEmpty) return (value: null);
    try {
      if (jsonDecode(raw) case {
        'source': final String? source,
        'entries': final List<Object?> entries,
      }) {
        return (value: SavedMix(source, entries.cast<int>().toSet()));
      }
    } on Object {
      // 下面一起當成讀不懂。
    }
    return null;
  }

  @override
  String encode(SavedMix? value) => value == null
      ? ''
      : jsonEncode({'source': value.source, 'entries': value.entries.toList()});
}
