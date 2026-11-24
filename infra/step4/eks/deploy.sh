#!/usr/bin/env bash
# step4.3 EKS에 앱 배포 (helm upgrade --install, WSL에서 바로 · context iot-eks)
#   EC2는 cp로 chart를 복사해 cp에서 helm을 돌렸다 (infra/step4/deploy/helm-upgrade.sh). EKS는 WSL helm이 바로 붙는다
#   1. 사전 확인: EC2 개발 클러스터 정지(같은 SQS를 나눠 먹지 않게) · 클러스터 ACTIVE · 4.2 설정(check-cluster.sh)
#   2. chart · 이미지: iot-manifests 커밋된 것만, values.yaml의 ECR 주소 = 지금 계정, ECR에 태그 4개
#   3. ALB 허용 IP: 내 공인 IP + NAT 탄력적 IP 2개(verify Job이 클러스터 안에서 NAT를 거쳐 ALB로 나간다)
#      Git에 넣지 않는다 (내 IP는 바뀐다) → --set-json gateway.alb.sourceRanges 로 넣는다
#   4. helm upgrade --install -f values-eks.yaml (--reset-values: values 파일 + 이번 --set-json만 쓴다)
#   여러 번 실행해도 된다 (바뀐 것이 없으면 REVISION만 하나 올라간다. 내 IP가 바뀌었으면 이걸 다시 실행한다)
# 실행: bash infra/step4/eks/deploy.sh [helm 추가 인자...]   (레포 맨 위, WSL. 예: --dry-run=server)
set -euo pipefail
cd "$(dirname "$0")/../../.."
# shellcheck source-path=SCRIPTDIR source=env.sh
source infra/step4/eks/env.sh
# shellcheck source=infra/step4/deploy/env.sh
source infra/step4/deploy/env.sh
VALUES_EKS="$CHART_LOCAL/iot-app/values-eks.yaml"
T0=$(date +%s)
el() { printf '%dm%02ds' $(( ($(date +%s) - T0) / 60 )) $(( ($(date +%s) - T0) % 60 )); }

say "1/5 사전 확인"
ec2=$(aws ec2 describe-instances --filters Name=tag:Project,Values=step3 Name=instance-state-name,Values=pending,running \
        --query 'length(Reservations[].Instances[])' --output text)
if [ "$ec2" != 0 ]; then
  echo "EC2 개발 클러스터가 켜져 있다 (${ec2}대). 같은 SQS를 나눠 가져가므로 먼저 끈다: bash infra/step3/stop-step.sh" >&2; exit 1
fi
echo "정지      EC2 개발 클러스터 (step3)"
cs=$(aws eks describe-cluster --name "$CLUSTER" --query cluster.status --output text)
[ "$cs" = ACTIVE ] || { echo "클러스터 $CLUSTER 상태가 $cs 이다" >&2; exit 1; }
echo "ACTIVE    클러스터 $CLUSTER"
if bash infra/step4/eks/check-cluster.sh > /tmp/check-cluster.txt 2>&1; then
  echo "통과      4.2 클러스터 기본 설정 (check-cluster.sh)"
else
  grep -E '안 됨' /tmp/check-cluster.txt >&2 || true
  echo "4.2 설정이 덜 됐다 → bash infra/step4/eks/check-cluster.sh 로 보고 4.2 runbook" >&2; exit 1
fi

say "2/5 chart · 이미지"
REV=$(manifests_rev)
TAG=$(values_tag image); VTAG=$(values_tag verify); VREG=$(values_get image registry)
echo "chart     iot-manifests@$REV (-f values-eks.yaml)"
if [ "$VREG" != "$REGISTRY" ]; then
  echo "values.yaml의 image.registry($VREG)가 지금 계정 ECR($REGISTRY)과 다르다" >&2; exit 1
fi
for r in "${REPOS[@]}"; do
  t=$TAG; [ "$r" = iot-simulator ] && t=$VTAG
  if aws ecr describe-images --repository-name "$r" --image-ids imageTag="$t" > /dev/null 2>&1; then
    echo "있음      $r:$t"
  else
    echo "없음      $r:$t → 4.0.2 push-images.sh 먼저" >&2; exit 1
  fi
done

