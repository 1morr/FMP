# 合併 080 時要改的文件

每條寫檔案、位置與要換成的句子。事實的原文在 [facts-draft.md](facts-draft.md)。

## docs/ARCHITECTURE.md

- 〈模組圖〉：`bilibili、netease 插件（TypeScript）` 改成 `bilibili、netease、youtube 插件（TypeScript）`；`youtube、lrclib 插件（規劃中）` 改成 `lrclib 插件（規劃中）`。
- 〈快取〉的「串流網址」，在「一條串流最多 10 次。」後面補：插件可以把換來的那條標成最後一次機會（`blockedIfRefused`），一分鐘內它又被拒絕（401、403、410）就算整個音源被擋：停在那首並提示，不跳下一首；這種網址不留在快取。
- 〈風險與回寫點〉的「YouTube 的 client 會變（事實 F8）：解析串流準備候選序列；壞了就更新插件。」換成：YouTube 的 client 會變（事實 F8）：只用一個、沒有備援（決定 0160），被擋時提示並停下。client 的常數集中在 `app/plugins/youtube/src/clients.ts`，壞了改那裡；`test/plugins/youtube_live_test.dart` 手動跑，用來發現又改了。

## docs/decisions/0039-plugin-capability-list.md

- 〈`resolveStream` 的 `segmentBase`〉後面加一節〈`resolveStream` 的 `refused` 與 `blockedIfRefused`（票 080）〉：請求的 `refused` 是媒體伺服器用 401、403、410 拒絕了上次給的網址，其他換網址的時候不給；回應的 `blockedIfRefused` 是這條再被拒絕就算整個音源被擋。兩個都選填，沒標的插件照舊當成這一首播不了、跳下一首。YouTube 第一次被拒先換一條並標上，IP 沒變又被拒就丟 `source_blocked`。
- 〈各插件能力的介面〉各補一條 youtube：`search` 只有綜合排序與最多播放，YouTube 不再照日期排；`trackInfo` 不給評論數，因為只有約略值，發佈時間只有日期、取 UTC 中午；`charts` 是 YouTube Music 依網路位置給的音樂影片榜，榜名 `Music video chart`、音樂影片排行榜、音乐视频排行榜。

## docs/design-brief.md

- 第 396 行的錯誤分類（要先問擁有者，或記成待追認）：「需驗證」後面加「音源被擋」；「不可用」的原因加「私人、直播、原因不明」。程式已經隨 078 進了 main。

## docs/research/facts-sources.md

- 併入 [facts-draft.md](facts-draft.md) 的 7 條。
- F10：補「新版只用 IOS_PRODUCER 匿名解析，不走這個順序」。

## docs/development.md

- 〈實跑驅動〉的 `--fake`：「假 B 站與假網易雲（`fake_netease.dart`；」改成「假 B 站、假 YouTube 與假網易雲（`fake_netease.dart`；」，「不佔真的 B 站的請求額度」改成「不佔真的音源的請求額度」。
- 同一節的情境可列：`youtube_look_run`（兩種以上音源的畫面與播不了的提示）、`mixed_queue_run` 接 `restore_run`（三個音源同一個佇列、重開）、`youtube_run`（真的 YouTube，省著跑，`01-launch` 的截圖看得出地區、不能公開）。
- 〈開發環境與閘門〉：`tool/check.dart` 沒有 `--help`，帶了不認得的選項會直接開始跑。

## CHANGELOG.md（`[Unreleased]` 的 Added）

- `- **YouTube**：搜尋、播放、曲目資訊與首頁的音樂影片榜多了 YouTube，不用登入；直播還不能播放，私人影片會說明原因並跳下一首；YouTube 擋掉播放時停在那首並提示，其他音源照常能播`

## GLOSSARY.md

- 不用改：沒有新詞。

## docs/ISSUES.md

- 第 41 條（封面有點糊）、第 50 條（預載換過網址後的誤判）已經有了。
- 新增：手機寬度有三個音源時，搜尋頁的 YouTube 篩選整個在排序鈕底下，要先把那一列往左捲才點得到；選中後也不會自己捲進來。建議併進票 081。
- 新增：斷網時去問下一首、網路回來後那次才失敗，App 會以為是這首有問題，不再預載它，要到輪到它才重新問；換歌會慢一點，不會播不了。位置在 `app/lib/playback/playback.dart` 的 `_resolveNext`：應該看問的當下有沒有網路。重現：`waiting_test` 的「is tried again when only the network was missing」把 `answerAfter` 設成 200 毫秒。
- 新增：三條單元測試的時限太短，機器忙時會紅：`stream_relay_test` 的「the ranges of one read share a connection」（0.2 秒沒回應就換連線）、`waiting_test` 的「without a network the source is asked once, and one check decides」（0.1 秒就先查網路，插件還沒問到）與「is tried again when only the network was missing」（同上一條的缺口）。數字在 `docs/evidence/080/final.txt`。
- 第 45 條補：票 080 又遇到一次，額度剩 107 時從 69,334 接著要。同檔的「斷網（refused）30 秒」也在完整閘門紅過一次，之後 5 次都過，原因沒抓到。
- 新增：YouTube 的限流句子若在兩段之間換行，會認不得而跳下一首；沒見過真的。位置在 `app/plugins/youtube/src/playability.ts`，把 `.*` 改成 `[\s\S]*`。

## docs/tickets/080-youtube-source.md

- `status: done`、`reviewed: 09568172`（之後只動測試與證據）。
- `## Evidence` 用下面這段（去掉前面的 `> `）：

> - 每一條驗收、截圖與測試在 [`docs/evidence/080/`](../evidence/080/README.md)。真的 YouTube 在 macOS 匿名搜一次、翻一頁、從頭連續播過 70 秒並接下一首，沒有被要求驗證。
> - 完整檢查（`e9b83739`，沒有 Windows）：macOS 與 iOS 全過；紅 4 個都不是 App 的問題。Android 的 `youtube_stream_test` 與 `queue_test` 改好測試後過；斷網測試時過時不過（`docs/ISSUES.md` 第 45 條）；3 條單元測試的時限太短。
> - iOS、Android 模擬器用假音源各播過 YouTube 的歌。
> - 沒驗的：Windows；手機上真的 YouTube；真的被 YouTube 擋掉、真的私人或地區限制的影片；連續播很多首。
