#!/usr/bin/env bash
# 进 Confirm 前的出口干净度自检 —— 只读：不重开隧道、不换号、不碰站点
#
# 语义（已定死）：
#   0 = clean    → 可以点 Confirm
#   1 = dirty    → 跳过 Confirm，记 rejected_exit_dirty_precheck，rc=1
#   2 = unknown  → 取不到 IP / 接口失败 → 同样跳过（fail-closed），reason 同上
#
# 为什么判据不是 ipinfo.io：2026-12-04 实测 https://ipinfo.io/<ip>/json 无 token
# 时**不返回 proxy / hosting 字段**（只回 ip/hostname/city/region/country/loc/org/
# postal/timezone + readme=missingauth）。按 ipinfo 写会永远拿到 null → 永远 dirty
# → 一轮也续不了。ipapi.is 免费层同样没有 is_vpn/is_datacenter；proxycheck.io
# 无 key 直接 "No valid IP Addresses supplied."。三家只有 ip-api.com 免费给
# proxy + hosting + mobile，这也是 workflow 原本就用它的原因。
#
# 用法：在 mihomo 起来之后、`python apprenew.py` 之前调用；
#       把 rc 落成 EXIT_PRECHECK=clean|dirty|unknown 交给 apprenew.py。
#
#   . ./precheck_exit.sh
#   _prc=0; precheck_exit || _prc=$?     # ← 必须这样接
#
# 为什么必须写 `|| _prc=$?`：GitHub 的 run 步骤是 `bash -e -o pipefail`，裸调用
# `precheck_exit` 返回 1 会被当成步骤失败，workflow 当场红掉 —— 那就成了
# 「脏了硬退」，正好违反本门的设计目的（要跑完才保得住 OBS before / 截图 /
# 台账）。`||` 列表里的失败不触发 -e，所以这样写既能拿到 rc，又不会炸步骤。

CTL="${CTL:-http://127.0.0.1:9090}"
PX="${PX:-http://127.0.0.1:7890}"
API='http://ip-api.com/json/?fields=status,query,country,isp,org,as,hosting,proxy,mobile'

precheck_exit() {
  local ip info px hs asn
  ip=$(curl -s --max-time 10 -x "$PX" https://api.ipify.org 2>/dev/null || true)
  if [ -z "$ip" ]; then
    echo "🔎 PRECHECK unknown: 取不到出口 IP（隧道断/代理没生效）"
    return 2
  fi
  info=$(curl -s --max-time 12 -x "$PX" "$API" 2>/dev/null || true)
  if [ -z "$info" ]; then
    echo "🔎 PRECHECK unknown: ip-api 无响应 ip=$ip"
    return 2
  fi
  px=$(printf '%s' "$info" | jq -r '.proxy   // "null" | tostring' 2>/dev/null || echo null)
  hs=$(printf '%s' "$info" | jq -r '.hosting // "null" | tostring' 2>/dev/null || echo null)
  asn=$(printf '%s' "$info" | jq -r '.as // "?"' 2>/dev/null || echo '?')
  echo "🔎 PRECHECK ip=$ip proxy=$px hosting=$hs as=$asn"
  # 双 false 才算干净；null（字段缺失）按脏处理 —— fail-closed
  if [ "$px" = "false" ] && [ "$hs" = "false" ]; then
    return 0
  fi
  return 1
}

# ── 直接执行（未被 source）时才自跑一遍 ──────────────────────
# ${BASH_SOURCE[0]:-} 兜空：万一被 sh/dash 执行，这里不炸，只是不自跑。
if [ "${BASH_SOURCE[0]:-}" = "$0" ]; then
  _rc=0
  precheck_exit || _rc=$?
  echo "rc=$_rc"
  exit "$_rc"
fi
