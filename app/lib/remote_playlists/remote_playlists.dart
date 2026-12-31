/// 音源上的歌單：推薦的那一排、打開一張來讀。之後的匯入歌單也接在這裡；
/// 使用者自己的歌單是另一個模組，不互相依賴。
library;

export 'src/play_remote_playlist.dart';
export 'src/recommended_playlists.dart';
export 'src/remote_playlist_reader.dart';
export 'src/source_access.dart'
    show
        PlaylistPages,
        playlistPageGapProvider,
        playlistPagesProvider,
        remotePlaylistsClockProvider,
        sourceAccessProvider;
