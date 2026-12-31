import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fmp/data/settings_store.dart';
import 'package:fmp/domain/playlist.dart';
import 'package:fmp/library/list_plays.dart';
import 'package:fmp/library/playlists.dart';

/// 音樂庫與側欄怎麼排歌單（決定 0172）。
enum LibrarySort {
  /// 自己排的順序。
  own,

  /// 最近整份播過的在前，沒播過的照自己排的順序接在後面。
  recent,
  name,
}

/// 選過的排序，重開 App 還在。
final librarySortProvider = NotifierProvider<LibrarySortSetting, LibrarySort>(
  LibrarySortSetting.new,
);

class LibrarySortSetting extends EnumSetting<LibrarySort> {
  @override
  String get key => 'library.sort';

  @override
  LibrarySort get fallback => LibrarySort.own;

  @override
  List<LibrarySort> get values => LibrarySort.values;

  @override
  String encode(LibrarySort value) => switch (value) {
    LibrarySort.own => 'own',
    LibrarySort.recent => 'recent',
    LibrarySort.name => 'name',
  };
}

/// 音樂庫的樣子：封面牆或清單。
enum LibraryLayout { wall, list }

/// 選過的樣子，重開 App 還在。手機寬（true）與電腦各記一份：手機預設清單，電腦預設
/// 封面牆。
final libraryLayoutProvider =
    NotifierProvider.family<LibraryLayoutSetting, LibraryLayout, bool>(
      LibraryLayoutSetting.new,
    );

class LibraryLayoutSetting extends EnumSetting<LibraryLayout> {
  LibraryLayoutSetting(this.phone);

  final bool phone;

  @override
  String get key => phone ? 'library.layout.phone' : 'library.layout';

  @override
  LibraryLayout get fallback => phone ? LibraryLayout.list : LibraryLayout.wall;

  @override
  List<LibraryLayout> get values => LibraryLayout.values;

  @override
  String encode(LibraryLayout value) => switch (value) {
    LibraryLayout.wall => 'wall',
    LibraryLayout.list => 'list',
  };
}

/// 照選的順序排好的歌單，音樂庫與側欄共用；還沒讀回來是 null。
final sortedPlaylistsProvider = Provider<List<LocalPlaylist>?>((ref) {
  final all = ref.watch(playlistsProvider);
  if (all == null) return null;
  int own(int a, int b) => a.compareTo(b);
  List<LocalPlaylist> by(int Function(LocalPlaylist a, LocalPlaylist b) order) {
    final at = [for (var i = 0; i < all.length; i++) i]
      ..sort((a, b) {
        final first = order(all[a], all[b]);
        return first == 0 ? own(a, b) : first;
      });
    return [for (final i in at) all[i]];
  }

  switch (ref.watch(librarySortProvider)) {
    case LibrarySort.own:
      return all;
    case LibrarySort.name:
      return by((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    case LibrarySort.recent:
      final played = {
        for (final p in ref.watch(listPlaysProvider) ?? const [])
          p.list: p.lastPlayedAt.millisecondsSinceEpoch,
      };
      return by((a, b) => (played[b.ref] ?? 0).compareTo(played[a.ref] ?? 0));
  }
});
