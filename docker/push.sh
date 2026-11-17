#!/usr/bin/env bash
# 이미지 5개를 linux/amd64로 빌드해 레지스트리에 push (태그 2개: <단계>, <단계>-<커밋>, 단계 기본값 step2.3)
# 단계 바꾸기: STAGE=step2 bash docker/push.sh  (step2 코드에서 올릴 때)
# 레포 맨 위에서:
#   bash docker/push.sh                          # 기본: Docker Hub goungbast251 (= docker.io/goungbast251)
#   bash docker/push.sh localhost:5001           # 연습용 로컬 레지스트리
#   bash docker/push.sh ghcr.io/goungbast251     # GitHub 레지스트리
# 일부 이미지만: IMAGES="sensor-worker dashboard-api web" bash docker/push.sh  (이름에서 iot- 뺀 것)
# 먼저 docker login 이 되어 있어야 한다 (docs/step2-runbook.md 7장)
set -euo pipefail
cd "$(dirname "$0")/.."
REG="${1:-goungbast251}"
PLATFORM="${PLATFORM:-linux/amd64}"           # EKS 노드(x86_64)에서 돌 수 있게
STAGE="${STAGE:-step2.3}"                    # 어느 단계 이미지인지
TAG="$STAGE-$(git rev-parse --short HEAD)"     # 어느 커밋으로 만든 이미지인지

ONLY=" ${IMAGES:-local sensor-worker dashboard-api simulator web} "
build() {   # build <이미지 이름> <Dockerfile>
  [[ "$ONLY" == *" ${1#iot-} "* ]] || return 0
  echo "== $REG/$1  ($PLATFORM, 태그 $STAGE · $TAG)"
  docker buildx build --platform "$PLATFORM" -f "$2" -t "$REG/$1:$STAGE" -t "$REG/$1:$TAG" --push .
}
build iot-local          local/Dockerfile
build iot-sensor-worker  services/sensor-worker/Dockerfile
build iot-dashboard-api  services/dashboard-api/Dockerfile
build iot-simulator      simulator/Dockerfile
build iot-web            services/web/Dockerfile

echo
echo "== 레지스트리에 올라간 플랫폼 (unknown/unknown은 빌드 기록이라 무시)"
for n in iot-local iot-sensor-worker iot-dashboard-api iot-simulator iot-web; do
  [[ "$ONLY" == *" ${n#iot-} "* ]] || continue
  printf '%-45s ' "$REG/$n:$TAG"
  docker buildx imagetools inspect "$REG/$n:$TAG" | awk '/Platform:/ {printf "%s ", $2}'
  echo
done
