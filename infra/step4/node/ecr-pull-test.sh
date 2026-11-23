#!/usr/bin/env bash
# step4.0.3 테스트 Pod로 ECR pull 확인 (WSL에서 실행)
#   지정한 노드에 ECR의 iot-web 이미지로 Pod 하나를 띄운다 (imagePullPolicy Always → 매번 ECR에서 받는다)
#   Running 또는 pull 실패가 될 때까지 최대 60초 기다린 뒤 상태 · pull 이벤트를 보여 주고 Pod를 지운다
#   네임스페이스 default (앱이 있는 iot는 건드리지 않는다)
# 실행: bash infra/step4/node/ecr-pull-test.sh [노드=worker1]
#   태그 바꾸기: TAG=eeb9afa bash ...  (기본: iot-web에 가장 최근 올린 태그)
#   Pod 남기기:  KEEP=1 bash ...
set -euo pipefail
# shellcheck source-path=SCRIPTDIR source=env.sh
source "$(dirname "$0")/env.sh"

NODE="${1:-worker1}"
ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
REGISTRY="$ACCOUNT_ID.dkr.ecr.$AWS_REGION.amazonaws.com"
# 태그가 있는 이미지 중 가장 최근 것 (태그 없는 이미지는 건너뛴다: 4.0.2 6장 거절 시험 등에서 생길 수 있음)
TAG="${TAG:-$(aws ecr describe-images --repository-name iot-web \
  --query 'sort_by(imageDetails[?imageTags], &imagePushedAt)[-1].imageTags[0]' --output text)}"
if [ -z "$TAG" ] || [ "$TAG" = "None" ]; then
  echo "iot-web에 태그가 있는 이미지가 없다 (4.0.2). TAG=<태그> 로 직접 지정할 수 있다." >&2; exit 1
fi
IMG="$REGISTRY/iot-web:$TAG"
POD="ecr-test-$NODE"
echo "== $NODE 에서 pull: $IMG"

ssh cp bash -s -- "$POD" "$IMG" "$NODE" "${KEEP:-}" <<'CP'
set -euo pipefail
POD=$1; IMG=$2; NODE=$3; KEEP=${4:-}
kubectl delete pod -n default "$POD" --ignore-not-found --wait=true > /dev/null
kubectl run -n default "$POD" --image="$IMG" --image-pull-policy=Always --restart=Never \
  --overrides="{\"apiVersion\":\"v1\",\"spec\":{\"nodeName\":\"$NODE\"}}" > /dev/null
s=""
for _ in $(seq 1 30); do
  s=$(kubectl get pod -n default "$POD" -o jsonpath='{.status.phase} {.status.containerStatuses[0].state.waiting.reason}')
  case "$s" in Running*|*ErrImagePull*|*ImagePullBackOff*) break ;; esac
  sleep 2
done
echo "상태: $s"
# 이번에 만든 Pod(uid)의 이벤트만 본다 (같은 이름으로 앞서 만든 Pod의 이벤트가 1시간 남아 있다)
uid=$(kubectl get pod -n default "$POD" -o jsonpath='{.metadata.uid}')
kubectl get events -n default --field-selector "involvedObject.uid=$uid" --sort-by=.lastTimestamp \
  -o custom-columns=REASON:.reason,MESSAGE:.message --no-headers \
  | grep -E '^(Pulled|Failed) ' | grep -v 'Error: ErrImagePull' | head -1 \
  | awk '{ if (length($0) > 260) print substr($0, 1, 100) " ... " substr($0, length($0) - 150); else print }'
if [ -z "$KEEP" ]; then kubectl delete pod -n default "$POD" --wait=false > /dev/null; echo "(테스트 Pod 지움)"; fi
CP
