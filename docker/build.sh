#!/usr/bin/env bash
# step2 이미지 5개 만들기. 레포 맨 위에서: bash docker/build.sh
set -euo pipefail
cd "$(dirname "$0")/.."
TAG=step2
docker build -f local/Dockerfile                  -t iot-local:$TAG .
docker build -f services/sensor-worker/Dockerfile -t iot-sensor-worker:$TAG .
docker build -f services/dashboard-api/Dockerfile -t iot-dashboard-api:$TAG .
docker build -f simulator/Dockerfile              -t iot-simulator:$TAG .
docker build -f services/web/Dockerfile           -t iot-web:$TAG .
docker images --format '{{.Repository}}:{{.Tag}}  {{.Size}}' | grep ":$TAG"
