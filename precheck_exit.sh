#!/usr/bin/env bash
# 进 Confirm 前的出口干净度自检 —— 只读：不重开隧道、不换号、不碰站点
#
# 语义（已定死）：
#   0 = clean    → 可以点 Confirm
#   1 = dirty    → 跳过 Confirm，记 rejected_exit_dirty_precheck，rc=1
#   2 = unknown  → 取不到 IP / 接口失败 / 限流 → 同样跳过（fail-closed），reason 同上
#
# 为什么三段都用 ip-api：它是**唯一一次调用同时给 proxy + hosting** 的免费源。
# 2026-12-04 三家各打一次的实测：
#   · ipinfo.io/<ip>/json  200，但**不返回 proxy / hosting**（readme=missingauth）
#     —— 按它写会永远拿到 null → 永远 dirty → 一轮也续不了；
#   · ipapi.is             200，只有 geo + company + asn，没有 is_vpn/is_datacenter；
#   · proxycheck.io        200 且**有** proxy（61.25.149.161→proxy:"yes" type:"Shadowsocks"，
#                          121.159.190.20→proxy:"no" type:"Business"），但没有 hosting。
# 所以：proxycheck 能给 proxy 但缺 hosting；两家对这两个 IP 的判定一致。
# 选 ip-api 的理由是「一次给全两个字段」，不是「别人都不行」。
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

PX="${PX:-http://127.0.0.1:7890}"
API='http://ip-api.com/json/?fields=status,query,country,isp,org,as,hosting,proxy,mobile'

precheck_exit() {
  local ip info st px hs asn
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
  # 限流/失败时 ip-api 回 status=fail 且不带 proxy/hosting —— 那是「没问到」，
  # 不是「脏」。当 unknown，别把健康节点误判成 dirty。
  st=$(printf '%s' "$info" | jq -r '.status // "fail"' 2>/dev/null || echo fail)
  if [ "$st" != "success" ]; then
    echo "🔎 PRECHECK unknown: ip-api status=$st ip=$ip"
    return 2
  fi
  # 判 true/false 一律用 `| tostring`，**不要用 jq 的默认值运算符（两个斜杠）**：
  # 它把布尔 false 当假值替换掉，会把干净的 false 变成 null → 恒判 dirty。
  # 字段缺失时 tostring 本来就给 null，fail-closed 依然成立。
  px=$(printf '%s' "$info" | jq -r '.proxy   | tostring' 2>/dev/null || echo null)
  hs=$(printf '%s' "$info" | jq -r '.hosting | tostring' 2>/dev/null || echo null)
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
