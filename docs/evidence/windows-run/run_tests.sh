#!/bin/bash
# 在 Windows 測試機依序跑 tests.txt。每個檔之前都看擁有者閒置滿 15 分鐘沒有，沒有就停；
# 跑過的記在 <輸出資料夾>/done.txt，再跑一次會接著跑。會跳視窗、出聲。
# 先在同一個 app/ 建置好 debug 版（tool/winpc/sync.sh 加 build.ps1 -Mode debug）。在 app/ 裡跑：
#   dart run tool/device_lock.dart --winpc -- bash ../docs/evidence/windows-run/run_tests.sh <輸出資料夾的完整路徑>
# 結束碼：0 全部跑過（過沒過看 done.txt），4 擁有者在用，先停。
here=$(cd "$(dirname "$0")" && pwd)
out=${1:?output folder}
mkdir -p "$out" && touch "$out/done.txt" || exit 1
while read -r file kind <&3; do
  grep -q "^$file " "$out/done.txt" && continue
  python3 "$here/idle.py" > /dev/null || { echo "owner is using winpc"; exit 4; }
  name=$(basename "$file" .dart)
  case "$kind" in
    it) args="-ScratchData fmp-integration-test" ;;
    real) args="-RealRunDir C:/fmp-wt/real_run -ScratchData fmp-real-run" ;;
    fake) args="-RealRunDir C:/fmp-wt/real_run -ScratchData fmp-real-run -Fake" ;;
  esac
  [ "$kind" = it ] || ssh winpc 'powershell -NoProfile -Command "Remove-Item -Recurse -Force C:\fmp-wt\real_run -EA SilentlyContinue; exit 0"'
  perl -e 'alarm 1500; exec @ARGV' tool/winpc/run_task.sh fmptest C:/fmp-wt/test.ps1 -File "$file" $args > "$out/$name.task" 2>&1 < /dev/null
  ssh -n winpc 'type C:\fmp-wt\test.log' > "$out/$name.log"
  [ "$kind" = it ] || { mkdir -p "$out/$name"; scp -q "winpc:C:/fmp-wt/real_run/*" "$out/$name/" < /dev/null; }
  result=$(grep -a '^exit test' "$out/$name.log" | tr -d '\r')
  echo "$file ${result:-no result}" | tee -a "$out/done.txt"
done 3< "$here/tests.txt"
