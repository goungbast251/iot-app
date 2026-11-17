#!/usr/bin/env bash
# 이미지 5개 만들기. 레포 맨 위에서: bash docker/build.sh
# 태그는 지금 단계(step2.3). 다른 태그로: TAG=실험 bash docker/build.sh
# 일부 이미지만: IMAGES="sensor-worker dashboard-api web" bash docker/build.sh  (이름에서 iot- 뺀 것)
# (step2 이미지는 지우지 않고 비교용으로 남긴다. step2 코드로 다시 만들려면 docs/step2-runbook.md 1장)
set -euo pipefail
cd "$(dirname "$0")/.."
TAG="${TAG:-step2.3}"
ONLY=" ${IMAGES:-local sensor-worker dashboard-api simulator web} "
build() {   # build <이름(iot- 뺀 것)> <Dockerfile>
  [[ "$ONLY" == *" $1 "* ]] || return 0
  docker build -f "$2" -t "iot-$1:$TAG" .
}
build local         local/Dockerfile
build sensor-worker services/sensor-worker/Dockerfile
build dashboard-api services/dashboard-api/Dockerfile
build simulator     simulator/Dockerfile
build web           services/web/Dockerfile
for n in $ONLY; do docker images --format '{{.Repository}}:{{.Tag}}  {{.Size}}' "iot-$n:$TAG"; done
