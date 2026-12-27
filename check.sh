#!/usr/bin/env bash
# RouteCheck - 三网回程线路检测
# 从 VPS 向中国电信/联通/移动骨干靶子发探测包，按沿途网段判定回程走哪条线。
# 只测回程（VPS -> 中国）；去程需境内探针，本脚本测不了。
set -uo pipefail

VERSION="2.0.0"

# 默认中文（主要用户是中文圈）；--lang en 切英文
LANG_MODE="zh"
JSON=0
VERBOSE=0
HOP_TIMEOUT=1
MAX_TTL=30

normalize_lang() {
  case "$(printf '%s' "$1" | tr 'A-Z' 'a-z')" in
    zh*) printf 'zh' ;;
    en*) printf 'en' ;;
    *)   printf '%s' "$1" ;;
  esac
}
t() { if [ "$LANG_MODE" = "en" ]; then printf '%s' "$2"; else printf '%s' "$1"; fi; }

# 颜色：精品绿、普通黄、未知灰；非终端或 NO_COLOR 时关闭
C_GREEN=""; C_YELLOW=""; C_GRAY=""; C_BOLD=""; C_DIM=""; C_OFF=""
if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
  C_GREEN=$'\033[42;30m'; C_YELLOW=$'\033[43;30m'; C_GRAY=$'\033[100;37m'
  C_BOLD=$'\033[1m'; C_DIM=$'\033[2m'; C_OFF=$'\033[0m'
fi

# 预扫描 --lang，保证 -h 语言与参数顺序无关
_prev=""
for _a in "$@"; do
  case "$_prev" in --lang) LANG_MODE=$(normalize_lang "$_a") ;; esac
  case "$_a" in --lang=*) LANG_MODE=$(normalize_lang "${_a#--lang=}") ;; esac
  _prev="$_a"
done

usage() {
  if [ "$LANG_MODE" = "en" ]; then
    cat <<'EOF'
routecheck - Which backbone does this VPS use back to China Telecom / Unicom / Mobile?

Usage:
  bash check.sh              test return routes to all three carriers
  bash check.sh -v           also show every hop
  bash check.sh -j           JSON output
  bash check.sh --lang en    English output (default follows $LANG)
# IPv6 靶子：北京/上海/广州三网（backtrace 等工具长期使用的公开靶子）
# v6 精品网段没有可靠公开判定规则，只报延迟和通不通，不判线路
TARGETS6=(
  "ct|北京|Beijing|2400:89c0:1053:3::69"
  "ct|上海|Shanghai|240e:e1:aa00:4000::24"
  "ct|广州|Guangzhou|240e:97c:2f:3000::44"
  "cu|北京|Beijing|2400:89c0:1013:3::54"
  "cu|上海|Shanghai|2408:80f1:21:5003::a"
  "cu|广州|Guangzhou|2408:8756:f50:1001::c"
  "cm|北京|Beijing|2409:8c00:8421:1303::55"
  "cm|上海|Shanghai|2409:8c1e:75b0:3003::26"
  "cm|广州|Guangzhou|2409:8c54:871:1001::12"
)
  bash check.sh --version    print version

Return route only (VPS -> China). The forward route needs probes inside
China and cannot be measured from the VPS itself.
EOF
  else
    cat <<'EOF'
routecheck - 三网回程线路检测

用法：
  bash check.sh              测电信/联通/移动三网回程
  bash check.sh -v           显示每一跳
  bash check.sh -j           JSON 输出
  bash check.sh --lang en    英文输出（默认按 $LANG）
  bash check.sh --version    显示版本号

只测回程（VPS -> 中国）。去程需要境内探针，VPS 自己测不了。
EOF
  fi
}

while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) usage; exit 0 ;;
    --version) echo "routecheck $VERSION"; exit 0 ;;
    -j|--json) JSON=1 ;;
    -v|--verbose) VERBOSE=1 ;;
    --lang)
      [ $# -ge 2 ] || { echo "$(t '错误：--lang 需要带语言' 'error: --lang needs a value')" >&2; exit 64; }
      LANG_MODE=$(normalize_lang "$2"); shift ;;
    --lang=*) LANG_MODE=$(normalize_lang "${1#--lang=}") ;;
    *)
      echo "$(t "错误：未知参数 $1" "error: unknown option $1")" >&2; exit 64 ;;
  esac
  shift
done
case "$LANG_MODE" in
  zh|en) ;;
  *) echo "error: --lang only supports zh/en" >&2; exit 64 ;;
esac

