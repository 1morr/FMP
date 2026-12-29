# 票 077 的證據

最後的檢查都在 `9b407ba1`（併了 main 之後）上跑，2026-12-30，輸出在 [final.txt](final.txt)：

| 項目 | 結果 |
| --- | --- |
| 完整閘門 `--skip-windows` | macOS、iOS 模擬器、Android 模擬器全過；Windows 沒跑 |
| `perf.dart` | 9 項都是 ok |
| 假 B 站走完 Done when（macOS） | 過 |
| 真 B 站一次（macOS） | 搜尋與播放都成功；首頁排行榜（`-352`）與查分 P 數的請求（412）被限流，沒有重試，搜尋結果因此沒有分 P 數 |

## Done when

情境 `app/integration_test/real_run/media_domains_run.dart` 開真的 App、真的插件與播放器：

```sh
dart run tool/real_run.dart -d macos --fake integration_test/real_run/media_domains_run.dart
```

| 例子 | 看到什麼 |
| --- | --- |
| B 站照舊 | 首頁排行榜有歌；搜尋 20 首；第 1 首出聲且位置前進；下一首接到預載的第 2 首；曲目資訊有發佈時間；第 3 首展開 4 個分 P |
| 網址不在媒體網域 | 一首的宣告主機用 302 轉去沒宣告的、一首主網址與備用網址都沒宣告：兩首都提示「Bilibili不支援播放…已跳下一首」並跳過（`macos-skipped.jpg`）。下一首的主網址沒宣告、備用的有，照樣播 |
| 不會連過去 | App 整段連過的主機只有 `127.0.0.1`、`api.bilibili.com`、`i0.hdslb.com`、`upos-sz-mirror.bilivideo.com`；沒宣告的 `media.undeclared.example` 一次都沒有（`macos-fake-run.txt`） |
| log | 只寫被擋的主機；網址裡的假簽名沒有出現 |


## 測試

- 先紅：只加測試、還沒改 `lib/` 時，`plugin_post_test.dart` 與 `plugin_media_domains_test.dart` 是 `+6 -46`。
- 之後：commit 的快速閘門全過（單元測試、分析、格式、文件）。`npm run build` 重建的插件和提交的一樣。
- 真的播放器（macOS）的 integration_test：`search_and_play`、`preload`、`parts`、`queue`、`stream_refresh` 都過。

| 檢查 | 測試檔（`app/test/`） |
| --- | --- |
| POST 的內容、header、狀態碼；轉址換方法；307、308 換主機不送內容；失敗不重送；log 沒有內容 | `plugins/plugin_post_test.dart` |
| 主網址與每個備用網址；網址裡的帳密；http；帶憑證的 header；manifest 寫錯；manifest 壞掉時通用遮蔽照樣有效 | `plugins/plugin_media_domains_test.dart` |
| 每一次轉址、換來的新網址、Apple 的索引、分段與清單裡的網址；清單內容不交給播放器 | `playback/relay/media_hosts_test.dart` |
| `sig`、`lsig`、`ip`、`ei`、`id`、`visitorData`、簽名在路徑裡；通用遮蔽不變少 | `core/redaction_rules_test.dart`、`core/redaction_corpus_test.dart` |
| 打包的 manifest 不能宣告本機或 IP；B 站宣告的主機 | `plugins/plugin_contract_test.dart`、`plugins/bilibili_plugin_test.dart` |

## 審查打回後改的（`dbc0664f` 之後）

先加的測試在舊的程式上紅 26 條，改完全過：

- 媒體請求的 header 改成白名單：User-Agent、Referer、Origin、Accept、Accept-Language；API 轉址換主機時也只留這些。
- POST 換主機的 307、308，沒有內容也當失敗。
- 錄製 fixture 時，相對的 `Location` 先解析成絕對網址再遮；沒解析過的，最後檢查會抓到。
- 遮蔽分兩步。第一步是 `dbc0664f` 的原樣（宣告的欄位那條樣式，反斜線加了 255 個的上限）；第二步（`encoded_names.dart`）補上名稱換了寫法的（`\u0044`、`%44`、`\u003d` 當等號）與 `token=Bearer 值`，只把還沒遮的換成 `***`。`test/core/redaction_corpus_test.dart` 用 15 種 log 的長相加固定 seed 的 1.5 萬段變形核對：第一步遮掉的值不再出現，重複遮不變；提交前另外跑過一次 20 萬段。30,000 字的鍵、約 400 KB 的一般文字、100 KB 反斜線都在 1 秒內。
- 主網址回清單時，備用網址接得起來，Apple 平台讀索引的那條路也是；清單辨識加 UTF-16 的 BOM。Apple 平台現在把 init 與索引一次要完，請求數沒有變多。

已知沒擋：

- 播放器直接從檔案中間開始讀時，不查開頭是不是清單。
- 包在字串裡的 JSON，宣告的欄位（`visitorData`）的值是物件，或值裡有引號時，只遮到第一段，裡層的 JSON 也會讀不懂；外層照樣讀得懂。真的 `visitorData` 是一段沒有引號的文字，不會遇到。

- 記下很長的一串句點時，遮蔽會卡住幾秒。main 上本來就這樣，記在 `docs/ISSUES.md` 第 34 條。

B 站媒體主機的來源在 [facts-draft.md](facts-draft.md)。

## 合併時要改的文件

- `docs/research/facts-sources.md`：加 [facts-draft.md](facts-draft.md) 那一條。
- `docs/ARCHITECTURE.md`〈模組圖〉的表：`relay/` 補「只連插件宣告的媒體網域，每次轉址都查，不把播放清單交給播放器」；`plugins/` 補「GET 與 POST」。
- 同檔〈目錄結構〉的 `plugins/`：API 的網域是 `domains`，播放網址的是 `mediaDomains`。
- 同檔〈主要依賴〉的 HTTP：補 POST 不自動重送，換主機只留 `plainHeaders` 那五個 header。
- 同檔〈快取〉的圖片：拿掉「和串流網址的網域檢查一起在 M1.5 處理」，只剩封面沒做。
- 同檔〈測試策略〉：假 CDN 在 127.0.0.1 的測試，`PluginHost` 要給 `allowLoopbackMedia: true`，release 版給了也沒用；fixture 用插件 manifest 的 `redact` 遮，相對的 `Location` 存成絕對網址；POST 重播只對方法與網址，同網址照錄製順序。
- `docs/ROADMAP.md` 第 99、100 行：媒體網域與路徑簽名做完了，只留封面網址；第 128 行（串流 header 的憑證）做完了；第 127 行可以用 `redact.fields` 做，還沒做。
- `docs/decisions/0145-local-relay-for-all-platforms.md`：「串流的網域檢查照舊沒有」不再成立。
- 記一個新決定：媒體請求與換主機的轉址只留五個 header（白名單）；沒宣告的網址丟掉、用剩下的播，全部沒宣告才算不能播。
- 票 078：媒體只收 https，事實 F18 說網易雲給的是 http，插件要自己改成 https，`music.126.net` 收不收還沒驗；簽名在路徑用 `redact.mediaPath`；舊版匿名時沒有讀回應的 `Set-Cookie`，所以宿主不交給插件。
- 票 080：`X-Goog-Visitor-Id` 可以帶在 API 請求，換主機時會丟掉；`visitorData` 與 `X-Goog-Visitor-Id` 要寫進 `redact.fields`，`sig`、`lsig`、`ip`、`ei`、`id` 寫進 `redact.mediaParams`。
