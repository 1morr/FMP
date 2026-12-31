# FMP 新版架構

> 模組地圖與跨模組的規則。階段的順序與範圍在 `docs/ROADMAP.md`；怎麼建置、在各平台實跑、閘門怎麼跑在 `docs/development.md`；決定的來源是 `docs/design-brief.md`，兩者衝突時以 brief 為準。
>
> 寫法：只寫現況，改了就改寫原句，舊說法留給 git；票號不寫進來。只寫打開程式碼看不出來的：模組的分工、誰能依賴誰、跨模組的資料與契約。操作步驟寫在 `docs/development.md`，選型與取捨的理由寫 `docs/decisions/`（ADR 0038–0040 是那裡同號的檔）。節用標題引用、不編號。

## 工程慣例

- 票怎麼做、合併前跑哪些檢查在 `docs/WORKFLOW.md`。
- 新字串在同一張票補齊 zh-TW、zh-CN、en 三種語言。
- 依賴的版本開工時查 pub.dev 決定，寫進〈主要依賴〉，不憑記憶寫。
- 命名用 `GLOSSARY.md` 的詞。


## 模組圖

```mermaid
flowchart TB
  UI["ui 畫面（Flutter、Riverpod）"]
  SEARCH["search 跨插件搜尋"]
  CHARTS["charts 排行榜與快取"]
  REMOTE["remote_playlists 推薦與公開歌單"]
  MIX["mix 隨心聽"]
  PLAY["playback 佇列、臨時播放、預載"]
  RELAY["本機轉送（dart:io HttpServer，續傳、換網址）"]
  HOST["plugins 插件宿主（fjs / QuickJS）"]
  BILI["bilibili、netease、youtube 插件（TypeScript）"]
  YT["lrclib 插件（規劃中）"]
  DATA["data 資料庫（drift / SQLite）"]
  PLAT["platform 平台能力、系統媒體控制"]
  LIB["library 自己的歌單、排序、播放次數"]
  LATER["accounts 帳號、lyrics 歌詞（規劃中）"]
  AUDIO["音訊後端（just_audio / media_kit）"]
  NET["宿主網路（dio，網域白名單）"]
  UI --> SEARCH & CHARTS & REMOTE & MIX & PLAY & PLAT
  MIX --> CHARTS & REMOTE & PLAY & DATA
  UI --> LIB --> DATA
  UI -.-> LATER
  SEARCH --> HOST
  CHARTS --> HOST & DATA & PLAY & REMOTE
  REMOTE --> HOST & DATA & PLAY
  PLAY -->|解析串流| HOST
  PLAY --> DATA & RELAY & PLAT
  RELAY --> AUDIO
  HOST --> BILI --> NET
  HOST -.-> YT
```

