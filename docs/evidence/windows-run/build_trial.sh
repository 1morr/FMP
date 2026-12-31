#!/bin/bash
# 重建 Windows 試用版：debug 與 release 各建一次（共約 33 分鐘），再把 release 複製到 C:\fmp-trial。
# 覆蓋前先問擁有者有沒有開著試用版。在 app/ 裡跑：
#   dart run tool/device_lock.dart --winpc -- bash ../docs/evidence/windows-run/build_trial.sh
built() { ssh winpc 'cmd /c findstr /b /c:"exit build=0" C:\fmp-wt\build.log' > /dev/null; }
tool/winpc/sync.sh || exit 1
for mode in debug release; do
  tool/winpc/run_task.sh fmpbuild C:/fmp-wt/build.ps1 -Mode "$mode" > /dev/null 2>&1
  built || { echo "$mode build failed; see C:\\fmp-wt\\build.log"; exit 1; }
done
ssh winpc 'powershell -NoProfile -Command "robocopy C:\fmp-wt\app\build\windows\x64\runner\Release C:\fmp-trial /E /NFL /NDL /NJH | Select-Object -Last 8"'
