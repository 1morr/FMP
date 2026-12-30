#!/bin/bash
# 票 083：兩個 worktree 同時測，一個跑 Android、一個跑 macOS，跑幾輪計時測試。
#   docs/evidence/083/together.sh <跑 macOS 的 worktree> <輪數> <結果.jsonl（絕對路徑）>
# 在跑 Android 的 worktree 根目錄執行。每輪兩邊同時開始，都跑完才下一輪；Android 的檔
# 換個順序，重的才會疊在一起。
set -u
other=$1 rounds=$2 out=$3
script=$PWD/docs/evidence/083/timing.py
source "$PWD/docs/evidence/083/emulator.sh"
for round in $(seq "$rounds"); do
  boot || exit 1
  echo "== round $round, free disk $(df -m . | tail -1 | awk '{print $4}') MB"
  python3 -I "$script" android together 1 "$out" playback_acceptance_test preload_test stream_duration_test &
  (cd "$other" && python3 -I "$script" macos together 1 "$out") &
  wait
done
