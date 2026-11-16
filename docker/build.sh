#!/usr/bin/env bash
# 이미지 5개 만들기. 레포 맨 위에서: bash docker/build.sh
# 태그는 지금 단계(step2.2). 다른 태그로: TAG=실험 bash docker/build.sh
# (step2 이미지는 지우지 않고 비교용으로 남긴다. step2 코드로 다시 만들려면 docs/step2-runbook.md 1장)
set -euo pipefail
cd "$(dirname "$0")/.."
TAG="${TAG:-step2.2}"
docker build -f local/Dockerfile                  -t iot-local:$TAG .
docker build -f services/sensor-worker/Dockerfile -t iot-sensor-worker:$TAG .
docker build -f services/dashboard-api/Dockerfile -t iot-dashboard-api:$TAG .
docker build -f simulator/Dockerfile              -t iot-simulator:$TAG .
docker build -f services/web/Dockerfile           -t iot-web:$TAG .
docker images --format '{{.Repository}}:{{.Tag}}  {{.Size}}' | grep ":$TAG"
