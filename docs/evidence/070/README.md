# 票 070 的證據

2026-12-27。畫面是假資料與畫出來的封面，不聯網、不出聲；手勢由 `tab_lab.dart` 直接送進 Flutter，不動游標。改之前是 `581457fa`，最後的程式是 `2e0d43f7`；在別的 commit 上量的寫在表裡。審查（`da4bfcba`）之後改了三件事，見〈審查之後〉。

| 驗收例子 | 怎麼驗 | 結果 |
| --- | --- | --- |
| 按住往旁邊拖：浮起、跟手、拉長、折射 | 逐格圖：`iphone-frames.jpg`、`macos-frames.jpg`（視窗 390×580，螢幕放不下 844 高）、`android-frames.jpg`（`76a87931`，折射與跟手都是修正前的）；都是按住 250 毫秒、700 毫秒拖到第三項。慢拖 2.8 秒是 `iphone-slow.jpg` | 過。中間的字不糊；邊緣的字稍微錯位，不碎。交接時約 50 毫秒看得到兩圈很近的細框 |
| 放開才換頁、只換一次 | `iphone-app.jpg`；Android 用 `adb shell input swipe`（`android-system-gestures.jpg` 第 1 格）；次數由 `phone_tab_bar_test` 數 | 過 |
| 拖出兩端；被系統收走 | `ends-and-cancel.jpg`：拖過右端、拖回首頁還沒放、放開、拖到設定後被收走（畫面留在首頁）；測試拖動與按住各一條 | 過 |
| 點一下照舊；點已選的不重新載入 | `phone_tab_bar_test`、`app_shell_test`；`AppShell._select` 沒有改 | 過。點下去那一下的高度放大從 1.18 改成 1.14：原本會超出導覽、上下緣被裁平 |
| 沒在按時和現在一樣、不多花 GPU | Android 上改前改後同一個畫面，導覽那一塊逐像素相減；玻璃膠囊不在畫面裡由測試守著 | 差 0 |
| 對比 | `contrast.txt`、`white-black.jpg`（左靜止、右拿起；由上到下深色白底、深色黑底、淺色白底、淺色黑底）；iPhone | 最低 5.8 |
| 輕量、關閉 | `glass-setting.jpg`（左深右淺；完整、輕量、關閉），測試 | 過，不折射 |
| 減少動態效果 | `reduced-motion.jpg`：iPhone，試驗入口打開「減少動態效果」（`/bench?r=1`），停在 1、1.35、1.5 項；系統設定打開的實跑在 Android（`android-system-gestures.jpg` 第 5、6 格，折射是修正前的）；測試三級各一條 | 過 |
| 鍵盤與螢幕閱讀器 | `phone_tab_bar_test` 的 Tab、Enter 與語意各一條。沒有開真的 VoiceOver、TalkBack | 過 |
| 不搶系統手勢 | Android：左緣返回、從底部上滑回主畫面、從導覽往上滑（`android-system-gestures.jpg` 第 2 到 4 格）。iPhone 的系統手勢沒有試 | 過 |
| 擁有者試過手感 | 留給擁有者 | 還沒 |

## 幀時間

同一段來回換頁，單位 ms。iPhone 模擬器是 debug 版（模擬器跑不了 profile），8 次；Android 是 profile 版，6 次。

| 裝置 | 動作 | 幀數 | build p50／p99 | raster p50／p99 | raster 超過 16.7 |
| --- | --- | --- | --- | --- | --- |
| iPhone | 改前，點 | 259 | 1.7／15.7 | 2.2／3.2 | 0 |
| iPhone | 改後，點 | 263 | 1.9／13.0 | 2.2／3.1 | 0 |
| iPhone | 改後，拖 | 472 | 1.4／6.6 | 3.1／5.2 | 0 |
| Android | 改前，點 | 36 | 0.9／1.9 | 156／407 | 33 |
| Android | 改後，點 | 38 | 0.8／1.8 | 153／172 | 36 |
| Android | 改後，拖 | 57 | 0.5／1.4 | 187／212 | 57 |

iPhone 的 build 超過 16.7 的：改前點 3、改後點 1、拖 0。Android 模擬器用 CPU 畫圖（`docs/development.md`），改之前每一格就要約 155，幾乎每格都超時；拖動時每格再多約兩成。真的 Android 手機沒有量。iPhone 的改後在 `2e0d43f7` 上量；Android 的是 `76a87931`，那時拖動途中膠囊還不會跟著手指，沒有重量。

## 審查之後

**邊緣的字碎掉。** 套件的位移在膠囊最外緣的斜率約是 70 ÷ `refractionWidth`，和 `bend` 幾乎無關；超過 1，取樣座標就倒折，字被折成碎片。原本 10／22 在邊緣約 3 px 倒折；把寬度縮到 12–18 折得更陡，加模糊只是糊掉，中間的字也跟著糊。寬度 110 全程不倒折。另一頭，位移太大時膠囊中線兩側對不上，圖示的橫線會變兩條。

`lens-iphone.jpg`、`lens-macos.jpg`：六組停在 0.5、1.35、1.5 項（`b` 是位移、`w` 是寬度、`bl` 是模糊；邊光都是最後的，所以第一組比審查時的淡一點）。

| 位移／寬度／模糊 | 交界的字 | 中間的字 |
| --- | --- | --- |
| 10／22／0（審查時） | 碎 | 清楚 |
| 7／14／0.5 | 碎，糊掉一些 | 糊 |
| 6／18／0.4 | 碎，糊掉一些 | 糊 |
| 5／120／0 | 不倒折，小字有毛刺 | 圖示橫線隱約兩條 |
| 4／110／0，備選 | 不倒折，小字有一點毛刺 | 清楚 |
| **2／110／0，預設** | 幾乎完整，只是錯開一點 | 清楚；膠囊裡看得到一圈導覽外框的細線 |

邊光改成固定的淡白色、薄一點，不再把折過的白字提亮。

**膠囊不跟手。** 重拍慢拖時發現：手指每一格都在動時，彈簧每次移動都重新開始，膠囊停在原地，等手指停下才追上（審查與之前的測試都是停下才看）。改成彈簧只開始一次、途中只改目標。測試「the glass keeps up while the finger keeps moving」先紅後綠；`iphone-slow.jpg` 是修好後的慢拖。

**減少動態效果時，拖動中進搜尋。** 舊的導覽還在淡出時放開，不再換頁。測試「letting go of a dragged tab after search opened does not leave search」先紅後綠。

靜止的畫面：iPhone 上深淺色、完整與輕量、白灰黑底共 12 張，和審查時逐像素相同。

## 重跑

在 `app/`：`flutter build <平台> -t ../docs/evidence/070/tab_lab.dart`，持共用裝置鎖開 App，再用 curl 打 `127.0.0.1:47991`（Android 先 `adb forward`）：

- `/bench?c=cover|ffffff|000000&m=dark|light&t=refract|standard|minimal&r=1`（`r=1` 是減少動態效果）：真的 dock 墊在封面或單色上。
- `/demo`：真的外殼放進假資料（開 App 後打一次；`/bench` 之後要重開 App）。
- `/drag?from=0&to=2&ms=700&hold=250&rest=0&end=up|cancel|none`、`/release?at=2`、`/tap?tab=1`、`/perf?kind=tap|drag&n=8`。