| 模組 | 管什麼 | 用什麼做 | 為什麼選它 |
| --- | --- | --- | --- |
| `app/lib/ui/` | 畫面與 view model | Flutter、material_ui、Riverpod；玻璃用 liquid_glass_easy | [material_ui](decisions/0071-use-material-ui.md)、[UI 重做中](decisions/0119-redo-ui-keep-core.md) |
| `app/lib/playback/` | 佇列、隨機與循環、臨時播放、預載、失敗處理、音量（`volume.dart`；滑桿位置的三次方是波形的倍數，經 `AudioBackend.setVolume` 給後端，換新的播放器時先設好再載入）、播放紀錄（`play_history.dart`）、整份播（`QueueFill`：第一批先播，其餘讀到就接，使用者改做別的事就停；一直會再補的用 `add(last: true)` 排在最後，`keepPlayed` 是走過的留幾首，重開後用 `resumeSource` 接回）、正在播的是哪一份（`playingSourceProvider`）；使用者要不要聲音與載入到哪分開記 | 純 Dart 規則，後面接音訊後端 | [預載](decisions/0078-preload-next-track.md) |
| `app/lib/playback/backends/relay/` | 把串流轉送給播放器：帶 header、斷線續傳、過期換網址；只連插件宣告的媒體網域，每次轉址都查，不把別人的播放清單交給播放器；Apple 平台另給自己產生的 HLS 清單 | dart:io 的 `HttpServer`，只聽 127.0.0.1、路徑帶隨機權杖 | [本機轉送](decisions/0145-local-relay-for-all-platforms.md) |
| `app/lib/playback/backends/` | 真的出聲；播放器壞了換新的 | just_audio（Android、iOS、macOS）、media_kit（Windows） | [本機轉送](decisions/0145-local-relay-for-all-platforms.md) |
| `app/lib/plugins/` | 載入插件、給宿主 API（GET 與 POST）、擋網域 | fjs（QuickJS-NG）、dio | [音源做成 JS 插件](decisions/0038-js-plugins-bundled-with-app.md)、[選 fjs](decisions/0055-fjs-as-js-engine.md) |
| `app/plugins/` | 每個音源怎麼搜尋、解析、取榜 | TypeScript、esbuild | [插件能力清單](decisions/0039-plugin-capability-list.md) |
| `app/lib/search/`、`charts/` | 跨插件搜尋與分頁；排行榜、「今日熱門」與整份播一張榜（`play_chart.dart`），網路恢復或切回 App 時重抓（`charts_upkeep.dart`） | Riverpod notifier | 沒比過 |
| `app/lib/remote_playlists/` | 推薦歌單、一頁一頁讀公開歌單、整份播，被限流時停 | Riverpod notifier | [播不了的歌先標出來](decisions/0173-songs-the-source-will-not-play.md) |
| `app/lib/mix/` | 隨心聽：從手上的歌隨機挑（`mix_pool.dart`，純 Dart）、排進佇列、快播完就補、重開後接得上（`mix.dart`）；App 開著就一直在，不跟著首頁 | 加權分組後打亂，Riverpod notifier | [隨心聽怎麼挑歌](decisions/0177-how-the-mix-picks-songs.md) |
| `app/lib/library/` | 自己的歌單：建立、加歌、排序、移除與復原；音樂庫的排序與樣子；整份播的次數。沒有資料庫時照樣能用，只留到 App 關掉 | Riverpod notifier | [歌單怎麼存](decisions/0174-how-playlists-are-stored.md) |
| `app/lib/data/` | 佇列、臨時播放、設定、搜尋紀錄、播放紀錄、歌單（`playlist_store.dart`）、榜與遠端歌單的快取；每天備份、壞掉時還原（`database_backup.dart`） | drift（SQLite） | 沒比過 |
| `app/lib/platform/` | 平台差異、系統媒體控制、檔案位置 | audio_service；Windows 用自己的 C++ 接 SMTC | [macOS 用 audio_service](decisions/0057-macos-audio-service.md) |

## 執行形態

單一 Flutter App。插件在 fjs 的 JS 引擎（QuickJS-NG，brief 事實 K11）裡執行：每個插件一個引擎，JS 跑在 fjs 全行程共用的 2 條原生執行緒，Dart 端在主 isolate 以 async 呼叫，不另開 isolate。每個引擎設記憶體上限；每次呼叫都有逾時，逾時就 `close()` 這個引擎再重建、重新載入插件（2 個插件同時卡住會讓其他插件停擺到逾時為止）。宿主 API 都經 fjs 的單一 bridge 進 Dart，在一處分派與檢查；建立引擎時只開白名單內的內建模組。插件能力的清單與各自的介面在 ADR 0039。音訊在原生播放器裡（ExoPlayer、AVPlayer、libmpv），它們只連 App 內的本機轉送，媒體的位元組經過主 isolate。

## 目錄結構

新版放在 `app/`，根目錄舊版不動；建好後補進 `AGENTS.md`〈目錄〉。

