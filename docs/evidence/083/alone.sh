#!/bin/bash
# 票 083：Android 單獨跑 playback_acceptance_test（三把鎖都拿），直到有 <次數> 次是模擬器
# 沒有中途消失的，最多試 8 次。每一次都記，消失的也留著。
#   docs/evidence/083/alone.sh <次數> <結果.jsonl（絕對路徑）>
set -u
source "$PWD/docs/evidence/083/emulator.sh"
valid=0
for _ in $(seq 8); do
  [ "$valid" -ge "$1" ] && break
  boot || continue
  python3 -I docs/evidence/083/timing.py android solo 1 "$2" playback_acceptance_test
  adb devices | grep -q '^emulator-.*device$' && valid=$((valid + 1))
done
echo "valid runs: $valid"
