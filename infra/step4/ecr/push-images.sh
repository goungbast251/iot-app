#!/usr/bin/env bash
# step4.0.2 이미지 4개를 linux/amd64로 빌드해 ECR에 push (태그 = Git 커밋 앞 7자리)
#   빌드 재료(services · simulator · schema · .dockerignore)에 커밋하지 않은 변경이 있으면 멈춘다 (태그 = 커밋이므로)
#   그 태그가 ECR에 이미 있으면 건너뛴다 (IMMUTABLE이라 같은 태그로 다시 올릴 수 없다)
#   push 뒤 스캔이 끝나기를 기다려 심각도별 개수를 보여 준다
# 실행: bash infra/step4/ecr/push-images.sh   (레포 맨 위, WSL)
#   일부만: IMAGES="sensor-worker web" bash infra/step4/ecr/push-images.sh   (이름에서 iot- 뺀 것)
set -euo pipefail
# shellcheck source-path=SCRIPTDIR source=env.sh
source "$(dirname "$0")/env.sh"
cd "$(dirname "$0")/../../.."

if [ -n "${AWS_ENDPOINT_URL:-}" ]; then
  echo "AWS_ENDPOINT_URL이 설정돼 있다 (step1 로컬 설정). 새 터미널에서 다시 실행한다." >&2; exit 1
fi

# 이미지 이름(iot- 뺀 것) → Dockerfile. 빌드 재료는 모두 레포 맨 위(.)
declare -A DOCKERFILE=(
  [sensor-worker]=services/sensor-worker/Dockerfile
  [dashboard-api]=services/dashboard-api/Dockerfile
  [web]=services/web/Dockerfile
  [simulator]=simulator/Dockerfile
)
ORDER=(sensor-worker dashboard-api web simulator)
ONLY=" ${IMAGES:-${ORDER[*]}} "
PLATFORM="linux/amd64"   # EC2 · EKS 노드(x86_64)

dirty=$(git status --porcelain -- services simulator schema .dockerignore)
if [ -n "$dirty" ]; then
  echo "빌드 재료에 커밋하지 않은 변경이 있다. 태그(커밋)와 이미지 내용이 달라지므로 멈춘다:" >&2
  echo "$dirty" >&2
  echo "→ 커밋하거나 되돌린 뒤 다시 실행한다." >&2
  exit 1
fi
TAG=$(git rev-parse --short=7 HEAD)
REV=$(git rev-parse HEAD)
ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
REGISTRY="$ACCOUNT_ID.dkr.ecr.$AWS_REGION.amazonaws.com"
echo "계정 $ACCOUNT_ID · 리전 $AWS_REGION · 커밋 $TAG"

say "1/4 ECR 로그인 ($REGISTRY, 12시간 유효)"
if ! out=$(aws ecr get-login-password | docker login --username AWS --password-stdin "$REGISTRY" 2>&1); then
  echo "$out" >&2; exit 1
fi
echo "$out" | grep -i 'login succeeded'   # 경고(비밀번호가 암호화 없이 저장됨)는 숨긴다. 토큰은 12시간 뒤 만료

say "2/4 빌드 · push ($PLATFORM, 태그 $TAG)"
for n in "${ORDER[@]}"; do
  [[ "$ONLY" == *" $n "* ]] || continue
  repo="iot-$n"; img="$REGISTRY/$repo:$TAG"
  if aws ecr describe-images --repository-name "$repo" --image-ids imageTag="$TAG" > /dev/null 2>&1; then
    echo "있음      $repo:$TAG (같은 커밋 이미지가 이미 ECR에 있다 → 건너뜀)"; continue
  fi
  echo "빌드 중   $repo ..."
  # --provenance=false: 빌드 기록(attestation)을 따로 붙이지 않는다 → 태그 하나 = 이미지 하나 (스캔 · 자동 삭제 규칙이 단순해진다)
  docker build --platform "$PLATFORM" --provenance=false \
    --label "org.opencontainers.image.revision=$REV" \
    -f "${DOCKERFILE[$n]}" -t "$img" --quiet . > /dev/null
  docker push --quiet "$img" > /dev/null
  echo "올림      $repo:$TAG ($(docker image inspect --format '{{.Os}}/{{.Architecture}} · 사용자 {{.Config.User}}' "$img"))"
done

say "3/4 스캔 결과 (push 때 스캔, 끝날 때까지 기다림)"
echo "IMAGE              STATUS    CRITICAL HIGH MEDIUM LOW (그 밖)"
for n in "${ORDER[@]}"; do
  [[ "$ONLY" == *" $n "* ]] || continue
  repo="iot-$n"
  aws ecr wait image-scan-complete --repository-name "$repo" --image-id imageTag="$TAG" 2> /dev/null || true
  findings=$(aws ecr describe-image-scan-findings --repository-name "$repo" --image-id imageTag="$TAG" \
    --output json 2> /dev/null) || findings='{"imageScanStatus": {"status": "없음"}}'
  echo "$findings" | python3 -c '
import json, sys
d = json.load(sys.stdin)
st = d.get("imageScanStatus", {}).get("status", "?")
c = d.get("imageScanFindings", {}).get("findingSeverityCounts", {})
main = ["CRITICAL", "HIGH", "MEDIUM", "LOW"]
rest = sum(v for k, v in c.items() if k not in main)
print(f"{sys.argv[1]:<18} {st:<9} " + " ".join(f"{c.get(k, 0):>{len(k)}}" for k in main) + f" ({rest})")
' "$repo"
done

say "4/4 ECR에 올라간 이미지 (태그 $TAG)"
echo "IMAGE              TAG       SIZE(MB)  DIGEST"
for n in "${ORDER[@]}"; do
  [[ "$ONLY" == *" $n "* ]] || continue
  repo="iot-$n"
  read -r size digest < <(aws ecr describe-images --repository-name "$repo" --image-ids imageTag="$TAG" \
    --query 'imageDetails[0].[imageSizeInBytes, imageDigest]' --output text)
  printf '%-18s %-8s %9.1f  %s\n' "$repo" "$TAG" "$(awk -v b="$size" 'BEGIN { print b / 1048576 }')" "${digest:0:19}..."
done

say "완료"
echo "이미지 주소: $REGISTRY/<이름>:$TAG"
echo "  4.0.4에서 values.yaml 의 image.registry · image.tag · verify.tag 에 쓴다"
echo "다음: 안내서 5장 (올라간 것 확인)"
