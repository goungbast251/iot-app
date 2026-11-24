#!/usr/bin/env bash
# step4.0.5 iot-manifests 의 chart를 배포 전에 확인한다 (WSL에서 실행, 클러스터는 바꾸지 않는다)
#   1. 값: values.yaml 의 ECR 주소 = 지금 AWS 계정, image.tag = Chart.yaml appVersion, ECR에 태그 4개
#   2. cp로 복사 · lint
#   3. 지금 release(helm get manifest)와 새 chart(helm template)의 차이 → 옮기기만 했으면 0줄
#   4. EKS 값(-f values-eks.yaml) 렌더링: 이미지는 EC2와 같고, Secret 참조(secretRef)가 빠지고 입구가 Envoy → ALB인지
#      4.3부터 EKS 값은 허용 IP(gateway.alb.sourceRanges)가 있어야 렌더링된다 → 검사용 문서 주소 192.0.2.1/32 를 넣는다
# 실행: bash infra/step4/deploy/check-chart.sh
set -euo pipefail
cd "$(dirname "$0")/../../.."
# shellcheck source-path=SCRIPTDIR source=env.sh
source infra/step4/deploy/env.sh

REV=$(manifests_rev)
VREG=$(values_get image registry); TAG=$(values_tag image); VTAG=$(values_tag verify); APPV=$(chart_app_version)
echo "chart iot-manifests@$REV ($CHART_LOCAL/iot-app)"

say "1/4 값 확인"
ok=1
row() { printf '%-6s %-28s %s\n' "$1" "$2" "$3"; }
if [ "$VREG" = "$REGISTRY" ]; then row 같음 "image.registry" "= 지금 계정 ECR"; else row 다름 "image.registry" "$VREG ≠ $REGISTRY"; ok=0; fi
if [ "$TAG" = "$APPV" ];      then row 같음 "image.tag" "= appVersion ($TAG)"; else row 다름 "image.tag" "$TAG ≠ appVersion $APPV"; ok=0; fi
for r in "${REPOS[@]}"; do
  t=$TAG; [ "$r" = iot-simulator ] && t=$VTAG
  if aws ecr describe-images --repository-name "$r" --image-ids imageTag="$t" > /dev/null 2>&1; then
    row 있음 "$r:$t" "ECR"
  else
    row 없음 "$r:$t" "→ 4.0.2 push-images.sh 먼저"; ok=0
  fi
done
[ "$ok" = 1 ] || { echo "값이 맞지 않아 멈춘다" >&2; exit 1; }

say "2/4 chart 복사 → cp:$CHART_REMOTE"
ssh cp 'rm -rf ~/k8s/charts' && scp -rq "$CHART_LOCAL" cp:k8s/
EKS_SET="--set-json 'gateway.alb.sourceRanges=[\"192.0.2.1/32\"]'"   # 4.3: 검사용 허용 IP (문서 주소)
# shellcheck disable=SC2029  # 값은 WSL에서 정해서 보낸다
ssh cp "echo \"lint EC2 값  \$(helm lint $CHART_REMOTE | tail -n 1)\"
        echo \"lint EKS 값  \$(helm lint $CHART_REMOTE -f $CHART_REMOTE/values-eks.yaml $EKS_SET | tail -n 1)\""

say "3/4 지금 release ↔ 새 chart (옮기기만 했으면 0줄)"
#   빈 줄은 YAML 내용이 아니다 → 빼고 비교한다 (Helm이 release에 저장한 manifest에는 문서 사이 빈 줄이 남기도 한다)
# shellcheck disable=SC2029
ssh cp "nb() { grep -v '^[[:space:]]*\$'; }
        diff <(helm get manifest $RELEASE -n $NAMESPACE | nb) <(helm template $RELEASE $CHART_REMOTE -n $NAMESPACE | nb) > /tmp/chart-diff.txt
        b=\$(diff <(helm get manifest $RELEASE -n $NAMESPACE) <(helm template $RELEASE $CHART_REMOTE -n $NAMESPACE) | grep -c '^[<>][[:space:]]*\$' || true)
        n=\$(grep -c '^[<>]' /tmp/chart-diff.txt || true)
        echo \"차이 \$n줄 (빈 줄 \$b줄은 빼고 비교)\"; grep '^[<>]' /tmp/chart-diff.txt | head -n 20"

say "4/4 EC2 값 ↔ EKS 값 렌더링"
# shellcheck disable=SC2029
ssh cp "helm template $RELEASE $CHART_REMOTE -n $NAMESPACE > /tmp/r-ec2.yaml
        helm template $RELEASE $CHART_REMOTE -n $NAMESPACE -f $CHART_REMOTE/values-eks.yaml $EKS_SET > /tmp/r-eks.yaml
        img() { grep -E '^ +image:' \"\$1\" | awk '{print \$2}' | sort -u | tr '\n' ' '; }
        cnt() { grep -cE \"\$2\" \"\$1\" || true; }
        printf '%-12s %-5s %s\n' '' EC2 EKS
        printf '%-12s %-5s %s\n' image \$(img /tmp/r-ec2.yaml | wc -w) \$(img /tmp/r-eks.yaml | wc -w)
        printf '%-12s %-5s %s\n' secretRef \$(cnt /tmp/r-ec2.yaml 'secretRef:') \$(cnt /tmp/r-eks.yaml 'secretRef:')
        printf '%-12s %-5s %s\n' gateway \$(cnt /tmp/r-ec2.yaml '^kind: (Gateway|HTTPRoute)\$') \$(cnt /tmp/r-eks.yaml '^kind: (Gateway|HTTPRoute)\$')
        printf '%-12s %-5s %s\n' EnvoyProxy \$(cnt /tmp/r-ec2.yaml '^kind: EnvoyProxy\$') \$(cnt /tmp/r-eks.yaml '^kind: EnvoyProxy\$')
        printf '%-12s %-5s %s\n' ALB설정 \$(cnt /tmp/r-ec2.yaml '^kind: (LoadBalancerConfiguration|TargetGroupConfiguration)\$') \$(cnt /tmp/r-eks.yaml '^kind: (LoadBalancerConfiguration|TargetGroupConfiguration)\$')
        printf '%-12s %-5s %s\n' Deployment \$(cnt /tmp/r-ec2.yaml '^kind: Deployment') \$(cnt /tmp/r-eks.yaml '^kind: Deployment')
        if [ \"\$(img /tmp/r-ec2.yaml)\" = \"\$(img /tmp/r-eks.yaml)\" ]; then echo '이미지: EC2와 EKS가 같다'; else echo '이미지: 다르다'; fi
        img /tmp/r-eks.yaml | tr ' ' '\n' | sed '/^$/d'"
