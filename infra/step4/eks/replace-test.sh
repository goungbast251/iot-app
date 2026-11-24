#!/usr/bin/env bash
# step4.4 Pod · 노드 바꾸기 (데이터는 data-check.sh 로 전후 비교)
#   pods       : Deployment 3개를 rollout restart → Pod 6개가 모두 새 Pod로 (롤링: 새 Pod Ready 뒤 옛 Pod 종료)
#   node       : 가장 오래된 노드의 NodeClaim 하나를 지운다
#   node all   : 지금 있는 노드를 하나씩 모두 바꾼다 (하나가 끝나야 다음)
#     NodeClaim을 지우면 Auto Mode(Karpenter)가 노드를 비우고(drain, PDB를 지킨다) EC2를 지운다
#     → 갈 곳이 없어진 Pod가 Pending → Auto Mode가 새 노드를 만든다
# 실행: bash infra/step4/eks/replace-test.sh pods | node [all]   (레포 맨 위, WSL)
set -euo pipefail
# shellcheck source-path=SCRIPTDIR source=env.sh
source "$(dirname "$0")/env.sh"
DEPLOYS=(dashboard-api sensor-worker web)
T0=$(date +%s)
el() { local s=$(( $(date +%s) - ${1:-$T0} )); printf '%dm%02ds' $((s / 60)) $((s % 60)); }
usage() { echo "사용: $0 pods | node [all]" >&2; exit 2; }

pods_table() {
  k get pods -n "$NS" -l 'app.kubernetes.io/part-of=iot,!batch.kubernetes.io/job-name' --sort-by=.metadata.name \
    -o custom-columns='POD:.metadata.name,STATUS:.status.phase,NODE:.spec.nodeName,START:.status.startTime'
}
nodes_table() {
  k get nodeclaims -o custom-columns='NODECLAIM:.metadata.name,NODE:.status.nodeName,TYPE:.metadata.labels.node\.kubernetes\.io/instance-type,ZONE:.metadata.labels.topology\.kubernetes\.io/zone,READY:.status.conditions[?(@.type=="Ready")].status,CREATED:.metadata.creationTimestamp'
}
ready_pods() {   # Deployment 3개의 Ready Pod 합 / 원하는 수 합
  k get deploy -n "$NS" "${DEPLOYS[@]}" -o jsonpath='{range .items[*]}{.status.readyReplicas} {.spec.replicas}{"\n"}{end}' \
    | awk '{r+=$1; w+=$2} END {printf "%d/%d", r, w}'
}
alb() {          # WSL → ALB /api/thresholds (4.3)
  local a; a=$(k get gateway -n "$NS" "$GATEWAY_NAME" -o jsonpath='{.status.addresses[0].value}' 2>/dev/null || true)
  [ -n "$a" ] && curl -s -o /dev/null -m 10 -w '%{http_code}' "http://$a/api/thresholds" || echo "(Gateway 없음)"
}

pods() {
  say "1/3 지금 Pod"
  pods_table
  # 앱 Pod만 (끝난 verify Job Pod는 Deployment가 아니라 다시 뜨지 않는다 → 11/24 첫 실행은 이것까지 세어 "남음 2개")
  mapfile -t old < <(k get pods -n "$NS" -l 'app.kubernetes.io/part-of=iot,!batch.kubernetes.io/job-name' --no-headers -o custom-columns=N:.metadata.name)

  say "2/3 rollout restart (Deployment ${#DEPLOYS[@]}개, 롤링: 새 Pod가 Ready가 된 뒤 옛 Pod를 끈다)"
  for d in "${DEPLOYS[@]}"; do
    k rollout restart deploy -n "$NS" "$d" > /dev/null
    t=$(date +%s)
    k rollout status deploy -n "$NS" "$d" --timeout=5m > /dev/null
    printf '다시 띄움 %-14s (%s)\n' "$d" "$(el "$t")"
  done

  say "3/3 바뀐 뒤 ($(el))"
  sleep 5    # 옛 Pod가 Terminating 에서 사라질 때까지
  pods_table
  left=0
  for p in "${old[@]}"; do k get pod -n "$NS" "$p" > /dev/null 2>&1 && left=$((left + 1)); done
  echo
  echo "옛 Pod 남음 ${left}개 · Ready $(ready_pods) · WSL → ALB /api/thresholds $(alb)"
  [ "$left" = 0 ] || { echo "옛 Pod가 아직 있다 (Terminating이면 잠시 뒤 정상)" >&2; }
}

replace_one() {   # NodeClaim 하나 지우고 새 노드에 Pod가 다 뜰 때까지
  local nc=$1 node t
  node=$(k get nodeclaim "$nc" -o jsonpath='{.status.nodeName}')
  t=$(date +%s)
  say "NodeClaim $nc 지우기 (노드 $node)"
  k delete nodeclaim "$nc" --wait=false > /dev/null
  echo "지움 요청 $nc → 노드를 비우고(drain) EC2를 지운다 · 갈 곳 없는 Pod는 Auto Mode가 새 노드를 만들어 옮긴다"
  local last="" now
  for _ in $(seq 1 90); do      # 최대 15분
    sleep 10
    gone=no; k get node "$node" > /dev/null 2>&1 || gone=yes
    r=$(ready_pods)
    n=$(k get nodes --no-headers 2>/dev/null | wc -l)
    now="노드 ${n}대 · 옛 노드 $([ "$gone" = yes ] && echo 없어짐 || echo 남음) · Ready Pod $r"
    [ "$now" = "$last" ] || printf '  %-7s %s\n' "$(el "$t")" "$now"
    last=$now
    if [ "$gone" = yes ] && [ "${r%/*}" = "${r#*/}" ]; then
      echo "끝        $(el "$t") (옛 노드 없어짐, Pod 모두 Ready)"
      return 0
    fi
  done
  echo "15분 안에 끝나지 않았다 → 10장 (4.4 runbook)" >&2; return 1
}

node() {
  say "1/3 지금 노드 (NodeClaim = Auto Mode가 만든 노드 하나)"
  nodes_table
  echo; pods_table
  mapfile -t ncs < <(k get nodeclaims --sort-by=.metadata.creationTimestamp --no-headers -o custom-columns=N:.metadata.name)
  [ "${#ncs[@]}" -gt 0 ] || { echo "NodeClaim이 없다 (노드 0대) → 4.3 deploy.sh" >&2; exit 1; }
  [ "${1:-}" = all ] || ncs=("${ncs[0]}")

  say "2/3 바꾸기 (${#ncs[@]}개, 하나씩)"
  for nc in "${ncs[@]}"; do replace_one "$nc"; done

  say "3/3 바뀐 뒤 ($(el))"
  nodes_table
  echo; pods_table
  echo
  echo "Ready $(ready_pods) · WSL → ALB /api/thresholds $(alb)"
}

case "${1:-}" in
  pods) [ $# = 1 ] || usage; pods ;;
  node) [ $# -le 2 ] || usage; [ $# = 1 ] || [ "$2" = all ] || usage; node "${2:-}" ;;
  *)    usage ;;
esac
