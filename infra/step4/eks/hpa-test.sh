#!/usr/bin/env bash
# step4.7 부하를 주고 dashboard-api가 늘었다 줄어드는지 · 노드가 늘었다 줄어드는지 본다 (setup-metrics.sh 다음)
#   1. 준비: metrics API · HPA · 지금 복제 수 · CPU 요청(requests.cpu) · 노드 수
#   2. 부하 Job load-dashboard: Pod LOAD_PODS개 × 동시 LOAD_THREADS개가 LOAD_SECONDS초 동안
#      dashboard-api Service(/api/thresholds)를 계속 부른다 (dashboard-api 이미지의 python, 클러스터 안)
#   3. 부하 중: 15초마다 CPU 사용률 · 복제 수 · Pending · 노드 수
#   4. 부하가 끝난 뒤: 복제 수가 최소로, 노드가 처음 수로 돌아올 때까지 (최대 20분)
#   5. 요약: 늘기 · 줄기 시간, 최대 복제 수 · 노드 수, 부하 요청 수 · 실패 수
#   노드까지 늘리려면 먼저: bash infra/step4/eks/deploy.sh --set apps.dashboardApi.resources.requests.cpu=500m (4.7 runbook 5장)
# 실행: bash infra/step4/eks/hpa-test.sh   (레포 맨 위, WSL. 15 ~ 25분)
set -euo pipefail
# shellcheck source-path=SCRIPTDIR source=env.sh
source "$(dirname "$0")/env.sh"
POLL=${POLL:-15}
LBL="iot.step4/test=load"
cleanup() { k delete job -n "$NS" "$LOAD_JOB" --ignore-not-found --wait=false > /dev/null 2>&1 || true; }
trap cleanup EXIT
T0=$(date +%s)
el() { printf '%2dm%02ds' $(( ($(date +%s) - T0) / 60 )) $(( ($(date +%s) - T0) % 60 )); }
state() {         # "CPU% 목표% 지금복제 원하는복제 Ready Pending 노드"
  local h r p n
  h=$(k get hpa -n "$NS" "$HPA_APP" -o jsonpath='{.status.currentMetrics[0].resource.current.averageUtilization} {.spec.metrics[0].resource.target.averageUtilization} {.status.currentReplicas} {.status.desiredReplicas}' 2>/dev/null || true)
  r=$(k get deploy -n "$NS" "$HPA_APP" -o jsonpath='{.status.readyReplicas}' 2>/dev/null || true)
  p=$(k get pods -n "$NS" -l "app.kubernetes.io/name=$HPA_APP" --field-selector=status.phase=Pending --no-headers 2>/dev/null | wc -l)
  n=$(k get nodes --no-headers 2>/dev/null | wc -l)
  read -r cpu tgt cur want <<< "$h"
  echo "${cpu:-?} ${tgt:-?} ${cur:-?} ${want:-?} ${r:-0} $p $n"
}
show() { read -r cpu tgt cur want r p n <<< "$1"
         printf '  %s  CPU %4s%% / %s%%  복제 %2s → %2s  Ready %2s  Pending %s  노드 %s\n' "$(el)" "$cpu" "$tgt" "$cur" "$want" "$r" "$p" "$n"; }

say "1/5 준비"
a=$(k get apiservice v1beta1.metrics.k8s.io -o jsonpath='{.status.conditions[?(@.type=="Available")].status}' 2>/dev/null || true)
[ "$a" = True ] || { echo "metrics API가 없다 → setup-metrics.sh" >&2; exit 1; }
k get hpa -n "$NS" "$HPA_APP" > /dev/null 2>&1 || { echo "HPA $HPA_APP 가 없다 → chart 0.6.0 deploy.sh" >&2; exit 1; }
k get hpa -n "$NS" "$HPA_APP"
MIN=$(k get hpa -n "$NS" "$HPA_APP" -o jsonpath='{.spec.minReplicas}')
MAX=$(k get hpa -n "$NS" "$HPA_APP" -o jsonpath='{.spec.maxReplicas}')
REQ=$(k get deploy -n "$NS" "$HPA_APP" -o jsonpath='{.spec.template.spec.containers[0].resources.requests.cpu}')
IMG=$(k get deploy -n "$NS" "$HPA_APP" -o jsonpath='{.spec.template.spec.containers[0].image}')
N0=$(k get nodes --no-headers | wc -l)
echo "CPU 요청  $REQ (사용률 = 사용량 / $REQ) · 복제 $MIN ~ $MAX · 노드 ${N0}대"
k get nodes -L topology.kubernetes.io/zone,node.kubernetes.io/instance-type --no-headers | awk '{printf "  %-22s %-16s %s\n", $1, $6, $7}'
k delete job -n "$NS" "$LOAD_JOB" --ignore-not-found > /dev/null

