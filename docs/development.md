# FMP 新版開發

> 新版（`app/`）怎麼建置、在各平台實跑驗證、閘門怎麼跑。架構在 `docs/ARCHITECTURE.md`。舊版的開發文件是 `docs/legacy/development.md`。

## 平台

每個平台一節：用的框架與套件、怎麼建置、怎麼實跑驗證。以下指令都在 `app/` 裡跑，`<暫存目錄>` 放截圖（截圖不進 repo）。框架與套件由加入它們的票補。

完整閘門（〈開發環境與閘門〉）在每個平台跑 `integration_test/` 的每個 `*_test.dart`，一次一個檔；四平台共用的測試依賴是 `integration_test`（SDK）。各節的「閘門」是 `tool/check.dart` 實際下的指令，手動重跑單一平台時照抄。每個 integration_test 都帶 `--dart-define=FMP_SCRATCH_DATA=fmp-integration-test`（Windows 是 `test.ps1 -ScratchData fmp-integration-test`；手動單獨跑 `app_test` 也要帶，漏了它會拒絕跑）：開真的 App 的 `app_test.dart` 把資料庫與 log 放在裝置系統暫存目錄底下的 `fmp-integration-test/`、開 App 前清空，不寫擁有者 dev 版的資料；沒帶就直接失敗（`test/support/scratch_data.dart`）。手動重跑時照抄這個 define。

`winpc` 的 `C:\fmp-wt`、iOS 與 Android 模擬器、Mac 上的 `com.personal.fmp.dev` 是所有 worktree 共用的：`sync.sh` 每次都刪掉 `C:\fmp-wt\app` 再解開，模擬器與 Mac 上同一個 applicationId 只有一份。所以碰它們之前一律先拿共用裝置鎖（〈開發環境與閘門〉的共用裝置鎖）。每台一把鎖，互不阻擋：macOS 的 App、iOS 模擬器、Android 模擬器、`winpc`。完整閘門與實跑驅動（〈實跑驅動〉）自己拿；其他手動操作經包裝指令 `dart run tool/device_lock.dart [--macos] [--ios] [--android] [--winpc] -- <指令>`（在 `app/` 裡跑），只寫用得到的裝置，別的 worktree 才能同時用其他的；都不寫就拿 Mac 上的三把。不碰這些裝置的（build_runner、slang、analyze、`flutter test` 的單元測試、快速閘門、commit、`flutter build`）不拿鎖。鎖以 worktree 為單位：同一個 worktree 已持有時，包裝指令與 `tool/winpc/` 的腳本直接執行，不會等自己。兩種用法：

- 一口氣做完：把碰裝置的步驟（安裝、啟動、讀畫面、截圖、關 App、讀 log）包在同一個 `dart run tool/device_lock.dart -- bash -c '…'` 裡，整段持有鎖。分成好幾次包時，中間鎖會放掉，別的 worktree 的閘門可能插進來重裝。截圖與輸出存到 `<暫存目錄>`，放鎖之後再看。
- 互動（要跨好幾輪讀畫面、操作）：先在背景持鎖，`dart run tool/device_lock.dart -- sleep 1200 &`，記下它的 pid；之後這個 worktree 裡的指令照常一條條下（不必再包）；做完 `kill <pid>` 放鎖。持鎖期間別的 worktree 都在等，用完就放，`sleep` 的秒數抓實際需要。同一個 worktree 自己跑完整閘門前也要先放掉，閘門不認背景的持有者，會等它。

建置（`flutter build …`）只寫這個 worktree 的 `build/`，不必拿鎖。各平台的「開 App」是一口氣做完的寫法。

玻璃元件的示範畫面（`app/tool/glass_demo/main.dart`，不在 `lib/`、App 裡沒有入口）：建置時加 `-t tool/glass_demo/main.dart`（Windows 是 `build.ps1 -Target tool/glass_demo/main.dart`），其餘照各平台的「開 App」（實跑驅動只開 `main.dart`）；左上三個按鈕（邏輯座標中心 (58,70)、(150,70)、(242,70)）切「玻璃效果」的完整、輕量、關閉。看完用預設入口重建一次，別讓下一個實跑開到示範畫面。

### 實跑驅動

實跑一律先用實跑驅動（2026-11-17 擁有者定，票 08b）：用 integration_test 在 Flutter 裡點擊與打字，系統游標不動，打真的音源，每一步用系統的截圖工具截 App 視窗、讀回畫面上的文字。平台工具（真滑鼠、模擬器指令）只用在 Flutter 看不到的原生行為，見下面的例外。四平台同一個情境檔、同一個指令：

```sh
dart run tool/real_run.dart -d <macos|ios|android|windows> [--udid <udid>] [--out <目錄>] [--fake] integration_test/real_run/search_and_play_run.dart
```