# 三网靶子：每家上海/北京/广州/深圳四个城市的骨干地址（backtrace 等工具长期使用的公开靶子，深圳三靶子经全球节点实测可达）
# 电信北京原靶子 219.141.140.10 探不到最后一跳，改用 219.141.147.210
# 格式：运营商|城市zh|城市en|IP
TARGETS=(
  "ct|上海|Shanghai|202.96.209.133"
  "ct|北京|Beijing|219.141.147.210"
  "ct|广州|Guangzhou|58.60.188.222"
  "ct|深圳|Shenzhen|202.96.134.133"
  "cu|上海|Shanghai|210.22.97.1"
  "cu|北京|Beijing|202.106.50.1"
  "cu|广州|Guangzhou|210.21.196.6"
  "cu|深圳|Shenzhen|210.21.4.130"
  "cm|上海|Shanghai|211.136.112.200"
  "cm|北京|Beijing|221.179.155.161"
  "cm|广州|Guangzhou|120.196.165.24"
  "cm|深圳|Shenzhen|211.136.192.6"
)

# 按沿途网段判定线路。输入：空格分隔的跳 IP 列表。输出：线路代号
#   cn2gia / cn2gt / cu9929 / cmin2 为精品网；ct163 / cu4837 / cmi 为普通线路
classify_path() {
  local hops="$1" ip first_premium="" has163=0
  for ip in $hops; do
    case "$ip" in
      59.43.*) [ -z "$first_premium" ] && first_premium="cn2" ;;
      202.97.*) has163=1 ;;
      218.105.*|210.51.*) [ -z "$first_premium" ] && first_premium="cu9929" ;;
      223.120.*) [ -z "$first_premium" ] && first_premium="cmin2" ;;
    esac
  done
  if [ -n "$first_premium" ]; then
    if [ "$first_premium" = "cn2" ]; then
      # CN2 国际段 59.43 + 国内段 202.97 = GT；全程 59.43 无 202.97 = GIA
      if [ "$has163" = "1" ]; then printf 'cn2gt'; else printf 'cn2gia'; fi
    else
      printf '%s' "$first_premium"
    fi
    return
  fi
  for ip in $hops; do
    case "$ip" in
      202.97.*) printf 'ct163'; return ;;
      219.158.*) printf 'cu4837'; return ;;
      223.118.*|223.119.*) printf 'cmi'; return ;;
    esac
  done
  printf 'unknown'
}

is_premium() {
  case "$1" in cn2gia|cn2gt|cu9929|cmin2) return 0 ;; *) return 1 ;; esac
}

line_label() {
  case "$1" in
    cn2gia)  printf 'CN2 GIA' ;;
    cn2gt)   printf 'CN2 GT' ;;
    cu9929)  t '联通 9929' 'Unicom 9929' ;;
    cmin2)   t '移动 CMIN2' 'Mobile CMIN2' ;;
    ct163)   t '电信 163' 'Telecom 163' ;;
    cu4837)  t '联通 4837' 'Unicom 4837' ;;
    cmi)     t '移动 CMI' 'Mobile CMI' ;;
    *)       t '无法确认' 'unknown' ;;
  esac
}

# 城市行用的极短标签
line_short() {
  case "$1" in
    cn2gia) printf 'CN2 GIA' ;; cn2gt) printf 'CN2 GT' ;;
    cu9929) printf '9929' ;; cmin2) printf 'CMIN2' ;;
    ct163) printf '163' ;; cu4837) printf '4837' ;;
    cmi) printf 'CMI' ;; *) t '未知' '?' ;;
  esac
}

# 精品/普通徽章，一眼分辨
line_badge() {
  if is_premium "$1"; then
    printf '%s ● %s %s' "$C_GREEN$C_BOLD" "$(t '精品线路' 'premium')" "$C_OFF"
  elif [ "$1" = "unknown" ]; then
    printf '%s ? %s %s' "$C_GRAY" "$(t '无法确认' 'unknown')" "$C_OFF"
  else
    printf '%s ○ %s %s' "$C_YELLOW$C_BOLD" "$(t '普通线路' 'ordinary')" "$C_OFF"
  fi
}

carrier_label() {
  case "$1" in
    ct) t '电信回程' 'Telecom' ;;
    cu) t '联通回程' 'Unicom ' ;;
    cm) t '移动回程' 'Mobile ' ;;
  esac
}

# 从一行 ping 输出提取回复 IP 和耗时。输出 "IP 毫秒" 或空
parse_ping_line() {
  local out="$1" ip ms
  ip=$(printf '%s' "$out" | sed -n 's/.*[Ff]rom \([0-9][0-9.]*\)[: ].*/\1/p' | head -1)
  [ -z "$ip" ] && return
  ms=$(printf '%s' "$out" | sed -n 's/.*time[=<]\([0-9.]*\) *ms.*/\1/p' | head -1)
  printf '%s %s' "$ip" "${ms:-}"
}

