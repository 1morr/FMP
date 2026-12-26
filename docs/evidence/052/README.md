# 票 052 的證據

真的外殼與頁面、假資料、不聯網，獨立的 bundle id。改前是 `c2ccb63b`，改後全部在 `eaf19dfe` 上拍與量。macOS debug 版，手機是 iPhone 18 Pro 模擬器。封面都是 `covers.py` 畫的，不是真的影片封面；樣稿那幾張的巴士封面也是畫的。

| 驗收 | 看到什麼 | 檔 |
| --- | --- | --- |
| 紫色封面不出現紫 | 深色是沉藍、淺色是淺藍；改前兩種主題都是深紫 | `before-after.jpg`、`covers.jpg` |
| 十種封面的字與按鈕看得清楚 | 曲名、作者、時間、音源、播放來源、按鈕，截圖上量的對比最低 7.4 | `covers.jpg`、`runs.txt` |
| 淺色主題淺底深字，切換時跟著換 | 手機的封面、佇列、⋮ 選單與桌面都是；開著播放頁切主題 | `phone.jpg`、`menu.jpg`、`desktop.jpg` |
| 換歌漸變，減少動態時色團不動 | 途中的畫面在兩種顏色之間；6 秒後 55 個取樣點，平常 51 個變了，減少動態 0 個 | `motion.jpg`、`runs.txt` |
| 矮視窗左欄沒有超出 | 1280×690、1280×560、720×560，曲名一行與兩行：控制鈕的底離視窗底 27 以上，例外 0；改前超出 2 px | `short.jpg`、`runs.txt` |
| 封面正方形、最大 360，曲名兩行，手機佇列列高 72、標題兩行 | 見圖；數字由 `player_page_test.dart` 的 `layout` 守著 | `phone.jpg`、`short.jpg` |
| 從播放列打開、收起 | 從膠囊的框長大、收回去；460 與 380 ms 由 `player_page_test.dart` 守著。截圖放慢 8 倍 | `motion.jpg` |
| Tab 走一圈 | 12 步，每步都有外框 | `motion.jpg` 最後一格、`runs.txt` |

和樣稿並排：`desktop.jpg`、`phone.jpg`。

## 和樣稿不同的

- 樣稿有、App 還沒有功能的不加：歌詞、音量、加入歌單、存取等級、音質。桌面右上多一顆原本就有的曲目資訊。
- 桌面沒有音量那一列，空出來的高給封面，所以同樣大小的視窗封面比樣稿大一點。
- 手機的佇列不重複列正在播放的那首（它在上面的小卡），標題列寫「接下來 9 首」；樣稿兩邊都有。
- 佇列多了拖動把手，正在播放的列前面有等化器（`DESIGN.md` 第 3 節）。
- 隨機、循環的切換鈕是和佇列頁共用的，比樣稿矮 2 左右，沒有動。

## 顏色比 `DESIGN.md` 5.2 多的兩條

- 先把相近的顏色合成一群才比多寡。不合的話，漸層的深藍會散成很多小份，輸給面積小但顏色均勻的紅。
- 底是紅的、色團是藍的時候，藍色收成灰。5.2 只寫了藍底不配紅；反過來一樣會混出紫，只降彩度不夠（測試逐個像素看，320×200 裡有 2903 個紫的）。

## apple-design 審查

評為 Good。沒有要立刻修的。

- 改了（Medium）：桌面的拖動把手原本做成滑過才出現，觸控螢幕叫不出來，改回一直看得到（`pointing-devices`）。
- 改了（Low）：桌面佇列捲到底是硬切，改成淡出（`liquid-glass.md` 清單第 6 條）。
- 沒改：進度條與佇列的列不能用 Tab 選到。←／→ 本來就能調進度，佇列頁的列可以用鍵盤選，這兩件改前就是這樣。
- 引用的是頁名；外掛版沒有附 Apple 的原文，沒有逐字核對。

## 重跑

在 `app/` 裡（先照 `docs/development.md` 跑過 `flutter pub get`、build_runner 與 slang）：

```sh
bash ../docs/evidence/052/build.sh macos
python3 ../docs/evidence/052/repro.py "build/macos/Build/Products/Debug/FMP T052.app"
bash ../docs/evidence/052/build.sh ios
dart run tool/device_lock.dart -- python3 ../docs/evidence/052/repro.py ios:<模擬器 udid> mobile
```

後面可以加情況的名字，例如 `covers`、`short,tab,menu`、`motion`，每種一分鐘以內。截圖在 `build/t052/shots`，用 `sheet.py` 拼。要有 Python 的 Pillow、Xcode 的 `swift`，終端機的「輔助使用」與「螢幕錄製」權限。視窗要露出一角，不然 macOS 不更新畫面。改前的圖是把 `lib/` 換成 `c2ccb63b` 再建，跑 `before`。
