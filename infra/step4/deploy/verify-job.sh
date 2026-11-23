#!/usr/bin/env bash
# step4 verify Job (TC-01 ~ 16)을 ECR 이미지로 실행 (WSL에서 실행)
#   3.13 9장과 같다: cp에 복사한 chart(helm-upgrade.sh)로 렌더링만 해서 kubectl create (release 밖)
#   4.0.5부터 ECR 주소 · 태그는 iot-manifests values.yaml 그대로 (--set 없음)
#   WSL의 simulator가 켜져 있으면 결과가 섞이므로 먼저 끈다
# 실행: bash infra/step4/deploy/verify-job.sh   (helm-upgrade.sh 다음)
set -euo pipefail
cd "$(dirname "$0")/../../.."
# shellcheck source-path=SCRIPTDIR source=env.sh
source infra/step4/deploy/env.sh

pkill -f 'python -m sim' 2> /dev/null && sleep 2 || true
if pgrep -f 'python -m sim' > /dev/null; then echo "simulator가 아직 켜져 있다" >&2; exit 1; fi
echo "simulator 꺼짐"

# shellcheck disable=SC2029  # 값은 WSL에서 정해서 보낸다
JOB=$(ssh cp "helm template $RELEASE $CHART_REMOTE -n $NAMESPACE --set verify.job=true \
  --show-only templates/verify-job.yaml | kubectl create -f - -o name")
echo "$JOB"
# shellcheck disable=SC2029
ssh cp "kubectl logs -n $NAMESPACE -f $JOB --tail=-1 2>/dev/null || (sleep 10; kubectl logs -n $NAMESPACE -f $JOB --tail=-1)" \
  | grep -E '^결과|verify-.*\.log$' || true
# 로그가 끝난 직후에는 Job 상태가 아직 비어 있을 수 있다 → Complete(또는 Failed)가 될 때까지 최대 60초
# shellcheck disable=SC2029
ssh cp "kubectl wait -n $NAMESPACE $JOB --for=condition=Complete --timeout=60s > /dev/null 2>&1 || true
        kubectl get -n $NAMESPACE $JOB -o custom-columns=NAME:.metadata.name,STATUS:.status.conditions[-1].type
        kubectl get pods -n $NAMESPACE -l batch.kubernetes.io/job-name=${JOB#job.batch/} -o custom-columns=POD:.metadata.name,NODE:.spec.nodeName,IMAGE:.spec.containers[0].image"
