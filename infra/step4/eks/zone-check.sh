#!/usr/bin/env bash
# step4.6 가용 영역 분산 확인 (deploy.sh 다음 · failover-test.sh 앞뒤. 아무것도 바꾸지 않는다)
#   1. 노드: 가용 영역 · 유형 · 앱 Pod 수
#   2. 앱 Pod: 앱마다 2a · 2b에 1개씩인지 (chart spread.zone, values-eks.yaml)
#   3. ALB 대상 그룹: 대상(Pod IP)이 두 영역에 healthy · 해제 대기 · 상태 확인 간격 (chart gateway.alb.targetGroup)
# 실행: bash infra/step4/eks/zone-check.sh   (레포 맨 위, WSL)
set -euo pipefail
# shellcheck source-path=SCRIPTDIR source=env.sh
source "$(dirname "$0")/env.sh"
DEPLOYS=(dashboard-api sensor-worker web)
BAD=0
ZJ=$(mktemp); PJ=$(mktemp); trap 'rm -f "$ZJ" "$PJ"' EXIT
k get nodes -o json > "$ZJ"
k get pods -n "$NS" -l 'app.kubernetes.io/part-of=iot,!batch.kubernetes.io/job-name' -o json > "$PJ"

say "1/3 노드"
python3 - "$ZJ" "$PJ" <<'PY'
import json, sys
nodes, pods = json.load(open(sys.argv[1]))["items"], json.load(open(sys.argv[2]))["items"]
cnt = {}
for p in pods:
    n = p["spec"].get("nodeName")
    if n: cnt[n] = cnt.get(n, 0) + 1
for n in sorted(nodes, key=lambda x: x["metadata"]["labels"].get("topology.kubernetes.io/zone", "")):
    l = n["metadata"]["labels"]
    ready = next((c["status"] for c in n["status"]["conditions"] if c["type"] == "Ready"), "?")
    print("  %-22s %-16s %-10s Ready %-5s 앱 Pod %d" % (n["metadata"]["name"], l.get("topology.kubernetes.io/zone", "?"),
          l.get("node.kubernetes.io/instance-type", "?"), ready, cnt.get(n["metadata"]["name"], 0)))
PY

say "2/3 앱 Pod (앱마다 ${ZONES[*]} 에 1개씩)"
python3 - "$ZJ" "$PJ" "${ZONES[*]}" "${DEPLOYS[*]}" <<'PY' || BAD=$((BAD + 1))
import json, sys
nodes, pods = json.load(open(sys.argv[1]))["items"], json.load(open(sys.argv[2]))["items"]
zones, apps = sys.argv[3].split(), sys.argv[4].split()
zone = {n["metadata"]["name"]: n["metadata"]["labels"].get("topology.kubernetes.io/zone", "?") for n in nodes}
bad = 0
for a in apps:
    ps = [p for p in pods if p["metadata"]["labels"].get("app.kubernetes.io/name") == a and not p["metadata"].get("deletionTimestamp")]
    by = {z: [] for z in zones}
    for p in ps:
        ready = any(c["type"] == "Ready" and c["status"] == "True" for c in p["status"].get("conditions", []))
        by.setdefault(zone.get(p["spec"].get("nodeName"), "대기"), []).append(p["metadata"]["name"][-5:] + ("" if ready else "(준비 중)"))
    ok = all(len(by[z]) >= 1 for z in zones)
    bad += not ok
    print("  %-4s %-14s %s" % ("됨" if ok else "안 됨", a, " · ".join("%s %d개 %s" % (z[-2:], len(v), ",".join(v)) for z, v in by.items())))
sys.exit(1 if bad else 0)
PY

say "3/3 ALB 대상 그룹 (대상 = Pod IP, 영역별)"
ADDR=$(k get gateway "$GATEWAY_NAME" -n "$NS" -o jsonpath='{.status.addresses[0].value}' 2>/dev/null || true)
[ -n "$ADDR" ] || { echo "ALB 주소가 없다 → 4.3 deploy.sh" >&2; exit 1; }
LB_ARN=$(aws elbv2 describe-load-balancers --query "LoadBalancers[?DNSName=='$ADDR'].LoadBalancerArn" --output text)
mapfile -t tgs < <(aws elbv2 describe-target-groups --load-balancer-arn "$LB_ARN" --query 'TargetGroups[].TargetGroupArn' --output text | tr '\t' '\n')
for tg in "${tgs[@]}"; do
  read -r path iv thr < <(aws elbv2 describe-target-groups --target-group-arns "$tg" \
    --query 'TargetGroups[0].[HealthCheckPath,HealthCheckIntervalSeconds,HealthyThresholdCount]' --output text)
  case "$path" in /healthz) app=dashboard-api ;; /) app=web ;; *) app='?' ;; esac
  dd=$(aws elbv2 describe-target-group-attributes --target-group-arn "$tg" \
         --query "Attributes[?Key=='deregistration_delay.timeout_seconds'].Value" --output text)
  t=$(aws elbv2 describe-target-health --target-group-arn "$tg" \
        --query 'TargetHealthDescriptions[].[Target.AvailabilityZone,Target.Id,TargetHealth.State]' --output text | sort)
  echo "  $app  해제 대기 ${dd}초 · 상태 확인 ${iv}초마다 ${thr}번"
  while read -r z ip st; do [ -n "${z:-}" ] && printf '      %-16s %-15s %s\n' "$z" "$ip" "$st"; done <<< "$t"
  for z in "${ZONES[@]}"; do
    grep -q "^${z}[[:space:]].*healthy$" <<< "$t" || { echo "      안 됨  $z 에 healthy 대상이 없다"; BAD=$((BAD + 1)); }
  done
  [ "$dd" = 20 ] || { echo "      안 됨  해제 대기가 20초가 아니다 (chart 0.5.0 배포 전?)"; BAD=$((BAD + 1)); }
done

echo
if [ "$BAD" = 0 ]; then echo "가용 영역 분산 확인 통과"; else echo "예상과 다른 결과 ${BAD}개 → 9장 (4.6 runbook)"; exit 1; fi
