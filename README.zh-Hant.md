<p align="center">
  <img src="assets/icon/app_icon_bg.png" alt="FMP" width="112" height="112">
</p>
<h1 align="center">FMP</h1>
<p align="center">一款整合 Bilibili、YouTube 與網易雲音樂的音樂播放器。<br>支援 Android 與 Windows。</p>
<p align="center">
  <a href="https://github.com/1morr/FMP/releases/latest"><img src="https://img.shields.io/github/v/release/1morr/FMP?color=blue" alt="Latest release"></a>
  <a href="https://github.com/1morr/FMP/actions/workflows/ci.yml"><img src="https://github.com/1morr/FMP/actions/workflows/ci.yml/badge.svg" alt="CI"></a>
  <img src="https://img.shields.io/badge/platform-Android%20%7C%20Windows-green" alt="Platform">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue" alt="License: MIT"></a>
</p>
<p align="center"><a href="README.md">English</a> · <b>繁體中文</b></p>

你的播放清單分散在三個不同平台上，而它們各自的 App 誰都不會播放另外兩個的內容。FMP 可以跨平台搜尋、播放任何一個來源的音樂，並且只維護一份佇列、一個媒體庫和一份收聽紀錄。

## 下載

<!-- DOWNLOAD_START -->
| Platform | | |
|---|---|---|
| **Android** | [APK（推薦）](https://github.com/1morr/FMP/releases/latest/download/fmp-latest-android-arm64-v8a.apk) | 64 位元 ARM，近年的手機幾乎都是；檔案較小 |
| Android | [通用 APK](https://github.com/1morr/FMP/releases/latest/download/fmp-latest-android-universal.apk) | 任何裝置都能裝，包括 32 位元 ARM 與 x86_64；檔案較大 |
| **Windows** | [安裝程式（推薦）](https://github.com/1morr/FMP/releases/latest/download/fmp-latest-windows-installer.exe) | 完整支援 SMTC、開始功能表、捷徑與系統整合 |
| Windows | [免安裝 ZIP](https://github.com/1morr/FMP/releases/latest/download/fmp-latest-windows.zip) | 解壓縮即可執行；媒體鍵與捷徑識別可能不完整 |
<!-- DOWNLOAD_END -->

所有版本與發布說明：[GitHub Releases](https://github.com/1morr/FMP/releases)。

<p align="center">
  <img src="screenshots/home-desktop.png" alt="FMP 在 Windows 上執行" width="860">
</p>

<p align="center">
  <img src="screenshots/search-page.png" alt="Windows 跨來源搜尋" width="420">
  <img src="screenshots/lyrics-features.png" alt="Windows 歌詞功能" width="420">
</p>

| Android — 首頁 | Android — 播放頁 | Android — 歌詞 | Android — 搜尋 |
|---|---|---|---|
| <img src="screenshots/home-android.png" alt="Android 首頁" width="210"> | <img src="screenshots/player-android.png" alt="Android 播放頁" width="210"> | <img src="screenshots/lyrics-android.png" alt="Android 歌詞" width="210"> | <img src="screenshots/search-android.png" alt="Android 搜尋" width="210"> |

<details>
<summary>更多 Windows 截圖</summary>

| 首頁 | 媒體庫 |
|---|---|
| <img src="screenshots/home-page.png" width="420"> | <img src="screenshots/library-page.png" width="420"> |

| 佇列 | 電台 |
|---|---|
| <img src="screenshots/queue-page.png" width="420"> | <img src="screenshots/radio-page.png" width="420"> |

| 設定 |
|---|
| <img src="screenshots/settings-page.png" width="420"> |

</details>

## 這個 App 能做什麼

- **三個來源，一次搜尋。** Bilibili（影片音軌、多 P 合集、直播間音訊、收藏夾匯入）、YouTube（影片、播放清單、Mix／Radio 動態佇列、Opus／AAC 偏好設定），以及網易雲音樂（歌曲、播放清單、VIP 與可播放狀態標記）。貼上一個網址即可直接播放。
- **匯入你的媒體庫。** 自建播放清單並自訂封面，或從三個來源中任一個匯入 —— 也支援從 QQ Music 與 Spotify 的匯出檔模糊比對匯入。
- **符合預期的播放體驗。** 佇列可重新排序、有重複與隨機播放模式、可調整速度，還有「試聽這首」模式會在聽完後帶你回到原本的位置。佇列在重啟後依然保留。
- **歌詞**來自網易雲音樂、QQ Music 與 lrclib，來源優先順序可自訂，支援同步捲動、翻譯與羅馬拼音，Windows 上還有獨立的桌面歌詞視窗。
- **離線播放。** 可下載單曲或整個播放清單；下載的內容會成為本機媒體庫的一部分。
- **把直播間當電台聽，** 有自己的播放頁面。
- 有時間軸與統計數據的收聽紀錄、本機備份與還原，以及對照 GitHub Releases 的應用內更新檢查。

| | Android | Windows |
|---|:-:|:-:|
| 背景播放 | ✅ | — |
| 通知列控制 | ✅ | — |
| 系統媒體鍵 | ✅ | ✅ |
| Windows SMTC | — | ✅ |
| 系統匣 | — | ✅ |
| 全域快速鍵 | — | ✅ |
| 桌面歌詞視窗 | — | ✅ |

## 使用的技術

| 層級 | |
|---|---|
| App | Flutter · Dart · Material 3 |
| 狀態管理 | Riverpod |
| 本機資料 | Isar |
| 路由 | go_router |
| 音訊 | just_audio（Android）· media_kit（Windows） |
| 網路 | Dio · youtube_explode_dart · 各平台專屬 adapter |
| i18n | slang |

介面會依照視窗寬度，在底部導覽列、側邊導覽軌與桌面版詳細窗格之間切換。

## 建置

需要 Flutter SDK。建置 Windows 桌面版另外需要 **NuGet CLI**（由 `flutter_inappwebview_windows` 引入）與 **Rust 工具鏈**（`smtc_windows` 透過 cargokit 建置一個 Rust crate）。

```bash
flutter pub get
dart run build_runner build
dart run slang
flutter analyze
flutter test --exclude-tags live
```

產生的程式碼不會提交進版本控制 —— 執行分析前，請先跑完那兩個 codegen 步驟。

| | |
|---|---|
| [docs/README.md](docs/README.md) | 各份文件涵蓋的內容 |
| [docs/legacy/building.md](docs/legacy/building.md) | 本機 Android 與 Windows 建置方式 |
| [docs/legacy/development.md](docs/legacy/development.md) | 架構、資料來源、資料模型 |
| [docs/legacy/build-and-release.md](docs/legacy/build-and-release.md) | CI、發布流程、簽章、應用內更新資源 |
| [docs/legacy/troubleshooting.md](docs/legacy/troubleshooting.md) | 常見的建置與執行期問題 |

## 專案文件

描述的是 `app/` 裡重做中的新版。

| | |
|---|---|
| [docs/STATUS.md](docs/STATUS.md) | 現在在做什麼、等誰決定、能試什麼 |
| [docs/ROADMAP.md](docs/ROADMAP.md) | 分幾個階段、各要達到什麼 |
| [DESIGN.md](DESIGN.md) | 畫面長什麼樣：顏色、字級、封面、玻璃 |
| [docs/WORKFLOW.md](docs/WORKFLOW.md) | 一個想法怎麼走到合併 |
| [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) | 模組、依賴規則、用的技術 |
| [docs/design-brief.md](docs/design-brief.md) | 產品要做什麼、為什麼 |
| [docs/tickets/](docs/tickets/)、[docs/decisions/](docs/decisions/) | 票與決定，各一個檔 |
| [docs/RESEARCH.md](docs/RESEARCH.md) | 查證過的事實、量測、同類產品 |
| [docs/development.md](docs/development.md) | 新版怎麼建置、在各平台實跑 |
| [GLOSSARY.md](GLOSSARY.md)、[CHANGELOG.md](CHANGELOG.md)、[AGENTS.md](AGENTS.md) | 名詞、變更、給 agent 的說明 |
| [docs/archive/](docs/archive/) | 舊流程的 session 紀錄與舊票號對照 |

## 隱私與免責聲明

FMP 不託管任何音樂。它讀取的是你已經擁有帳號的那些平台的公開介面，你的收聽紀錄、播放清單、設定、憑證與下載內容全部留在你自己的裝置上。裡面沒有任何廣告或分析 SDK。

> [!WARNING]
> 僅供學習與個人使用。會員專屬、受限或無法播放的內容仍然遵循來源平台自己的規則。過於頻繁或異常的請求可能導致你的帳號被限制或封禁 —— 這個風險由你自己承擔。作者對使用本軟體所造成的任何損失概不負責。

## 致謝

建置於 [media_kit](https://github.com/media-kit/media-kit)、[just_audio](https://github.com/ryanheise/just_audio)、[youtube_explode_dart](https://github.com/Hexer10/youtube_explode_dart)、[Isar](https://github.com/isar-community/isar-community) 與 [Riverpod](https://github.com/rrousselGit/riverpod) 之上。

## 授權

[MIT](LICENSE)。FMP 打包或參考的第三方元件 —— 包含 Windows 版裡採 LGPL 的
libmpv/FFmpeg —— 記在 [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md)。
