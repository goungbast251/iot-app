# shellcheck shell=bash disable=SC2034  # 변수는 이 파일을 source 하는 스크립트가 쓴다
# step4 배포 스크립트(check-chart.sh · helm-upgrade.sh · verify-job.sh)가 함께 읽는 설정. 직접 실행하지 않는다
#   step4.0.5부터 chart는 iot-manifests 레포에 있다 (iot-app 옆에 clone: ~/iot-cloud/iot-manifests)
export AWS_REGION="${AWS_REGION:-ap-northeast-2}"
export AWS_DEFAULT_REGION="$AWS_REGION"
export AWS_PAGER=""

RELEASE=iot
NAMESPACE=iot
MANIFESTS="${MANIFESTS:-../iot-manifests}"   # iot-app 기준 (WSL)
CHART_LOCAL="$MANIFESTS/charts"       # 이 폴더를 cp:k8s/charts 로 복사한다
VALUES="$CHART_LOCAL/iot-app/values.yaml"
CHART_REMOTE=k8s/charts/iot-app       # cp에 복사한 위치 (3.13과 같다)
REPOS=(iot-sensor-worker iot-dashboard-api iot-web iot-simulator)

if [ -n "${AWS_ENDPOINT_URL:-}" ]; then
  echo "AWS_ENDPOINT_URL이 설정돼 있다 (step1 로컬 설정). 새 터미널에서 다시 실행한다." >&2; exit 1
fi
if [ ! -f "$VALUES" ]; then
  echo "$VALUES 이 없다 → iot-app 옆에 clone 한다: git clone https://github.com/goungbast251/iot-manifests.git ../iot-manifests" >&2; exit 1
fi
ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
REGISTRY="$ACCOUNT_ID.dkr.ecr.$AWS_REGION.amazonaws.com"   # 지금 AWS 계정의 ECR (values.yaml 값과 같아야 한다)

say() { printf '\n== %s\n' "$*"; }

# values.yaml 의 태그: values_tag image → image.tag, values_tag verify → verify.tag
values_tag() { values_get "$1" tag; }

# values.yaml 의 2단 값: values_get image registry → image.registry
values_get() {
  awk -v sect="$1" -v key="$2" '$0 ~ "^"sect":" {f=1; next} f && /^[^ #]/ {f=0} f && $1 == key":" {print $2; exit}' "$VALUES"
}

# Chart.yaml 의 appVersion (따옴표 뺌)
chart_app_version() {
  awk '/^appVersion:/ {gsub(/"/, "", $2); print $2; exit}' "$CHART_LOCAL/iot-app/Chart.yaml"
}

# iot-manifests 의 커밋 (배포 기록용). charts/ 에 커밋 안 한 변경이 있으면 멈춘다
manifests_rev() {
  if [ -n "$(git -C "$MANIFESTS" status --porcelain -- charts)" ]; then
    echo "iot-manifests/charts 에 커밋하지 않은 변경이 있다 → 커밋 · push 한 것만 배포한다" >&2
    git -C "$MANIFESTS" status --short -- charts >&2; return 1
  fi
  git -C "$MANIFESTS" rev-parse --short=7 HEAD
}
