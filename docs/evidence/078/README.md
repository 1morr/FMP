# 票 078 的證據

下面到〈測試〉為止在 `1fccd35d` 上驗，2026-12-30，實跑是 macOS。手機與完整閘門在〈合併前〉，Windows 沒碰。實跑時的內容和這個 commit 相同，commit 是跑完才 amend 的。

假音源的情境（播放器、插件、資料庫都是真的，伺服器是假的）與重開：

```sh
dart run tool/device_lock.dart -- bash -c 'dart run tool/real_run.dart -d macos --fake --out <暫存目錄>/netease integration_test/real_run/netease_run.dart && dart run tool/real_run.dart -d macos --fake --out <暫存目錄>/restore integration_test/real_run/restore_run.dart'
```

真的音源（匿名，搜一次、播一首）：

```sh
dart run tool/real_run.dart -d macos integration_test/real_run/netease_live_run.dart
```

兩段的 log 摘要在 [run.txt](run.txt)。

## Done when

| 例子 | 看到什麼 | 圖 |
| --- | --- | --- |
| 選網易雲搜尋，往下捲載入下一頁 | 有歌名、歌手、封面、時長；20 首變 40 首 | [search-1280x800](search-1280x800.jpg)、[search-next-page](search-next-page.jpg) |
| 點免費的歌出聲，能拖進度，下一首先準備好 | 真的歌：3:43 整首、320 kbps MP3，播到 4 秒；拖到 2:00 接著播與預載下一首是假音源驗的 | [live-playing](live-playing.jpg)、[playing](playing.jpg) |
| 和 B 站的歌同一個佇列，重開還在 | 網易雲、B 站、網易雲輪流播；重開後佇列一樣，停在 1:05，按播放接著播 | [playing](playing.jpg)、[restored](restored.jpg) |
| 要會員或登入的歌寫明原因再跳過 | 「需要會員才能播放」「要登入網易雲音樂才能播放」，跳到下一首 | [skipped-members](skipped-members.jpg)、[skipped-login](skipped-login.jpg) |
| 試聽片段不當成整首 | 「要在網易雲音樂付費才能聽完整版」，跳到下一首。回應是假的：真的試聽回應還沒遇過 | [skipped-trial](skipped-trial.jpg) |
| 曲目資訊有專輯與發佈時間 | 有；沒有的列不顯示 | [track-info](track-info.jpg) |
| 首頁拿得到熱歌榜 | 有，排在 B 站的榜下面 | [home-chart](home-chart.jpg) |

搜尋頁多一顆音源 chip：1280×800、[720×560](search-720x560.jpg)、[390×844](search-390x844.jpg) 都沒破。手機寬時第三顆會有一部分在排序鈕底下，那一列可以橫捲。只截了深色。

音源標記：[mark.png](mark.png)，上排是 B 站的，下排是網易雲的，大小 13、15、18、48、160。

## 測試

- `app/test/plugins/netease_crypto_test.dart`：MD5 用 RFC 1321 附錄 A.5 的 7 組，AES 用 FIPS 197 附錄 C.1 與 NIST SP 800-38A F.1.1，跑的是打包產物、在真的引擎裡。另外拿 500 組隨機資料和 Node 的 crypto 比過，全部一樣。
- `app/test/plugins/netease_plugin_test.dart`：轉換、分頁、每種拿不到的原因、限流不重試、log 沒有簽名。
- 契約測試重播 5 份錄下來的回應。
- commit 的快速閘門全過；重新打包的插件和提交的逐位元組相同。

查到的 API 行為在 [facts-draft.md](facts-draft.md)。

## 合併前

輸出在 [final.txt](final.txt)。

| 項目 | 結果 |
| --- | --- |
| 完整閘門 `--skip-windows`，`fa5bfa33` | 紅 4 個，其他全過：三個平台的 `playback_acceptance`，Android 的 `network_loss_acceptance` 一條 |
| `playback_acceptance` 補跑，`999a8062` | macOS、iOS、Android 各 23 條全過。原因是驗收的假音源只有 B 站，卻載入了所有插件 |
| `netease_run`（假音源） | iOS 在 `999a8062` 過。Android 第一次找不到榜名，因為情境寫死中文、模擬器是英文；改好後過，就是 `0b4aaadf` 的內容 |
| Android 斷網那條，`999a8062` | 開始時負載都低於 12，單獨跑兩次：一次過，一次紅 |

斷網那條（預載的下一首播完，網路回來後 5 秒內接著播）紅的原因在假 CDN。它恢復時先快給 90,000 位元組，之後每秒 3,000，所有連線合用。暫時加紀錄跑 6 次：

- 4 次只開一條連線，1.5 秒接上。
- 2 次先從檔案開頭讀，把快的那段吃到剩 230 與 467 位元組，再另開一條從 69,334 讀，花 7.9 與 6.7 秒。

這次沒有改到那條路徑，測試也還沒修，所以 Android 上它還會時過時不過。

合併時要改的文件列在 [merge-notes.md](merge-notes.md)。
