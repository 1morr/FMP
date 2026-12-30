import 'dart:convert';

import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/data/settings_store.dart';
import 'package:fmp/domain/track.dart';

/// 歌單頁怎麼排歌；只改看的順序，不改歌單。
enum PlaylistSort {
  /// 歌單的順序。
  own,
  title,
  author,
  duration;

  static final _stored = {
    'own': own,
    'title': title,
    'author': author,
    'duration': duration,
  };

  /// 照這個順序排 [tracks]，回傳原本的位置；一樣的照歌單的順序。
  List<int> order(List<Track> tracks, Iterable<int> among) {
    final at = among.toList();
    int by(int Function(Track a, Track b) compare, int a, int b) {
      final order = compare(tracks[a], tracks[b]);
      return order == 0 ? a.compareTo(b) : order;
    }

    int text(String a, String b) => a.toLowerCase().compareTo(b.toLowerCase());
    switch (this) {
      case own:
        break;
      case title:
        at.sort((a, b) => by((a, b) => text(a.title, b.title), a, b));
      case author:
        at.sort((a, b) => by((a, b) => text(a.author, b.author), a, b));
      case duration:
        // 不知道長度的排最後。
        const unknown = Duration(days: 9999);
        at.sort(
          (a, b) => by(
            (a, b) => (a.duration ?? unknown).compareTo(b.duration ?? unknown),
            a,
            b,
          ),
        );
    }
    return at;
  }
}

/// 每張歌單選過的排序（決定 0172），重開 App 還在；沒選過是歌單的順序。
final playlistSortsProvider =
    NotifierProvider<PlaylistSorts, Map<String, PlaylistSort>>(
      PlaylistSorts.new,
    );

class PlaylistSorts extends SavedSetting<Map<String, PlaylistSort>> {
  /// 音源的歌單看過就算，只記最近改過的這麼多張。
  static const keep = 200;

  @override
  String get key => 'playlist.sorts';

  @override
  Map<String, PlaylistSort> get fallback => const {};

  @override
  ({Map<String, PlaylistSort> value})? decode(String raw) {
    try {
      return (
        value: {
          for (final MapEntry(:key, :value)
              in (jsonDecode(raw) as Map<String, dynamic>).entries)
            key: ?PlaylistSort._stored[value],
        },
      );
    } on Object {
      return null;
    }
  }

  @override
  String encode(Map<String, PlaylistSort> value) => jsonEncode({
    for (final MapEntry(:key, value: sort) in value.entries)
      key: PlaylistSort._stored.entries.firstWhere((e) => e.value == sort).key,
  });

  /// [playlist] 換成 [sort]。
  Future<void> choose(String playlist, PlaylistSort sort) {
    final next = {...state}..remove(playlist);
    if (sort != PlaylistSort.own) next[playlist] = sort;
    while (next.length > keep) {
      next.remove(next.keys.first);
    }
    return mapEquals(next, state) ? Future.value() : set(next);
  }
}
