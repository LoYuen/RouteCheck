#!/usr/bin/env bash
# 离线测试：线路判定与 ping 输出解析，不联网。
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
# shellcheck disable=SC1091
source ./check.sh

PASS=0; FAIL=0
check() {
  if [ "$2" = "$3" ]; then PASS=$((PASS + 1));
  else FAIL=$((FAIL + 1)); printf 'FAIL %s: got [%s] want [%s]\n' "$1" "$3" "$2"; fi
}

# CN2 GIA：全程 59.43，无 202.97
check "cn2 gia" "cn2gia" "$(classify_path '10.0.0.1 218.30.48.73 59.43.189.33 59.43.246.1 202.96.209.133')"
# CN2 GT：59.43 后出现 202.97
check "cn2 gt" "cn2gt" "$(classify_path '59.43.189.33 202.97.50.1 202.96.209.133')"
# 163：只有 202.97
check "ct163" "ct163" "$(classify_path '202.97.12.1 202.97.50.1 219.141.140.10')"
# 9929
check "cu9929" "cu9929" "$(classify_path '43.255.170.1 218.105.1.1 218.105.2.2 210.22.97.1')"
check "cu9929 alt segment" "cu9929" "$(classify_path '210.51.1.1 202.106.50.1')"
# 4837
check "cu4837" "cu4837" "$(classify_path '219.158.1.1 219.158.2.2 210.22.97.1')"
# CMIN2
check "cmin2" "cmin2" "$(classify_path '223.120.1.1 221.183.1.1 211.136.112.200')"
# CMI
check "cmi" "cmi" "$(classify_path '223.118.1.1 221.179.155.161')"
# 借道：电信靶子走 9929 回来，按实际骨干报
check "ct target via 9929" "cu9929" "$(classify_path '218.105.1.1 202.96.209.133')"
# 先进精品网再进普通段（非 CN2 情形）仍按精品报
check "9929 then 163 segment" "cu9929" "$(classify_path '218.105.1.1 202.97.50.1 202.96.209.133')"
# 无标志网段
check "unknown" "unknown" "$(classify_path '10.0.0.1 8.8.8.8 202.96.209.133')"
check "empty" "unknown" "$(classify_path '')"

# ping 输出解析：Time exceeded 与目标回复两种
check "parse ttl exceeded" "59.43.189.33 " \
  "$(parse_ping_line 'From 59.43.189.33 icmp_seq=1 Time to live exceeded')"
check "parse reply" "202.96.209.133 150.123" \
  "$(parse_ping_line '64 bytes from 202.96.209.133: icmp_seq=1 ttl=52 time=150.123 ms')"
check "parse no reply" "" \
  "$(parse_ping_line '1 packets transmitted, 0 received, 100% packet loss')"

printf '%s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" = "0" ]