# 追踪一条路径：逐 TTL 发 ping。结果写到文件：每行 "ttl ip ms"，无回复 ip 为 *
trace_target() {
  local target="$1" outfile="$2" ttl=1 silent=0 out parsed ip ms
  : > "$outfile"
  while [ "$ttl" -le "$MAX_TTL" ]; do
    out=$(ping -n -c 1 -W "$HOP_TIMEOUT" -t "$ttl" "$target" 2>/dev/null)
    parsed=$(parse_ping_line "$out")
    if [ -n "$parsed" ]; then
      ip=${parsed%% *}; ms=${parsed#* }
      printf '%s %s %s\n' "$ttl" "$ip" "$ms" >> "$outfile"
      silent=0
      [ "$ip" = "$target" ] && break
    else
      printf '%s * \n' "$ttl" >> "$outfile"
      silent=$((silent + 1))
      # 连续 6 跳无回复基本是断了，不再等
      [ "$silent" -ge 6 ] && break
    fi
    ttl=$((ttl + 1))
  done
  # 直达 ping 三次取最小延迟，写成 ttl=0 一行（逐跳探测的耗时不稳，不用）
  out=$(ping -n -c 3 -W 2 -i 0.2 "$target" 2>/dev/null)
  parsed=$(printf '%s\n' "$out" | while IFS= read -r line; do parse_ping_line "$line"; echo; done \
    | awk 'NF==2 { if (min=="" || $2<min) { min=$2; ip=$1 } } END { if (min!="") print ip, min }')
  if [ -n "$parsed" ]; then
    printf '0 %s %s\n' "${parsed%% *}" "${parsed#* }" >> "$outfile"
  else
    # 靶子不回直达 ping 时，用逐跳探测里最后一跳的耗时兜底
    parsed=$(awk '$2 != "*" && $3 != "" { ip=$2; ms=$3 } END { if (ms != "") print ip, ms }' "$outfile")
    [ -n "$parsed" ] && printf '0 %s %s\n' "${parsed%% *}" "${parsed#* }" >> "$outfile"
  fi
}

main() {
  if ! command -v ping >/dev/null 2>&1; then
    echo "$(t '错误：需要 ping 命令（iputils-ping）' 'error: ping (iputils-ping) is required')" >&2
    exit 2
  fi
  local start=$SECONDS
  local tmp
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' RETURN

  local i=0 entry carrier city_zh city_en ip
  for entry in "${TARGETS[@]}"; do
    IFS='|' read -r carrier city_zh city_en ip <<< "$entry"
    trace_target "$ip" "$tmp/$i.trace" &
    i=$((i + 1))
  done
  wait

  # 汇总每条路径
  local -a R_CARRIER R_CITY R_LINE R_MS R_HOPS
  i=0
  for entry in "${TARGETS[@]}"; do
    IFS='|' read -r carrier city_zh city_en ip <<< "$entry"
    local hops="" last_ms="" ttl hop_ip ms
    while read -r ttl hop_ip ms; do
      [ "$hop_ip" = "*" ] && continue
      [ "$ttl" != "0" ] && hops="$hops $hop_ip"
      [ -n "$ms" ] && last_ms="$ms"
    done < "$tmp/$i.trace"
    R_CARRIER[i]="$carrier"
    if [ "$LANG_MODE" = "en" ]; then R_CITY[i]="$city_en"; else R_CITY[i]="$city_zh"; fi
    R_LINE[i]=$(classify_path "$hops")
    R_MS[i]="$last_ms"
    R_HOPS[i]="$hops"
    i=$((i + 1))
  done

  local elapsed=$((SECONDS - start))
  local any_known=0

  if [ "$JSON" = "1" ]; then
    printf '{"version":"%s","elapsed_seconds":%s,"results":[' "$VERSION" "$elapsed"
    local first=1
    for i in "${!TARGETS[@]}"; do
      [ "$first" = "1" ] && first=0 || printf ','
      printf '{"carrier":"%s","city":"%s","line":"%s","premium":%s,"latency_ms":%s}' \
        "${R_CARRIER[i]}" "${R_CITY[i]}" "${R_LINE[i]}" \
        "$(is_premium "${R_LINE[i]}" && echo true || echo false)" \
        "${R_MS[i]:-null}"
    done
    printf ']}\n'
    for i in "${!TARGETS[@]}"; do
      [ "${R_LINE[i]}" != "unknown" ] && any_known=1
    done
    [ "$any_known" = "1" ] && exit 0 || exit 2
  fi

  printf '%s%s%s v%s\n' "$C_BOLD" "$(t '三网回程线路检测' 'China return-route check')" "$C_OFF" "$VERSION"
  local c
  for c in ct cu cm; do
    # 取较优：精品优先，其次已知线路，其次延迟低
    local best=-1 best_rank=9 best_ms=999999
    for i in "${!TARGETS[@]}"; do
      [ "${R_CARRIER[i]}" = "$c" ] || continue
      local rank=2
      is_premium "${R_LINE[i]}" && rank=0
      [ "${R_LINE[i]}" = "unknown" ] && rank=3
      [ "$rank" -lt 3 ] && any_known=1
      local ms_int=${R_MS[i]%.*}
      [ -z "$ms_int" ] && ms_int=999999
      if [ "$rank" -lt "$best_rank" ] || { [ "$rank" = "$best_rank" ] && [ "$ms_int" -lt "$best_ms" ]; }; then
        best=$i; best_rank=$rank; best_ms=$ms_int
      fi
    done
    printf '\n  %s%s%s  %s  %s%s%s' "$C_BOLD" "$(carrier_label "$c")" "$C_OFF" \
      "$(line_badge "${R_LINE[best]}")" "$C_BOLD" "$(line_label "${R_LINE[best]}")" "$C_OFF"
    [ -n "${R_MS[best]}" ] && printf '  %sms' "${R_MS[best]%.*}"
    printf '\n'
    # 两个城市一行小字
    local city_line="" sep=""
    for i in "${!TARGETS[@]}"; do
      [ "${R_CARRIER[i]}" = "$c" ] || continue
      city_line="$city_line$sep${R_CITY[i]} $(line_short "${R_LINE[i]}")"
      if [ -n "${R_MS[i]}" ]; then city_line="$city_line ${R_MS[i]%.*}ms"; else city_line="$city_line —"; fi
      sep=" · "
    done
    printf '      %s%s%s%s\n' "$C_DIM" "$(t '各城市：' 'cities: ')" "$city_line" "$C_OFF"
    if [ "$VERBOSE" = "1" ]; then
      for i in "${!TARGETS[@]}"; do
        [ "${R_CARRIER[i]}" = "$c" ] || continue
        printf '      %s%s %s%s\n' "$C_GRAY" "${R_CITY[i]}" "${R_HOPS[i]# }" "$C_OFF"
      done
    fi
  done
  # IPv6：有 v6 出口才测，只报延迟
  local -a V6_MS
  i=0
  for entry in "${TARGETS6[@]}"; do
    IFS='|' read -r carrier city_zh city_en ip <<< "$entry"
    ( ping -6 -n -c 3 -W 2 -i 0.2 "$ip" 2>/dev/null \
        | sed -n 's/.*time[=<]\([0-9.]*\) *ms.*/\1/p' \
        | sort -n | head -1 > "$tmp/v6-$i" ) &
    i=$((i + 1))
  done
  wait
  local v6_any=0
  i=0
  for entry in "${TARGETS6[@]}"; do
    V6_MS[i]=$(cat "$tmp/v6-$i" 2>/dev/null)
    [ -n "${V6_MS[i]}" ] && v6_any=1
    i=$((i + 1))
  done
  if [ "$v6_any" = "1" ]; then
    printf '\n  %s%s%s\n' "$C_BOLD" "$(t 'IPv6 回程延迟' 'IPv6 return latency')" "$C_OFF"
    for c in ct cu cm; do
      local v6_line="" sep=""
      i=0
      for entry in "${TARGETS6[@]}"; do
        IFS='|' read -r carrier city_zh city_en ip <<< "$entry"
        if [ "$carrier" = "$c" ]; then
          local city="$city_zh"; [ "$LANG_MODE" = "en" ] && city="$city_en"
          if [ -n "${V6_MS[i]}" ]; then v6_line="$v6_line$sep$city ${V6_MS[i]%.*}ms"
          else v6_line="$v6_line$sep$city —"; fi
          sep=" · "
        fi
        i=$((i + 1))
      done
      printf '      %s%s  %s%s\n' "$C_DIM" "$(carrier_label "$c")" "$v6_line" "$C_OFF"
    done
  fi
  [ "$any_known" = "1" ] && exit 0 || exit 2
}

# 被测试 source 时只加载函数，不运行
if [ "${BASH_SOURCE[0]:-$0}" = "$0" ]; then
  main "$@"
fi
