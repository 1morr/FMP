# 合併 078 時要改的文件

每條寫檔案、位置與要換成的句子。事實的原文與來源在 [facts-draft.md](facts-draft.md)。

## docs/ARCHITECTURE.md

- 〈模組圖〉：`BILI["bilibili 插件（TypeScript）"]` 改成 `BILI["bilibili、netease 插件（TypeScript）"]`；「規劃中」那格拿掉 netease，歌詞能力還沒做，080 先合併的話一起拿掉 youtube。
- 〈主要依賴〉的「插件建置」一列補一句：netease 的 MD5 與 AES-128-ECB 自己寫（`app/plugins/netease/src/`），沒有 npm 的執行期依賴。
- 〈測試策略〉不用改。

## docs/research/facts-sources.md

- F14：改成 2026-12-30 匿名實測可用；`expi` 是 1200，免費歌給 320 kbps 的 MP3。
- F15：會員歌看曲目詳情或搜尋結果的 `song.fee`，串流回應與 `privilege` 的 `fee` 匿名時都是 0；1 是會員，4 是買專輯。
- F16：匿名拿不到網址時，會員、`fee=8`、`fee=0` 的歌都是 `code=404`、`fee=0`、`url=null`，要再查曲目詳情才分得出；`flag` 有 256 的沒說原因。
- F17：補「2026-12-30 匿名查 5 首，沒有一首給試聽片段，回試聽的條件仍未驗」。
- F18：補「同一個網址改成 https 也收，插件自己改」。
- 新增：播放網址的簽名在路徑與參數 `vuutv`，另有 `cdntag`，兩處都要宣告遮蔽。
- 新增：搜尋 `POST /api/cloudsearch/pc`，`privilege` 每首都一樣，不能拿來判斷播不播得了。
- 新增：曲目詳情 `POST /api/v3/song/detail` 有專輯與 `publishTime`（不知道時是 0），沒有播放數、按讚數、簡介。
- 新增：熱歌榜是歌單 3778678，`POST /api/v6/playlist/detail` 帶 `n` 就有完整曲目，一次請求就夠。
- 新增：封面收 https，`?param=<邊長>y<邊長>` 給那個大小的 JPEG。

## docs/decisions/0039-plugin-capability-list.md

- 〈各插件能力的介面〉的 `search`、`trackInfo`、`charts` 各補一條 netease：不宣告排序、沒有播放數；曲目資訊只有專輯與發佈時間；榜是熱歌榜，榜名 `Hot songs chart`、熱歌榜、热歌榜。

## docs/development.md

- 〈實跑驅動〉的 `--fake`：「假 B 站」改成「假 B 站與假網易雲（`fake_netease.dart`）」。

## GLOSSARY.md

- 不用改：用到的詞都有了，沒有新詞。

## CHANGELOG.md（`[Unreleased]` 的 Added）

- `- **網易雲**：搜尋、播放、曲目資訊與首頁的熱歌榜多了網易雲音樂，不用登入；要會員、要登入或只有試聽的歌會說明原因並跳下一首`

## docs/ISSUES.md

- 會員歌在搜尋結果與榜上沒有標記，點了才知道；等存取等級（Phase 7）一起做。
- `redaction_rules_test` 的「long text does not make it slow」量實際秒數、限 1 秒，機器很忙時會紅。
- Android 的 `network_loss_acceptance`「斷網時這首播完：預載的下一首有多少播多少」時過時不過：假 CDN 恢復時快給的 90,000 位元組，播放器先從開頭讀就用完了，數字在 [README.md](README.md)〈合併前〉。要改 `app/integration_test/acceptance/world.dart` 的 `reconnect()`。
