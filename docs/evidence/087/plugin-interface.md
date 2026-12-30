# 插件介面：推薦歌單與讀歌單（票 087）

協調者 2026-12-30 同意，已照這份實作。依據是事實 F41–F45（2026-12-30 匿名實測）。

## 兩個插件能力

```ts
/** 遠端歌單的外觀，不含曲目。欄位規則同 PluginTrack。 */
interface PluginPlaylist {
  id: string;              // 格式由插件決定，宿主不解讀
  title: string;
  author?: string;
  description?: string;
  coverUrl?: string;
  coverLargeUrl?: string;
  trackCount?: number;     // 音源標示的首數，含聽不到的
  playCount?: number;
  url?: string;
}

// recommendedPlaylists：一次一批，不分頁
interface RecommendedPlaylistsRequest { limit: number }
interface RecommendedPlaylistsResponse { playlists: PluginPlaylist[] }

// readPlaylist：一次一頁
interface ReadPlaylistRequest { playlistId: string; pageToken?: string }
interface ReadPlaylistResponse {
  playlist?: PluginPlaylist;   // 第一頁必給，之後不用
  tracks: PluginTrack[];       // 照歌單的順序，可以重複
  unavailableCount?: number;   // 這一頁少了幾首（下架、隱藏、讀不懂）
  nextPageToken?: string;      // 沒給就是讀完了
}
```

- **用權杖，不用頁碼**：照 YouTube Data API `playlistItems.list` 的 `pageToken`、`nextPageToken`。YouTube 只有權杖；搜尋用頁碼，跳頁得從頭走過去。權杖自己帶夠資料，引擎重開後還能接著讀。
- **首數對得上**：每頁的 `tracks` 加 `unavailableCount`，全部加起來要等於 `trackCount`。票寫的「標示的首數等於讀到的首數」照字面做不到：網易雲一張標 737 首的，前 500 首有 51 首下架（F45）；YouTube 標 61 首的藏了 7 首（F43）。所以少的要說出來，畫面能寫「98 首，3 首聽不到」。契約測試照權杖讀到最後一頁再算；實際執行時對不上，寫 log 並標成不完整，不當成失敗。
- **記憶體**：宿主一次拿一頁，不替呼叫者湊整張。網易雲一頁 200 首（第一頁兩個請求，之後各一個），YouTube 一頁最多 100。

## 登入了才用的能力

manifest 選填的 `needsLogin` 列出要登入這個音源才用的能力，例如 `"needsLogin": ["recommendedPlaylists"]`。寫法和 `searchSorts` 一樣：不認得的名稱、沒宣告的能力略過；不是字串陣列時整個插件不載入。

- 宿主沒有這個音源的登入身分時，不問、也不顯示存著的；存著的不刪。別的能力照用。
- 現在只有推薦歌單看它。網易雲列了 `recommendedPlaylists`：沒登入時推薦的多半播不了（[facts-draft.md](facts-draft.md)、[live.txt](live.txt)）。`readPlaylist` 沒有列，匯入公開歌單不用登入。
- 登入狀態只從 `signedInSourcesProvider`（`app/lib/plugins/src/providers.dart`）來，現在一律是空的。做登入的那張票改它，推薦歌單會自己重算、去問。

## 現在聽不到的歌

`PluginTrack` 多一個選填的 `access`（`GLOSSARY.md` 的存取等級），說現在的身分為什麼聽不到整首：

| 值 | 意思 |
| --- | --- |
| `'membership'` | 要先成為會員 |
| `'purchase'` | 要買下 |
| `'unavailable'` | 音源不給聽，分不出是要登入、沒有播放權還是別的 |

