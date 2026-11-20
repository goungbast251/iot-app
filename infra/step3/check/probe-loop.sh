#!/usr/bin/env bash
# step3.9 · 3.10 교체 중 요청 실패 세기 (WSL에서 실행)
#   Gateway NodePort(<노드 공인 IP>:30080)로 /api/sensors 와 / 를 번갈아 0.2초마다 부르고,
#   200이 아닌 응답과 연결 실패(000)를 시각과 함께 센다. 끝나면 경로별 요청 · 실패 수를 출력한다.
#
#   사용: bash infra/step3/check/probe-loop.sh [-d 초] [-i 간격] [-l 이름표] [-u 주소]
#     -d  얼마나 돌릴지 (기본 60초). Ctrl+C로 일찍 끝내도 결과는 나온다
#     -i  한 바퀴(두 경로) 뒤 쉬는 시간 (기본 0.2초)
#     -l  결과 줄에 붙일 이름 (예: baseline-noprobe). ~/.iot-step3/probe-summary.txt 에 한 줄씩 쌓인다
#     -u  Gateway 주소 (기본: ssh_config의 worker1 공인 IP:30080)
#   종료 코드: 0 = 실패 0건, 1 = 실패 있음, 2 = 시작 때 이미 접속 안 됨
#   요청마다 User-Agent를 probe-loop/<이름표>/<번호>로 보낸다 → Envoy 접근 로그에서 같은 요청을 찾는다 (3.10 9.4.5)
set -uo pipefail

DUR=60; INT=0.2; LABEL=run; GW=""
while getopts "d:i:l:u:h" o; do
  case $o in
    d) DUR=$OPTARG ;; i) INT=$OPTARG ;; l) LABEL=$OPTARG ;; u) GW=$OPTARG ;;
    *) sed -n '2,12p' "$0"; exit 0 ;;
  esac
done
if [ -z "$GW" ]; then
  ip=$(ssh -G worker1 | awk '/^hostname /{print $2}')
  GW="http://$ip:30080"
fi
PATHS=(/api/sensors /)

# 시작 전 확인: 처음부터 안 되면 교체 탓이 아니므로 세지 않는다
code=$(curl -s -o /dev/null -m 3 -w '%{http_code}' "$GW/api/sensors")
if [ "$code" != 200 ]; then
  echo "시작 실패: $GW/api/sensors → $code (Gateway · 보안 그룹 · 앱 상태 먼저 확인)" >&2
  exit 2
fi

declare -A total=() fail=() codes=()
first_fail=""; last_fail=""; n=0
start=$(date +%s); end=$((start + DUR)); next_report=$((start + 10))
started_at=$(date +%H:%M:%S)
stop=0; trap 'stop=1' INT

echo "probe-loop 시작 $started_at  $GW  (${DUR}초, ${INT}초 간격, 이름 $LABEL)"
while [ "$stop" = 0 ] && [ "$(date +%s)" -lt "$end" ]; do
  for p in "${PATHS[@]}"; do
    n=$((n + 1))
    code=$(curl -s -o /dev/null -m 2 -A "probe-loop/$LABEL/$n" -w '%{http_code}' "$GW$p")
    total[$p]=$(( ${total[$p]:-0} + 1 ))
    if [ "$code" != 200 ]; then
      fail[$p]=$(( ${fail[$p]:-0} + 1 ))
      codes[$code]=$(( ${codes[$code]:-0} + 1 ))
      ts=$(date +%H:%M:%S.%3N)
      [ -n "$first_fail" ] || first_fail=$ts
      last_fail=$ts
      echo "$ts  실패  $p  $code  #$n"
    fi
  done
  now=$(date +%s)
  if [ "$now" -ge "$next_report" ]; then
    t=0; f=0; for p in "${PATHS[@]}"; do t=$((t + ${total[$p]:-0})); f=$((f + ${fail[$p]:-0})); done
    echo "$(date +%H:%M:%S)  진행 $((now - start))초  요청 $t · 실패 $f"
    next_report=$((now + 10))
  fi
  sleep "$INT"
done
trap - INT

ended_at=$(date +%H:%M:%S)
t=0; f=0
echo
echo "== probe-loop 결과 ($LABEL) =="
echo "주소      $GW"
echo "시간      $started_at ~ $ended_at"
for p in "${PATHS[@]}"; do
  printf '%-13s 요청 %d · 실패 %d\n' "$p" "${total[$p]:-0}" "${fail[$p]:-0}"
  t=$((t + ${total[$p]:-0})); f=$((f + ${fail[$p]:-0}))
done
printf '합계          요청 %d · 실패 %d\n' "$t" "$f"
if [ "$f" -gt 0 ]; then
  echo "실패 구간   $first_fail ~ $last_fail"
  printf '실패 코드  '; for c in "${!codes[@]}"; do printf '%s ×%d  ' "$c" "${codes[$c]}"; done; echo
  echo "(000 = 연결 실패 · 2초 안에 응답 없음, 503 = Envoy가 보낼 곳이 없거나 연결이 끊김)"
fi

mkdir -p ~/.iot-step3
echo "$(date '+%F %T')  $LABEL  요청 $t  실패 $f" >> ~/.iot-step3/probe-summary.txt
[ "$f" -eq 0 ]
