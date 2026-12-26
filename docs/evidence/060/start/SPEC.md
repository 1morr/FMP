# 縱切規格：B 站搜尋 → 播放 → 下一首 → 串流過期後恢復

只描述行為。怎麼做由你決定。做完會有一套你看不到的驗收，在 macOS 上用真的播放器跑，只透過 `slice_api.dart` 的介面。

## 要有的東西

1. `lib/slice/slice.dart` 匯出 `Slice createSlice(SliceEnv env)`，實作 `slice_api.dart`（原封不動放進 `lib/slice/`）。
2. 一個能開的 Flutter App：一頁，有搜尋欄、結果清單（曲名、作者、時長、封面）、點一首就從那首開始播整份結果、底部播放列（曲名、位置／總時長、播放暫停、下一首、可拖的進度）。好看不計分，能用就好。
3. macOS 必須能建置、能播。程式不能寫死只有 macOS 能用（之後要上 iOS、Android、Windows）。
4. 你認為值得的測試。

## 行為

**搜尋**
- 結果的曲名、作者是乾淨的文字，跟人在網站上看到的一樣。時長正確。封面網址可以直接載入。
- 失敗分得出原因：連不上、被限流、其他。

**播放**
- `playAll` 之後，正常情況兩秒內出聲。`playing` 代表真的在出聲、位置在前進；還沒出聲是 `loading`。
- 使用者可能亂點：連點好幾首、載入中按下一首、載入中按停止或暫停。最後的狀態永遠照最後一次操作，不會播到前面點的那首，也不會自己又響起來。
- 顯示的總時長從頭到尾都正確，屬於正在播的那首；整首都播得完、拖得到任何位置。網路不穩、連線中途斷掉時也一樣。曲目可能長達十幾小時。
- 拖動之後從那裡接著播；暫停中拖動仍是暫停。

**下一首**
- `next()` 到下一首；已是最後一首時什麼都不做。自然播完自動接下一首，一次只前進一首；最後一首播完是 `ended`。
- 正常網路下，歌播了一陣子之後換下一首（按的或自然接的），要幾乎沒有空檔。

**過期與失敗**
- 串流網址會過期。使用者暫停很久再繼續、放著很久再拖動、播到一半網址失效、輪到下一首時它的網址已經過期，都要能接著播，位置不變，使用者看不到錯誤。暫停中的不會自己開始播。
- 一條串流壞了，先重新取得一次；還是不行才算這首播不了，跳到下一首。
- 連續三首播不了就停在第三首（`failed`），不要一路跳完整份清單。中間有一首成功就重新算。
- 沒有下一首可跳時停在這首（`failed`），`failure` 說明原因。
- 伺服器可能接了連線卻一直不給資料。開始播二十幾秒還沒出聲，就當它壞了。
- 請求太頻繁帳號會被風控：不要輪詢，不要無限重試，同一首沒有理由時不要重複解析。

## B 站 API（匿名，公開行為）

請求一律帶瀏覽器的 `User-Agent`、`Referer: https://www.bilibili.com/`、`Origin: https://www.bilibili.com`；搜尋的 Referer 與 Origin 用 `https://search.bilibili.com`。另帶本地亂數產生的指紋 cookie：`buvid3=<大寫 UUID>infoc; b_nut=<unix 秒>; _uuid=<同 buvid3>`。

| 用途 | 請求 |
|---|---|
| 搜尋 | `GET https://api.bilibili.com/x/web-interface/search/type?search_type=video&page=1&keyword=<關鍵字>` |
| 影片的分段 | `GET https://api.bilibili.com/x/player/pagelist?bvid=<bvid>`；取第一段的 `cid` |
| 取串流 | `GET https://api.bilibili.com/x/player/playurl?bvid=<bvid>&cid=<cid>&fnval=16` |

回應都是 `{"code": 0, "message": "0", "data": …}`；`code` 不是 0 就是失敗：`-412`、`-352`、`-799`，以及 HTTP 412、429，是被限流；`-404` 是找不到；`62002` 是下架。

搜尋 `data.result[]` 的一筆：

```json
{"type": "video", "bvid": "BV1xx411c7mD", "title": "<em class=\"keyword\">lemon</em> &amp; 米津玄師", "author": "某人", "duration": "4:16", "pic": "//i0.hdslb.com/bfs/archive/x.jpg", "play": 1234}
```

`duration` 是 `分:秒` 或 `時:分:秒`，分可以超過 60。

取串流 `data.dash.audio[]` 的一筆（可能有好幾種音質，選 `bandwidth` 最高的）：

```json
{"id": 30280, "baseUrl": "https://…/xxx.m4s?deadline=1767225600&upsig=…", "backupUrl": ["https://…"], "bandwidth": 134695, "mimeType": "audio/mp4", "codecs": "mp4a.40.2", "SegmentBase": {"Initialization": "0-836", "indexRange": "837-9432"}}
```

串流是單檔 fragmented MP4（AAC）。網址裡的 `deadline` 是失效時間（unix 秒），可能沒有。向串流的主機請求時要帶 `Referer: https://www.bilibili.com` 與瀏覽器的 `User-Agent`，不帶會回 403；不要帶 cookie。支援 `Range`。
