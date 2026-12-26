# 票 070 的證據

2026-12-27。畫面是假資料與畫出來的封面，不聯網、不出聲；手勢由 `tab_lab.dart` 直接送進 Flutter，不動游標。改之前是 `581457fa`，最後的程式是 `d2b7b148`；在別的 commit 上量的寫在表裡。

| 驗收例子 | 怎麼驗 | 結果 |
| --- | --- | --- |
| 按住往旁邊拖：浮起、跟手、拉長、折射 | 逐格圖：`iphone-frames.jpg`、`macos-frames.jpg`（視窗 390×580，螢幕放不下 844 高）、`android-frames.jpg`（`76a87931`）；都是按住 250 毫秒、700 毫秒拖到第三項 | 過。中間的字不糊；邊緣的字被折彎。交接時約 50 毫秒看得到兩圈很近的細框 |
| 放開才換頁、只換一次 | `iphone-app.jpg`；Android 用 `adb shell input swipe`（`android-system-gestures.jpg` 第 1 格）；次數由 `phone_tab_bar_test` 數 | 過 |
| 拖出兩端；被系統收走 | `ends-and-cancel.jpg`：拖過右端、拖回首頁還沒放、放開、拖到設定後被收走（畫面留在首頁）；測試拖動與按住各一條 | 過 |
| 點一下照舊；點已選的不重新載入 | `phone_tab_bar_test`、`app_shell_test`；`AppShell._select` 沒有改 | 過。點下去那一下的高度放大從 1.18 改成 1.14：原本會超出導覽、上下緣被裁平 |
| 沒在按時和現在一樣、不多花 GPU | Android 上改前改後同一個畫面，導覽那一塊逐像素相減；玻璃膠囊不在畫面裡由測試守著 | 差 0 |
| 對比 | `contrast.txt`、`white-black.jpg`（左靜止、右拿起；由上到下深色白底、深色黑底、淺色白底、淺色黑底）；iPhone，`76a87931` | 最低 5.8 |
| 輕量、關閉 | `glass-setting.jpg`（左深右淺；完整、輕量、關閉），測試 | 過，不折射 |
| 減少動態效果 | Android 關掉三個動畫比例：`android-system-gestures.jpg` 第 5、6 格是修正前的折射量，最後的樣子是 `reduced-motion.jpg` 上（下是平常）；測試三級各一條 | 過 |
| 鍵盤與螢幕閱讀器 | `phone_tab_bar_test` 的 Tab、Enter 與語意各一條。沒有開真的 VoiceOver、TalkBack | 過 |
| 不搶系統手勢 | Android：左緣返回、從底部上滑回主畫面、從導覽往上滑（`android-system-gestures.jpg` 第 2 到 4 格）。iPhone 的系統手勢沒有試 | 過 |
| 擁有者試過手感 | 留給擁有者 | 還沒 |

## 幀時間

同一段來回換頁，單位 ms。iPhone 模擬器是 debug 版（模擬器跑不了 profile），8 次；Android 是 profile 版，6 次。

| 裝置 | 動作 | 幀數 | build p50／p99 | raster p50／p99 | raster 超過 16.7 |
| --- | --- | --- | --- | --- | --- |
| iPhone | 改前，點 | 259 | 1.7／15.7 | 2.2／3.2 | 0 |
| iPhone | 改後，點 | 259 | 1.9／18.3 | 2.2／3.3 | 0 |
| iPhone | 改後，拖 | 576 | 1.3／6.8 | 3.1／5.6 | 0 |
| Android | 改前，點 | 36 | 0.9／1.9 | 156／407 | 33 |
| Android | 改後，點 | 38 | 0.8／1.8 | 153／172 | 36 |
| Android | 改後，拖 | 57 | 0.5／1.4 | 187／212 | 57 |

iPhone 的 build 超過 16.7 的：改前點 3、改後點 6、拖 0。Android 模擬器用 CPU 畫圖（`docs/development.md`），改之前每一格就要約 155，幾乎每格都超時；拖動時每格再多約兩成。真的 Android 手機沒有量。幀時間量的是 `76a87931`（iPhone）與 `76a87931` 的 APK（Android）。

## 重跑

在 `app/`：`flutter build <平台> -t ../docs/evidence/070/tab_lab.dart`，持共用裝置鎖開 App，再用 curl 打 `127.0.0.1:47991`（Android 先 `adb forward`）：

- `/bench?c=cover|ffffff|000000&m=dark|light&t=refract|standard|minimal`：真的 dock 墊在封面或單色上。
- `/demo`：真的外殼放進假資料（開 App 後打一次；`/bench` 之後要重開 App）。
- `/drag?from=0&to=2&ms=700&hold=250&rest=0&end=up|cancel|none`、`/release?at=2`、`/tap?tab=1`、`/perf?kind=tap|drag&n=8`。
