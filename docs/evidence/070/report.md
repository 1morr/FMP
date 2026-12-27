# 票 070 回報

## 1. 做完了沒有

除了「擁有者試過手感」都做完，等擁有者試。不放心的兩處：

- Android 模擬器用 CPU 畫圖，改之前點一下就幾乎每格超時（約 155 ms），拖動時每格約 187 ms，多兩成。iPhone 模擬器沒有超時的格。真的 Android 手機沒量，「沒有更多掉格」在 Android 上證明不了。
- 沒跑合併前的平台閘門（macOS 加一個手機平台）；每次 commit 的快速閘門都過。

## 2. 分支

`1morr/t070-drag-tab-bar`，程式最後一個 commit 是 `2e0d43f7`，之後只有證據與這份回報。審查之後改了什麼在 `README.md`〈審查之後〉。

## 3. 驗收例子

逐條在 `README.md` 的表，含怎麼跑、看到什麼、圖在哪。

## 4. 自己定的

- 沒有點名的 skill。
- 新檔：`app/lib/ui/shell/phone_tab_bar.dart`（`PhoneTabBar`，從 `phone_dock.dart` 搬出來；內含手勢辨識器）、`app/lib/app/glass/glass_pill.dart`（`GlassPill`，包 `LiquidGlassMotionPill`）。`ARCHITECTURE.md` 有列檔案的話要補。
- 點一下維持平的膠囊滑過去，不變成玻璃；iOS 26 點一下也會浮起來。擁有者想要的話再加。
- 按住 160 毫秒或水平移過門檻才算拖；先往上下移就放棄。按在別項上，膠囊先滑過去再跟著走。
- 拿著時亮起來的是放開會落的那一項，頁面不變。
- 平的膠囊按下時的高度放大從 1.18 收成 1.14，不再被導覽裁平。

### 手感參數

`phone_tab_bar.dart` 的 `TabPillFeel`：

| 名字 | 現在 | 管什麼 |
| --- | --- | --- |
| `hold` | 160 ms | 按多久才拿起；短是更快浮起，長是更不容易誤觸 |
| `grow` | 寬 +16、高 +14 | 拿起時放大多少 |
| `lens` | `clearLens`：位移 2、寬 110 | 邊緣折射多少。想彎得明顯一點，這一行改成 `strongLens`（位移 4、寬 110）；自己調的界線寫在那裡的註解 |
| `maxStretch` | 0.14 | 最多拉長幾成，同時壓扁同樣多 |
| `stretchGain` | 0.00009 | 多快的加速才拉長；大是輕輕動就拉長 |
| `follow` | 180 ms、彈 0.05 | 追手指的彈簧；短是更黏手 |
| `land` | 380 ms、彈 0.18 | 放開後滑到定位；彈大是衝過頭多一點 |
| `dropWithin` | 0.08 項 | 離落點多近就開始縮回去 |
| `appear`／`fade` | 140／260 ms | 玻璃浮現、褪掉多快 |

玻璃的樣子（邊光、白色 8%、色散 0.3、陰影、縮回的彈簧）在 `glass_pill.dart`。

## 5. 下一個人要知道的

- `GlassStage` 裡的玻璃共用同一次讀到的畫面，疊在別塊玻璃上的要包 `LiquidGlassBatch.exclude`，否則底下的字會消失。iPhone 模擬器看不出來，macOS 才看得到；真的 iPhone 沒試。
- Flutter 的水平拖動辨識器在別的手勢都放棄時會自動獲勝，被系統收走時又回報成「放開」，所以手勢自己寫。
- 文件與程式對不上：`DESIGN.md` 6.3 說深色的手機導覽整排要墊 40%，程式沒有墊。沒有墊時最低對比也有 5.8（dock 的漸層已經壓暗），我沒有動；要改哪一邊請擁有者定。
- Android 關掉動畫要三個比例都設 0，App 才讀得到「減少動態效果」。測完已還原。
- 擁有者要試：Mac 的 `app/build/macos/Build/Products/Debug/FMP Dev.app` 是正式入口的 debug 版，視窗縮到手機寬；iPhone 模擬器也裝好了。Android 模擬器上的是審查前的版本，沒有重建。
