#!/usr/bin/env bash
# step4.0.4 chart를 cp로 복사하고 ECR 이미지로 helm upgrade (WSL에서 실행)
#   ECR 주소(계정 ID)는 chart에 두지 않는다 → 여기서 --set image.registry=<계정>.dkr.ecr... 로 넣는다
#   태그는 values.yaml 그대로 (image.tag · verify.tag). 배포 전에 ECR에 그 태그가 4개 다 있는지 확인한다
#   --force-conflicts: 3.6에서 kubectl apply로 만든 image 필드를 Helm이 바꿀 때의 충돌을 Helm 쪽으로 (3.13 7.1)
#   추가 인자는 helm upgrade에 그대로 붙는다 (예: --dry-run=server)
# 실행: bash infra/step4/deploy/helm-upgrade.sh [helm upgrade 추가 인자...]
set -euo pipefail
cd "$(dirname "$0")/../../.."
# shellcheck source-path=SCRIPTDIR source=env.sh
source infra/step4/deploy/env.sh

TAG=$(values_tag image); VTAG=$(values_tag verify)
echo "레지스트리 $REGISTRY · 앱 태그 $TAG · verify 태그 $VTAG"

say "1/4 ECR에 이미지가 있는지 (없으면 Pod가 ImagePullBackOff → 배포하지 않는다)"
for r in "${REPOS[@]}"; do
  t=$TAG; [ "$r" = iot-simulator ] && t=$VTAG
  if aws ecr describe-images --repository-name "$r" --image-ids imageTag="$t" > /dev/null 2>&1; then
    echo "있음      $r:$t"
  else
    echo "없음      $r:$t → 4.0.2 push-images.sh 먼저" >&2; exit 1
  fi
done

say "2/4 chart 복사 → cp:$CHART_REMOTE (3.13과 같은 방법)"
ssh cp 'rm -rf ~/k8s/charts' && scp -rq "$CHART_LOCAL" cp:k8s/
# shellcheck disable=SC2029  # 값은 WSL에서 정해서 보낸다
ssh cp "helm lint $CHART_REMOTE --set image.registry=$REGISTRY | tail -n 1"

say "3/4 helm upgrade $RELEASE (--force-conflicts --wait $*)"
# shellcheck disable=SC2029
ssh cp "set -o pipefail; helm upgrade $RELEASE $CHART_REMOTE -n $NAMESPACE \
  --set image.registry=$REGISTRY --force-conflicts --wait --timeout 5m $* 2>&1 \
  | grep -E '^(Release|STATUS|REVISION|Error)|conflict|failed'"

say "4/4 결과"
# shellcheck disable=SC2029
ssh cp "kubectl get deploy -n $NAMESPACE -o custom-columns=NAME:.metadata.name,READY:.status.readyReplicas,IMAGE:.spec.template.spec.containers[0].image
        helm history $RELEASE -n $NAMESPACE | tail -n 2"
