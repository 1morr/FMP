# 票 080 的證據

2026-12-30，全部在 macOS。假音源的畫面、混合佇列、真的 YouTube 與 `perf.dart` 在 `c7b0df4a` 的內容上跑；之後的 `42653fd0` 只收窄「網址被拒絕」告訴插件的條件，`youtube_stream_test`、`stream_refresh_test` 與兩條播放驗收在它上面重跑。iOS、Android 等審查核准後和完整閘門一起跑；Windows 沒碰。

截圖除了 `real-search.jpg` 都用假的音源（`--fake`）：真的首頁有依網路位置決定的地區榜，不能公開。

## Done when

| 例子 | 怎麼跑、看到什麼 | 證據 |
| --- | --- | --- |
| 搜尋有標題、頻道、封面、時長、播放數，往下捲載入下一頁 | 真的 YouTube 搜一次：20 首，捲到底載入第二頁 | `real-search.jpg`、`real-run.txt` |
| 點一首出聲、拖到中間與結尾、播完接下一首 | 真的 YouTube：從頭不跳播過 70 秒（被擋的 client 約 60 秒斷），跳到中間、結尾前 6 秒，接到預載的下一首。只解析 2 次 | `real-run.txt` |
| 超過一小時的影片 | 三小時的檔放在假 CDN，跳到 1:00:00、2:00:00、2:50:00；真的兩小時影片在票 079 用同一種網址與轉送播過，這次沒有重播 | `macos.txt` |
| 網址過期接得下去 | 同一條整合測試，真的播放器：第一條網址到期後跳到 1:00:00，換一條、從那裡接著播，沒有提示、沒有跳歌 | `macos.txt`、`app/integration_test/youtube_stream_test.dart` |
| 三個音源同一個佇列，關掉重開還在 | B 站、網易雲、YouTube 各兩首交錯，自己播完輪流接；重開停在原位，再按播放從那裡接 | `macos.txt`、`fake-queue-restored.jpg` |
| 不能看的影片說原因、跳下一首 | 直播、私人各一首（假的回應） | `fake-live-skipped.jpg`、`fake-private-skipped.jpg` |
| 被擋或要求驗證時停下 | 解析時要求驗證：停在那首，提示「YouTube現在播不了。」。播放中一條網址 403：換一條接著播，看不出來；換來的又 403 就停在那首並提示，全程只多問一次。再按播放會重試；按下一首，B 站的歌照常播 | `fake-blocked-stays.jpg`、`macos.txt` |
| 拿得到音樂榜 | 匿名拿得到，每日的音樂影片榜，兩次請求 | `fake-home-*.jpg`、`real-run.txt` |

搜尋頁多一顆篩選：`fake-search-1280x800.jpg`、`-720x560`、`-390x844`（視窗高度受螢幕限制）。音源標記：`marks.png`。

## 審查打回後（`9caca075`）

- 搜尋與榜逐筆讀，壞的略過；有影片卻一筆都讀不懂才算失敗。
- 403 的規則改成上表那樣。先加的測試在改之前紅了 11 條。
- 「try again later」單獨出現不算被擋；剛播完、還沒有音訊的直播說成直播。
- `youtube_stream_test`、三個音源的佇列與重開、`youtube_look_run` 重跑過。真的 YouTube 沒有再連。

## 其他檢查

既有的 macOS 整合測試 9 個檔都過，`perf.dart` 9 項都 ok（`checks.txt`）。完整閘門還沒跑。播放驗收的 S01、S02 起先沒過：測試假設只有一個音源，改成只載入 B 站後通過。

## 真的連線

全程匿名，沒有 cookie、沒有 visitorData，沒有遇到要求驗證、限流或 403：

- 錄 fixture：搜尋 4 次（兩頁、最多播放、最新發布）、`next` 1 次、`browse` 2 次、`player` 3 次（長片、直播中、不存在）。
- `live` 測試 1 次：解析一次，連續讀 1.5 MB 再抓結尾，通過。
- 實跑 1 次：`browse` 2、搜尋 2、`player` 2。

B 站首頁的榜在實跑時被限流（`-352`），沒有重試。

## 沒驗的

- 私人、地區、會員、年齡限制的真回應：沒有去找這種影片，分類照字眼推，用改寫過的句子測。認不得時說「無法播放」。
- 播放中被 YouTube 真的擋掉：只用假的 CDN。
- 連續播很多首之後會不會被擋。
- iOS、Android、Windows。

## 重跑

```sh
cd app
flutter test test/plugins/youtube_plugin_test.dart test/plugins/plugin_contract_test.dart
flutter test integration_test/youtube_stream_test.dart -d macos --dart-define=FMP_SCRATCH_DATA=fmp-integration-test
dart run tool/real_run.dart -d macos --fake integration_test/real_run/youtube_look_run.dart
flutter test --run-skipped --tags live test/plugins/youtube_live_test.dart   # 真的連線，省著跑
```

榜的 fixture 只有結構是真的，曲名、頻道、id 都是編的；真的榜看得出地區。用錄製工具重錄會寫進真的內容，不要直接提交。
