# together.sh、alone.sh 共用：Android 模擬器沒開（或上一輪途中沒了）時，拿 Android 的鎖開
# 一台，沒有視窗、不存快照。在 worktree 根目錄 source。
boot() {
  if ! adb devices | grep -q '^emulator-.*device$'; then
    (cd app && perl -e 'alarm 14400; exec @ARGV' dart run tool/device_lock.dart --android -- bash -c '
      nohup perl -MPOSIX -e "setsid; exec @ARGV" emulator -avd Medium_Phone_API_37.0 -no-window -no-boot-anim -no-snapshot-save >build/emulator.log 2>&1 &
      echo "emulator pid $!"
      for _ in $(seq 180); do
        [ "$(adb shell getprop sys.boot_completed 2>/dev/null | tr -d "\r")" = 1 ] && exit 0
        sleep 1
      done
      echo "emulator did not boot"; exit 1') || return 1
  fi
}
