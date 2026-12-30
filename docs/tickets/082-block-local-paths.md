---
status: done
reviewed: 82aa7041
phase: 5
feature: 開發閘門
---
# 含本機路徑或使用者名稱的改動，commit 時就擋下

現在：本機路徑和使用者名稱靠人記得遮，票 075 的證據漏了一行，要改寫三個分支的歷史才拿掉。
做完：這種內容 commit 不進去，當場說是哪個檔哪一行。

## Request
> 好，都照建議

（2026-12-30。同意回顧提出的四個改進：`docs/retros/2026-12-30-repeated-send-backs.md`。）

## Done when
- 在文件、程式或證據裡加一行 Mac、Linux 或 Windows 的家目錄路徑，commit 被擋下，印出檔名與行號，不印出那一行的內容。
- 這台電腦的使用者名稱單獨出現也擋；`proxy` 這種剛好含有它的字不擋。
- 只改 `docs/` 或只改 `scripts/` 的 commit 一樣會檢查。
- 代稱（`<資料目錄>`、`<repo>`）與 `/Users/<name>` 這種示範寫法不擋；現在的 repo 掃一遍是綠的，每個例外都有理由。

## Approach
1. 用現有的 gitleaks 加三條規則：Mac 與 Linux、Windows 的家目錄路徑，和執行時才讀到的使用者名稱。
2. pre-commit 掃 staged 的新增內容；設定寫在 repo 外的暫存檔，用完就刪。
3. 完整檢查用同一份設定掃整個工作樹一次。

## Notes
- repo 是公開的：規則、測試與說明裡不能寫出真的使用者名稱，測試用假的名字。
- 只看新增的行；舊版凍結的檔照例外處理，不改內容。

## Evidence

- 在 `82aa7041` 上驗：假的 Mac、Linux、Windows 路徑與使用者名稱真的 commit 都被擋，只印檔名與行號；代稱與示範寫法放行；整棵樹 0 個命中。輸出在 [`docs/evidence/082/commands.md`](../evidence/082/commands.md)。
- 沒驗的：Windows 的 Git Bash 上沒有實際跑過這個 hook。

## Review

- 第一輪打回 `7cecd731`：路徑接在字面的 `\n` 或色碼後面時漏掉；設定檔寫壞時，錯誤訊息會印出使用者名稱。
- 第二輪核准 `82aa7041`：兩個都修好；最近 200 個 commit 新增的行沒有誤擋，原本擋得住的密鑰照樣擋。沒擋到的少見寫法記在 [`docs/ISSUES.md`](../ISSUES.md) 第 51 條。