```text
app/
  lib/
    app/        組裝、路由、主題、玻璃元件（`app/glass/`）、圖示（`app/icons/`）、i18n
    domain/     曲目、歌單、存取等級等模型（純 Dart）
    core/       log、遮蔽、錯誤分類
    plugins/    JS 引擎、宿主 API、宿主網路（API 只放行 manifest 的 `domains`，播放網址只放行 `mediaDomains`）、插件管理
    playback/   佇列、臨時播放、音訊後端介面；`playback/backends/` 是本機轉送與兩個播放器
    search/     跨插件搜尋、排序與分頁、搜尋紀錄
    charts/     跨插件排行榜與它的快取（何時重抓）
    remote_playlists/  遠端歌單：推薦、讀取與快取；之後匯入歌單接這裡
    mix/        隨心聽：挑歌、補歌、重開接回
    library/    每張歌單各記一份排序、每張歌單與榜整份播過幾次（`list_plays.dart`，首頁捷徑照它排）；自己的歌單（`playlists.dart`，每個動作先寫資料庫再重讀，拖動與移除先改畫面）、音樂庫的排序與樣子（`library_view.dart`）；匯入歌單、刷新、遠端寫入（規劃中）
    accounts/   帳號、登入、會員狀態
    lyrics/     歌詞匹配與顯示用的資料
    data/       drift 資料庫
    platform/   平台能力
    ui/<頁面>/  畫面與 view model：音樂庫在 `library/`，自己的歌單與「加入歌單」在 `playlist/`，側欄的歌單在 `shell/playlist_nav.dart`
  plugins/      官方插件原始碼：bilibili、youtube、netease、lrclib（TypeScript）
                每個插件一個目錄：manifest.json、src/index.ts、dist/plugin.js
                （esbuild 產物，提交）、fixtures/（契約測試的案例與 keep.json，〈測試策略〉）；
                共用的 host.d.ts、build.mjs、package.json
  test/
  integration_test/
  tool/check.dart   閘門
  tool/perf.dart    性能檢查；量測用的 App 在 `tool/perf/`
```

## 依賴規則

- `ui` 只能依賴功能模組與 `domain`，不能直接碰 `data`、`plugins` 的內部，也不能碰平台套件。
- 只有 `data/` 能 import drift，只有 `platform/` 能 import 平台套件，例外是 `playback/backends/`（音訊後端的兩個實作）可 import `just_audio`、`media_kit`；平台層以外不得用 `Platform.isXxx`（依平台選音訊後端也在平台層做）。
- 平台層以外也不得用 `defaultTargetPlatform`，也不得讀預設等於它的 `ThemeData.platform`（測試以寫法認：`Theme.of(context).platform`、以它初始化的變數或名稱含 theme 的變數再讀 `.platform`）：畫面要的平台差異由 `platform/` 提供（寬度分級與密度在 `platform/form_factor.dart`），主題的密度也從那裡拿。
- `domain/` 是純 Dart，不得 import Flutter（`dart:ui` 與依賴 Flutter 的套件），經其他模組間接帶進來也不行：從 `domain/` 沿 `package:fmp/` 的 import 往下走，整條鏈上不得出現 Flutter；鏈上都是純 Dart 的檔（例如 `core/` 的錯誤分類）可以 import。哪裡都能用的套件在依賴規則測試裡分成純 Dart 與依賴 Flutter 兩類。
- 不用 Flutter 內建的 `package:flutter/material.dart`、`cupertino.dart`，改用 `material_ui`（事實 T1）。
- 鍵盤焦點的捲動只走一條路：外殼在使用者按 Tab 或方向鍵後發 `FocusMovedNotification`，頁面用 `revealInPage` 捲（`ui/shell/shell_page.dart`）。清單的選取、焦點與按鍵用 `TrackListController` 加 `TrackList`、`TrackListRow`（`ui/common/track_list.dart`），頁面只給由上到下的順序、怎麼播、開什麼選單與多的按鍵；它不碰播放、佇列與 provider。列用 `TrackRow`，動作列用 `SelectionBarSlot`。搜尋頁還沒接控制器（票 065），仍直接用 `TableFocus`、`SelectedRow`。
- 畫面的間距只用 `FmpSpace`，`test/architecture/spacing_guard_test.dart` 擋；還沒換的舊頁列在那裡，換一頁刪一行。
- 拖視窗會經過的版面分界，寬度先扣 `InterfaceScale.slackOf` 再比（`platform/interface_scale.dart`）：放大是一級一級的，不扣的話慢慢拖時版面會換過去又換回來。會放大的版面上，分隔線用 `ui/common/hairline.dart`，粗細才固定是一個實體像素。
- 會一直動的裝飾性動畫（等化器、播放頁背景、進度條）走共用的拍子 `SharedBeat`、`PacedClock`（`ui/common/paced_clock.dart`），不用 `Ticker` 或 `repeat()`：視窗裡有玻璃時，多畫一格就是整個視窗重新合成一次。`test/architecture/repeating_animation_guard_test.dart` 擋，例外只有載入中的圈。
- 只有玻璃元件 `app/glass/` 能 import `liquid_glass_easy`，畫面一律用 `Glass`（brief §11）。
- 音源專屬的邏輯只能在 `app/plugins/` 裡；Dart 端不得出現音源識別碼的字面值分支（ADR 0038）。
- 由一支掃 `app/lib/` 的 import（含條件式 import）與識別碼的 Dart 測試強制，並在測試檔內做雙向變異驗證；不自寫 analyzer lint 套件（flutter/flutter#187999）。已接上。
- 模組的實際介面在 M0 用 codebase-design skill 細化。

