/// 把 App 的模組接到驗收的介面（[Slice]）。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/core/errors/app_error.dart';
import 'package:fmp/core/log/log.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/platform/audio_backend.dart';
import 'package:fmp/playback/network_check.dart';
import 'package:fmp/playback/playback.dart';
import 'package:fmp/playback/queue_controller.dart';
import 'package:fmp/playback/queue_saver.dart';
import 'package:fmp/plugins/plugins.dart';

import '../../test/support/fake_network.dart';
import 'slice_api.dart';

/// [network] 回答「音源連得到嗎」；沒給就當成一直連得到。
Slice createSlice(SliceEnv env, {NetworkCheck? network}) =>
    _Baseline(env, network ?? FakeNetwork());

/// [slice] 的 App 模組：驗收介面沒有的操作（加歌、循環）從這裡做。
ProviderContainer containerOf(Slice slice) => (slice as _Baseline)._c;

class _Baseline implements Slice {
  _Baseline(SliceEnv env, this._network) : _ready = Completer() {
    unawaited(_open(env));
  }

  final NetworkCheck _network;
  final Completer<void> _ready;
  late final ProviderContainer _c;
  late final Log _log;
  final _out = StreamController<SliceState>.broadcast(sync: true);
  List<Track> _tracks = [];
  final _byRef = <TrackRef, SliceTrack>{};
  SliceState _state = const SliceState();

  Future<void> _open(SliceEnv env) async {
    _log = await Log.open(
      Directory.systemTemp.createTempSync('slice_'),
      minimumLevel: LogLevel.debug,
    );
    // 驗收的假音源只有 B 站。
    final bundles = [
      for (final bundle in await loadBundledPlugins(rootBundle))
        if (PluginManifest.parse(bundle.manifest).id == 'bilibili') bundle,
    ];
    final backend = createAudioBackend(_log, now: env.now);
    _c = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        logProvider.overrideWithValue(_log),
        savedQueueProvider.overrideWithValue(null),
        pluginHostProvider.overrideWith(
          (ref) => PluginHost(
            bundles: bundles,
            log: _log,
            httpAdapter: _Adapter(env.send),
            allowLoopbackMedia: true,
          ),
        ),
        audioBackendProvider.overrideWithValue(backend),
        networkCheckProvider.overrideWithValue(_network),
        playbackClockProvider.overrideWithValue(env.now),
      ],
    );
    _c.listen(queueProvider, (_, _) => _emit());
    _c.listen(playbackProvider, (_, _) => _emit());
    _c.listen(playbackFailureProvider, (_, _) => _emit());
    _backendDispose = backend.dispose;
    _ready.complete();
  }

  late final Future<void> Function() _backendDispose;
  QueueController get _q => _c.read(queueProvider.notifier);
  Playback get _p => _c.read(playbackProvider.notifier);

  void _emit() {
    final p = _c.read(playbackProvider);
    final i = _c.read(queueProvider).currentIndex;
    if (p == null) {
      _set(const SliceState());
      return;
    }
    final failure = _c.read(playbackFailureProvider);
    final stays =
        p.status == PlaybackStatus.failed &&
        failure?.state == p &&
        (failure!.outcome == FailureOutcome.stopped ||
            failure.outcome == FailureOutcome.stayed);
    final last = i == null || i == _tracks.length - 1;
    _set(
      SliceState(
        track: _byRef[p.track.ref],
        index: _tracks.indexWhere((t) => t.ref == p.track.ref),
        status: switch (p.status) {
          PlaybackStatus.resolving ||
          PlaybackStatus.loading ||
          PlaybackStatus.buffering ||
          PlaybackStatus.waitingForNetwork => SliceStatus.loading,
          PlaybackStatus.playing => SliceStatus.playing,
          PlaybackStatus.paused => SliceStatus.paused,
          PlaybackStatus.completed =>
            last ? SliceStatus.ended : SliceStatus.loading,
          PlaybackStatus.failed =>
            stays ? SliceStatus.failed : SliceStatus.loading,
        },
        position: p.position,
        duration: p.effectiveDuration,
        failure: stays ? _failure(p.error) : null,
      ),
    );
  }

  void _set(SliceState s) {
    _state = s;
    if (!_out.isClosed) _out.add(s);
  }

  static SliceFailure _failure(AppError? e) => switch (e) {
    NetworkError() => SliceFailure.network,
    RateLimited() => SliceFailure.rateLimited,
    NotFound() => SliceFailure.notFound,
    Unavailable() => SliceFailure.unavailable,
    _ => SliceFailure.other,
  };

  @override
  Future<List<SliceTrack>> search(String query) async {
    await _ready.future;
    final host = await _c.read(pluginHostProvider.future);
    try {
      final r = await host.plugins.single.search(query);
      return [
        for (final t in r.tracks)
          SliceTrack(
            id: t.ref.trackId,
            title: t.title,
            author: t.author,
            duration: t.duration,
            coverUrl: t.coverUrl,
          ),
      ];
    } on AppError catch (e) {
      throw SliceException(_failure(e));
    }
  }

  @override
  Future<void> playAll(List<SliceTrack> tracks, {int index = 0}) async {
    await _ready.future;
    _tracks = [
      for (final t in tracks)
        Track(
          ref: TrackRef(pluginId: 'bilibili', trackId: t.id),
          title: t.title,
          author: t.author,
          duration: t.duration,
          coverUrl: t.coverUrl,
        ),
    ];
    for (final (i, t) in tracks.indexed) {
      _byRef[_tracks[i].ref] = t;
    }
    unawaited(_q.clear());
    unawaited(_q.add(_tracks));
    if (index != 0) unawaited(_q.playAt(index));
  }

  @override
  Future<void> next() async {
    await _ready.future;
    await _q.next();
  }

  @override
  Future<void> pause() async {
    await _ready.future;
    await _p.pause();
  }

  @override
  Future<void> resume() async {
    await _ready.future;
    await _p.resume();
  }

  @override
  Future<void> seek(Duration position) async {
    await _ready.future;
    await _p.seek(position);
  }

  @override
  Future<void> stop() async {
    await _ready.future;
    await _p.stop();
  }

  @override
  SliceState get state => _state;
  @override
  Stream<SliceState> get states => _out.stream;
  @override
  Future<void> dispose() async {
    await _ready.future;
    await _backendDispose();
    _c.dispose();
    await _out.close();
  }
}

class _Adapter implements HttpClientAdapter {
  _Adapter(this.send);
  final HttpSend send;
  @override
  Future<ResponseBody> fetch(
    RequestOptions o,
    Stream<Uint8List>? body,
    Future<void>? cancel,
  ) async {
    final r = await send(o.uri, {
      for (final e in o.headers.entries) e.key: '${e.value}',
    });
    return ResponseBody(
      Stream.value(utf8.encode(r.body)),
      r.status,
      headers: {
        for (final e in r.headers.entries) e.key: [e.value],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}
