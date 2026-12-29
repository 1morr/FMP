---
status: done
reviewed: 04f867f2
phase: 5
feature: 開發閘門
---
# 依賴漏洞與依賴更新

現在：新版用到的套件有漏洞或太久沒更新，沒有東西會提醒。
做完：有漏洞的套件會被完整檢查擋下，更新每週自動提出來。

（2026-12-27：票 048 併進這張。）

**漏洞**：新版用到的套件有已知漏洞時，閘門要擋下來。用 osv-scanner 一次掃 `app/pubspec.lock` 與 `app/plugins/package-lock.json`，接進 `dart run tool/check.dart` 完整版（要連網，不放 `--quick`）。現在就有的漏洞逐條看：能升級的升級，不能的寫進 osv-scanner 的忽略設定並附理由與到期日。

**更新**：`.github/dependabot.yml` 現在只管舊版的根目錄與 GitHub Actions，新版的依賴沒人提醒更新。加兩個條目：`/app`（pub）與 `/app/plugins`（npm），每週一次。分組照舊版條目已經踩過的坑：0.x 的直接依賴不併進 minor-and-patch 群組（Dependabot 把 0.9 → 0.10 當 minor，pub 當破壞性變更）。push 之後 Dependabot 會在 repo 開 PR，push 前先問擁有者。

## Request

> 當前有多少票，是否可以合併之類的

> 好，都照建議

（2026-12-27 同意 047、048 合成一張。原本兩張是舊流程開的，沒有留下用戶的原話。）

## Done when

- [x] 完整版多一步依賴漏洞掃描，涵蓋兩個 lockfile，現在的 repo 上是綠的（或每條忽略都有理由與到期日）。
- [x] 把一個套件暫時改成有已知漏洞的版本時這一步會紅，還原後綠。
- [x] 找不到 osv-scanner 時，這一步失敗並印出安裝指令。
- [x] `docs/development.md`〈閘門〉的「依賴漏洞」換成指令或設定檔，「環境」記 osv-scanner 版本。
- [x] `dependabot.yml` 有 `/app`（pub）與 `/app/plugins`（npm）兩個條目，`app/pubspec.yaml` 裡 0.x 的直接依賴都排除在 minor-and-patch 群組外。
- [x] 新條目漏了一個 0.x 的直接依賴時，有一條測試會紅（新寫的，放在 `app/test/` 或 `scripts/tests/`）。
- [x] `docs/development.md`〈閘門〉的「依賴更新」換成 `.github/dependabot.yml`。
- [x] 全部檢查綠燈（`dart run tool/check.dart` 完整版）。

## Approach

1. 完整檢查多一步 `dependency audit (osv-scanner)`：一次掃 `app/pubspec.lock` 與 `app/plugins/package-lock.json`，有已知漏洞、缺 lockfile 或找不到工具都算失敗。
2. 暫時升不上去的漏洞寫進 `app/osv-scanner.toml`，每條要有理由與到期日，過期就恢復擋下；現在一條都沒有。
3. `.github/dependabot.yml` 加 `/app`（pub）與 `/app/plugins`（npm），每週一次；0.x 的直接依賴不併進群組，由測試比對 `pubspec.yaml` 與 `package.json`。

## Notes

- 舊編號：gates 票 02、03
- 舊版的 `test/workflows/dependabot_group_static_rule_test.dart` 也讀 `dependabot.yml`；舊版的測試平常不跑（決定 0146），不必管它。
- 舊票要先讀的：spec〈共同規則〉；docs/development.md〈閘門〉〈開發環境與閘門〉

## Evidence

- 在 `62183b9b` 上驗：兩個 lockfile 共 203 個套件沒有已知漏洞；換成有漏洞的版本會紅、還原後綠；缺 osv-scanner 會失敗並印安裝指令；漏排除 0.x 依賴時測試會紅；完整檢查 42 步過、0 步失敗、9 步 Windows 跳過。輸出在 [`docs/evidence/047/`](../evidence/047/README.md)。
- 沒驗的：Windows；GitHub 收下新的 `dependabot.yml` 之後會不會照預期開 PR，要 push 後才看得到。

## Review

- 第一輪核准 `04f867f2`：沒參與實作的 session（Opus 5.6）重跑每一條驗收，並用 schema 驗過 `dependabot.yml`。兩個不擋合併的漏洞記在 [`docs/ISSUES.md`](../ISSUES.md) 第 12、13 條。
