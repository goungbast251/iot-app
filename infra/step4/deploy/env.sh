# shellcheck shell=bash disable=SC2034  # 변수는 이 파일을 source 하는 스크립트가 쓴다
# step4.0.4 배포 스크립트(helm-upgrade.sh · verify-job.sh)가 함께 읽는 설정. 직접 실행하지 않는다
export AWS_REGION="${AWS_REGION:-ap-northeast-2}"
export AWS_DEFAULT_REGION="$AWS_REGION"
export AWS_PAGER=""

RELEASE=iot
NAMESPACE=iot
CHART_LOCAL=deploy/charts             # 레포 안 (WSL)
CHART_REMOTE=k8s/charts/iot-app       # cp에 복사한 위치 (3.13과 같다)
REPOS=(iot-sensor-worker iot-dashboard-api iot-web iot-simulator)

if [ -n "${AWS_ENDPOINT_URL:-}" ]; then
  echo "AWS_ENDPOINT_URL이 설정돼 있다 (step1 로컬 설정). 새 터미널에서 다시 실행한다." >&2; exit 1
fi
ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
REGISTRY="$ACCOUNT_ID.dkr.ecr.$AWS_REGION.amazonaws.com"

say() { printf '\n== %s\n' "$*"; }

# values.yaml 의 태그: values_tag image → image.tag, values_tag verify → verify.tag
values_tag() {
  awk -v sect="$1" '$0 ~ "^"sect":" {f=1; next} f && /^[^ #]/ {f=0} f && /^  tag:/ {print $2; exit}' \
    "$CHART_LOCAL/iot-app/values.yaml"
}
