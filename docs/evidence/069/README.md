# 票 069 的證據

2026-12-27。下表是在 `0418d744` 上驗的；審查打回後的修正是 `2122467f` 與 `4c6a2d8a`，見〈審查打回後〉。畫面上的歌是假資料、封面是畫出來的色塊；只有 `upgrade.jpg` 的首頁是當天公開的 B 站排行榜。沒有個人資訊。

| 驗收例子 | 怎麼驗 | 結果 |
| --- | --- | --- |
| 和樣稿並排同一個樣子 | macOS 實跑 `look_run.dart`；樣稿 4 開在 1280×690 對照首頁、設定、播放頁（樣稿的圖有真的歌，不放進 repo） | 版面相同；少的是示範歌單、最近播放、每日推薦與「歌詞」那一格 |
| 單擊就播、再點暫停、⌘／⇧ 點選取 | `up_next_test`、`home_page_test`、`search_page_test` | 過 |
| 載入圈、0.15 秒內不閃 | `up_next_test`；圖上的 `temporary-loading` | 過 |
| 臨時播放、隨機、循環、上下首、重開還原 | 快速閘門的播放與佇列測試；`queue_test`、`parts_test` 在 macOS、iPhone、Android 模擬器 | 過 |
| 沒有假的東西 | 各頁截圖；`app/lib` 裡沒有樣稿的示範資料與切換鈕 | 過 |
| 面板寬度重開還在、雙擊回預設 | `upgrade_2_new_run.dart` 拖寬 100，`upgrade_3_again_run.dart` 重開 | 420 還在，雙擊回 320 |
| 封面不閃、紅綠燈不動、收起時不突然變色 | `cover_resize_test`、`player_page_test`（三種大小比送出的燈位；收起時每 8 毫秒看一次透明度）；`player-midway.jpg` | 過。沒有錄影 |
| 三種語言 | `i18n_keys_test` | 過 |
| 選過強調色的人升上來 | 改版前的程式（`bb4fe836`）存強調色、深色、倒退 30 秒、30 首佇列停在 1:23、一筆搜尋紀錄，新版打開同一份 | 都還在，沒有錯誤；`upgrade.jpg` 是第三次打開，面板寬 420、深色、舊的佇列 |
| 手機 | iPhone 18 Pro 與 Android 模擬器：截圖情境，加 `search_and_play`、`queue`、`parts`、`app` | 全過 |
| 真的音源 | macOS `search_and_play_run.dart`：匿名搜尋一次、播一首 | 過 |

## 圖

- `macos-1280x800-*.jpg`、`macos-720x560-*.jpg`、`macos-390x844.jpg`：依序是首頁、滑過一列（手機寬沒有）、臨時播放載入中、臨時播放、搜尋、設定、音樂庫、播放頁。
- `macos-2060x1149-*.jpg`：要的是 2560×1440，螢幕放不下，實際是這個大小。2560×1440 的排版只有測試量過（榜四欄、封面 560、面板 400）。
- `iphone.jpg`、`android.jpg`：上排深色、下排淺色。
- `player-midway.jpg`：放慢 30 倍，打開與收起播放頁的中途。
- `player-menu.jpg`：播放頁的 ⋮，多了「從佇列移除」。左兩欄是 macOS（`2122467f`，視窗 1120×580 與 720×560，那時的螢幕只放得下這麼大），右欄是 iPhone 模擬器（`4c6a2d8a`）。其他頁沒有變，圖沒有換。

## 審查打回後（`2122467f`）

每一條都先看到紅的才修。

| 問題 | 測試 |
| --- | --- |
| 同一首歌在佇列裡兩次 | `up_next_test`〈the same track twice in the queue〉五條：不標成正在播、滑鼠、觸控、↩、右鍵選單 |
| 正在播的那首移得掉 | `up_next_test`〈removing the track that is playing〉：桌面面板、桌面播放頁、手機播放頁各兩條（移除後接著播下一首；臨時播放時沒有這一項），加同一首兩次時移對那一個 |
| 移除正在播的、後面沒有歌 | `queue_test`〈remove〉三條、〈restore〉一條；`queue_controller_test`〈移除正在播的、後面沒有歌〉七條；`queue_persistence_test` 兩條；`up_next_test` 的「the last one: the panel, the bar and the played tracks stay…」 |
| `look_run` 假設拿得到 1280 寬 | 在 1120 寬的螢幕上實跑過 |
| 搜尋表格的按鈕名字 | `search_page_test` 的「hovering the row that is playing names its button 暫停…」 |

實跑：快速閘門；macOS 的 `queue_test` 與 `look_run`；iPhone 18 Pro 模擬器的 `queue_test`。都過，沒有出聲。Android 沒有重跑。

### 第二輪（`4c6a2d8a`）

| 問題 | 測試 |
| --- | --- |
| 停在前一首、聽過之後再臨時播放，回來被歸零暫停 | `queue_controller_test`〈停在前一首、按播放聽了一段之後臨時播放〉：（平常移除、臨時播放中移除）×（上一首、下一首、播完）×（隨機開、關）十二條，加預載一條 |
| 回來要停住這件事跟著那一次臨時播放 | `temporary_play_test` 三條；`queue_controller_test`〈臨時播放中移除要回去的那首、退到前一首〉五條：連移兩次、連續臨時播放、一組分 P、後面又加了歌、不預載 |
| 停在前一首時狀態先變成沒有曲目 | 都用真的 `Playback`：`playback_test`「stopping at a track is one change of state, never none」兩條、`media_controls_test`「removing the last track goes straight to the one before it…」、`up_next_test`「the last one, in the floating panel: the panel stays open」（800×600） |
| 手機的「從佇列移除」用危險色 | `up_next_test`「on a phone the sheet shows it in the danger colour…」 |

實跑：快速閘門；macOS 的 `queue_test`；iPhone 18 Pro 模擬器的 `queue_test`、`playback_acceptance_test`（S01–S23 全過）與 `look_run`。音源是無聲檔與 −80 dB 的雜訊，聽不見。

## 重跑

在 `app/`：`dart run tool/real_run.dart -d <macos|ios|android> --out build/real_run-look integration_test/real_run/look_run.dart`。三個 `upgrade_*_run.dart` 要複製到 `integration_test/real_run/`，第一個放進 `bb4fe836` 的程式，依序跑。

## 沒過或沒做

- `preload_test` 在 macOS 第一次紅：第二首照預載的串流播了，測試沒等到「正在播」。同一個 commit 重跑兩次都過，改版前的程式跑一次也過。原因沒有查到底，懷疑是視窗被蓋住、畫面停住。
- 沒跑：Windows、iPad、系統媒體控制的實機操作、效能量測、改版前的截圖。
