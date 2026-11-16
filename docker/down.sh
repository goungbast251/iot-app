#!/usr/bin/env bash
# step2 모두 끄고 지우기 (이미지는 남김). 레포 맨 위에서: bash docker/down.sh
cd "$(dirname "$0")/.."
docker rm -f simulator web dashboard-api sensor-worker bridge tools moto elasticmq dynamodb mosquitto 2>/dev/null
docker network rm iot-net 2>/dev/null
docker ps -a --format '{{.Names}}' | grep -E '^(simulator|web|dashboard-api|sensor-worker|bridge|tools|moto|elasticmq|dynamodb|mosquitto)$' || echo "모두 지움"
