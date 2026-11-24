#!/usr/bin/env bash
# step4.1 노드가 저절로 생기는지 + 노드가 ECR에서 바로 받는지 확인 (끝나면 지운다)
#   Pod 2개(ECR iot-simulator 이미지, 대기만 함)를 배포 → 놓일 노드가 없으면 Auto Mode가 EC2 노드를 만든다
#   step3: EC2 3대를 직접 만들고 kubeadm join / 4.0.3: 노드 역할 + ecr-credential-provider 를 직접 설치
#   EKS Auto Mode: 둘 다 하지 않는다 (노드 역할의 AmazonEC2ContainerRegistryPullOnly 로 받는다)
# 실행: bash infra/step4/eks/node-test.sh   (레포 맨 위, WSL)
set -euo pipefail
# shellcheck source-path=SCRIPTDIR source=env.sh
source "$(dirname "$0")/env.sh"
NS="iot-node-test"
ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
VALUES="${MANIFESTS:-../iot-manifests}/charts/iot-app/values.yaml"
TAG=$(awk '/^verify:/ {f=1; next} f && /^[^ #]/ {f=0} f && $1 == "tag:" {print $2; exit}' "$VALUES" 2>/dev/null || true)
IMAGE="$ACCOUNT_ID.dkr.ecr.$AWS_REGION.amazonaws.com/iot-simulator:${TAG:-eeb9afa}"
T0=$(date +%s)
el() { printf '%dm%02ds' $(( ($(date +%s) - T0) / 60 )) $(( ($(date +%s) - T0) % 60 )); }
nodes() {
  k get nodes -L node.kubernetes.io/instance-type,topology.kubernetes.io/zone,karpenter.sh/nodepool --no-headers \
    | awk '{printf "  %-22s %-7s %-12s %-17s %s\n", $1, $2, $6, $7, $8}'
}

say "1/4 지금 노드 (Pod가 없으면 0 ~ 1대)"
echo "  NAME                   STATUS  TYPE         ZONE              NODEPOOL"
nodes || true

say "2/4 테스트 Pod 2개 배포 ($IMAGE)"
k create namespace "$NS" --dry-run=client -o yaml | k apply -f - > /dev/null
k apply -f - > /dev/null <<EOF
apiVersion: apps/v1
kind: Deployment
metadata: {name: node-test, namespace: $NS}
spec:
  replicas: 2
  selector: {matchLabels: {app: node-test}}
  template:
    metadata: {labels: {app: node-test}}
    spec:
      containers:
      - name: wait
        image: $IMAGE
        command: ["python", "-c", "import signal,time; signal.signal(signal.SIGTERM, lambda *a: exit(0)); time.sleep(3600)"]
        resources:
          requests: {cpu: 250m, memory: 256Mi}   # Auto Mode는 Pod 요청을 보고 노드 크기를 고른다
EOF
echo "배포함 → Pod가 Pending이면 Auto Mode가 노드를 만든다 (1 ~ 3분)"
while :; do
  ready=$(k get deploy node-test -n "$NS" -o jsonpath='{.status.readyReplicas}')
  phases=$(k get pods -n "$NS" -o jsonpath='{range .items[*]}{.status.phase} {end}')
  printf '  %s  Pod: %s\n' "$(el)" "${phases:-없음}"
  [ "${ready:-0}" = 2 ] && break
  (( $(date +%s) - T0 > 600 )) && { echo "10분 안에 Ready가 안 됐다 → 8장" >&2; exit 1; }
  sleep 15
done

say "3/4 결과 ($(el))"
echo "  NAME                   STATUS  TYPE         ZONE              NODEPOOL"
nodes
echo
k get pods -n "$NS" -o custom-columns=POD:.metadata.name,STATUS:.status.phase,NODE:.spec.nodeName,IP:.status.podIP
echo
echo "이벤트 (노드 생성 → 배치 → ECR에서 받기):"
k get events -n "$NS" --sort-by=.lastTimestamp -o custom-columns=REASON:.reason,MESSAGE:.message --no-headers \
  | grep -E 'Nominated|Scheduled|Pulled|FailedScheduling' \
  | awk '{r=$1; $1=""; m=substr($0,2); sub(/ in [0-9.]+m?s \(.*$/, "", m); if (length(m) > 110) m=substr(m,1,107) "..."; printf "  %-17s %s\n", r, m}' | head -n 8

say "4/4 테스트 지우기"
k delete namespace "$NS" --wait=true > /dev/null
echo "지움      namespace $NS"
echo "노드는 Pod가 없으면 몇 분 뒤 Auto Mode가 줄인다 (bash infra/step4/eks/status.sh 로 확인)"