## 主要依賴

版本寫的是加入時 `pubspec.lock` 解出的版本；還沒加的由加入的那張票寫。

| 用途 | 依賴 | 理由 |
| --- | --- | --- |
| 狀態管理 | flutter_riverpod 3.5.0（手寫 provider） | 舊版與上一輪都用；自動重試全域關閉（brief 事實 K5） |
| 元件與主題 | material_ui 1.11.0（帶進 cupertino_ui 1.1.6） | 取代 Flutter 內建、3.50 起 deprecated 的 Material（事實 T1）；設計系統的 token 是它的 `ThemeExtension`，在 `app/theme/` |
| 路由 | go_router 18.1.4 | flutter.dev 官方維護，舊版用過；外殼用 `ShellRoute` |
| 圖示 | path_parsing 1.1.0 | flutter.dev 官方、純 Dart，只解析 SVG 路徑字串；設計稿的線條圖示照原路徑畫（`app/icons/`），不加整套 SVG 渲染 |
| 資料庫與設定 | drift 2.35.4、sqlite3 3.9.1；drift_dev 2.35.3、build_runner 2.17.1（dev） | schema 快照與升級測試（〈測試策略〉）；設定也存這裡，不用 shared_preferences。sqlite3 3.x 用 build hook 自帶 SQLite，不用 `sqlite3_flutter_libs`（brief 事實 K14）；沒用 `drift_flutter`，檔案位置由 `platform/` 給；直接用 sqlite3 的只有 `data/`：開 drift 之前檢查檔案、做備份 |
| HTTP | dio 5.11.1 | 插件請求都經宿主網路層（`plugins/src/host_network.dart`：網域白名單、log 與遮蔽；POST 不自動重送；轉址換主機時只留五個一般 header，決定 0165；依音源限流與重試還沒做，〈風險與回寫點〉），只有 `plugins/` 能 import（依賴規則）；測試換掉 `HttpClientAdapter` |
| 音訊 | just_audio 0.10.6（Android、iOS、macOS；帶進 audio_session 0.2.4）、media_kit 1.2.6 與 media_kit_libs_windows_audio 1.0.9（Windows） | brief §6、事實 K1；介面在 `playback/audio_backend.dart`，兩個實作在 `playback/backends/`，依平台挑在 `platform/audio_backend.dart`。just_audio 自己的 header proxy 關掉（事實 K25），header 由本機轉送帶；media_kit 的錯誤只在 mpv 的 log（事實 K26） |
| 媒體控制 | audio_service 0.18.19（Android、iOS、macOS）；Windows 用 runner 裡自己的 C++（`windows/runner/media_controls.cpp`，經 `fmp/media` 頻道），封面由 App 轉成 PNG 交給它（事實 W14） | macOS 已實測（事實 M10、K18）；Windows 不在 audio_service 的平台內（事實 R4），smtc_windows 和 fjs 的 flutter_rust_bridge 版本衝突（事實 W7） |
| 登入 WebView | flutter_inappwebview 6.1.5 | 唯一涵蓋四平台的穩定版（事實 R1） |
| 憑證 | flutter_secure_storage 11.2.0 | brief §8 |
| 圖片 | cached_network_image 4.0.7、flutter_cache_manager 3.5.0 | 封面的磁碟快取；用到 path_provider 與 sqflite（Windows 用它的 JSON 紀錄），只在 `platform/` 用。快取只能限檔數與多久沒用，不能限位元組（〈快取〉） |
| 開網址 | url_launcher 6.3.3 | flutter.dev 官方；選單的「在瀏覽器開啟」用系統瀏覽器開曲目網址，只在 `platform/` 用 |
| 玻璃 | liquid_glass_easy 5.2.0（2026-11-15 加入時重查，仍是 pub.dev 的 stable） | 四平台都做得到折射級，擁有者看過對照圖並試過 prototype 後選定（brief §11、事實 K21）；standard 用它的 lite glass，minimal 自己畫；只在玻璃元件裡用。不讀系統的「降低透明度」，只看設定的「玻璃效果」（brief §11） |
| i18n | slang 4.19.2、slang_flutter 4.19.0 | 舊版用過；Flutter 元件的在地化用 `material_ui` 的 `GlobalMaterialLocalizations` |
| log | logger 2.8.0 | `AdvancedFileOutput` 依大小輪替、限制保留份數；只在 `core/log/` 用（brief 事實 K12） |
| App 目錄 | path_provider 2.1.6 | flutter.dev 官方；log 目錄與資料庫檔案由 `platform/` 經它取得（brief 事實 K13） |
| JS 引擎 | fjs 3.3.2 | 四平台同一個 QuickJS-NG，能中斷、能設記憶體上限、支援 async（brief 事實 K11） |
| 插件建置 | TypeScript 7.0.2、esbuild 0.28.2（`app/plugins/package.json`，需 Node） | ADR 0038；版本由 `package-lock.json` 鎖住，閘門以 `npm ci` 安裝後重建比對。netease 用的 MD5 與 AES-128-ECB 自己寫，沒有執行期的 npm 依賴 |
| lint（dev） | flutter_lints 6.0.0 | `flutter create` 的預設；`app/analysis_options.yaml` 另開幾條 |
| 依賴規則測試（dev） | analyzer 14.7.0 | 以 AST 判斷 import 與分支，不靠字串比對；只在測試裡用，不做 lint 套件（〈依賴規則〉） |
| 主機上跑 fjs（dev） | flutter_rust_bridge 2.13.0 | fjs 釘死的版本；`test/support/fjs.dart` 用它的 `ExternalLibrary` 載入 macOS 動態庫（brief 事實 K19） |
| 換掉平台實作（dev） | path_provider_platform_interface 2.1.3、plugin_platform_interface 2.1.8 | path_provider 官方的測試做法：換一個假的 `PathProviderPlatform` |
| 平台上的測試（dev） | integration_test（SDK） | Flutter 官方的 `flutter test integration_test/…`；完整閘門在四平台跑（`docs/development.md`） |

