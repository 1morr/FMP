import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:fmp/core/errors/app_error.dart';
import 'package:fmp/domain/audio_stream.dart';
import 'package:fmp/domain/track.dart';
import 'package:fmp/playback/stream_resolver.dart';

/// 向音源要幾次；音源由測試決定什麼時候回答。
void main() {
  const track = Track(
    ref: TrackRef(pluginId: 'songs', trackId: 'a'),
    title: 'a',
    author: 'A',
  );
  final now = DateTime.utc(2027, 1, 15, 8);
  AudioStream stream(String name) => AudioStream(
    url: Uri.parse('https://cdn.example.com/$name'),
    expiresAt: now.add(const Duration(hours: 2)),
  );

  late List<Completer<AudioStream>> asked;
  late StreamResolver resolver;
  setUp(() {
    asked = [];
    resolver = StreamResolver(
      ask: (_, {refused = false}) => (asked..add(Completer())).last.future,
      now: () => now,
    );
  });

  test('joining a request that fails uses what was asked for since, instead of '
      'asking again', () async {
    unawaited(resolver.resolve(track).then((_) {}, onError: (Object _) {}));
    final joined = resolver.resolve(track);
    resolver.giveUpAsking(track);
    final fresh = resolver.resolve(track);
    await pumpEventQueue();
    asked[1].complete(stream('new'));
    expect((await fresh).url.path, '/new');

    asked[0].completeError(const NetworkError());
    expect((await joined).url.path, '/new');
    expect(asked, hasLength(2));
    expect((await resolver.resolve(track)).url.path, '/new');
  });

  test('several that joined share the one that is asked again', () async {
    final all = [for (var i = 0; i < 4; i++) resolver.resolve(track)];
    all.first.ignore();
    await pumpEventQueue();
    asked[0].completeError(const NetworkError());
    await pumpEventQueue();
    expect(asked, hasLength(2));
    asked[1].complete(stream('new'));
    for (final one in all.skip(1)) {
      expect((await one).url.path, '/new');
    }
  });

  test('a last chance is not used again: the next play asks anew', () async {
    final renewed = resolver.renew(track, refused: true);
    await pumpEventQueue();
    asked[0].complete(
      AudioStream(
        url: Uri.parse('https://cdn.example.com/last'),
        expiresAt: now.add(const Duration(hours: 2)),
        blockedIfRefused: true,
      ),
    );
    expect((await renewed).blockedIfRefused, isTrue);

    final again = resolver.resolve(track);
    await pumpEventQueue();
    expect(asked, hasLength(2));
    asked[1].complete(stream('new'));
    expect((await again).url.path, '/new');
  });
}