- 聽得到或不知道就不給，宿主照常問 `resolveStream`。身分有會員時插件就不給。
- **跟著身分走**：`access` 只對讀的當下的身分有效，快取也存著它，沒有記是哪個身分。登入、登出或會員變了，做登入的那張票要重讀開著的歌單，也要讓存著的過期；不然最多晚 24 小時才更新。`remote_playlists_test` 有一條看住「重讀會把存著的等級整份換掉」。
- 宿主不認得的字串當成不知道，之後加新的等級不會弄壞舊版。
- 網易雲讀歌單時看曲目詳情的 `privileges.pl`：大於 0 就不給；是 0 時 `song.fee` 1 是會員、4 是購買，其他是 `unavailable`（[facts-draft.md](facts-draft.md)）。回應沒有 `pl` 時只看 `fee`。沒有「要登入」：登入後能不能播沒有驗過（事實 F16），不寫沒把握的原因。搜尋與榜沒有給。
- 整份播時不放進佇列，也不去問音源；使用者自己單擊、加入佇列照舊。

## 匯入歌單時放得下嗎

| 之後要做的 | 怎麼用 |
| --- | --- |
| 讀自己的私人歌單 | 同一個 `readPlaylist`；憑證由 `login` 那張票決定怎麼帶，沒登入丟 `login_required` |
| 列出自己的歌單 | 另一個能力，回同樣的 `PluginPlaylist[]`。決定 0039 的 `readRemotePlaylists` 因此拆成兩半，「讀內容」由這張先做 |
| 手動更新 | 從第一頁讀到完，全部成功才一次換掉；讀到一半失敗，原來的不動 |
| 顯示進度 | 已讀首數除以 `trackCount` |
| 沒變就不重讀 | 之後加選填的 `revision`，現在不做 |

## API 版本

`ARCHITECTURE.md` 與 manifest 都沒有插件 API 版本。現有的規則是決定 0038、0039：宿主略過不認得的能力，`app-v2.0.0` 之後才凍結、只加選填欄位。這張只加兩個能力，不加版本欄位。

## 宿主

新模組 `app/lib/remote_playlists/`，推薦與讀歌單放一起，之後匯入歌單也接這裡；資料模型 `RemotePlaylist` 放 `domain/`（`GLOSSARY.md` 的遠端歌單）。

| 事 | 做法 |
| --- | --- |
| 推薦歌單過期 | 24 小時；失敗時留著上次的 |
| 歌單內容過期 | 24 小時；只存整張讀完的，留最近打開的 20 張 |
| 一個音源失敗 | 各自抓、各自記錯，同 `charts/` |
| 一直有下一頁 | 一張最多讀 10,000 首（連聽不到的）、200 頁，到了就停、標成不完整、寫 log、不存。YouTube 一張最多 5,000 首，多數音樂服務 10,000；讀 10,000 首網易雲 50 頁、YouTube 100 頁，留一倍。背景重讀撞到時留著原來那份，24 小時內不再自動重讀 |
| 推薦是空的 | 當成這次沒抓到：留著上次的、寫 log，下次出現再試 |
| 同一張連開連關 | 接著等同一個請求 |
| 限流 | 那個音源的這兩個能力停 30 分鐘不自動請求，已讀到的留著；使用者按「重試」才提早試 |
| 文字長度 | 歌單名稱、作者與曲名截到 300 字，說明 2,000 字；一頁最多 500 首，權杖最長 16,384 字元、不寫 log |
| 快取壞了 | 讀不懂、少了幾首都當成沒有，重抓 |
| 資料庫 | 新增 4 張快取表，schema 7 升 8；和票 064 使用者自己的歌單分開 |

這張是第 8 版，票 086 用第 9 版（協調者 2026-12-30 定）。

## 各音源

- **網易雲**：`/api/personalized/playlist` 取 30 張；讀歌單先拿全部編號，再分批問曲目（F44、F45）。
- **YouTube**：`FEmusic_home` 收使用者建的（`PL`）與官方的（`RDCLAK`），看過三次是 6、10、10 張；官方歌單的下一頁會重複，讀過的 id 帶在權杖裡去掉；讀歌單用 WEB 的 `browse`（F42、F43）。首頁的 fixture 全部換成編的名稱與 id，因為內容看得出地區。
- **B 站**：不宣告這兩個能力，沒有合適的公開推薦歌單（F41）。

## 沒驗的

登入後的私人歌單、超過 737 首的網易雲歌單、超過兩頁的 YouTube 清單、限流的回應。