## 快取

第一版只有下面這些快取；清除快取在設定的「儲存空間」（M5）。

- 串流網址：只在記憶體，不進資料庫，重啟後重新解析。知道有效期的記最近 32 首，離過期超過 2 分鐘就直接用；同一首同時只問一次。播放中快過期或被拒絕（403），由本機轉送換一個新的、從同一個位元組接著要：因為壞掉的每分鐘最多換一次，一條串流最多 10 次。插件可以把換來的那條標成最後一次機會（`blockedIfRefused`），一分鐘內它又被拒絕（401、403、410）就算整個音源被擋：停在那首並提示，不跳下一首；這種網址不留在快取。插件給了備用網址時先換備用的，試過一輪才要新的。
- 沒有網路：停在原地等，不算這首播不了（決定 0155、0163）。有聲音時由本機轉送等並從斷的位元組接著要，手上的播完後由播放層等（`waitingForNetwork`），從停下的位置重開；判斷在 `playback/network_check.dart`。
- 佇列與臨時播放：佇列在自己的表；臨時播放放在設定表（鍵值）的 `playback.temporaryPlay`、`playback.temporaryPlayPositionMs`，插隊的歌在原順序的位置放在 `playback.queueResumeBefore`，和佇列同一個交易寫入。讀不懂臨時播放的那幾筆時只丟掉它們。`QueueSaver` 分開記「想要存成什麼」和「確定寫成功的」，一次寫入失敗時下一次照後者算差異；進度每 5 秒存一次，App 正常結束前，佇列、音量與播放紀錄排著的寫入一起等，最多 2 秒。
- 臨時播放時按「＋」加的是哪幾筆：設定表的 `queue.keptEntries`（佇列位置的編號），拿掉前同時比對是不是同一首；讀不懂就當作沒加過。
- 隨心聽：設定表的 `playback.mix`，記只看哪個音源、放了佇列裡哪些位置；和佇列不是同一個交易，位置的編號不重複用，對不上就當一般的佇列。
- 歌單：兩張表，`playlists` 與 `playlist_tracks`；同一首在一張歌單裡只有一列。順序是整數鍵，搬動只寫搬的那幾列。首數與封面用查的（[決定 0174](decisions/0174-how-playlists-are-stored.md)）。設定表另記 `library.sort`、`library.layout`、`library.layout.phone`（手機寬）；每張歌單的排序記在 `local/<id>`，刪歌單時一起清掉。
- 備份：資料目錄的 `backups/`，有改動的日子一份、升級前一份，留 7 份，不含抓得回來的快取。啟動時檢查整個檔，壞了或不見了就用最近一份能用的還原，壞檔留最近 2 份。還原、升級、備份共用一把跨行程的鎖，在 `fmp.sqlite.lock`。新的快取表要加進 `DatabaseBackups` 的 `_caches`，不然會進備份。流程圖在 `docs/evidence/064/design.md`（[決定 0167](decisions/0167-playlist-backups.md)）。
- 播放紀錄：每次開始播、第一次出聲時一列（決定 0136），最多 10,000 列，寫入的同一個交易裡刪掉舊的；讀的時候同一首只取最近的一列。暫停再繼續、緩衝、重開、等網路、失敗後重試是同一次；播完重播、單曲循環每圈、重開 App 後接著播是新的一次。啟動時 `openStorage` 先檢查整個資料庫檔（壞了就還原），再讀回最近 8 首，讀不回來當成沒有；寫不進去只記 log。
- 排行榜：每張榜最後一份 100 首存 drift，帶抓取時間與每首現在為什麼無法播放。這個地區不提供的榜（插件丟 `unavailable_region`）記在設定表的 `charts.notHere`：首頁與捷徑不放，6 小時內不再問，重開 App 問一次（[決定 0175](decisions/0175-charts-without-youtube-music.md)）。首頁先顯示快取，超過 1 小時才在背景重抓；下拉、重試、整張榜上的重新整理強制重抓；沒有網路時照樣顯示。連不到而抓不到時，看得到有榜的頁面就每 5 秒看一次音源連不連得到；別的音源連得到時間隔加倍，最長 10 分鐘，使用者重試或切回 App 歸零。App 在背景、頁面被蓋住時不看，回來重抓一次。schema 9 之前存的榜（`chart_entries.access` 是空的）不管多新都重抓。
- 遠端歌單：推薦歌單每個音源的最後一批，與整張讀完的歌單最近打開的 20 張，都存 drift、24 小時過期；過期先顯示舊的，再背景重讀。讀不懂或曲目少了當成沒有。被限流、要求驗證或擋掉的音源 30 分鐘不自動請求，歌單和榜共用一份紀錄（`sourceAccessProvider`），只記在記憶體，使用者重試不受限。一張最多讀 10,000 首、200 頁，到了就停、標成不完整，照樣存，24 小時內不再重讀。「無法播放」跟著讀的當下的身分走，做登入時要讓存著的過期。
- 圖片：`cached_network_image` 的磁碟快取，上限 1000 個檔、30 天沒用就刪（套件只能限檔數；以 B 站原圖平均約 450 KB 換算約 500 MB，清單用的縮圖小得多）。封面網址由插件給，請求不經宿主網路層，還沒有網域檢查。
- 搜尋結果、曲目資訊：只在記憶體，跟著 provider 的生命週期。
- 歌詞：M4 定。
- 音訊：沒有磁碟快取（brief §9），只有播放器在記憶體的緩衝；轉送一次最多向 CDN 要 8 MiB（事實 F30），等播放器收下才要下一塊，自己不囤。

