#!/usr/bin/env bash
# step4.6 노드 하나가 빠져도 요청 실패 0인지 (zone-check.sh 통과 뒤)
#   WSL → ALB 로 / (web) · /api/thresholds (dashboard-api) 를 계속 부르면서 (경로마다 LOAD_GAP초 간격)
#   한 가용 영역(기본 2a)의 노드 하나를 NodeClaim으로 지운다 (4.4 replace-test.sh 와 같은 방식)
#     → Auto Mode가 노드를 비운다: PDB(앱마다 1개는 남김) · preStop 15초 · ALB 해제 대기 20초 (chart 0.5.0)
#   노드가 없어지고 Pod가 모두 Ready가 된 뒤 60초 더 부르고 멈춘다 → 200이 아닌 응답 · 시간 초과를 센다
#   기록: ~/.iot-step4/failover-<시각>.log (한 줄 = 시각 경로 코드 걸린 시간)
# 실행: bash infra/step4/eks/failover-test.sh [가용 영역]   (레포 맨 위, WSL. 5 ~ 10분)
set -euo pipefail
# shellcheck source-path=SCRIPTDIR source=env.sh
source "$(dirname "$0")/env.sh"
ZONE=${1:-$FAILOVER_ZONE}
DEPLOYS=(dashboard-api sensor-worker web)
BASE=${BASE:-30}; AFTER=${AFTER:-60}; POLL=${POLL:-10}   # 시험용으로 줄일 수 있다
mkdir -p "$DATA_DIR"
LOG="$DATA_DIR/failover-$(date +%Y%m%dT%H%M%S).log"
RUN=$(mktemp); PIDS=()
stop_load() { rm -f "$RUN"; for p in "${PIDS[@]}"; do wait "$p" 2>/dev/null || true; done; PIDS=(); }
trap stop_load EXIT
el() { printf '%dm%02ds' $(( ($(date +%s) - $1) / 60 )) $(( ($(date +%s) - $1) % 60 )); }
ready_pods() {
  k get deploy -n "$NS" "${DEPLOYS[@]}" -o jsonpath='{range .items[*]}{.status.readyReplicas} {.spec.replicas}{"\n"}{end}' \
    | awk '{r+=$1; w+=$2} END {printf "%d/%d", r, w}'
}
fails() { awk '$3 != 200' "$LOG" 2>/dev/null | wc -l; }
load() {          # 경로 하나를 RUN 파일이 있는 동안 계속 부른다
  local p=$1 s r
  while [ -f "$RUN" ]; do
    s=$(date +%s.%N)
    r=$(curl -s -o /dev/null -m 5 -w '%{http_code} %{time_total}' "http://$ADDR$p" || true)
    echo "$s $p ${r:-000 5}"
    sleep "$LOAD_GAP"
  done >> "$LOG"
}

say "1/4 준비 (지울 노드: $ZONE)"
ADDR=$(k get gateway "$GATEWAY_NAME" -n "$NS" -o jsonpath='{.status.addresses[0].value}' 2>/dev/null || true)
[ -n "$ADDR" ] || { echo "ALB 주소가 없다 → 4.3 deploy.sh" >&2; exit 1; }
for p in "${LOAD_PATHS[@]}"; do
  c=$(curl -s -o /dev/null -m 10 -w '%{http_code}' "http://$ADDR$p" || true)
  [ "$c" = 200 ] || { echo "WSL → ALB $p 가 $c 이다 → 4.3 alb-check.sh (내 IP가 바뀌었으면 deploy.sh)" >&2; exit 1; }
done
echo "ALB       http://$ADDR (${LOAD_PATHS[*]} 200)"
r=$(ready_pods); [ "${r%/*}" = "${r#*/}" ] || { echo "Ready Pod가 $r 이다 → zone-check.sh" >&2; exit 1; }
NC=$(k get nodeclaims -l "topology.kubernetes.io/zone=$ZONE" --sort-by=.metadata.creationTimestamp \
       --no-headers -o custom-columns=N:.metadata.name | head -n 1)
