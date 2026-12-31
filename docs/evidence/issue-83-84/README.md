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

真的 App（Windows，假資料，1920×1080 縮成 1440 寬）：[首頁](windows-home.jpg)、[排行榜](windows-chart.jpg)。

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

### 拖到最尾之後再拖

審查找到的：播完後再拖到最尾，就不再報播完；再拖回中間，報「在播」但沒有聲音。mpv 跳到剛好結尾時 `eof-reached` 從頭到尾是 yes（量到的），沒有變就不通知，而 media_kit 已經把播完清掉（後半是讀 media_kit 1.2.6 的 `seek` 得出的推論）。

改法：`MediaKitBackend.seek` 不跳到剛好結尾，停在結尾前 250 ms，讓它自己播完；比 250 ms 短的從頭播。

在 macOS 上用 media_kit 附的 libmpv 0.36.0、空的音訊裝置直接跑後端，沒有經過轉送層。改之前每組 3 次；改之後 [`seq_test.dart`](seq_test.dart) 那組 6 次、[`edge_test.dart`](edge_test.dart) 每組 3 次。除了另外寫的，每次都一樣：

| 做什麼 | 改之前 | 改之後 |
| --- | --- | --- |
| 播放中拖到最尾，播完再拖到最尾 | 停在 ready、「在播」，不動 | 播完 |
| 接著拖回 2 秒 | 「在播」，不動 | 接著播 |
| 暫停中拖到最尾，再按播放（重開後從存的位置接著播也是這個順序） | 6 次有 5 次「在播」、1 次沒在播，都不動 | 6 次都播完 |
| 200、251、300 ms 的檔，連拖到最尾三次 | 第二次起停住 | 每次都播完 |
| 標頭寫 5 秒、實際 4 秒的檔（mpv 自己修正成 4 秒） | 第二次起停住 | 每次都播完，拖回開頭接著播 |
| 剛接到預載的那條就拖到最尾 | 3 次有 2 次那一下沒作用 | 3 次都播完，但這 3 次長度都已經知道 |
| 100 ms 的檔，播完後再拖 | 停住，報「在播」 | 仍不報播完，停住，報沒在播 |

「連拖三次」「途中按暫停」「途中按暫停又播放」「暫停中拖」「拖動途中換歌」各重跑 1 次，都正常。

還在的：

- 100 ms 的檔再拖一次仍停住。
- 剛接過去、長度還不知道的那幾毫秒裡，拖動可能沒作用（改之前量到的，這次沒有改）。
- 長度一直不知道的串流沒有用真的 libmpv 量；這時照原樣跳，只有單元測試。

重跑：兩個檔放進 `app/test/`，`MPV` 指向 libmpv、`DIR` 指向放音檔的資料夾（`a.wav` 6 秒、`b.wav` 8 秒，與上表各長度的 `s100.wav` 到 `s300.wav`、`over.wav`），用 `flutter test` 跑。

`after_the_end_test` 加了「再拖到最尾仍是播完，再拖回中間要出聲」與「暫停中拖到最尾，按播放就播完」：macOS、iPhone、Android 都過；Windows 過 11 條，沒過的那條見下。

### 播完那一下，Windows 的位置還會走約 0.2 秒

Windows 沒過的是 `after_the_end_test` 的「after the end: shuffling stays quiet…」，三次都是同一條。加了標籤重跑，是第一次 `quiet()`，還沒有拖動：歌自然播完，測試馬上量位置，2 秒後再量就多了 0.17 到 0.25 秒。這條是測試的錯。改測試時另外查到 App 的一個錯，見下一段。

用 [`end_trace_test.dart`](end_trace_test.dart) 在測試機上記（真的音訊裝置，10 秒的歌，自然播完 4 次、播完後拖到最尾 8 次），第一次自然播完（毫秒）：

```text
10565.6  後端 ready, playing: true, 9.730
10587.6  media_kit completed=true（mpv 的 eof-reached 變成 yes，pause 還是 no）
10589.2  後端 completed, playing: false, 9.730
10590.9  mpv 的 log：audio EOF reached
10631.0  後端 completed, 9.795
10756.1  後端 completed, 9.920
10810.3  mpv 自己暫停，停在 9.957
```

- mpv 解完、交給音訊裝置就報播完；裝置裡還有約 0.2 秒，位置跟著走到底才停。
- 「播完」是新的：12 次都有新的 `completed=true`，拖動的 8 次都先有 `completed=false`（這 8 次拖動前都等了 2 秒以上）。拖動後畫面要等後端離開播完、再播完，才會再說播完（`playback.dart` 的 `_staleEnd`）。
- 從報播完到後端最後一次報位置：自然播完 0.17 秒（4 次，差不到 4 毫秒）；拖到最尾 8 次，6 次約 0.5 秒、2 次約 1 秒。位置最多多走 0.25 秒，後面那段是停下之後才補報最後的位置。
- 使用者看到的：進度條寫播完時離結尾約 0.3 秒，接著走到底。聲音沒有錄，從位置與 mpv 的 log 推論：最後約 0.2 秒在畫面寫播完之後才放完，不會再放別的。

測試改成等播放器停下、2 秒沒動，並且只准多走不到 0.5 秒；直接測後端的那兩條等它先離開播完，再等播完，不再固定等 1 秒。故意在這段時間讓播放器再播起來，新的 `quiet()` 會失敗（macOS，跑 1 次）。

### 一播完馬上再拖到最尾，畫面等不到新的「播完」

改好的測試在 Windows 第一次跑就沒過「dragged to the very end again…」。是 App 的錯：`MediaKitBackend.seek` 拖回去到按下播放之間不報狀態，剩下的 0.25 秒若在這之間就報了播完，後端就從播完直接到播完；`_staleEnd` 把它當成上一次的，畫面會一直等。這一段由讀碼與後端的紀錄得出，沒有在畫面上看到。

[`again_test.dart`](again_test.dart) 在測試機上連拖 60 次，每次一播完就再拖到最尾：

| | 沒有離開播完就又播完 |
| --- | --- |
| 改之前 | 60 次有 5 次 |
| 改之後 | 60 次有 0 次 |

改法：跳過去之後、按播放之前，先報 ready、在播、拖到的位置。三個要一次報：先試過不帶位置，`after_the_end_test` 在 Windows 抓到「在播」卻還是結尾的位置（該是 6 秒，報 9 秒）。兩種錯各有一條單元測試，拿掉修法都會失敗。

最後的版本：`after_the_end_test` 在 Windows 連跑 3 次，每次 12 條全過；macOS 跑 1 次，12 條全過。iPhone、Android 沒有重跑改過的測試；它們不用這個後端。

### Windows 上的其他測試

| 測試 | 結果 |
| --- | --- |
| `app_test`、`stream_duration_test` | 過（在 549829a1，上面那個改動之前） |
| `charts_run`、`charts_restart_run` | 過（也在那個改動之前）。`charts_run` 第一次沒過：這台的螢幕矮，排行榜在畫面外，情境改成先捲過去 |
