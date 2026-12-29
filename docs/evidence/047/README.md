# 047 依賴漏洞與依賴更新：證據

全部驗在 `62183b9b`（2026-12-29），macOS，osv-scanner 2.7.1。暫時的改動都已還原，沒有進分支歷史。

## 1. 現有的兩個 lockfile 是綠的

完整閘門裡 `dependency audit (osv-scanner)` 的輸出（`<repo>` 是 repo 根目錄）：

```text
Scanned <repo>/app/pubspec.lock file and found 155 packages
Scanned <repo>/app/plugins/package-lock.json file and found 48 packages
No issues found
```

`app/osv-scanner.toml` 目前沒有任何忽略條目。

## 2. 改成有已知漏洞的版本會紅，還原後綠

### 從完整閘門入口

把提交的 `app/plugins/package-lock.json` 裡 `esbuild` 暫時從 0.28.2 改成 0.24.2，跑 `dart run tool/check.dart --skip-windows`，掃描步驟印完、建置開始時停掉：

```text
Total 1 package affected by 1 known vulnerability (0 Critical, 0 High, 1 Medium, 0 Low, 0 Unknown) from 1 ecosystem.
| https://osv.dev/GHSA-67mh-4wv8-2f99 | 5.3  | npm | esbuild (dev) | 0.24.2 | 0.25.0 | plugins/package-lock.json |
```

這一輪在印結果總表前就停了，所以紅綠的判定看下面。

### 在副本上跑同一個步驟

兩個 lockfile 與 `osv-scanner.toml` 複製到 `app/build/` 底下，用一支暫時的腳本以真的 `ProcessShell` 呼叫 `dependencyAuditStep()`：

| 副本的狀態 | 步驟結果 | 退出碼 |
| --- | --- | --- |
| `pubspec.lock` 的 `dio` 改成 4.0.6 | `FAIL`，GHSA-9324-jv53-9cc8 | 1 |
| 還原 | `ok`，`No issues found` | 0 |
| `package-lock.json` 的 `esbuild` 改成 0.24.2 | `FAIL`，GHSA-67mh-4wv8-2f99 | 1 |
| 同上，忽略該編號，`effectiveUntil = 2027-03-31` | `ok`，`has been filtered out because: experiment` | 0 |
| 同上，`effectiveUntil = 2026-01-01`（已過期） | `FAIL`，同一個漏洞 | 1 |
| 全部還原 | `ok`，`No issues found` | 0 |

忽略那兩列也表示 `--config` 有套用到子目錄 `plugins/` 的 lockfile，到期日過了忽略就失效。

## 3. 找不到 osv-scanner 時失敗並印安裝指令

`PATH` 拿掉 osv-scanner（同目錄的其他工具用連結保留），跑 `dart run tool/check.dart --skip-windows`，前面的步驟照常跑完，到掃描步驟印出：

```text
==> dependency audit (osv-scanner)
osv-scanner not found. Install it with `brew install osv-scanner` (other platforms: https://google.github.io/osv-scanner/installation/).
```

同樣在建置開始時停掉。「回傳失敗」由 `app/test/tool/dependency_audit_gate_test.dart` 的 `without osv-scanner it fails and says how to install it` 守著。

## 4. dependabot 漏掉 0.x 直接依賴時測試會紅

暫時從 `.github/dependabot.yml` 拿掉一行，跑 `flutter test test/tool/dependabot_config_test.dart`：

| 拿掉的行 | 結果 |
| --- | --- |
| `/app` 的 `just_audio` | `Actual: Set:['just_audio']`，`+8 -1`，退出碼 1 |
| `/app/plugins` 的 `esbuild` | `Actual: Set:['esbuild']`，`+8 -1`，退出碼 1 |
| 還原 | `+9: All tests passed!`，退出碼 0 |

## 5. 完整閘門（`--skip-windows`）

`dart run tool/check.dart --skip-windows` 的結果總表：42 步 `ok`，沒有 `FAIL`，9 步 `SKIP`。

- `ok`：i18n、codegen、format、analyze、test、schema snapshot、doc gate、doc gate tests、secret scan、dependency audit、macOS／macOS 原生測試／iOS／Android 建置、裝置鎖的拿與放、native tests macos、macOS／iOS／Android 各 8 個 integration_test、plugin bundles。
- `SKIP`：`build windows` 與 Windows 的 8 個 integration_test。

未驗：Windows。
