# ISSUES 83、84：Windows 的中文字粗細，與沒過的三個自動測試

Windows 測試機：Windows 11（10.0.26300）、繁體中文、Flutter 3.47.5。日期都是 2026-12-31。

## 83：中文字粗細不一

圖是真的主題與元件，由 Windows 的 Flutter 引擎用那台的字型畫的，不開視窗；大小照 125% 的螢幕。左邊改之前，右邊改之後。

- [繁體介面](fonts-zh_TW.png)、[簡體介面](fonts-zh_CN.png)、[英文介面](fonts-en.png)。每張有標題、按鈕、篩選鈕，和 400、500、600、700 四種字重的繁體、簡體、日文、韓文歌名。

重跑：把 `fonts.dart` 放進 `app/tool/`，`flutter build bundle --debug --target-platform darwin -t tool/fonts.dart --asset-dir <暫存目錄>`，把 `kernel_blob.bin` 和 `fonts.ps1` 複製到測試機的同一個資料夾，在那裡跑 `fonts.ps1 -Dir <那個資料夾>`。

### 原因

不指定字型時，每個字用哪個字型是逐字和指名的字型比像素認出來的：

| 介面語言 | 漢字、假名 | 缺的簡體字（顾、样、蓝、难、飙） |
| --- | --- | --- |
| 繁體 | Microsoft JhengHei UI | 同左 |
| 簡體 | Microsoft YaHei UI | 同左 |
| 英文 | Yu Gothic UI | 換成別的字型，同一個歌名裡兩種粗細 |

1. 「重」細「試」粗是同一個字型、同一個粗體（正黑體 Bold）。Flutter 在 Windows 會照字型自己帶的微調（hinting）畫，正黑體 Bold 在小字時把橫畫多的字壓成一個像素。Flutter 沒有關掉它的設定。
2. 「英文粗、中文細」是 w500：Segoe UI 沒有 500，用了半粗；中文字型也沒有 500，用了常規。

量法是「同一個字，粗體的墨是常規的幾倍」，zh-TW 介面用到的 267 個漢字，14 pt、125%（17.5 px）：

| 字型 | 最不粗的字 | 第 5 百分位 | 中位數 |
| --- | --- | --- | --- |
| 正黑體 | 1.05 | 1.11 | 1.46 |
| 雅黑 | 1.23 | 1.36 | 1.60 |

豎畫的粗細（em 的千分之幾）：

| 字型 | 400 | 500 | 600 | 700 |
| --- | --- | --- | --- | --- |
| Segoe UI | 84 | 113 | 113 | 158 |
| Segoe UI Variable Text | 84 | 98 | 113 | 158 |
| 雅黑 | 95 | 95 | 150 | 150 |
| 正黑體 | 58 | 58 | 101 | 101 |

缺字：Big5、GB2312、JIS 第一與第二水準漢字、假名，雅黑與正黑體都一個不缺；韓文 11,172 字兩個都沒有，Malgun Gothic 全有。Yu Gothic 缺 2,238 個 GB2312 的字。

### 改成什麼

Segoe UI Variable Text → Segoe UI（Windows 10）→ Microsoft YaHei UI → Malgun Gothic，三種介面語言一樣（`app/lib/platform/ui_font.dart`）。其他平台不指定，和之前一樣（`test/app/theme_test.dart`）。

還在的差別：

- w600 時雅黑沒有半粗，用的是粗體，所以英文比中文細一點。
- 雅黑是大陸的字形，句號、逗號在左下，不在中間。

## 84：三個沒過的測試

| 測試 | 誰的錯 | 原因 |
| --- | --- | --- |
| `app_test` | 都不是 | 那次手動跑漏帶 `-ScratchData fmp-integration-test`，測試照設計拒絕 |
| `after_the_end_test` | App | 播完時 mpv 自己按暫停（`keep-open-pause` 預設 yes），拖回去不放開：停在那裡不出聲 |
| `stream_duration_test` | 測試 | 跳過去的那一下也會短暫緩衝，測試把它當成沒有資料 |

用真的 libmpv、空的音訊裝置在測試機上跑播放後端（不開視窗、不出聲），歌長 10 秒：

```text
改之前  播完後拖到 6 秒，等 1.5 秒：ready, playing: false, 6.000
改之後  播完後拖到 6 秒，等 1.5 秒：ready, playing: true, 7.494
        再播完、拖到最尾：completed
        播完後連拖三次（1、4、6 秒）：ready, playing: true, 6.657
        播完後拖到 3 秒、途中按暫停：ready, playing: false, 2.805
        暫停中拖到 3 秒：ready, playing: false, 2.838
沒有資料時（CDN 只給前 20 秒）：停在 19.754，buffering 超過 4 秒；給了之後 2.3 秒到 22.031
```
