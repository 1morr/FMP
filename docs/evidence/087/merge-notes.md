# 合併 087 第一段時要改的文件

## docs/ARCHITECTURE.md

- 〈模組圖〉：加 `REMOTE["remote_playlists 遠端歌單與快取"]`，`UI --> REMOTE`、`REMOTE --> HOST & DATA`。
- 〈模組圖〉的表加一列：`app/lib/remote_playlists/`，推薦歌單、一頁一頁讀公開歌單、限流時停；Riverpod notifier。
- 〈目錄結構〉：`charts/` 下面加 `remote_playlists/  遠端歌單：推薦、讀取與快取；之後匯入歌單接這裡`。
- 〈快取〉加一條：推薦歌單每個音源最後一批，與整張讀完的遠端歌單最近打開的 20 張，都存 drift、24 小時過期，過期先顯示舊的再背景重讀。讀不懂或曲目少了當成沒有。被限流、要求驗證或擋掉的音源 30 分鐘不自動請求，只記在記憶體，使用者重試不受限。一張歌單最多讀 10,000 首、200 頁，到了就停、標成不完整、不存。

## docs/decisions/0039-plugin-capability-list.md

- 能力表加 `recommendedPlaylists`、`readPlaylist`；`readRemotePlaylists` 改成只剩「列出自己的遠端歌單」。
- 〈各插件能力的介面〉加一節，內容取自 [plugin-interface.md](plugin-interface.md)。

## 其他

- `GLOSSARY.md`〈音樂庫〉：建議加「推薦歌單」：音源推薦的遠端歌單，不需登入。
- `docs/research/facts-sources.md`：F41 到 F45 已經寫好了。
- `CHANGELOG.md`：第一段使用者看不到，等第二段再寫。
- schema 是第 8 版，票 086 用第 9 版。