[ -n "$NC" ] || { echo "$ZONE 에 노드(NodeClaim)가 없다 → zone-check.sh (앱이 두 영역에 나뉘어 있어야 한다)" >&2; exit 1; }
NODE=$(k get nodeclaim "$NC" -o jsonpath='{.status.nodeName}')
echo "지울 노드 $NODE (NodeClaim $NC, $ZONE)"
k get pods -n "$NS" -l 'app.kubernetes.io/part-of=iot,!batch.kubernetes.io/job-name' \
  --field-selector "spec.nodeName=$NODE" --no-headers -o custom-columns=POD:.metadata.name | sed 's/^/  이 노드의 Pod  /'

say "2/4 요청 보내기 시작 (${LOAD_PATHS[*]}, 경로마다 ${LOAD_GAP}초 간격) · ${BASE}초 동안 평소 상태"
for p in "${LOAD_PATHS[@]}"; do load "$p" & PIDS+=($!); done
sleep "$BASE"
echo "평소      요청 $(wc -l < "$LOG")번 · 실패 $(fails)"

say "3/4 노드 지우기 → 노드가 없어지고 Pod가 모두 Ready가 될 때까지 (+ ${AFTER}초)"
T_DEL=$(date +%s.%N); t=$(date +%s)
k delete nodeclaim "$NC" --wait=false > /dev/null
echo "지움 요청 $NC"
last=""; done_at=""
for _ in $(seq 1 120); do      # 최대 20분
  sleep "$POLL"
  gone=남음; k get node "$NODE" > /dev/null 2>&1 || gone=없어짐
  r=$(ready_pods); n=$(k get nodes --no-headers 2>/dev/null | wc -l)
  now="노드 ${n}대 · 옛 노드 $gone · Ready Pod $r · 실패 $(fails)"
  [ "$now" = "$last" ] || printf '  %-7s %s\n' "$(el "$t")" "$now"
  last=$now
  if [ "$gone" = 없어짐 ] && [ "${r%/*}" = "${r#*/}" ]; then done_at=$(el "$t"); break; fi
done
[ -n "$done_at" ] || { echo "20분 안에 끝나지 않았다 → 9장 (4.6 runbook)" >&2; exit 1; }
echo "끝        $done_at (옛 노드 없어짐, Pod 모두 Ready) → ${AFTER}초 더"
sleep "$AFTER"
stop_load

say "4/4 결과 (기록 $LOG)"
python3 - "$LOG" "$T_DEL" <<'PY'
import sys
rows = []
for line in open(sys.argv[1]):
    f = line.split()
    if len(f) >= 4:
        rows.append((float(f[0]), f[1], f[2], float(f[3])))
t0 = float(sys.argv[2])
bad = [r for r in rows if r[2] != "200"]
for p in sorted({r[1] for r in rows}):
    rs = [r for r in rows if r[1] == p]
    ts = sorted(r[3] for r in rs)
    nb = sum(r[2] != "200" for r in rs)
    print("  %-16s 요청 %5d · 200 %5d · 실패 %3d · 걸린 시간 중간 %.3f초 · 최대 %.3f초" %
          (p, len(rs), len(rs) - nb, nb, ts[len(ts) // 2], ts[-1]))
if bad:
    codes = {}
    for r in bad: codes[r[2]] = codes.get(r[2], 0) + 1
    print("  실패 코드: " + ", ".join("%s %d번" % (c if c != "000" else "시간 초과/연결 실패", n) for c, n in sorted(codes.items())))
    for r in bad[:10]:
        print("    지운 뒤 %+6.1f초  %-16s %s" % (r[0] - t0, r[1], r[2]))
print()
print("요청 실패 0" if not bad else "요청 실패 %d번 → 9장 (4.6 runbook)" % len(bad))
sys.exit(1 if bad else 0)
PY