## 測試策略

- 預設零聯網：`live` tag 預設跳過；`HttpOverrides` 讓任何真實連線直接報錯（`app/test/support/no_network.dart`）。`test/` 由 `flutter_test_config.dart` 裝；`integration_test/` 不吃那個設定，每個 `*_test.dart` 在 `main()` 裡呼叫 `installNoNetworkGuard()`，`test/architecture/integration_test_guard_test.dart` 守著。測播放的用 `allowLoopback: true`，只放行 127.0.0.1（本機轉送要連），連外照樣報錯。例外是實跑驅動：`integration_test/real_run/` 的 `*_run.dart` 打真的音源、不裝守門；檔名不是 `_test.dart`，完整閘門與 `flutter test integration_test` 都掃不到，只在手動實跑時指名執行（docs/development.md〈實跑驅動〉）。
- `domain`、`playback`、`library` 用單元測試，音訊後端用 fake。
- 播放的每個階段 × 每個操作 × 有沒有網路，由 `test/playback/combinations/` 用假的時鐘自動跑遍（一步 1,600 種、兩步 25,080 種、固定種子的隨機 1,500 條）；改播放前後都要過。已知的錯列在 `scenario.dart` 的 `knownIssues`，修好了要一起刪掉。只重跑一條隨機的：`FMP_SEED=<種子> FMP_RUNS=1`。
- 每個插件套同一套契約測試，用 fixture 重播；錄製工具寫檔前經過遮蔽函式與插件 manifest 的 `redact`；轉址的 `Location` 存成絕對網址；POST 重播只對方法與網址。用 127.0.0.1 當假 CDN 的測試，`PluginHost` 要給 `allowLoopbackMedia: true`，正式版給了也沒用。已接上（工具在 `test/support/plugin_fixtures.dart`）：
  - `test/plugins/plugin_contract_test.dart` 掃 `app/plugins/` 底下每個插件，對 manifest 宣告的每個插件能力，重播 `plugins/<id>/fixtures/<插件能力>/*.json` 的每個案例（格式照 VCR 的 cassette：`input` 加一串請求與回應，見 `PluginFixture`）。案例可以加選填的 `expect`，要求插件能力的結果多滿足一條期望，例如 resolveStream 的 `{"expiresAt": true}`（串流要有有效期）；各插件能力認得哪些期望寫在 `checkContract`，認不得的會紅。錄製、重播與 live 冒煙測試都套用，錄製時照原樣寫回。請求以方法加遮蔽後的網址比對，每筆只用一次；沒有 fixture 的請求、沒用到的錄製請求、宣告了插件能力卻沒有案例或沒有 `keep.json` 的欄位清單都會紅。各插件能力的契約在 `checkContract` 的 switch，新增插件能力時編譯不過，提醒補契約。同一個測試檢查每份 fixture 都是遮蔽函式的不動點（沒有 cookie、token、簽名網址的值），回應內文只有 `keep.json` 列的欄位。
  - 錄製（打真實音源，一次一個案例）：先建 `plugins/<id>/fixtures/<插件能力>/<案例>.json`，至少寫 `{"input": {…}}`，再在 `app/` 跑 `FMP_RECORD=<id>/<插件能力>/<案例> flutter test --run-skipped --tags live test/plugins/record_plugin_fixture_test.dart`。網址、header、內文經遮蔽函式，回應內文再裁成插件會讀的欄位（清單在插件的 `fixtures/keep.json`，例如 `{"search": ["code", "data.result.title"]}`，路徑照 MongoDB projection：`.` 分隔、陣列套到每個元素；沒列的插件能力不錄），才寫檔；回應 header 只留 `content-type`、`location`；契約不過（例如被限流）就不寫。契約測試也檢查提交的 fixture 只有 `keep.json` 列的欄位。插件改成讀新的欄位時，先加進 `keep.json` 再重錄。提交前看一次 diff，確認沒有個人資訊（`AGENTS.md`〈公開 repo〉）。
  - 聯網冒煙測試：`flutter test --run-skipped --tags live test/plugins/plugin_live_test.dart`（加 `--plain-name <id>` 只跑一個插件），每個插件的每個插件能力用第一個案例的 `input` 打一次真實音源，檢查同一套契約。
