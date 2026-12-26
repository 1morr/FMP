# 票 068 的證據

修法的 commit 是 `27ff0246`，修之前是 `622b2ad6`。2026-12-27，macOS。零聯網：假的 B 站與 CDN、本機伺服器。

| 驗收例子 | 怎麼驗 | 結果 |
| --- | --- | --- |
| 監聽 socket 失效後同時探活兩次 | `app/test/playback/relay/stream_relay_test.dart`：真的 socket，第二次探活的失敗扣到第一次重開完才交給它 | 修前紅（回 `[true, false]`、埠換了、原埠被佔著），修後綠 |
| 預載交給播放器的那幾毫秒按下一首 | `app/test/playback/relayed_backend_test.dart`、`app/test/playback/just_audio_backend_test.dart`；真的播放器用 `preload_race_run.dart` | 修前紅；真的播放器修前 5/5 接不到第三首，修後 5/5 接上（`preload-race-macos.txt`） |
| 兩條測試修前是紅的 | `red.txt` | 三條都紅 |
| 23 項驗收 macOS | 見下 | 23/23 過 |

兩個預載修法各拿掉一個時，都剛好有一條測試轉紅：拿掉 `relayed_backend.dart` 的那個是 `relayed_backend_test`，拿掉 `just_audio_backend.dart` 的那個是 `just_audio_backend_test`。

## 23 項驗收（`27ff0246`）

在 `app/`：`dart run tool/device_lock.dart -- flutter test integration_test/playback_acceptance_test.dart -d macos --dart-define=FMP_SCRATCH_DATA=fmp-integration-test`。S01–S23 全過。

| 量什麼（毫秒） | 這次 | 票 060 的 macOS |
| --- | --- | --- |
| 長片起播（整套一起跑） | 447 | 473、478 |
| 按下一首（已預載） | 75 | 69–89 |
| 自動接下一首 | 15、15 | 10–12 |
| 伺服器不給資料到下一首出聲 | 21439 | 21374、21421 |

同一個 commit：`integration_test/preload_test.dart` 在 macOS 3 項過；pre-commit 快速閘門過（1630 個測試過、2 個略過）。

沒跑：iOS、Android、Windows，完整閘門。
