---
status: dropped
phase: 5
feature: 開發閘門
---
# 依賴更新

2026-12-27 併進票 [047](047-dependency-audit.md)，擁有者同意。

`.github/dependabot.yml` 現在只管舊版的根目錄與 GitHub Actions，新版的依賴沒人提醒更新。加兩個條目：`/app`（pub）與 `/app/plugins`（npm），每週一次。分組照舊版條目已經踩過的坑：0.x 的直接依賴不併進 minor-and-patch 群組（Dependabot 把 0.9 → 0.10 當 minor，pub 當破壞性變更）。push 之後 Dependabot 會在 repo 開 PR，push 前照 `AGENTS.md`〈擁有者確認〉先問擁有者。

## Request

（舊流程沒有留下用戶的原話。）

## Done when

- [ ] `dependabot.yml` 有 `/app`（pub）與 `/app/plugins`（npm）兩個條目，`app/pubspec.yaml` 裡 0.x 的直接依賴都排除在 minor-and-patch 群組外。
- [ ] 新條目漏了一個 0.x 的直接依賴時，有一條測試會紅（新寫的，放在 `app/test/` 或 `scripts/tests/`）。
- [ ] `docs/development.md`〈閘門〉的「依賴更新」換成 `.github/dependabot.yml`。
- [ ] 全部檢查綠燈（`dart run tool/check.dart` 完整版）。

## Notes

- 舊編號：gates 票 03
- 舊票要先讀的：spec〈共同規則〉；docs/development.md〈閘門〉
- 舊版的 `test/workflows/dependabot_group_static_rule_test.dart` 也讀這個檔；舊版的測試平常不跑（決定 0146），不必管它。