- 插件宿主與插件的單元測試在 Mac 上跑真的 fjs 引擎（`loadFjsForTests()`，brief 事實 K19），網路換成 `test/support/fake_http.dart`。widget 測試裡會呼叫引擎的動作要在 `tester.runAsync` 裡發起，等結果時交替真實等待與 `pump`（事實 K19）。
- 每個里程碑的主要流程有一條 `integration_test`，四個平台都跑。M0 的是 `integration_test/search_and_play_test.dart`（搜尋、點一首、播放、暫停、繼續），跑的是這個平台真的音訊後端。串流網址指向 `test/support/local_audio_server.dart`：只聽 127.0.0.1 的假 CDN，回產生出來的無聲 WAV、支援 Range，少了 Referer 或瀏覽器的 User-Agent 就回 403（brief 事實 F22），播得起來就證明 header 帶到了。
- 原生程式碼裡 Dart 看不到的行為（例如 macOS 紅綠燈的位置、選單列的「佇列」不搶按鍵）用該平台的原生測試，跑在 App 裡讀真的視窗：macOS 是 `app/macos/RunnerTests`（XCTest），完整閘門跑 `xcodebuild test`。
- drift 的 schema：每個版本的快照在 `app/drift_schemas/app_database/`，升級測試在 `app/test/drift/app_database/`。改 schema 時：改表、`AppDatabase.version` 加一、在 `app/` 跑 `dart run drift_dev make-migrations`（產生新快照、`generated/` 的各版本資料庫、`lib/data/database.steps.dart`），在 `AppDatabase.migration` 用 `stepByStep` 寫這一步；`migration_test.dart` 自動涵蓋每一對版本，改到既有欄位時照檔頭加資料完整性測試。閘門的 `schema snapshot (drift)` 比對目前的 schema 與最新快照，`migration_test.dart` 比對 `schemaVersion` 與最新快照的版本，忘了任一步都會紅。要整首存下曲目的表用 `TrackColumns`（`data/track_columns.dart`），選填欄位用 `optionalInt`、`optionalText` 讀，壞了只當成不知道。整段升級連同版本號是一個交易。`*.g.dart` 不進 git，閘門的 `codegen (build_runner)` 先產生。
- 聯網冒煙測試：每個音源每種插件能力最多一條，手動執行，不擋合併；用真實帳號時照 `AGENTS.md` 的最少操作規則。

