#!/usr/bin/env bash
# 컨테이너들이 어떤 사용자로 실행 중인지 표로 보여 준다 (step2.1 자료용).
# 레포 맨 위에서, docker/up.sh로 띄운 뒤: bash docker/check-users.sh
#   설정 사용자   = 이미지에 적힌 USER (docker inspect .Config.User). 비어 있으면 root
#   exec 사용자   = docker exec로 들어갔을 때의 사용자 (id 명령 결과)
#   1번 프로세스  = 컨테이너의 주 프로그램(PID 1)이 실제로 도는 UID (/proc/1/status)
#                   예) mosquitto는 root로 시작한 뒤 스스로 mosquitto 사용자로 바꾼다
cd "$(dirname "$0")/.."

echo "| 컨테이너 | 이미지 | 설정 사용자 | exec 사용자 | 1번 프로세스 UID |"
echo "|---|---|---|---|---|"
for c in mosquitto dynamodb elasticmq moto tools bridge sensor-worker dashboard-api web simulator; do
  docker inspect "$c" >/dev/null 2>&1 || continue
  img=$(docker inspect --format '{{.Config.Image}}' "$c")
  cfg=$(docker inspect --format '{{.Config.User}}' "$c")
  who=$(docker exec "$c" sh -c 'echo "$(id -un)($(id -u))"' 2>/dev/null || echo "확인 불가")
  pid1=$(docker exec "$c" sh -c "awk '/^Uid:/{print \$2}' /proc/1/status" 2>/dev/null || echo "확인 불가")
  echo "| $c | $img | ${cfg:-(비어 있음 = root)} | $who | $pid1 |"
done
