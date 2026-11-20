#!/usr/bin/env bash
# step3.10 자원 사용량 실측 (WSL에서 실행)
#   cp의 kubectl top(metrics-server)으로 iot · envoy-gateway-system Pod의 컨테이너별 CPU · 메모리를
#   일정 간격으로 모아, 컨테이너별 평균 · 최대와 requests · limits 제안값을 출력한다.
#   metrics-server는 15초마다 값을 새로 만들므로 간격은 15초보다 짧게 해도 소용없다.
#
#   사용: bash infra/step3/check/top-sample.sh [-d 초] [-i 간격] [-o 원본 저장 파일]
#     -d  얼마나 모을지 (기본 180초)
#     -i  간격 (기본 15초)
#     -o  모은 원본 (기본 ~/.iot-step3/top-<시각>.txt)
#
#   제안 규칙 (runbook 6장):
#     CPU request    = 최대 × 1.5 를 10m 단위로 올림 (최소 10m). CPU limit은 두지 않는다
#     memory request = limit = 최대 × 1.5 를 16Mi 단위로 올림 (최소 32Mi)
set -euo pipefail

DUR=180; INT=15; OUT=""
while getopts "d:i:o:h" o; do
  case $o in
    d) DUR=$OPTARG ;; i) INT=$OPTARG ;; o) OUT=$OPTARG ;;
    *) sed -n '2,16p' "$0"; exit 0 ;;
  esac
done
mkdir -p ~/.iot-step3
[ -n "$OUT" ] || OUT=~/.iot-step3/top-$(date +%Y%m%d-%H%M%S).txt
: > "$OUT"

n=$(( DUR / INT )); [ "$n" -ge 1 ] || n=1
echo "top-sample: ${INT}초마다 ${n}번 (약 ${DUR}초) → $OUT"
for i in $(seq 1 "$n"); do
  # 출력 한 줄: <ns> <pod> <container> <cpu> <memory>
  ssh cp 'for ns in iot envoy-gateway-system; do kubectl top pod -n $ns --containers --no-headers 2>/dev/null | sed "s/^/$ns /"; done' >> "$OUT" || true
  printf '\r  %d/%d' "$i" "$n"
  [ "$i" -lt "$n" ] && sleep "$INT"
done
echo

python3 - "$OUT" <<'PY'
import math, re, sys
from collections import defaultdict

def cpu_m(v):
    return float(v[:-1]) if v.endswith("m") else float(v) * 1000

def mem_mi(v):
    m = re.match(r"([0-9.]+)([KMG]i)?", v)
    n, u = float(m.group(1)), m.group(2)
    return {"Ki": n / 1024, "Mi": n, "Gi": n * 1024, None: n / 1024 / 1024}[u]

def app_of(pod):
    # Deployment Pod 이름 = <이름>-<ReplicaSet 해시>-<5글자>
    parts = pod.split("-")
    return "-".join(parts[:-2]) if len(parts) > 2 else pod

data = defaultdict(lambda: {"cpu": [], "mem": []})
for line in open(sys.argv[1]):
    f = line.split()
    if len(f) != 5:
        continue
    ns, pod, cont, cpu, mem = f
    key = (ns, app_of(pod), cont)
    data[key]["cpu"].append(cpu_m(cpu))
    data[key]["mem"].append(mem_mi(mem))

if not data:
    sys.exit("모인 값이 없다: kubectl top이 되는지 (3장) 먼저 확인")

def up(x, step, low):
    return max(low, int(math.ceil(x / step) * step))

print(f"{'ns':<22} {'앱':<16} {'컨테이너':<16} {'n':>3}  {'CPU 평균':>8} {'최대':>6}  {'메모리 평균':>10} {'최대':>7}  │ 제안 cpu req  mem req=limit")
for (ns, app, cont), v in sorted(data.items()):
    c, m = v["cpu"], v["mem"]
    sc = up(max(c) * 1.5, 10, 10)
    sm = up(max(m) * 1.5, 16, 32)
    print(f"{ns:<22} {app:<16} {cont:<16} {len(c):>3}  {sum(c)/len(c):>6.0f}m {max(c):>5.0f}m  {sum(m)/len(m):>8.0f}Mi {max(m):>5.0f}Mi  │ {sc:>6}m      {sm:>5}Mi")
print("(n = 모은 횟수, 같은 앱의 Pod 여러 개는 합쳐서 셈. 제안값은 최대 × 1.5)")
PY