## 待決

定了方向、細節未定的事。每條寫明卡在哪、怎麼定；定案後移到對應的章節，這裡刪掉。

- **P1 取代舊版的方式**：同 brief §17。卡在新版功能還沒齊全，到「取代舊版」的里程碑由擁有者決定。

## 風險與回寫點

- YouTube 的 client 會變（事實 F8）：只用一個、沒有備援（決定 0160），被擋時提示並停下。client 的常數集中在 `app/plugins/youtube/src/clients.ts`，壞了改那裡；`test/plugins/youtube_live_test.dart` 手動跑，用來發現又改了。
- B 站風控（事實 F2）：網路層依音源限流；登入後要確實帶憑證。
- `flutter_inappwebview` 的穩定版停在 2024-10（事實 R1、K8）：登入票先實測四個平台。建置與開頁 已驗過（`scripts/experiments/inappwebview/`，要加的設定見事實 A4、W8、M3、K17）。Apple 端沒有 SwiftPM，Flutter 已警告將來會變成錯誤（事實 K17）：升級 Flutter 前先用 `scripts/experiments/inappwebview/` 建一次 iOS、macOS。
- Windows 的 libmpv 是舊快照（事實 W3）：遇到 Windows 獨有的播放失敗先懷疑它。
- iOS 的中斷與 Now Playing（事實 I2、I5）：模擬器驗不到的部分記在票的 Comments。
- audio_service 更新慢（事實 I5、K18：#1139 的 iOS 修正 2026-07 合併，至今沒發佈）：macOS 端壞了就改用自己的 platform channel 接 `MPNowPlayingInfoCenter`、`MPRemoteCommandCenter`（已實測可行，原型在 `scripts/experiments/macos-now-playing/probe_channel/`）。
- `liquid_glass_easy` 主版本換得快（4.0.0 在 2026-08、5.0.0 在 2026-10）：升級前用 `scripts/experiments/glass/` 在四平台重量。套件壞了或停更，退回自己用 `BackdropFilter` + `ImageFilter.shader` 做折射（原型是同目錄 probe 的 `own-refract`，四平台實測可行；GLES 上不要翻 Y 軸，事實 K24）。手機的捲動幀時間 M0 量不到（iOS 只有模擬器、Android 模擬器沒有 GPU 加速），里程碑量效能時若掉幀，玻璃元件改成捲動時降到 standard（brief §11）；standard 在 Windows 比折射級慢、成本和模糊值無關（事實 K21），降級前先在那個平台量。手機的幀時間要在實機或有 GPU 加速的模擬器量（例如舊版基準用的 `winpc` 模擬器）。
- 實作時發現與 brief 不符：停下來問擁有者，改 brief 並在 `docs/decisions/` 記一個決定。
