#!/bin/bash
# [Codex 2026-12-14] 对已安装且已导入测试游戏的中文模拟器执行回归。
# 先启动一台 iPhone 模拟器，游戏方向设为默认横屏。测试会更新游玩记录。
set -euo pipefail
cd "$(dirname "$0")"
device="${1:-booted}"
data="$(xcrun simctl get_app_container "$device" com.lilasgal.app data)"
if [[ "$device" == booted ]]; then
  device="${data#*/Devices/}"
  device="${device%%/*}"
fi
xcodegen generate
# [Codex 2026-12-14] 原 for test in testKrkrExit testONSExit testAlbum。保留无 CMVS 数据的运行方式。
tests=(testKrkrExit testONSExit testAlbum)
if [[ "${CMVS_SMOKE:-0}" = 1 ]]; then tests=(testCMVSExit "${tests[@]}"); fi
for test in "${tests[@]}"; do
  xcodebuild test -project Smoke.xcodeproj -scheme Smoke -destination "platform=iOS Simulator,id=$device" \
    -derivedDataPath "$PWD/DD" -parallel-testing-enabled NO "-only-testing:Tests/Album/$test"
  [[ "$test" != testAlbum ]] || continue
  log="$(xcrun simctl get_app_container "$device" com.lilasgal.app data)/Documents/Logs/last_launch.log"
  # 只统计本次会话，前一局的尾部可能也含有 open/close。
  awk '
    /--- Current Session ---/ { opened=closed=kept=exiting=0 }
    /open\(\) OK/ { opened++ }
    /player exit requested/ { exiting++ }
    /close\(\) OK/ { closed++ }
    /KEEPALIVE.*keep session/ { kept++ }
    END {
      printf "open=%d close=%d exit=%d keep=%d\n", opened, closed, exiting, kept
      exit !(opened==1 && closed==1 && exiting==1 && kept==0)
    }
  ' "$log"
done
