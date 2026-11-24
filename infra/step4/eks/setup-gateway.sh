#!/usr/bin/env bash
# step4.2 Gateway API(관리형) 켜기 + GatewayClass eks (3 ~ 10분)
#   1. 클러스터 설정: elasticLoadBalancing.gatewayApi.crds.managed=true (AWS가 Gateway API CRD를 설치 · 관리)
#      강의는 콘솔(네트워크 탭 > 관리 > Gateway API CRD 관리 > 관리형). 같은 설정을 CLI로 한다 (AWS 문서)
#   2. CRD 확인: gateway.networking.k8s.io (표준) · gateway.k8s.aws (AWS 확장: LoadBalancerConfiguration 등)
#   3. GatewayClass eks (controllerName eks.amazonaws.com/gateway-alb) → Accepted=True 까지 기다린다
#   여러 번 실행해도 된다 (이미 켜져 있으면 설정을 바꾸지 않는다)
# 실행: bash infra/step4/eks/setup-gateway.sh   (레포 맨 위, WSL)
set -euo pipefail
# shellcheck source-path=SCRIPTDIR source=env.sh
source "$(dirname "$0")/env.sh"
T0=$(date +%s)
el() { printf '%dm%02ds' $(( ($(date +%s) - T0) / 60 )) $(( ($(date +%s) - T0) % 60 )); }
managed() {
  aws eks describe-cluster --name "$CLUSTER" \
    --query 'cluster.kubernetesNetworkConfig.elasticLoadBalancing.gatewayApi.crds.managed' --output text
}

say "1/4 클러스터 설정: Gateway API CRD 관리 = 관리형"
if [ "$(managed)" = True ]; then
  echo "있음      gatewayApi.crds.managed = True"
else
  uid=$(aws eks update-cluster-config --name "$CLUSTER" \
    --kubernetes-network-config '{"elasticLoadBalancing":{"enabled":true,"gatewayApi":{"crds":{"managed":true}}}}' \
    --query 'update.id' --output text)
  echo "바꾸는 중 ... (update $uid, 클러스터 상태 Updating → Active)"
  while :; do
    us=$(aws eks describe-update --name "$CLUSTER" --update-id "$uid" --query 'update.status' --output text)
    printf '  %s  %s\n' "$(el)" "$us"
    case $us in
      Successful) break ;;
      Failed|Cancelled)
        aws eks describe-update --name "$CLUSTER" --update-id "$uid" --query 'update.errors' --output text >&2
        echo "설정 변경 실패 → 11장 (4.2 runbook)" >&2; exit 1 ;;
    esac
    (( $(date +%s) - T0 > 1200 )) && { echo "20분 안에 끝나지 않았다 → 11장 (4.2 runbook)" >&2; exit 1; }
    sleep 20
  done
  aws eks wait cluster-active --name "$CLUSTER"
  echo "바꿈      gatewayApi.crds.managed = $(managed) ($(el))"
fi

say "2/4 Gateway API CRD"
crds=""
for _ in $(seq 1 18); do      # 설정이 끝난 뒤 CRD가 들어오기까지 조금 걸린다 (최대 3분)
  crds=$(k get crd -o name | sed 's|.*/||' | grep -E '\.gateway\.networking\.k8s\.io$|\.gateway\.k8s\.aws$' || true)
  grep -q '^gatewayclasses\.gateway\.networking\.k8s\.io$' <<< "$crds" && break
  sleep 10
done
std=$(grep -c '\.gateway\.networking\.k8s\.io$' <<< "$crds" || true)
aws_ext=$(grep -c '\.gateway\.k8s\.aws$' <<< "$crds" || true)
while read -r c; do echo "  $c"; done <<< "$crds"
echo "표준 gateway.networking.k8s.io ${std}개 · AWS 확장 gateway.k8s.aws ${aws_ext}개"
if [ "$std" -eq 0 ]; then echo "Gateway API CRD가 없다 → 11장 (4.2 runbook)" >&2; exit 1; fi
[ "$aws_ext" -eq 0 ] && echo "(gateway.k8s.aws 가 없다. 4.3의 LoadBalancerConfiguration에 필요 → 11장 (4.2 runbook))"

say "3/4 GatewayClass $GATEWAY_CLASS"
if k get gatewayclass "$GATEWAY_CLASS" > /dev/null 2>&1; then
  k apply -f "$EKS_DIR/gatewayclass-eks.yaml" > /dev/null
  echo "있음      gatewayclass/$GATEWAY_CLASS"
else
  k apply -f "$EKS_DIR/gatewayclass-eks.yaml" > /dev/null
  echo "만듦      gatewayclass/$GATEWAY_CLASS"
fi
echo "Accepted=True 기다리는 중 (최대 3분) ..."
k wait --for=condition=Accepted "gatewayclass/$GATEWAY_CLASS" --timeout=3m

say "4/4 결과 ($(el))"
k get gatewayclass "$GATEWAY_CLASS"
ctl=$(k get gatewayclass "$GATEWAY_CLASS" -o jsonpath='{.spec.controllerName}')
[ "$ctl" = "$GATEWAY_CONTROLLER" ] || { echo "controllerName이 $ctl 이다 ($GATEWAY_CONTROLLER 여야 한다)" >&2; exit 1; }
echo "ALB는 아직 없다 → 4.3에서 Gateway를 만들 때 Auto Mode가 만든다"
