#!/usr/bin/env bash
# 自动发现并连接处于「无线调试」模式的手机
set -uo pipefail

adb start-server >/dev/null 2>&1

line=$(adb mdns services 2>/dev/null | grep _adb-tls-connect | head -1)
if [ -z "${line}" ]; then
  echo "✗ 没发现设备"
  echo "  → 确认手机「无线调试」是开着的，且屏幕没有熄"
  exit 1
fi

addr=$(echo "$line" | awk '{print $3}')
echo "发现设备: ${addr}"

adb connect "${addr}" 2>&1 | tail -1
sleep 2

if adb devices | grep -q "${addr}[[:space:]]*device"; then
  echo "✓ 已连接: ${addr}"
else
  echo "✗ 连接失败，端口可能已变，重跑本脚本"
  exit 1
fi
