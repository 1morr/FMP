# 合併 087 時要改的文件

## docs/ARCHITECTURE.md

- 〈模組圖〉：加 `REMOTE["remote_playlists 遠端歌單與快取"]`，`UI --> REMOTE`、`REMOTE --> HOST & DATA & PLAY`。
- 〈模組圖〉的表加一列：`app/lib/remote_playlists/`，推薦歌單、一頁一頁讀公開歌單、整份播、限流時停；Riverpod notifier。
- 同一張表的 `app/lib/playback/`：加整份播（`QueueFill`：第一批先播、其餘讀到就接，使用者改做別的事就失效）與「正在播的是哪一份」（`playingSourceProvider`，票 086 的捷徑與榜卡可以用）。
- 〈目錄結構〉的 `library/`：現在有 `playlist_sort.dart`，每張歌單各記一份排序。
- 〈目錄結構〉：`charts/` 下面加 `remote_playlists/  遠端歌單：推薦、讀取與快取；之後匯入歌單接這裡`。
- 〈快取〉加一條：推薦歌單每個音源最後一批，與整張讀完的遠端歌單最近打開的 20 張，都存 drift、24 小時過期，過期先顯示舊的再背景重讀。讀不懂或曲目少了當成沒有。被限流、要求驗證或擋掉的音源 30 分鐘不自動請求，只記在記憶體，使用者重試不受限。一張歌單最多讀 10,000 首、200 頁，到了就停、標成不完整，照樣存，24 小時內不再重讀。

## docs/decisions/0039-plugin-capability-list.md

- 能力表加 `recommendedPlaylists`、`readPlaylist`；`readRemotePlaylists` 改成只剩「列出自己的遠端歌單」。
- manifest 的選填欄位加 `needsLogin`（[plugin-interface.md](plugin-interface.md)〈登入了才用的能力〉），網易雲列 `recommendedPlaylists`。
- 曲目的選填欄位加 `access`（[plugin-interface.md](plugin-interface.md)〈現在聽不到的歌〉）。
- 〈各插件能力的介面〉加一節，內容取自 [plugin-interface.md](plugin-interface.md)。

## 其他

- `GLOSSARY.md`〈音樂庫〉：建議加「推薦歌單」：音源推薦的公開歌單；有的音源要登入才給。
- `docs/research/facts-sources.md`：F41 到 F45 已經寫好了；[facts-draft.md](facts-draft.md) 要補進去，並在 F33 註明只有搜尋的 `privilege` 不能用。
- `CHANGELOG.md` 的 Added：`- **首頁**：推薦歌單：YouTube 的歌單排成一排，不用登入；點進去看得到全部的歌，可以整份播、隨機播、在裡面找和排序，聽不到、要會員的歌會寫出幾首，整份播時跳過；開過的歌單沒有網路也看得到`

## 做登入的那張票要接的

- `signedInSourcesProvider`（`app/lib/plugins/src/providers.dart`）改成給有登入身分的音源，網易雲的推薦歌單就會回到首頁。
- 重讀開著的歌單，並讓存著的過期（[plugin-interface.md](plugin-interface.md)〈現在聽不到的歌〉）。

## DESIGN.md

- 第 2 節〈存取等級〉加一種：音源不給聽＝「聽不到」，次要字色、沒有底，歌名也用次要字色。
- 第 5.1 節：歌單詳情桌面 176、內容窄於 720 時 140、視窗 2100 以上 320，手機 160。
- 第 10 節：歌單頁的作者從列寬 900 起才自己一欄。
- 第 11 節：封面架右邊露出下一張 28。
- schema 是第 8 版，票 086 用第 9 版。
