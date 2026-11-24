#!/usr/bin/env bash
# step4.7 metrics-server 설치 (EKS 추가 기능). EKS Auto Mode에는 기본으로 없다 (4.2 check-cluster.sh 5/5)
#   step3.10은 공식 components.yaml을 kubectl apply 했다 → EKS는 추가 기능으로 넣어 EKS가 버전 · 갱신을 관리한다
#   1. 추가 기능 metrics-server (이 클러스터 버전의 기본 버전) → ACTIVE
#   2. APIService v1beta1.metrics.k8s.io Available (HPA가 여기서 CPU 사용량을 읽는다)
#   3. kubectl top nodes · pods (값이 나오기까지 1 ~ 2분)
# 실행: bash infra/step4/eks/setup-metrics.sh [--delete]   (레포 맨 위, WSL)
set -euo pipefail
# shellcheck source-path=SCRIPTDIR source=env.sh
source "$(dirname "$0")/env.sh"

if [ "${1:-}" = --delete ]; then
  say "metrics-server 추가 기능 지우기"
  if aws eks describe-addon --cluster-name "$CLUSTER" --addon-name "$METRICS_ADDON" > /dev/null 2>&1; then
    aws eks delete-addon --cluster-name "$CLUSTER" --addon-name "$METRICS_ADDON" > /dev/null
    aws eks wait addon-deleted --cluster-name "$CLUSTER" --addon-name "$METRICS_ADDON"
    echo "지움      $METRICS_ADDON (HPA는 CPU 사용량을 못 읽어 복제 수를 바꾸지 않는다)"
  else echo "없음      $METRICS_ADDON"; fi
  exit 0
fi

say "1/3 EKS 추가 기능 $METRICS_ADDON"
if st=$(aws eks describe-addon --cluster-name "$CLUSTER" --addon-name "$METRICS_ADDON" \
          --query 'addon.[status,addonVersion]' --output text 2>/dev/null); then
  echo "있음      $METRICS_ADDON ($st)"
else
  ver=$(aws eks describe-cluster --name "$CLUSTER" --query cluster.version --output text)
  # shellcheck disable=SC2016  # 백틱은 JMESPath
  av=$(aws eks describe-addon-versions --addon-name "$METRICS_ADDON" --kubernetes-version "$ver" \
         --query 'addons[0].addonVersions[?compatibilities[0].defaultVersion==`true`].addonVersion | [0]' --output text)
  if [ -z "$av" ] || [ "$av" = None ]; then
    av=$(aws eks describe-addon-versions --addon-name "$METRICS_ADDON" --kubernetes-version "$ver" \
           --query 'addons[0].addonVersions[0].addonVersion' --output text)
  fi
  [ -n "$av" ] && [ "$av" != None ] || { echo "Kubernetes $ver 에 맞는 $METRICS_ADDON 추가 기능이 없다 → 9장 (4.7 runbook)" >&2; exit 1; }
  aws eks create-addon --cluster-name "$CLUSTER" --addon-name "$METRICS_ADDON" --addon-version "$av" \
    --tags "$TAGS_MAP" > /dev/null
  echo "만듦      $METRICS_ADDON $av (Kubernetes $ver 기본 버전) → ACTIVE 기다림 (1 ~ 3분)"
fi
aws eks wait addon-active --cluster-name "$CLUSTER" --addon-name "$METRICS_ADDON"
aws eks describe-addon --cluster-name "$CLUSTER" --addon-name "$METRICS_ADDON" \
  --query 'addon.[addonName,addonVersion,status]' --output text | awk '{printf "  %s %s %s\n", $1, $2, $3}'
k get deploy -n kube-system -l app.kubernetes.io/name=metrics-server \
  -o custom-columns='DEPLOY:.metadata.name,READY:.status.readyReplicas,WANT:.spec.replicas' 2>/dev/null || true

say "2/3 APIService v1beta1.metrics.k8s.io"
for _ in $(seq 1 36); do      # 최대 3분
  a=$(k get apiservice v1beta1.metrics.k8s.io -o jsonpath='{.status.conditions[?(@.type=="Available")].status}' 2>/dev/null || true)
  [ "$a" = True ] && break; sleep 5
done
[ "${a:-}" = True ] || { k get apiservice v1beta1.metrics.k8s.io 2>&1 | sed 's/^/  /'; echo "APIService가 Available이 아니다 → 9장" >&2; exit 1; }
echo "Available True"

say "3/3 kubectl top (첫 값은 1 ~ 2분 뒤)"
for _ in $(seq 1 24); do      # 최대 2분
  k top nodes > /dev/null 2>&1 && break; sleep 5
done
k top nodes
echo
k top pods -n "$NS" -l 'app.kubernetes.io/part-of=iot,!batch.kubernetes.io/job-name'
echo
echo "다음: bash infra/step4/eks/hpa-test.sh   (HPA: kubectl --context iot-eks get hpa -n $NS)"
