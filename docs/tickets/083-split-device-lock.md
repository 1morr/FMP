---
status: done
reviewed: 91c2fe97
phase: 5
feature: 開發閘門
---
# Mac、iPhone 模擬器、Android 模擬器可以同時測

現在：一張票跑完整檢查會把三種裝置一起鎖住約一小時，其他票只能排隊。
做完：各鎖各的，一張票在跑 Android 時，另一張可以跑 Mac。

## Request
> 好，都照建議

（2026-12-30。同意回顧提出的四個改進：`docs/retros/2026-12-30-repeated-send-backs.md`。）

## Done when
- 一個 worktree 在跑 Android 的測試時，另一個能同時跑 macOS 的，兩邊都過。
- 兩個 worktree 都要同一種裝置時，後到的等，並印出誰拿著、從何時開始。
- 拿著鎖的程式當掉或被強制結束，鎖自動放開。
- 完整檢查做完一種裝置就放開那一把，不用等全部做完。
- 還沒更新的舊分支同時在跑時，不會兩邊一起動同一台裝置。

## Approach
1. 共用裝置鎖由一把 Mac 鎖拆成 macOS、iOS、Android 三把，沿用現在的 OS 檔案鎖；`winpc` 那把不變。
2. 完整檢查改成一種裝置一段，只在那一段拿那一把。Android 上的 `playback_acceptance_test` 旁邊有別的測試時會超時，另外一段三把都拿。
3. 需要多把時固定先後，避免互等。

## References
- `docs/development.md`〈開發環境與閘門〉的共用裝置鎖；`app/tool/src/device_lock.dart`。

## Notes
- 量效能（`tool/perf.dart`）與計時的測試怕別的工作搶 CPU：要能要求獨占，或先量過同時跑會不會讓它們時過時不過。證據要有同時跑的次數與結果。
- 建置仍然一次一個；記憶體與磁碟的限制不放寬。
- 過渡期的舊分支只認得 `fmp-device.lock`，做法要先想好再動手。

## Review
- 核准 `57d4942e`（claude-opus-5-6，沒參與實作）；之後補的一條測試、併 main 的衝突與完整閘門的紀錄再看過，核准 `91c2fe97`。

## Evidence
- 驗收逐條、同時跑的次數與結果：[`docs/evidence/083/README.md`](../evidence/083/README.md)。
- 完整閘門（`--skip-windows`）在 `dc877c6a`：macOS、iOS、Android 各 11 個整合測試全過，54 分鐘，`gate.txt`。Windows 沒驗。