say "2/5 부하 Job $LOAD_JOB (Pod ${LOAD_PODS}개 × 동시 ${LOAD_THREADS}개, ${LOAD_SECONDS}초, $LOAD_URL)"
python3 - "$NS" "$LOAD_JOB" "$IMG" "$LOAD_PODS" "$LOAD_THREADS" "$LOAD_SECONDS" "$LOAD_URL" <<'PY' | k apply -f - > /dev/null
import json, sys
ns, name, img, pods, threads, secs, url = sys.argv[1:]
code = r'''
import os, threading, time, urllib.request
u, d, t = os.environ["URL"], int(os.environ["DURATION"]), int(os.environ["THREADS"])
ok, bad, end = [0] * t, [0] * t, time.time() + d
def w(i):
    while time.time() < end:
        try:
            with urllib.request.urlopen(u, timeout=5) as r:
                r.read(); ok[i] += 1
        except Exception:
            bad[i] += 1
ts = [threading.Thread(target=w, args=(i,)) for i in range(t)]
[x.start() for x in ts]; [x.join() for x in ts]
print("요청 %d 성공 %d 실패 %d" % (sum(ok) + sum(bad), sum(ok), sum(bad)))
'''
c = {"name": "load", "image": img, "command": ["python", "-c", code],
     "env": [{"name": "URL", "value": url}, {"name": "DURATION", "value": secs}, {"name": "THREADS", "value": threads}],
     "resources": {"requests": {"cpu": "100m", "memory": "64Mi"}, "limits": {"memory": "128Mi"}},
     "securityContext": {"allowPrivilegeEscalation": False, "readOnlyRootFilesystem": True,
                         "capabilities": {"drop": ["ALL"]}}}
print(json.dumps({"apiVersion": "batch/v1", "kind": "Job",
  "metadata": {"name": name, "namespace": ns, "labels": {"iot.step4/test": "load"}},
  "spec": {"parallelism": int(pods), "completions": int(pods), "backoffLimit": 0, "ttlSecondsAfterFinished": 600,
    "template": {"metadata": {"labels": {"iot.step4/test": "load"}},
      "spec": {"restartPolicy": "Never", "automountServiceAccountToken": False, "terminationGracePeriodSeconds": 5,
        "securityContext": {"runAsNonRoot": True, "runAsUser": 10001, "seccompProfile": {"type": "RuntimeDefault"}},
        "containers": [c]}}}}))
PY
echo "만듦      job/$LOAD_JOB"
k wait --for=condition=Ready pod -n "$NS" -l "$LBL" --timeout=5m > /dev/null
echo "Running   부하 Pod ${LOAD_PODS}개 ($(el))"

say "3/5 부하 중 (${POLL}초마다)"
MAXR=0; MAXN=$N0; T_UP=""; T_NODE=""; last=""
while :; do
  s=$(state); read -r _ _ cur _ _ _ n <<< "$s"
  [ "$s" = "$last" ] || show "$s"; last=$s
  [[ "$cur" =~ ^[0-9]+$ ]] && (( cur > MAXR )) && MAXR=$cur
  (( n > MAXN )) && MAXN=$n
  [ -z "$T_UP" ] && [[ "$cur" =~ ^[0-9]+$ ]] && (( cur > MIN )) && T_UP=$(el)
  [ -z "$T_NODE" ] && (( n > N0 )) && T_NODE=$(el)
  done_=$(k get job -n "$NS" "$LOAD_JOB" -o jsonpath='{.status.succeeded}{"/"}{.status.failed}' 2>/dev/null || echo "/")
  [ "$done_" = "$LOAD_PODS/" ] || [[ "$done_" =~ /[1-9] ]] && break
  (( $(date +%s) - T0 > LOAD_SECONDS + 600 )) && { echo "부하 Job이 끝나지 않는다 → 9장" >&2; break; }
  sleep "$POLL"
done
T_END=$(el)
LOADLOG=$(k logs -n "$NS" -l "$LBL" --tail=1 2>/dev/null || true)
echo "부하 끝   $T_END"

say "4/5 줄어들기 (복제 ${MIN}개 · 노드 ${N0}대가 될 때까지, 최대 20분)"
T_DOWN=""; T_NDOWN=""; t1=$(date +%s)
while (( $(date +%s) - t1 < 1200 )); do
  s=$(state); read -r _ _ cur _ _ _ n <<< "$s"
  [ "$s" = "$last" ] || show "$s"; last=$s
  [ -z "$T_DOWN" ] && [ "$cur" = "$MIN" ] && T_DOWN=$(el)
  [ -z "$T_NDOWN" ] && (( n <= N0 )) && T_NDOWN=$(el)
  [ -n "$T_DOWN" ] && [ -n "$T_NDOWN" ] && break
  sleep $(( POLL * 2 ))
done

say "5/5 요약"
printf '  %s: %s\n' "CPU 요청 · 복제 범위" "$REQ · $MIN ~ $MAX"
printf '  %s: %s\n' "처음 늘어난 시각 (Pod)" "${T_UP:-안 늘었다}"
printf '  %s: %s\n' "최대 복제 수" "$MAXR"
printf '  %s: %s\n' "처음 늘어난 시각 (노드)" "${T_NODE:-안 늘었다 (노드 ${N0}대에 다 들어갔다)}"
printf '  %s: %s\n' "최대 노드 수" "$MAXN"
printf '  %s: %s\n' "부하 끝" "$T_END"
printf '  %s: %s\n' "복제 ${MIN}개로 돌아옴" "${T_DOWN:-20분 안에 안 돌아왔다}"
printf '  %s: %s\n' "노드 ${N0}대로 돌아옴" "${T_NDOWN:-20분 안에 안 돌아왔다}"
python3 - "$LOADLOG" <<'PY'
import re, sys
r = [tuple(map(int, m)) for m in re.findall(r"요청 (\d+) 성공 (\d+) 실패 (\d+)", sys.argv[1])]
t, o, b = (sum(x[i] for x in r) for i in range(3)) if r else (0, 0, 0)
print("  %s: %s" % ("부하 요청 (Pod %d개 합)" % len(r), "요청 %d · 성공 %d · 실패 %d" % (t, o, b)))
PY
echo
if [ -n "$T_UP" ] && [ -n "$T_DOWN" ]; then echo "자동 확장 확인 통과"; else echo "늘거나 줄지 않았다 → 9장 (4.7 runbook)"; exit 1; fi