say "3/5 ALB 허용 IP · HTTPS 인증서"
https_on=$(python3 -c 'import sys,yaml; d=yaml.safe_load(open(sys.argv[1])); print(str(((d.get("gateway") or {}).get("alb") or {}).get("https",{}).get("enabled",False)).lower())' "$VALUES_EKS")
EXTRA=()
if [ "$https_on" = true ]; then      # 4.8: values-eks.yaml https.enabled → ISSUED 인증서 ARN을 넣는다 (Git에 계정 ARN을 두지 않는다)
  CERT=$(cert_arn)
  [ -n "$CERT" ] || { echo "$DOMAIN 의 ISSUED ACM 인증서가 없다 → bash infra/step4/eks/create-cert.sh (4.8 runbook 2 · 3장)" >&2; exit 1; }
  echo "인증서    $DOMAIN ISSUED (${CERT##*/})"
  EXTRA+=(--set "gateway.alb.https.certificateArn=$CERT")
fi
if [ "$ALB_SOURCE" = all ]; then     # 4.8: 발표 때 누구나 열 수 있게 (env.sh ALB_SOURCE)
  echo "허용      0.0.0.0/0 (모두. env.sh ALB_SOURCE=all)"
  ranges='["0.0.0.0/0"]'
else
  myip=$(curl -fsS --max-time 5 "$MYIP_URL" | tr -d '[:space:]')
  [[ $myip =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "내 공인 IP를 알 수 없다 ($MYIP_URL)" >&2; exit 1; }
  mapfile -t nat < <(aws ec2 describe-addresses --filters "Name=tag:aws:cloudformation:stack-name,Values=$VPC_STACK" \
                       --query 'Addresses[].PublicIp' --output text | tr '\t' '\n' | sed '/^$/d' | sort)
  [ "${#nat[@]}" = 2 ] || { echo "NAT 탄력적 IP가 2개가 아니다 (${#nat[@]}개, 스택 $VPC_STACK)" >&2; exit 1; }
  echo "내 IP     $myip/32"
  echo "NAT       ${nat[0]}/32 · ${nat[1]}/32 (verify Job이 클러스터 안에서 ALB로 나갈 때 쓰는 주소)"
  ranges="[\"$myip/32\",\"${nat[0]}/32\",\"${nat[1]}/32\"]"
fi

say "4/5 helm upgrade --install $RELEASE (3 ~ 10분: 노드가 생기고 Pod가 Ready가 될 때까지)"
helm upgrade --install "$RELEASE" "$CHART_LOCAL/iot-app" -n "$NAMESPACE" --kube-context "$CTX" \
  -f "$VALUES_EKS" --set-json "gateway.alb.sourceRanges=$ranges" \
  --reset-values --description "iot-manifests@$REV (eks)" --wait --timeout 10m "${EXTRA[@]}" "$@" 2>&1 \
  | grep -E '^(Release|NAME|STATUS|REVISION|Error)|does not exist|failed|timed out' || true
st=$(helm status "$RELEASE" -n "$NAMESPACE" --kube-context "$CTX" -o json 2>/dev/null \
       | python3 -c 'import json,sys; print(json.load(sys.stdin)["info"]["status"])' || echo 없음)
[ "$st" = deployed ] || { echo "release 상태가 $st 이다 → 10장" >&2; exit 1; }
echo "deployed  ($(el))"

say "5/5 결과"
k get deploy -n "$NAMESPACE" -o custom-columns=NAME:.metadata.name,READY:.status.readyReplicas,WANT:.spec.replicas,IMAGE:.spec.template.spec.containers[0].image
echo
k get pods -n "$NAMESPACE" -o custom-columns=POD:.metadata.name,STATUS:.status.phase,NODE:.spec.nodeName,IP:.status.podIP --sort-by=.metadata.name
echo
k get nodes -L node.kubernetes.io/instance-type,topology.kubernetes.io/zone,karpenter.sh/nodepool --no-headers \
  | awk '{printf "  %-22s %-7s %-12s %-17s %s\n", $1, $2, $6, $7, $8}'
echo
helm history "$RELEASE" -n "$NAMESPACE" --kube-context "$CTX" | tail -n 2
echo
echo "ALB는 Gateway를 만든 뒤 Auto Mode가 따로 만든다 (2 ~ 5분) → bash infra/step4/eks/alb-check.sh"
if [ "$https_on" = true ]; then
  a=$(k get gateway "$GATEWAY_NAME" -n "$NAMESPACE" -o jsonpath='{.status.addresses[0].value}' 2>/dev/null || true)
  echo "도메인    가비아 DNS: $DOMAIN CNAME → ${a:-<ALB 주소, 몇 분 뒤>} (4.8 runbook 5장) → bash infra/step4/eks/domain-check.sh"
fi
