#!/usr/bin/env bash
# step4.2 클러스터 기본 설정 한눈에 확인 (아무것도 바꾸지 않는다)
#   StorageClass · Gateway API · namespace와 chart 밖 설정 · Pod Identity · metrics-server
#   metrics-server는 확인만 한다 (없으면 4.7 자동 확장에서 다룬다)
# 실행: bash infra/step4/eks/check-cluster.sh   (레포 맨 위, WSL)
set -euo pipefail
# shellcheck source-path=SCRIPTDIR source=env.sh
source "$(dirname "$0")/env.sh"
BAD=0
row() { printf '%-6s %-30s %s\n' "$1" "$2" "$3"; }
yes_() { row 됨 "$1" "$2"; }
no_()  { row "안 됨" "$1" "$2"; BAD=$((BAD + 1)); }

say "1/5 StorageClass"
d=$(k get storageclass -o jsonpath='{range .items[?(@.metadata.annotations.storageclass\.kubernetes\.io/is-default-class=="true")]}{.metadata.name}{" "}{end}')
d=${d% }
p=$(k get storageclass "$SC_NAME" -o jsonpath='{.provisioner} {.parameters.type} {.volumeBindingMode}' 2>/dev/null || true)
if [ "$d" = "$SC_NAME" ]; then yes_ "기본 클래스" "$d"
else no_ "기본 클래스" "${d:-없음} ($SC_NAME 하나여야 한다)"; fi
if [ "$p" = "ebs.csi.eks.amazonaws.com gp3 WaitForFirstConsumer" ]; then yes_ "$SC_NAME 설정" "$p"
else no_ "$SC_NAME 설정" "${p:-없음}"; fi

say "2/5 Gateway API"
m=$(aws eks describe-cluster --name "$CLUSTER" \
      --query 'cluster.kubernetesNetworkConfig.elasticLoadBalancing.gatewayApi.crds.managed' --output text)
if [ "$m" = True ]; then yes_ "CRD 관리 = 관리형" "gatewayApi.crds.managed $m"
else no_ "CRD 관리 = 관리형" "$m"; fi
c=$(k get crd -o name | sed 's|.*/||')
s=$(grep -c '\.gateway\.networking\.k8s\.io$' <<< "$c" || true)
a=$(grep -c '\.gateway\.k8s\.aws$' <<< "$c" || true)
if [ "$s" -gt 0 ]; then yes_ "CRD gateway.networking.k8s.io" "${s}개"
else no_ "CRD gateway.networking.k8s.io" "0개"; fi
if [ "$a" -gt 0 ]; then yes_ "CRD gateway.k8s.aws" "${a}개"
else no_ "CRD gateway.k8s.aws" "0개"; fi
g=$(k get gatewayclass "$GATEWAY_CLASS" \
      -o jsonpath='{.spec.controllerName} {.status.conditions[?(@.type=="Accepted")].status}' 2>/dev/null || true)
if [ "$g" = "$GATEWAY_CONTROLLER True" ]; then yes_ "GatewayClass $GATEWAY_CLASS" "$g"
else no_ "GatewayClass $GATEWAY_CLASS" "${g:-없음}"; fi

say "3/5 namespace $NS 와 chart 밖 설정"
if k get namespace "$NS" > /dev/null 2>&1; then yes_ "namespace $NS" "있음"
else no_ "namespace $NS" "없음"; fi
if k get -n "$NS" configmap/iot-aws > /dev/null 2>&1; then yes_ "configmap/iot-aws" "있음"
else no_ "configmap/iot-aws" "없음"; fi
# 인증서: 4.5 전 = K8s Secret iot-device-cert · 4.5 뒤 = Secrets Manager (K8s Secret은 없어야 한다)
has_k8s=0; k get -n "$NS" "secret/$K8S_CERT_SECRET" > /dev/null 2>&1 && has_k8s=1
if sm_exists; then
  yes_ "verify 인증서" "Secrets Manager $VERIFY_SECRET_ID (4.5)"
  if [ "$has_k8s" = 1 ]; then no_ "secret/$K8S_CERT_SECRET" "있다 (4.5 뒤에는 지운다 → 4.5 runbook 4장)"
  else yes_ "secret/$K8S_CERT_SECRET" "없음 (4.5)"; fi
elif [ "$has_k8s" = 1 ]; then yes_ "secret/$K8S_CERT_SECRET" "있음 (4.5 전)"
else no_ "verify 인증서" "K8s Secret도 Secrets Manager 비밀도 없다"; fi
pv=$(k get pvc -n "$NS" verify-results -o jsonpath='{.spec.storageClassName} {.status.phase}' 2>/dev/null || true)
case $pv in
  "$SC_NAME Pending"|"$SC_NAME Bound") yes_ "pvc/verify-results" "$pv" ;;
  *) no_ "pvc/verify-results" "${pv:-없음}" ;;
esac
for o in aws-sensor-worker aws-dashboard-api; do
  if k get secret -n "$NS" "$o" > /dev/null 2>&1; then no_ "키 Secret $o" "있다 (EKS에서는 없어야 한다)"
  else yes_ "키 Secret $o" "없음 (Pod Identity)"; fi
done

say "4/5 Pod Identity"
for app in "${POD_ID_APPS[@]}"; do
  r=$(app_role "$app")
  aid=$(aws eks list-pod-identity-associations --cluster-name "$CLUSTER" --namespace "$NS" \
          --service-account "$app" --query 'associations[0].associationId' --output text)
  arn=$( [ "$aid" != None ] && [ -n "$aid" ] && aws eks describe-pod-identity-association --cluster-name "$CLUSTER" \
          --association-id "$aid" --query 'association.roleArn' --output text || true)
  if [ "${arn##*/}" = "$r" ]; then yes_ "연결 $NS/$app" "$r"
  else no_ "연결 $NS/$app" "${arn:-없음}"; fi
done
for app in "$VERIFY_SA" web; do
  aid=$(aws eks list-pod-identity-associations --cluster-name "$CLUSTER" --namespace "$NS" \
          --service-account "$app" --query 'associations[0].associationId' --output text)
  none=0; { [ "$aid" = None ] || [ -z "$aid" ]; } && none=1
  if [ "$app" = "$VERIFY_SA" ] && sm_exists; then     # 4.5 뒤 verify는 Secrets Manager를 부른다
    arn=$( [ "$none" = 0 ] && aws eks describe-pod-identity-association --cluster-name "$CLUSTER" \
            --association-id "$aid" --query 'association.roleArn' --output text || true)
    r=$(app_role "$app")
    if [ "${arn##*/}" = "$r" ]; then yes_ "연결 $NS/$app" "$r (4.5)"
    else no_ "연결 $NS/$app" "${arn:-없음} → 4.5 create-secret.sh"; fi
  elif [ "$none" = 1 ]; then yes_ "연결 $NS/$app" "없음 (AWS를 부르지 않는다)"
  else no_ "연결 $NS/$app" "있다 ($aid)"; fi
done

say "5/5 metrics-server (확인만, 4.7에서 다룬다)"
if k get apiservice v1beta1.metrics.k8s.io > /dev/null 2>&1; then
  row 있음 "metrics-server" "$(k get apiservice v1beta1.metrics.k8s.io -o jsonpath='{.status.conditions[?(@.type=="Available")].status}')"
else
  row 없음 "metrics-server" "kubectl top · HPA가 아직 안 된다 → 4.7"
fi

echo
if [ "$BAD" = 0 ]; then echo "4.2 확인 통과"; else echo "안 됨 ${BAD}개 → 11장 (4.2 runbook)" >&2; exit 1; fi
