#!/usr/bin/env bash
# step4 iot-manifests 의 chart를 cp로 복사하고 helm upgrade (WSL에서 실행)
#   4.0.4: chart는 iot-app/deploy/charts, ECR 주소는 --set 으로 넣었다
#   4.0.5: chart는 iot-manifests/charts, ECR 주소 · 태그 모두 values.yaml (--set 없음)
#   --reset-values: 지난 release에 --set 으로 넣은 값을 이어받지 않는다 → values.yaml만 쓴다
#   --description: 어느 iot-manifests 커밋으로 배포했는지 helm history에 남긴다
#   배포 전에 values.yaml의 ECR 주소가 지금 계정인지, ECR에 태그 4개가 다 있는지 확인한다
#   --force-conflicts: 3.6에서 kubectl apply로 만든 image 필드를 Helm이 바꿀 때의 충돌을 Helm 쪽으로 (3.13 7.1)
#   추가 인자는 helm upgrade에 그대로 붙는다 (예: --dry-run=server)
# 실행: bash infra/step4/deploy/helm-upgrade.sh [helm upgrade 추가 인자...]
set -euo pipefail
cd "$(dirname "$0")/../../.."
# shellcheck source-path=SCRIPTDIR source=env.sh
source infra/step4/deploy/env.sh

REV=$(manifests_rev)
TAG=$(values_tag image); VTAG=$(values_tag verify); VREG=$(values_get image registry)
echo "chart iot-manifests@$REV · 레지스트리 $VREG · 앱 태그 $TAG · verify 태그 $VTAG"
if [ "$VREG" != "$REGISTRY" ]; then
  echo "values.yaml의 image.registry($VREG)가 지금 계정 ECR($REGISTRY)과 다르다 → 배포하지 않는다" >&2; exit 1
fi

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
ssh cp "helm lint $CHART_REMOTE | tail -n 1"

say "3/4 helm upgrade $RELEASE (--reset-values --force-conflicts --wait $*)"
# shellcheck disable=SC2029
ssh cp "set -o pipefail; helm upgrade $RELEASE $CHART_REMOTE -n $NAMESPACE \
  --reset-values --description 'iot-manifests@$REV' --force-conflicts --wait --timeout 5m $* 2>&1 \
  | grep -E '^(Release|STATUS|REVISION|Error)|conflict|failed'"

say "4/4 결과"
# shellcheck disable=SC2029
ssh cp "kubectl get deploy -n $NAMESPACE -o custom-columns=NAME:.metadata.name,READY:.status.readyReplicas,IMAGE:.spec.template.spec.containers[0].image
        helm history $RELEASE -n $NAMESPACE | tail -n 2
        echo \"--set 으로 넣은 값: \$(helm get values $RELEASE -n $NAMESPACE -o json)\""