- 結果在 `<目錄>/<平台>/`（預設 `build/real_run/`）：每一步一張 `NN-<步驟>.png` 與讀回的 `NN-<步驟>.txt`，加上 `flutter test` 的輸出（Windows 是 `test-<檔名>.log` 與 `build.log`）；讀回的文字也印在輸出裡。退出碼是情境的結果；情境綠但有截圖幾乎同一色（不到 32 種顏色，或 99.5% 是同一色）或讀不懂時也算失敗，並列出是哪幾張（`tool/src/blank_screenshot.dart`，票 06b）。
- `--udid`：`-d ios` 時指定哪一台模擬器，沒開就開；不給時挑第一台開著的。
- `--fake`：App 的連線都轉到本機的假 B 站、假 YouTube 與假網易雲（`fake_netease.dart`；假 B 站在 `integration_test/real_run/fake_bilibili.dart`），不聯網、播的是無聲的檔，App、插件與播放器都是真的。要重複跑、或驗的不是音源時用它，不佔真的音源的請求額度。
- 歌單的情境：`playlists_look_run.dart`（各頁各尺寸的樣子）、`playlists_run.dart`（建立、加歌、拖動、刪除）、`playlists_restart_run.dart`（接著上一支的資料）。
- 整段持有共用裝置鎖（只拿 `-d` 那台的；加 `--exclusive` 會把 Mac 上的三台都拿著，計時的情境用）：這個 worktree 已持有時直接用，否則自己拿、跑完放。同一個 worktree 已經拿著 Android 或 `winpc`、再要前面的裝置時會直接報錯，要在外層一次拿齊。同一個 worktree 已持鎖時內層不拿 OS 鎖，持鎖的外層一結束鎖就沒人持有（票 08），所以別在背景持鎖（`device_lock.dart -- sleep … &`）時跑它：`sleep` 可能先到期。要在同一把鎖裡前後加別的步驟（例如讀游標），整串放進一個 `device_lock.dart -- bash -c '…; dart run tool/real_run.dart …; …'`，外層等裡面全部結束才放鎖。
- 截圖用系統的工具，連系統畫的部分（紅綠燈、狀態列、Windows 視窗框）一起截，都不動游標：macOS `screencapture -l <視窗 id>`（視窗 id 由 App 的 pid 經 CoreGraphics 的視窗清單查，被蓋住也截得到）、iOS `xcrun simctl io <udid> screenshot`、Android `adb exec-out screencap -p`、Windows `shot.ps1 -AppPid`（`PrintWindow` 加 `PW_RENDERFULLCONTENT` 請視窗把自己畫出來，不拉前景，被蓋住也截得到；2026-11-17 實測 Flutter 的畫面完整、不是黑的）。
- 驅動走到一步（`RealRun.step`）先讓畫面畫完，向宿主要截圖，等回覆才往下做，截到的就是這一步。macOS、iOS、Android 的宿主是 `tool/real_run.dart` 在 127.0.0.1 開的截圖服務（`tool/src/real_run_host.dart`；Android 經 `adb reverse` 連回 Mac）；Windows 的 App 本身就在 `winpc` 的桌面工作階段，驅動直接跑 `shot.ps1 -AppPid` 截自己的視窗，檔案存在 `C:\fmp-wt\real_run\`，跑完 scp 回來。Windows 那條是先同步、建置（同完整閘門），再以排程工作跑 `test.ps1 -RealRunDir`。
- 不碰 dev 版的資料：`tool/real_run.dart`（Windows 是 `test.ps1 -RealRunDir … -ScratchData fmp-real-run`）帶 `--dart-define=FMP_SCRATCH_DATA=fmp-real-run`，App 的資料庫、log 與封面快取整份改放裝置系統暫存目錄底下的 `fmp-real-run/`（`lib/platform/app_data_directory.dart`；macOS 是沙盒容器的 `Library/Caches/com.personal.fmp.dev/`、iOS 是 App 的 `tmp/`、Android 是 `cache/`、Windows 是 `%TEMP%`），`RealRun.launch` 開 App 前清空它，沒帶這個 define 就不跑。`RealRun.launch(tester, keepData: true)` 不清空，接著上一個情境留下的資料開，用來驗重開 App（例如 `persist_run.dart` 接 `restore_run.dart`，兩段包在同一個 `device_lock.dart -- bash -c '…'` 裡連著跑）。正式版與平常的 dev 版沒帶，照舊用 application support 目錄。
- 系統那一側的動作（按 Home、讀通知、按通知或「正在播放」面板的鈕、送媒體鍵）：情境呼叫 `run.system('<步驟>', '<動作>', [參數])`，驅動向宿主的 `/system` 要，`tool/real_run.dart` 交給 `tool/real_run_system.sh` 用 osascript（輔助使用）、simctl、adb 做，都不動 Mac 的游標；讀回的文字存成 `NN-<步驟>.txt`，截系統畫面的動作存 `.png`。動作清單在腳本開頭；App 在背景時不出幀，這一步不 pump。Windows 由驅動自己做：`resize` 跑 `shot.ps1 -AppPid -Size`（含邊框，同 macOS），其他動作跑 `tool/winpc/system.ps1`：縮到工作列、讀與操作這個 App 的系統媒體工作階段（媒體浮層顯示的就是它）、送媒體鍵、送真的 Tab 與 Shift+F10。範例是 `media_run.dart`。
- `flutter test` 會先建自己的 binding，所以 integration_test 與實跑情境的介面大小一律是 100%。要驗放大，用 `integration_test/real_run/` 的 `scale_*_app.dart`、`interface_size_app.dart` 與 `scale_run.py`（票 073）；它們不在閘門裡，要手動跑。
- 寫情境：照 `integration_test/real_run/search_and_play_run.dart` 寫 `integration_test/real_run/<情境>_run.dart`（驅動在同目錄的 `driver.dart`；別的檔名不要以 `_run.dart` 結尾，那是情境的記號）。檔名短一點：Windows 的排程工作指令上限 261 字（〈Windows〉），範例用掉約 165。`RealRun.launch` 開真的 App（`main.dart`、真的資料庫），等到首頁就先截 `01-launch`，那是啟動後還沒動過視窗的樣子（票 05d）；之後用 `tester` 點擊與打字，`run.waitFor` 等畫面，`run.step('<步驟>', within: …)` 截圖並讀回。換頁用 `test/support/shell.dart` 的 `openSearch`、`openDestination`，三種寬度都通。檔名不是 `_test.dart`，完整閘門不跑、也不裝零聯網守門（ARCHITECTURE〈測試策略〉），照 spec〈共同規則〉的聯網規則只搜一次、播一首，失敗重跑也算一次。
- integration_test 開視窗時一樣會搶前景，`winpc` 上擁有者可能正在用（2026-11-17 實跑時遇到），先說一聲。
- `winpc` 的螢幕睡著時，`PrintWindow` 照樣回報成功，截到的卻是白圖（2026-11-18，票 06b）。`test.ps1 -RealRunDir` 跑情境期間在自己的執行緒上呼叫 `SetThreadExecutionState(ES_CONTINUOUS | ES_SYSTEM_REQUIRED | ES_DISPLAY_REQUIRED)`，跑完還原，不送滑鼠鍵盤輸入；工作階段鎖定時這招沒用，要請擁有者解鎖。查法：`ssh winpc query session` 看 console 是否「使用中」，有 `LogonUI` 行程就是鎖著。

例外，用真滑鼠或模擬器指令（用了在票的 Comments 記為什麼）：

- 桌面的原生視窗行為：拖頂列、雙擊縮放、Snap Layouts、拉邊緣、紅綠燈（例如升級 Flutter 或系統後〈macOS〉〈Windows〉的檢查清單）。Windows 用 `SendInput`（點客戶區可用 `shot.ps1 -Click`），macOS 用 CGEvent；`orca computer` 的點擊同樣會移游標。
- integration_test 的點擊不經作業系統的命中判斷（Windows 的 `WM_NCHITTEST` 與自繪標題列、macOS 的標題列與紅綠燈），原生層把點擊吃掉時它照樣綠。所以改到頂列、標題列、側欄頂端或視窗外殼（`app_shell`、`window_drag`、`window_frame.cpp`、`MainFlutterWindow.swift` 這類）的票，實跑時仍用真滑鼠點一次頂端那幾顆按鈕並讀回結果；其他票不用（協調者定）。
- 手機：系統手勢、軟鍵盤、系統媒體控制。用 simctl、adb、`orca emulator`，這些不動 Mac 的游標。

### macOS

框架與套件：Flutter macOS 桌面，平台套件：path_provider（log 目錄、資料庫位置）、just_audio（AVPlayer）、audio_service（系統媒體控制，事實 K18）。

背景播放與系統媒體控制：縮到 Dock、切到別的 App 都照常播放，不用另加設定。選單列的「正在播放」與媒體鍵經 audio_service，封面由 Dart 端下載，靠 entitlements 已有的 `com.apple.security.network.client`。App 要出過聲才會成為 Now Playing App（事實 M10）。讀回與操作「正在播放」面板用 `scripts/experiments/macos-now-playing/np-panel.sh`（輔助使用，不動游標），實跑情境 `integration_test/real_run/media_run.dart` 經它按面板的鈕、拖進度並送媒體鍵。

視窗：標題列透明、內容延伸到它底下，紅綠燈固定在離左 18、離頂 22（`lib/platform/traffic_lights.dart` 的 `trafficLightsOrigin`，第一幀經 `fmp/window` 告訴原生端；手機寬、細欄、側欄與播放頁都一樣，只有選了固定的介面大小時，燈留在放大後的細欄中間），頂端空白處經 `fmp/window` 頻道拖動視窗、雙擊照系統設定放大或放回（事實 M12、M18；標題列範圍的點擊在 `sendEvent` 直接交給 Flutter，只有一套處理）。進出全螢幕由視窗自己動畫，途中紅綠燈藏起來，原生端用 `setFullScreen` 告訴 Dart。視窗用動畫改大小（最大化、還原）前，原生端經 `fmp/window` 送 `resizingTo`，介面大小直接用目的地的那一級。紅綠燈的位置由 `macos/RunnerTests`（XCTest，跑在 App 裡讀真的視窗）守著：啟動後、改標題、切深淺色後都要在燈位，從 360 拖到 1400 再拖回來每一步都在 (18,22)；完整閘門跑它，單獨跑是先 `flutter build macos --debug`（要看假資料的畫面加 `-t integration_test/real_run/window_app.dart`），再 `xcodebuild test -workspace macos/Runner.xcworkspace -scheme Runner -destination platform=macOS -only-testing:RunnerTests`，失敗的斷言加 `-resultBundlePath <檔>` 後用 `xcrun xcresulttool get test-results tests --path <檔>` 讀。移紅綠燈靠未公開的視圖結構（事實 M12、M13），升級 macOS 後再實跑檢查一次：啟動後不動視窗先截一張，再切到別的 App 又切回來、切系統深淺色、縮放、進出全螢幕，最後把視窗拉到 1280×800 與 960×720 各截一張，紅綠燈都要在側欄或細欄頂端的空白裡（不壓到邊框、不跑回視窗角落）。位置可用 System Events 讀 `position of button 1 of window 1 of process "FMP Dev"` 減去視窗位置：每種寬度都是 (17,21)（AX 的框比按鈕外擴 1pt），在原位是 (8,8)。再從頂端空白處拖一下，`osascript -e 'tell application "System Events" to get position of window 1 of process "FMP Dev"'` 的位置要跟著變。Flutter 的手勢要真的滑鼠事件，`orca computer drag` 拖不動，改用 CGEvent 送 `leftMouseDown`／`leftMouseDragged`／`leftMouseUp`。

視窗縮放：Flutter 3.47.5 的引擎在視窗尺寸快速 A→B→A 來回時會拿到錯尺寸的畫布而閃退（事實 M17），`macos/Runner/BackBufferCacheSizeCheck.swift` 在建 Flutter 視圖前補上尺寸檢查，由 `RunnerTests` 的 `WindowResizeTests` 守著：檢查裝不上（Flutter 改了內部的類別或方法名）或連續來回 1000 次閃退就紅。升 Flutter 時查上游 flutter/flutter#192522 收錄了沒，收錄後刪掉那個檔與 `WindowResizeTests`。原生測試的案例記成 0.000 秒失敗、xcresult 寫 `Crash: FMP Dev`，是 App 閃退了：XCTest 換一個新行程跑剩下的案例，不是測試行程沒連上。堆疊在 `~/Library/Logs/DiagnosticReports/FMP Dev-*.ips`；同一個崩潰短時間內連發時 ReportCrash 會限流、不再寫檔，這時直接執行 `"build/macos/Build/Products/Debug/FMP Dev.app/Contents/MacOS/FMP Dev"`（照樣持鎖），看 stderr 與退出碼。

log：`~/Library/Containers/com.personal.fmp.dev/Data/Library/Application Support/com.personal.fmp.dev/logs/fmp.log`。

資料庫：`logs/` 的上一層（App 支援目錄）的 `fmp.sqlite`。

閘門：`flutter build macos --debug`；原生測試先在鎖外 `xcodebuild build-for-testing -workspace macos/Runner.xcworkspace -scheme Runner -destination platform=macOS -derivedDataPath build/macos`，再持鎖 `xcodebuild test-without-building`（同樣的參數加 `-only-testing:RunnerTests`）；`flutter test integration_test/<檔> -d macos --dart-define=FMP_SCRATCH_DATA=fmp-integration-test`（兩者都會在本機開一個 App 視窗）。

實跑：照〈實跑驅動〉，`dart run tool/real_run.dart -d macos <情境檔>`。

開 App（擁有者試用、例外要手動操作）：`flutter build macos --debug`，再 `dart run tool/device_lock.dart --macos -- bash -c 'open "build/macos/Build/Products/Debug/FMP Dev.app" && sleep 10 && orca computer get-app-state --app com.personal.fmp.dev > <暫存目錄>/macos.txt && osascript -e "quit app \"FMP Dev\""'`，讀回畫面（`macos.txt` 裡的截圖路徑要打開來看）。

### iOS 模擬器

框架與套件：Flutter iOS，平台套件：path_provider（log 目錄、資料庫位置）、just_audio（AVPlayer）、audio_service（系統媒體控制）。

背景播放與系統媒體控制：`ios/Runner/Info.plist` 的 `UIBackgroundModes` 有 `audio`（audio_service 的 README〈iOS setup〉；事實 I1），切到別的 App、鎖屏時照常播放。模擬器驗得到背景播放（實跑情境 `media_run.dart` 切到「設定」後讀播放位置）；控制中心、鎖屏的 Now Playing 與遠端指令模擬器讀不到、也送不了（`orca emulator button lock` 在模擬器上沒有作用），留給實機試；audio_service 在 iOS 不設 `playbackState`（事實 I5）。

log：`xcrun simctl get_app_container booted com.personal.fmp.dev data` 底下的 `Library/Application Support/logs/fmp.log`。

資料庫：`logs/` 的上一層（App 支援目錄）的 `fmp.sqlite`。

閘門：`flutter build ios --simulator --debug`；`flutter test integration_test/<檔> -d <模擬器 udid> --no-uninstall --dart-define=FMP_SCRATCH_DATA=fmp-integration-test`。`check.dart` 從 `xcrun simctl list devices --json` 挑第一台開著的 iPhone 模擬器（事實 T5；只列模擬器，不會挑連著的實體 iPhone；iPad 開著也不用）。沒有開著的 iPhone 時，印出 `No booted iPhone simulator … booting <名稱> (<udid>)`，以 `xcrun simctl bootstatus <udid> -b` 開最近用過（`lastUsedAt`）的那台可用的 iPhone、等到開好再跑；一台可用的 iPhone 都沒有時這一步失敗。iPhone 模擬器常在閘門之外被關掉（〈其他已知怪癖〉的 Orca 模擬器面板），所以閘門每個 iOS 檔跑之前都查一次。

實跑：照〈實跑驅動〉，`dart run tool/real_run.dart -d ios <情境檔>`（挑模擬器同「閘門」）。

開 App（擁有者試用、例外要手動操作）：`flutter build ios --simulator --debug`，再 `dart run tool/device_lock.dart --ios -- bash -c 'xcrun simctl install booted build/ios/iphonesimulator/Runner.app && xcrun simctl launch booted com.personal.fmp.dev && sleep 10 && xcrun simctl io booted screenshot <暫存目錄>/ios.png && orca emulator ax > <暫存目錄>/ios-ax.txt'`。`orca emulator ax` 讀的是 Orca 面板接上的裝置，先 `orca emulator attach <裝置>`：它會開機沒開的裝置，面板原本接著另一台 iOS 模擬器時還會把那台關掉（〈其他已知怪癖〉），所以面板換裝置也要包在鎖裡。雙螢幕的 iPhone Duo 截圖要加 `--display=1`，否則報 `Invalid argument`。

### Android 模擬器

框架與套件：Flutter Android，平台套件：path_provider（log 目錄、資料庫位置）、just_audio（ExoPlayer）、audio_service（系統媒體控制）。

背景播放與系統媒體控制（audio_service 的 README〈Android setup〉）：`AndroidManifest.xml` 有 `WAKE_LOCK`、`FOREGROUND_SERVICE`、`FOREGROUND_SERVICE_MEDIA_PLAYBACK` 三個權限、audio_service 的 `AudioService` 服務（`foregroundServiceType="mediaPlayback"`）與 `MediaButtonReceiver`；`MainActivity` 繼承 `AudioServiceActivity`，和前景服務共用 FlutterEngine，關掉畫面後 Dart 照常在背景播。通知頻道的名字在設定裡看得到，三種語言在 `app.mediaNotificationChannel`。audio_service 把實體的播放鍵、暫停鍵都當成切換（事實 A6），`MediaKeyFix.java` 用反射改寫成直接播放、暫停（`MainActivity` 的 `fmp/media_keys` 頻道，Dart 端在服務建好後叫它）；release 的 R8 keep 規則在 `android/app/proguard-rules.pro`，升級 audio_service 時照 `test/platform/audio_service_internals_test.dart` 重查。讀回：`adb shell dumpsys media_session`、展開通知列後 `uiautomator dump`；播放中進度條一直動，uiautomator 等不到畫面靜止（`could not get idle state`），要先暫停再讀，`tool/real_run_system.sh` 照這樣做。

log：`adb shell run-as com.personal.fmp.dev cat files/logs/fmp.log`。

資料庫：`files/fmp.sqlite`，取出：`adb exec-out run-as com.personal.fmp.dev cat files/fmp.sqlite > <暫存目錄>/fmp.sqlite`。

閘門：`CARGO_PROFILE_DEV_DEBUG=0 CARGO_INCREMENTAL=0 flutter build apk --debug`（少了這兩個變數，cargo 會另編一份約 13 GB 的）；`flutter test integration_test/<檔> -d <模擬器 id> --no-uninstall --dart-define=FMP_SCRATCH_DATA=fmp-integration-test`。模擬器要先開好（`flutter emulators --launch Medium_Phone_API_37.0`），挑法同 iOS。`--no-uninstall` 讓測試跑完不刪 App 與資料。

實跑：照〈實跑驅動〉，`dart run tool/real_run.dart -d android <情境檔>`（模擬器要先開好，挑法同「閘門」）。

開 App（擁有者試用、例外要手動操作）：`CARGO_PROFILE_DEV_DEBUG=0 CARGO_INCREMENTAL=0 flutter build apk --debug`，再 `dart run tool/device_lock.dart --android -- bash -c 'orca emulator install build/app/outputs/flutter-apk/app-debug.apk --reinstall && orca emulator launch com.personal.fmp.dev && sleep 20 && orca emulator ax > <暫存目錄>/android-ax.txt && adb exec-out screencap -p > <暫存目錄>/android.png'`。debug 版第一次啟動要十幾秒，太早讀只會看到啟動畫面。

### Windows（`winpc`）

框架與套件：Flutter Windows 桌面，平台套件：path_provider（log 目錄、資料庫位置）、media_kit（libmpv；建置時從 GitHub 下載，事實 K26）。

系統媒體控制：不用套件，`app/windows/runner/media_controls.cpp` 用 C++/WinRT 接主視窗的 SMTC（`ISystemMediaTransportControlsInterop::GetForWindow`），經 `fmp/media` 頻道和 `lib/platform/windows_media_controls.dart` 來回（smtc_windows 和 fjs 的 flutter_rust_bridge 版本衝突，事實 W7）。這段 C++ 放在 CMake 選項 `FMP_WINDOWS_SMTC` 後面（`app/windows/runner/CMakeLists.txt`），預設 ON（2026-12-29 在 `winpc` 編譯並實跑過，`media_run.dart`）：加編 `media_controls.cpp`、連 `windowsapp.lib`、以 C++20 編譯（C++17 下 C++/WinRT 退回 `<experimental/coroutine>`，VS 2026 不收）。改成 OFF 時不編進主程式，`fmp/media` 頻道沒有人接，Dart 端啟動時問 `available` 收到 `MissingPluginException`，寫一筆 warning、不啟用系統媒體控制，App 照常播放。CMake 快取記著舊的選項值：在既有的建置目錄改預設要先刪 `build/windows/x64/CMakeCache.txt`（`sync.sh` 每次重建整個目錄，沒有這個問題）。

視窗：沒有原生標題列，最小化、最大化、關閉由 App 畫在右上；拿掉標題列、頂端拉邊緣、最大化鈕上的 Snap Layouts 與 `fmp/window` 頻道在 `app/windows/runner/window_frame.cpp`（事實 W12，不用套件的原因見事實 K29）。Snap Layouts 與頂端拉邊緣靠替換 Flutter 畫面子視窗的 window procedure，引擎改了子視窗的結構就會悄悄失效，這段原生碼沒有測試會發現。升級 Flutter 或 Windows 後，在 `winpc` 用真的滑鼠（人手或 SendInput，不能用跨行程送 `WM_NCHITTEST` 代替）檢查一次，每項讀回視窗矩形或截圖：拖曳頂列空白處，視窗跟著移動，放開後點側欄照常換頁；雙擊頂列空白處最大化、再雙擊還原；滑鼠停在最大化鈕上約 2 秒出 Snap Layouts，鈕本身有 hover 底色；點最大化鈕最大化、圖示換成還原，再點還原；從頂端、右邊緣、右下角拉大小，往小拉時客戶區停在 720×560 邏輯像素；最小化鈕、關閉鈕（關閉後行程結束）。

log：`ssh winpc 'Get-Content "$env:APPDATA\com.personal.fmp\FMP Dev\logs\fmp.log" -Tail 20'`。

資料庫：`logs/` 的上一層（App 支援目錄）的 `fmp.sqlite`。path_provider 連帶把 `jni` 列進 Windows 的 FFI 插件。

閘門：`check.dart` 依序跑 `tool/winpc/sync.sh`、`run_task.sh fmpbuild C:/fmp-wt/build.ps1 -Mode debug`，每個 integration_test 檔再跑一次 `run_task.sh fmptest C:/fmp-wt/test.ps1 -File integration_test/<檔> -ScratchData fmp-integration-test`（`test.ps1` 跑 `flutter test <檔> -d windows`，要先跑過 `build.ps1` 的 `pub get`、slang 與 build_runner）。每次執行前先刪遠端的 `build.log`／`test.log`，跑完經 SSH 讀回並存到 `app/build/winpc/`（`build.log`、`test-<檔名>.log`）。log 裡每個 `exit <階段>=<退出碼>` 都是 0 且有 `=== done` 才算通過；排程工作中途死掉時沒有 `=== done`。integration_test 會在擁有者的桌面開 App 視窗，和截圖一樣會搶前景。

實跑：照〈實跑驅動〉，`dart run tool/real_run.dart -d windows <情境檔>`，它自己做下面的步驟 1、2 再跑情境。下面是手動開 App 與截圖（擁有者試用、升級後的檢查清單）的步驟。

經 SSH 操作，不 push（2026-11-11 實測，`winpc` 是 Flutter 3.47.5）。2026-12-29 重裝後 SSH 的預設 shell 是 cmd，不是 PowerShell：`tool/` 的腳本都明寫 `powershell -NoProfile -Command "…"`，兩種都能跑；這一節其他手動指令寫成 PowerShell 的，也要這樣包。腳本在 `app/tool/winpc/`，在 Mac 上跑。`sync.sh`、`run_task.sh` 沒持鎖時會自己經包裝指令拿鎖（〈開發環境與閘門〉），但只在那一支腳本的期間；一次實跑的同步、建置、截圖、取回截圖要連續做完，整串包在一個 `dart run tool/device_lock.dart --winpc -- bash -c 'tool/winpc/sync.sh && tool/winpc/run_task.sh fmpbuild … && tool/winpc/run_task.sh fmpshot … && scp winpc:C:/fmp-wt/shot.png <暫存目錄>/'` 裡（或用上面的互動持鎖），裡面的腳本認得這個 worktree 已持鎖，不會再等：

1. 同步：`tool/winpc/sync.sh` 把 `app/`（含未追蹤、不含 gitignore 的檔）與四支 `.ps1` 打包，`scp` 到 `winpc` 的 `C:\fmp-wt` 解開。舊的 `C:\fmp-wt\app` 先刪，每次都是乾淨建置。
2. 建置：`tool/winpc/run_task.sh fmpbuild C:/fmp-wt/build.ps1 -Mode debug`（或 `release`）。`run_task.sh` 用 `schtasks /IT` 建一次性排程工作，在桌面工作階段跑，等它結束再刪掉；PowerShell 經 `conhost.exe --headless` 啟動，擁有者的桌面不跳出主控台視窗（`-WindowStyle Hidden` 會先閃一下，見 PowerShell/PowerShell#3028；`--headless` 沒有官方文件，來源是 microsoft/terminal 的 `ConsoleArguments.cpp`），App 自己的視窗照常開。`winpc` 的預設終端機是 Windows Terminal，舊寫法跳出來的視窗類別是 `CASCADIA_HOSTING_WINDOW_CLASS`，不是 `ConsoleWindowClass`，查有沒有主控台時兩種都要看；`build.ps1` 跑 `flutter pub get`、`dart run slang`、`dart run build_runner build`、`flutter build windows`；`-Target <檔>` 換入口。讀 log：`ssh winpc 'Get-Content C:\fmp-wt\build.log -Tail 40' | iconv -c -f cp950 -t utf-8`。debug 約 77 秒、release 約 31 秒。
3. 啟動與截圖：`tool/winpc/run_task.sh fmpshot C:/fmp-wt/shot.ps1 -Exe C:/fmp-wt/app/build/windows/x64/runner/Debug/fmp.exe -Out C:/fmp-wt/shot.png`，再 `scp winpc:C:/fmp-wt/shot.png <暫存目錄>/`。`shot.ps1` 啟動 App、等 8 秒、把視窗拉到最上層再截視窗矩形、關掉 App，不動游標；`-Size w,h` 先把視窗調成 w×h 邏輯像素（含邊框，依 DPI 換算），`shot.log` 記下 App 實際的客戶區大小，設得比最小 720×560 小就看得到被擋住；`-AppPid <pid>` 改成截已經開著的那個行程的視窗、不關它（實跑驅動用，log 是 `shot-pid.log`）：用 `PrintWindow` 截視窗本身，不拉前景、不設最上層。兩種都只在視窗最小化時還原它，不會把最大化的視窗還原。點擊與打字交給實跑驅動，`-TypeAt`、`-Type` 已刪（票 08b）；`-Click x,y` 只給〈實跑驅動〉的真滑鼠例外，會移游標：點客戶區的邏輯座標（依視窗 DPI 換算），動作前重新拉一次前景，`-Click "x,y;x,y;…"` 依序點好幾下，每下等 `-ClickWait` 秒後另存一張 `shot-<n>.png`。`C:\fmp-wt\shot.log` 有 `foreground_is_fmp=True` 才代表截到的是 App。App 的 stdout、stderr 存到 `C:\fmp-wt\app-stdout.txt`、`app-stderr.txt`（Dart VM 中止時訊息印在這裡），關視窗後 `shot.log` 記 `exited_after_close`；看有沒有在關閉時崩潰，再對照事件記錄（`Get-WinEvent -FilterHashtable @{LogName="Application"; Id=1000}`，事實 W11）。完整閘門跑完後，`Debug\fmp.exe` 已被 `flutter test -d windows` 用 integration_test 的入口重建，實跑前先重跑一次步驟 2（2026-11-11：直接啟動閘門留下的 exe，畫面正常卻沒有建立資料庫檔）。
4. 清理：排程工作由 `run_task.sh` 刪掉；`ssh winpc 'tasklist /FI "IMAGENAME eq fmp.exe"'` 確認 App 已關；整個工作樹用 `dart run tool/device_lock.dart --winpc -- ssh winpc 'powershell -NoProfile -Command "Remove-Item -Recurse -Force C:\fmp-wt"'` 清掉（持鎖做，別的 worktree 的閘門可能正在用它）。

注意：

- 建置與截圖都要擁有者已登入 `winpc` 的桌面。截圖會短暫搶走前景視窗，擁有者正在用 `winpc` 時先說一聲。
- 截圖可能夾到擁有者桌面的其他內容（輸入法候選窗、視窗邊緣外的桌面），只留在 `<暫存目錄>`。
- 經 SSH 組 `schtasks /TR` 時反斜線會被吃掉，腳本路徑與參數一律寫正斜線。`schtasks /Query` 的狀態字串是在地化的（zh-TW 是「執行中」）。
- 腳本維持純 ASCII，避開 PowerShell 5.1 以 cp950 讀無 BOM 檔案的問題。原生指令用 `cmd /c "… 2>&1"` 包起來，不設 `$ErrorActionPreference='Stop'`。
- `Start-Process` 失敗不會讓腳本中止，只會拿到 null；`shot.ps1` 用 `-ErrorAction Stop` 把錯誤寫進 log。
- `run_task.sh` 輪詢狀態時 SSH 失敗會重試，連續 12 次才放棄並回傳非零。不能把查詢失敗當成工作結束：刪掉還在跑的排程工作會連同腳本一起終止（2026-11-11，`winpc` 藍屏時遇到）。

### 其他已知怪癖

上一版文件，用到時重驗：

- **Windows 自動化輸入**：`SendKeys` 與掃描碼為 0 的 `keybd_event` 會讓 Ctrl 組合鍵失效；中文輸入法會吃掉英數字；跨行程最小化與還原會讓 lifecycle 卡在 `inactive`。
- **模擬器的輸入法**（2026-11-12）：iOS 模擬器的鍵盤是注音、Android 模擬器的是速成，`orca emulator type lofi` 在 iOS 會變成注音符號直接送出（搜尋的 keyword 是 `ㄠ ㄟ ㄑ ㄛ`），在 Android 會停在組字區、不送出。打英文前先按鍵盤的地球鍵切到英文，打完切回；送出前看 log 的 keyword 對不對，打錯也算一次匿名搜尋。
- **integration_test**：一次只能給一個檔；Android 不加 `--no-uninstall` 時可能刪掉模擬器上同 applicationId 的 App 連同資料。完整閘門照這兩條做（見上面各平台的「閘門」）。
- **adb server 自己當掉**：完整閘門的 `integration_test android` 報「No running android simulator/emulator」、`flutter devices` 看不到 Android 模擬器時，多半是 Mac 上的 adb server 不在。起初以為是別的 session 重啟了 adb；查過，`app/`、`.githooks/`、`.claude/skills/` 都沒有 `adb kill-server`、`start-server`（`verify-legacy-on-device` 收尾的 `adb emu kill` 關的是模擬器，不是 server），閘門也只跑 `flutter devices` 與 `flutter test`。原因是 platform-tools 37.0.1 的 adb server 被區網的 mDNS 封包弄當（事實 K15），下一個 adb 指令再把它叫起來。擁有者 2026-11-11 決定 adb server 以 `ADB_MDNS=0` 啟動（關掉 mDNS，模擬器不靠它）。實測：持鎖後 `adb kill-server`、`ADB_MDNS=0 adb start-server`，`adb server-status` 顯示 `mdns_enabled: false`、`mdns_backend: MDNS_DISABLED`，模擬器 1 秒內回到 `device`。之後由誰啟動：包裝指令拿到鎖後、完整閘門找 Android 模擬器之前，各跑一次 `adb start-server`，閘門與包裝指令開的每個指令也都帶 `ADB_MDNS=0`（`app/tool/src/device_lock.dart` 的 `sharedDeviceEnvironment`）。server 不在時就以 `ADB_MDNS=0` 叫起來；在跑時 `start-server` 什麼都不做，不會打斷別的 session。不主動 kill 已經在跑的 server：萬一在跑的是開著 mDNS 的，它當掉後下一次由閘門或包裝指令叫起來的就關掉了。之所以主動叫而不只靠環境變數：`orca emulator …` 是交給 Orca App 去跑 adb，帶的是 Orca 的環境，不是包裝指令的；Orca、Android Studio、其他專案在 server 不在時叫起來的仍會開 mDNS。要全面關掉得把 `ADB_MDNS=0` 放進登入環境（含 Orca 的），那是擁有者機器的設定，還沒做。遇到「No running android simulator/emulator」時跑一次 `ADB_MDNS=0 adb devices`、等模擬器回到 `device` 再重跑那一步。
- **`winpc` 的 Dart 偶發當掉（環境問題）**：`flutter build windows`、Windows 的 `integration_test` 或 `build.ps1` 的 build_runner 偶發失敗。症狀有三種，根源相同：只報 `error MSB8066`（`flutter_assemble.rule` 結束代碼 1，加 `-v` 才看得到 `===== CRASH =====`）；`exit codegen=78`、`exit codegen=-1073740791` 或 `exit codegen=1` 加上 `Compilation did not produce any result`，之後 `flutter build` 因為缺 `database.g.dart` 跟著失敗；或不存在的「缺成員」編譯錯。都是 Dart 的 `dartaotruntime.exe`（frontend_server）或 `gen_snapshot.exe` 存取違規（`0xc0000005`），VM 印出 `===== CRASH =====` 後自己 abort（事件記錄是 `0xc0000409`，位移固定在 `0x332aa1`）。查證：沒有其他閘門同時跑時，main（`b2fadc04`）連續乾淨建置 5 次，第 4、5 次失敗；在 SSH 工作階段（不經排程工作）對同一份輸入連跑 60 次 `dart compile kernel`（編 pub cache 裡的 build_runner，不含 App 的程式碼），2 次當掉（其中 1 次留下空的輸出檔），成功的 58 次輸出逐位元組相同。三次當掉的位址扣掉 snapshot 基址後都不同（`0x46455d`、`0x6a425`、`0x2b47b2`），呼叫堆疊也不同。同一台機器 14 天內還有 Windows 自己的服務（`sppsvc`、Windows Update、Defender）、MSVC 的 `CL.exe` 與其他使用者程式以存取違規、非法指令（`0xc000001d`）當掉，6 次 Kernel-Power 41（非預期重開），11-10、11-11 有藍屏（兩次 `0x00020001` HYPERVISOR_ERROR、一次 `0x1E`，minidump 在 `C:\WINDOWS\Minidump\`）。結論：是 `winpc` 的硬體或韌體不穩（i9-13900HX、BIOS KWCN54WW、microcode `0x12E`），不是產品也不是閘門；worktree 互蓋可能造成過部分紅燈（缺成員錯），但不是當掉的原因。還沒定位到是哪個元件：記憶體、處理器電壓（降壓或超頻工具）、BIOS 或 Hyper-V／VBS，要擁有者在場檢查（Windows 記憶體診斷要重開機）。Intel 的 13、14 代 Vmin 不穩問題官方只認桌上型處理器，行動版說沒有受影響，13900HX 是行動版，不能直接套用。在那之前，閘門照實報紅，遇到時重跑；重跑能過就不是程式問題。說不出原因的重試不收，閘門也沒有自動重試。重現：在 `winpc` 對任一份已經 `pub get` 的 `app/` 連跑 `dart compile kernel --packages=.dart_tool\package_config.json -o <檔> <build_runner>\bin\build_runner.dart` 60 次，約 5 分鐘，失敗率約 3%（2026-11-11）。2026-12-29：擁有者重裝系統後，同樣編 60 次（分 4 組同時跑，用只有 build_runner 2.17.1 的空專案）0 次當掉、輸出逐位元組相同；以原本約 3% 的失敗率，60 次全過仍有約 16% 是碰巧，而且重裝後 `RtkAudUService64.exe` 與一個 `svchost.exe` 各以 `0xc0000005` 當過一次，所以還不能說好了。BIOS（KWCN54WW）與 microcode（`0x12E`）沒有變。
- **Windows 的 debug 版偶爾一開播放器就當掉**：`fmp.exe` 以 `0xc0000005` 結束，閘門無故變紅。media_kit 1.2.6 的 debug 版把一個記憶體位址寫到 `%TEMP%\com.alexmercerind.media_kit.NativeReferenceHolder.<pid>`，給 hot restart 用，從不刪除；Windows 重用行程編號時，新的行程會去讀舊位址（2026-12-29 票 044 審查時從傾印檔確認，在 Mac 放一個假的舊檔也會當）。`test.ps1` 每次開跑前刪掉那個編號已經沒有行程的檔，`test.log` 記刪了幾個。不經 `test.ps1` 開 debug 版時沒有這一步。release 版不寫這個檔。
- **Android 模擬器**：音訊比實際快約 1.7 倍，不能拿來量時長；GPU 是 SwiftShader（CPU 軟體模擬，`dumpsys SurfaceFlinger` 的 GLES 一行）而且只有 1 核，連實心畫面捲動的 raster 中位數都約 24 ms，不能拿來量幀時間（舊版基準 `docs/legacy/audit/perf-baseline.md` 的 Android 數字是在 `winpc` 的模擬器以主機 GPU 量的）；Flutter 在上面走 Impeller OpenGLES；`adb shell input text` 打不了中文；畫面持續更新時 `uiautomator dump` 會失敗；Claude Code 的沙箱擋 `adb` 連 5037。模擬器行程（qemu）開著會一直漲記憶體（2026-11-18：開 2 天 22 GB、冷開機後 20 小時又到 22 GB，其中 18 GB 是壓縮區，約每小時 1 GB），把 Mac 擠到 swap 快滿、Orca 一度沒回應。用 `top -l 1 -pid $(pgrep -f "qemu.*Medium_Phone") -stats mem` 看（`ps` 的 RSS 不含壓縮區，會看低）；超過 8 GB 就持共用裝置鎖冷開機：`adb -s emulator-5554 emu kill`，等 qemu 結束，再 `emulator -avd <AVD> -no-snapshot-load`，等 `sys.boot_completed` 是 1 才放鎖。協調者每張票開工前查一次。
- **macOS**：macOS 27 不讓第三方經 MediaRemote 讀 Now Playing。媒體控制改用輔助使用 API 讀選單列的「正在播放」面板（標題、按鈕、進度條，也能按按鈕與 seek），再對照 `mediaremoted` 的系統 log（brief 事實 M9）；腳本是 `scripts/experiments/macos-now-playing/` 的 `np-panel.sh`、`mediakey.sh`（模擬媒體鍵），要「輔助使用」權限；它們會送 Escape、按面板、送媒體鍵，影響最前面或最近出過聲的 App，所以自己拿共用裝置鎖（同 `tool/winpc/` 的腳本）。App 沒出過聲時不是 Now Playing App，這時送媒體鍵會叫起「音樂」App（事實 M10），先播再測。zsh 的 `log` 是內建指令，讀系統 log 要寫 `/usr/bin/log`。Flutter 的語意樹不經 macOS AX 暴露，要用截圖加座標。
- **iOS 模擬器**：沒有可截圖的鎖定畫面與控制中心，Now Playing 只能讀系統 log。
- **Orca 的模擬器面板會關掉 iOS 模擬器**（2026-11-15，Orca 1.4.258，票 05c）：同一個 worktree 的面板從一台 iOS 模擬器換到另一台（`orca emulator attach <另一台>` 或在面板裡換），Orca 先 `xcrun simctl shutdown` 前一台，除非別的 worktree 的面板也接著它（Android 不會）。票 05 完整閘門的 iOS 步驟報 `No running ios simulator/emulator found` 就是這樣：面板從 iPhone 換到 iPad 截圖，iPhone 被關掉，之後 iPad 也關了；票 04 那次關機前也是面板的串流行程先結束，像同一個原因，但沒查到它換過裝置。repro：持鎖 attach iPhone、attach iPad、`xcrun simctl shutdown <iPad>`，`xcrun simctl list devices booted` 變成空的。`orca emulator kill --device <udid>` 只停串流、清掉面板的登記，不關機（2026-11-15 實測；上一版文件寫「不要用」，沒記原因）。照 Orca 的程式碼（`app.asar` 的 `stopActiveForSwitch`、`destroyAllSessions`，沒實測）：`orca emulator shutdown` 與 Orca 結束時也會關掉面板接過的模擬器。查是誰、什麼時候關的：模擬器自己的 log（`xcrun simctl spawn <udid> log show`，重開之後還留著）會記 `System shutdown initiated by kernel - launchd got a SIGTERM`，宿主的 unified log（`/usr/bin/log show`，zsh 的 `log` 是內建指令）在同一秒看得到 `simctl` 與 Orca 的串流行程，但看不到父行程。閘門沒有開著的 iPhone 時會自己開一台（〈iOS 模擬器〉的「閘門」）；手動實跑時，面板換過裝置後先 `xcrun simctl list devices booted` 看 iPhone 還在不在。
- **無害的建置雜訊**：`media_kit_libs_windows_audio` 的 CMake `CMP0175` 警告、`flutter_inappwebview_windows` 在 cp950 下的 C4819、`resolve_symlinks.ps1` 的 `Get-Item` 錯誤。

## 開發環境與閘門

- `dart run tool/check.dart --quick`（在 `app/` 裡跑）：產生 i18n、codegen（build_runner）、format、analyze、單元測試、schema 快照檢查（`docs/ARCHITECTURE.md`〈測試策略〉）、文件閘門（`python3 scripts/docs_check.py` 與 `scripts/tests/`，在 repo 根目錄跑，要 Python 3；規則寫在腳本開頭）；`.githooks/pre-commit` 在每次 commit 先跑密鑰掃描（下面那一條），之後 commit 改到 `app/` 時由 `.githooks/pre-commit` 執行；沒改到 `app/`、但改到 `scripts/` 的檢查腳本或它們的測試時，hook 跑 `python3 scripts/docs_check.py` 與 `python3 -m unittest discover -s scripts/tests`；只改到 `docs/`、`AGENTS.md` 或 `CHANGELOG.md` 時只跑 `python3 scripts/docs_check.py`。
- `dart run tool/check.dart`（完整版）：quick 之後先掃密鑰（`secret scan (gitleaks)`，下面那一條）與新版依賴漏洞（`dependency audit (osv-scanner)`，下面那一條），再依序做 macOS、iOS 模擬器、Android 模擬器、Windows（SSH 同步工作樹到 `winpc`、以排程工作執行，不靠 push）的建置，再跑 macOS 的原生測試（`native tests macos`）與四平台的 `integration_test`（指令見〈平台〉各平台的「閘門」），最後檢查插件打包產物是否最新（`plugin bundles (esbuild)`：在 `app/plugins/` 跑 `npm ci` 與 `npm run build -- --outdir <暫存目錄>`，含型別檢查，再和提交的各插件 `dist/` 逐位元組比對）。前面的步驟失敗也照跑完，最後列出每一步的結果；步驟名稱帶平台，失敗時印成 `FAIL build ios`、`FAIL integration_test windows: integration_test/<檔>`，退出碼非零。前置條件：在 Mac 上跑（iOS 建置要 Xcode），Android 模擬器先開好，`winpc` 的桌面有人登入；iOS 至少要有一台可用的 iPhone 模擬器，沒開著時閘門會開最近用過的那台（〈iOS 模擬器〉）。什麼時候要跑到哪些平台見 `docs/WORKFLOW.md`〈機器擋什麼〉。
- `dart run tool/check.dart --skip-windows`：完整版，但不碰 `winpc`：Windows 的同步、建置與 `integration_test` 不跑，結果列成 `SKIP <步驟> (<原因>)`、不算失敗，其他步驟都綠就退出碼 0。2026-11-18 起 `winpc` 常藍屏（決定 0091），擁有者說它恢復前，每張票合併前都用這個旗標跑完整版；沒跑的 Windows 實跑在票的 Comments 記一行 `Windows 跳過：…`，等恢復後由 M1 驗收票一次補。
- `dart run tool/perf.dart`（在 `app/` 裡跑，macOS）：性能檢查，什麼時候要跑與門檻在 `docs/WORKFLOW.md`〈機器擋什麼〉。自己建置 profile 版、拿 Mac 上三台的鎖（量的時候別的裝置不能有人用），開著別的 FMP Dev 時不量；退出碼 0 全過、1 有一項不過、2 這次不算。`--only home,player` 只量一部分，其他選項在腳本開頭。
- **密鑰、本機路徑與使用者名稱掃描**（gitleaks，預設規則加 `.gitleaks.toml`，再由 `scripts/gitleaks_config.sh` 在執行時接上這台電腦的使用者名稱）：
  - 每次 commit（含只改舊版的）：`.githooks/pre-commit` 把設定（`.gitleaks.toml` 加使用者名稱，`scripts/gitleaks_config.sh`）寫到 repo 外的暫存檔（結束時刪掉），跑 `gitleaks git --config=<暫存檔> --pre-commit --staged --redact --no-banner --log-level=warn --report-format=template --report-template=.gitleaks-report.tmpl --report-path=- .`，只看 staged 的改動。
  - 完整閘門：把追蹤中加上沒被忽略的檔照原路徑複製到暫存目錄，在那裡跑 `gitleaks dir`（同樣的設定與輸出參數；`app/tool/src/secret_scan_gate.dart`）。建置產物與被忽略的本機檔不掃。
  - 找不到 gitleaks 時兩邊都失敗並印安裝指令（`brew install gitleaks`）。
  - 本機資訊：`local-home-path`、`local-home-path-windows` 認 macOS、Linux、Windows（含 Git Bash、WSL）的家目錄路徑，`local-user-name` 認單獨出現的使用者名稱。命中就改成代稱；`<name>`、`$USER`、`%USERNAME%`、`...` 這類示範寫法放行。`.svg`、圖片、`go.sum`、`package-lock.json` 不掃，截圖要人看。
  - 命中時只印規則、檔案、行號（樣板 `.gitleaks-report.tmpl`）。不要加 `--verbose`：它印的前後文只遮當筆命中的值，同一行的其他憑證會露出片段。真的密鑰就拿掉；誤報在 `.gitleaks.toml` 加一條「指定規則、路徑、值的樣式三者都符合」的排除，寫一句理由。
  - 預設規則抓不到三個音源的登入憑證，`.gitleaks.toml` 的自訂規則補上：`SESSDATA`、`bili_jct`、`MUSIC_U`、`__csrf`（`csrf`）、`upsig`、Google 的 `ya29.` token。認 Cookie 標頭、JSON、程式裡的常數（含 TypeScript 型別註記、帶後綴的名稱如 `csrfToken`、`csrf_token`、三引號）與 Tab 分隔的匯出；值要像真的（長度與字元樣式）才算，測試裡的短假值（`SESSDATA=token`）與 `***` 放行。
  - 已知抓不到：`name` 與 `value` 不相鄰或順序顛倒的 cookie 匯出、位置參數建構子（`Cookie('SESSDATA', …)`）、把值拆成兩段的字串。
  - 看不到的二進位檔：git 判定為二進位的檔，commit 時的差異沒有內容，只有完整閘門掃得到；認得出類型的（圖片、`.bin`、SQLite、zip 這類）完整閘門也不掃。
  - 不掃的：commit 訊息；不跑 pre-commit 的提交（`git merge` 自動產生的合併、rebase、`--no-verify`）由完整閘門掃到的只有還留在工作樹裡的內容。
- **依賴漏洞掃描**（osv-scanner，`app/osv-scanner.toml`）：
  - 完整閘門的 `dependency audit (osv-scanner)` 在 `app/` 跑 `osv-scanner scan source --config osv-scanner.toml --lockfile pubspec.lock --lockfile plugins/package-lock.json`（要連網，不放 `--quick`；`app/tool/src/dependency_audit_gate.dart`）。
  - 找不到 osv-scanner 時失敗並印出安裝指令（`brew install osv-scanner`）；任一 lockfile 不存在也直接失敗。
  - 有已知漏洞時優先升級套件；暫時無法升級才在 `app/osv-scanner.toml` 加一條 `[[IgnoredVulns]]`，每條須附 `id`、`effectiveUntil`（到期日 `YYYY-MM-DD`）與 `reason`（由 `app/test/tool/dependency_audit_gate_test.dart` 守著）。
- **共用裝置鎖**：完整版在 Mac 上的建置之後，一台裝置一段：`lock <裝置>`、那台的步驟、`unlock <裝置>`，依序是 `macos`、`ios`、`android`、`android alone`、`winpc`。只在那一段拿那一把，跑完或失敗都放；沒拿到時那一段判失敗、不執行。`android alone` 只有 `playback_acceptance_test`，Mac 上三把都拿：旁邊有別的測試時它會超時（票 083）。`--skip-windows` 時 `winpc` 那段列成 SKIP。
  - 要好幾台時一次寫在同一個包裝指令裡，程式會照固定順序拿（macOS、iOS、Android、`winpc`），才不會兩個 worktree 互等。已經拿著後面的、再要前面的會直接報錯。
  - 位置：`git rev-parse --path-format=absolute --git-common-dir` 底下（所有 worktree 共用的 `.git`）的 `fmp-macos.lock`、`fmp-ios.lock`、`fmp-android.lock`、`fmp-winpc.lock`，持有者資訊在同目錄、檔名多 `.holder`（JSON：`worktree`、`pid`、`started`）。實作在 `app/tool/src/shared_devices.dart` 與 `device_lock.dart`。`fmp-device.lock` 是拆開之前的鎖：新程式在上面拿共享鎖，舊分支要獨占，兩邊才不會同時用裝置；所有分支都含票 083 之後拿掉（`app/tool/src/old_branch_lock.dart` 檔頭）。
  - 包裝指令：`dart run tool/device_lock.dart [--repo <目錄>] [--macos] [--ios] [--android] [--winpc] -- <指令> [參數…]`（在 `app/` 裡跑，照 util-linux `flock(1)` 包住一個指令的慣例）拿目前目錄所在 repo 寫明的那幾把鎖（都不寫是 Mac 上的三把）、執行指令、指令結束就放鎖，退出碼是指令的退出碼（被訊號結束時是 128 + 訊號編號）；收到 SIGINT、SIGTERM、SIGHUP 時轉給指令。訊息印到 stderr。`--held` 只回答這個 worktree 是否持有指定的每一把鎖（都有是 0，否則 1）。
  - 腳本自己守：`tool/winpc/` 的每支 `*.sh` 一開頭 source `lock_guard.sh`，沒持 `winpc` 那把鎖就經包裝指令重新執行自己（先拿鎖、必要時等）。`test/tool/device_lock_cli_test.dart` 檢查每支都在碰 `ssh`／`scp` 之前 source 它，新加的腳本也一樣。
  - 可重入：鎖以 worktree 為單位。`.holder` 記的 `worktree` 是自己這個 worktree、而且鎖確實被佔著時，包裝指令與 `tool/winpc/` 的腳本直接執行（完整閘門呼叫的 `sync.sh`、包裝指令裡再包一次、互動時背景持鎖之後下的指令）。持有者死掉後 `.holder` 會留著，但鎖已放掉，不算。完整閘門自己拿鎖時不看這條，背景持鎖要先放掉。
  - adb：包裝指令、實跑與完整閘門要用 Android 時先跑 `adb start-server`。它們開的指令都帶 `ADB_MDNS=0`（〈平台〉〈adb server 自己當掉〉），以及 `CARGO_PROFILE_DEV_DEBUG=0`、`CARGO_INCREMENTAL=0`：Android 的 debug 版不留 Rust 的除錯資訊，`build/fjs` 約 4.8 GB（以前約 13 GB），代價是 Rust 那層閃退時堆疊沒有檔名與行號。
  - 行為：鎖是 OS 的檔案鎖（事實 K16）。別人持有時印出 `Waiting for the shared-device lock …, held by worktree <路徑>, pid <pid>, since <開始時間>` 然後等，沒有逾時。持有的閘門結束、當掉或被 `kill -9` 時，OS 自動放掉鎖，鎖本身不必清理（還在跑的子行程與 `winpc` 排程工作見下一條）。
  - 手動解除：只在持有者卡住時需要（下面以 macOS 那把為例，其他的換檔名）。看 `fmp-macos.lock.holder` 的 `pid`，`ps -o pid,pgid,command -p <pid>` 確認是 `dart run tool/check.dart` 或 `tool/device_lock.dart`，先 `ps -o pid,command -g <pgid>` 看群組裡只有這個閘門與它開的行程（從沒有 job control 的 shell 啟動時，群組可能包含那個 shell），再用 `kill -- -<pgid>` 停掉整個群組（只停閘門本身時，它開的 `flutter test`、`run_task.sh` 會繼續用裝置），鎖隨之放掉。再確認 `winpc` 上沒有還在跑的排程工作（`ssh winpc 'schtasks /Query /TN fmpbuild'`、`fmptest`），有的話等它結束：排程工作不會跟著 Mac 上的行程結束，下一個閘門同步時會刪掉它正在用的 `C:\fmp-wt\app`。閘門在終端機按 Ctrl-C 時同理。不要刪 `fmp-macos.lock`（每一把都一樣）：持有者還活著時刪掉，下一個閘門會鎖到新建的同名檔，兩邊同時碰裝置。也不要刪 `fmp-macos.lock.holder`：持有者還活著時刪掉，它自己開的 `sync.sh` 等腳本認不出鎖在自己這邊，會一直等它。持有者死掉後 `.holder` 可能留著，內容是上一個持有者，不影響拿鎖。
- 插件：原始碼在 `app/plugins/<id>/src/`。改了之後在 `app/plugins/` 跑 `npm ci`（第一次）與 `npm run build`（`tsc --noEmit` 加 esbuild），把 `dist/plugin.js` 一起提交；新插件目錄另外要列進 `pubspec.yaml` 的 `assets`（`test/plugins/plugin_assets_test.dart` 守著）。宿主 API 的型別在 `app/plugins/host.d.ts`，和 Dart 端（`lib/plugins/src/`）一起改。npm 11 預設不跑 esbuild 的 postinstall，不影響建置（平台二進位由 optional dependency 裝好）。
- GitHub Actions：新版平常不跑。`app-release.yml` 還沒建（M5）：預定由 `app-v*` tag 觸發，跑完整閘門後發佈。舊版的 `ci.yml` 只由人手動啟動（`gh workflow run ci.yml`，決定 0146），推送不會觸發它。
- 環境：Flutter 3.47.5（Mac 與 `winpc`）、Xcode 27.2、iPhone 18 Pro 模擬器（iOS 27.0 runtime，2026-11-15）、Android 模擬器 `Medium_Phone_API_37.0`、Node（開發插件與完整閘門用；2026-11-12 本機 26.12.0、npm 11.20.0，esbuild 0.28 要 Node ≥ 18）、rustup（Rust ≥ 1.95，fjs 在 Android 與 Windows 從原始碼編；`winpc` 的 default host 要是 msvc）、gitleaks 8.30.1（`brew install gitleaks`；commit 與完整閘門都要）、osv-scanner 2.7.1（`brew install osv-scanner`；完整閘門要）、Python 3。

## 閘門

成熟專案都有的幾道檢查各對到哪個指令；怎麼跑、跑在哪裡見〈開發環境與閘門〉。

| 閘門 | 指令或設定檔 | 擋什麼 |
| --- | --- | --- |
| 格式 | `dart format --output=none --set-exit-if-changed`（`tool/check.dart --quick`，只查手寫的 Dart 檔） | 排版不一致造成的無謂 diff |
| Lint | `flutter analyze`（`--quick`；規則在 `app/analysis_options.yaml`） | 常見的錯誤寫法、沒人用的程式碼 |
| 型別 | `flutter analyze`（Dart 的型別錯誤由 analyzer 報）；插件的 TypeScript 由完整版的 `plugin bundles (esbuild)` 跑 `tsc --noEmit` | 型別對不上 |
| 單元測試 | `flutter test`（`--quick`） | 行為退化 |
| 端到端冒煙 | `integration_test/` 的每個 `*_test.dart`，四平台各跑一次（`dart run tool/check.dart` 完整版） | 各模組都過、接起來卻跑不動 |
| 原生測試 | macOS 的 `macos/RunnerTests`（XCTest；`dart run tool/check.dart` 完整版的 `native tests macos`） | Dart 看不到的原生行為退化，例如紅綠燈跑回原位、快速縮放視窗閃退（事實 M17） |
| 密鑰與本機路徑掃描 | `gitleaks`（`.gitleaks.toml`；每次 commit 由 `.githooks/pre-commit` 掃 staged，完整版的 `secret scan (gitleaks)` 掃工作樹） | token、密碼、本機路徑、使用者名稱被 commit 進公開 repo |
| 依賴漏洞 | `osv-scanner`（`app/osv-scanner.toml`；完整版的 `dependency audit (osv-scanner)` 掃 `app/pubspec.lock` 與 `app/plugins/package-lock.json`） | 用到有已知漏洞的套件 |
| 依賴更新 | `.github/dependabot.yml`（`/app` 的 `pub` 與 `/app/plugins` 的 `npm`，每週一次；0.x 直接依賴不併進 minor-and-patch，由 `app/test/tool/dependabot_config_test.dart` 守著） | 依賴長期沒更新 |

## Commit message

Conventional Commits：`<type>(<scope>): <subject>`，英文祈使句、小寫開頭、無句號，標題不超過 72 字元。type 是 feat、fix、docs、style、refactor、perf、test、build、ci、chore、revert。`.githooks/commit-msg` 跑 `scripts/check_commit_msg.py` 擋不合格的；照收的例外：git 預設的合併與 revert 訊息，以及合併票用的 `merge: ticket NNN <slug>`（正在合併時的訊息一律放行）。舊版的緊急修正也照這個格式。
