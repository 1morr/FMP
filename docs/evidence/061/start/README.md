# 開工材料

2026-12-26 的實驗留下的，不是成品。

- `perf_main.dart`：量測用的入口，真的 App 畫面與播放器，API 用假回應。環境變數 `PERF_ONLY` 選段落、`PERF_GLASS` 選玻璃等級、`PERF_SOAK` 跑連續換歌。
- `perf.py`：開 App、給封面與音訊、讀 CPU、GPU 與記憶體。它要的 `perf-assets/`（一段 AAC 的 fragmented MP4、`seg.json` 與幾張封面）沒有放進來，用 `docs/evidence/060/start/fragmented_mp4.dart` 與 `docs/evidence/052/covers.py` 可以產生。
- `medians.py`：取中位數。
- `experiment.patch`、`paced_clock.dart`：裝飾性動畫改成每秒 12–15 格的一版，對 `14a7acca`。

## 量到的（M6、macOS 27、160 Hz、視窗 800×600，profile 版）

| 動作 | 改之前 CPU | 實驗版 CPU |
| --- | --- | --- |
| 首頁，播放中 | 40.5%（5 次中位數） | 9.8% |
| 播放頁，播放中 | 53.2% | 13.5% |
| 播放頁，暫停 | 51.5% | 9.6% |

另一輪各 3 次：首頁播放中 9.3%，播放頁播放中 15.5%（最高一次 22.3%）。現有的程式連換 325 首歌，記憶體在 430–482 MB 之間，沒有持續上漲。

視窗被完全蓋住時 macOS 停止更新畫面，CPU 會掉到 1% 以下：`fps` 是 0 的那次要作廢，不能算通過。
