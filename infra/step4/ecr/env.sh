# shellcheck shell=bash disable=SC2034  # 변수는 이 파일을 source 하는 스크립트가 쓴다
# step4.0.x ECR 스크립트(create · delete-repos.sh · push-images.sh)가 함께 읽는 설정
#   직접 실행하지 않는다. 각 스크립트가 source 로 읽는다

export AWS_REGION="${AWS_REGION:-ap-northeast-2}"
export AWS_DEFAULT_REGION="$AWS_REGION"
export AWS_PAGER=""

ORG="iot"
PROJECT="step4"

# 리포지토리 이름 = chart values.yaml 의 image 이름 (registry/이름:태그 로 렌더링된다)
REPOS=("iot-sensor-worker" "iot-dashboard-api" "iot-web" "iot-simulator")

# 같은 태그로 다시 올리지 못하게 한다 (태그 = Git 커밋 앞 7자리 → 같은 태그 = 같은 이미지)
TAG_MUTABILITY="IMMUTABLE"
# 오래된 이미지 자동 삭제 규칙 (태그 없는 이미지 1일, 그 밖에는 최근 10개만)
LIFECYCLE_FILE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lifecycle-policy.json"

TAGS_KV=("Key=Organization,Value=$ORG" "Key=Project,Value=$PROJECT")

say() { printf '\n== %s\n' "$*"; }
