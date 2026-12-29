# 票 077 的證據

除了另外寫的，都在 `6f696951` 加上這次一起提交的實跑情境上驗，2026-12-30，macOS，假的 B 站。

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

真的 B 站還沒試：等大腦說可以。

## 測試

- 先紅：只加測試、還沒改 `lib/` 時，`plugin_post_test.dart` 與 `plugin_media_domains_test.dart` 是 `+6 -46`。
- 之後：commit 的快速閘門全過（單元測試、分析、格式、文件）。`npm run build` 重建的插件和提交的一樣。
- 真的播放器（macOS）的 integration_test：`search_and_play`、`preload`、`parts`、`queue`、`stream_refresh` 都過。

| 檢查 | 測試檔（`app/test/`） |
| --- | --- |
| POST 的內容、header、狀態碼；轉址換方法；307、308 換主機不送內容；失敗不重送；log 沒有內容 | `plugins/plugin_post_test.dart` |
| 主網址與每個備用網址；網址裡的帳密；http；帶憑證的 header；manifest 寫錯；manifest 壞掉時通用遮蔽照樣有效 | `plugins/plugin_media_domains_test.dart` |
| 每一次轉址、換來的新網址、Apple 的索引、分段與清單裡的網址；清單內容不交給播放器 | `playback/relay/media_hosts_test.dart` |
| `sig`、`lsig`、`ip`、`ei`、`id`、`visitorData`、簽名在路徑裡；通用遮蔽不變少 | `core/redaction_rules_test.dart` |
| 打包的 manifest 不能宣告本機或 IP；B 站宣告的主機 | `plugins/plugin_contract_test.dart`、`plugins/bilibili_plugin_test.dart` |

## 審查打回後改的（`dbc0664f` 之後）

先加的測試在舊的程式上紅 26 條，改完全過：

- 媒體請求的 header 改成白名單：User-Agent、Referer、Origin、Accept、Accept-Language；API 轉址換主機時也只留這些。
- POST 換主機的 307、308，沒有內容也當失敗。
- 錄製 fixture 時，相對的 `Location` 先解析成絕對網址再遮；沒解析過的，最後檢查會抓到。
- 遮蔽先解開名稱再比對（`\u0044`、`%44`、包在字串裡好幾層的 JSON）。另外用 15 萬段隨機拼的文字和舊版對照，重複遮都不變；過程中找到 `token=Bearer 值` 會露出值（舊版就有），一起修了。
- 主網址回清單時，備用網址接得起來，Apple 平台讀索引的那條路也是；清單辨識加 UTF-16 的 BOM。Apple 平台現在把 init 與索引一次要完，請求數沒有變多。

已知沒擋：播放器直接從檔案中間開始讀時，不查開頭是不是清單。

B 站媒體主機的來源在 [facts-draft.md](facts-draft.md)。
