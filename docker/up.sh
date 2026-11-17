#!/usr/bin/env bash
# 컨테이너 띄우기 (시뮬레이터 빼고 9개). 레포 맨 위에서: bash docker/up.sh
# 기본 태그는 지금 단계(step2.3). step2 이미지와 비교: IMAGE_TAG=step2 bash docker/up.sh
# 레지스트리에 올린 이미지로 띄우기: IMAGE_PREFIX=goungbast251/ bash docker/up.sh   (Docker Hub)
# 도구 이미지(iot-local)만 다른 태그로: TOOLS_TAG=step2 bash docker/up.sh  (3개 이미지만 새로 만든 경우)
# 시뮬레이터는 명령을 입력받으므로 다른 터미널에서 따로 띄운다 (docs/step2-runbook.md 2.6)
set -euo pipefail
cd "$(dirname "$0")/.."
E=(--network iot-net --env-file docker/env.docker)
P="${IMAGE_PREFIX:-}"           # 비우면 내 컴퓨터에서 만든 이미지 (iot-...:step2.3)
T="${IMAGE_TAG:-step2.3}"
TT="${TOOLS_TAG:-$T}"           # iot-local(초기화 도구 · 브리지) 태그
# web 컨테이너 포트: step2 이미지는 80(root), step2.1부터는 8080(비루트). 내 컴퓨터 쪽은 둘 다 8080
if [ "$T" = step2 ]; then WEB_PORT=80; else WEB_PORT=8080; fi

docker network inspect iot-net >/dev/null 2>&1 || docker network create iot-net

# 1) AWS · IoT Core 대신 쓰는 공개 이미지 4개
docker run -d --name mosquitto --network iot-net -p 1883:1883 eclipse-mosquitto:2.0.20 mosquitto -c /mosquitto-no-auth.conf
docker run -d --name dynamodb  --network iot-net amazon/dynamodb-local:2.5.4 -jar DynamoDBLocal.jar -inMemory -sharedDb
docker run -d --name elasticmq --network iot-net softwaremill/elasticmq-native:1.6.11 -Dnode-address.host=elasticmq
docker run -d --name moto      --network iot-net motoserver/moto:5.1.4

# 2) 도구 컨테이너 → 큐 · 토픽 · 테이블 만들기 (위 4개가 뜰 때까지 잠깐 기다림)
docker run -d --name tools "${E[@]}" ${P}iot-local:$TT sleep infinity
sleep 3
for i in $(seq 1 30); do
  if out=$(docker exec tools python local/init_aws.py 2>&1); then echo "$out"; break; fi
  echo "아직 준비 중... ($i)"; sleep 2
done

# 3) 직접 만든 이미지 4개
docker run -d --name bridge        "${E[@]}" ${P}iot-local:$TT
docker run -d --name sensor-worker "${E[@]}" -p 8081:8081 ${P}iot-sensor-worker:$T
docker run -d --name dashboard-api "${E[@]}" -p 8000:8000 ${P}iot-dashboard-api:$T
docker run -d --name web           --network iot-net -p 8080:$WEB_PORT ${P}iot-web:$T

docker ps --format 'table {{.Names}}\t{{.Status}}\t{{.Ports}}'
