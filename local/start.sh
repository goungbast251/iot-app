#!/usr/bin/env bash
# step1 한 번에 띄우기: 탭 7개(T1~T7) 대신 터미널 하나로 실행
#
#   bash local/start.sh           # 5개를 뒤에서 켜고, 시뮬레이터를 이 터미널 앞에서 실행 (T6 역할)
#   bash local/start.sh verify    # 5개를 켜고 자동 검증(TC-01~16)을 돌린 뒤 전부 끔
#   bash local/start.sh services  # 5개만 켜고 기다림 (시뮬레이터는 다른 탭에서 직접)
#
# 뒤에서 도는 프로그램: T1 moto, T2 init + 브리지, T3 worker, T4 dashboard-api, T5 web
# 로그: out/logs/<이름>.log   (보기: tail -f out/logs/worker.log)
# 끄기: 시뮬레이터에서 quit (또는 Ctrl+C) → 안내서 4.1 순서대로 전부 꺼짐
#       터미널을 닫아 버렸거나 다른 탭에서 끄려면: bash local/stop.sh
set -uo pipefail

MODE="${1:-sim}"
case "$MODE" in sim|verify|services) ;; *)
  echo "사용법: bash local/start.sh [sim|verify|services]"; exit 2 ;;
esac

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
LOG_DIR="$ROOT/out/logs"
mkdir -p "$LOG_DIR"

# 맨 앞 세 줄과 같은 일 (가상환경 + 연습용 설정)
if [ ! -f .venv/bin/activate ]; then
  echo "[오류] .venv가 없습니다. 안내서 1.6을 먼저 하세요."; exit 1
fi
source .venv/bin/activate
source local/env.local.sh

declare -a NAMES=() PIDS=()
PID_FILE="$ROOT/out/pids/start.pid"   # stop.sh가 이 파일로 start.sh를 찾음

port_open() { (exec 3<>"/dev/tcp/127.0.0.1/$1") 2>/dev/null; }

# 이름 + 명령 → 새 프로세스 그룹으로 뒤에서 실행 (npm 아래 vite까지 한 번에 끄려고)
start() {
  local name="$1"; shift
  setsid "$@" >"$LOG_DIR/$name.log" 2>&1 &
  NAMES+=("$name"); PIDS+=("$!")
}

fail() {
  local name="$1"
  echo "[실패] $name — 로그 마지막 20줄 ($LOG_DIR/$name.log):"
  tail -n 20 "$LOG_DIR/$name.log" | sed 's/^/    /'
  exit 1
}

# 프로세스가 살아 있는 동안 조건이 맞을 때까지 기다림
wait_until() {
  local name="$1" timeout="$2"; shift 2
  local pid="${PIDS[${#PIDS[@]}-1]}"
  for ((i = 0; i < timeout * 2; i++)); do
    "$@" && { echo "[완료] $name"; return 0; }
    kill -0 "$pid" 2>/dev/null || fail "$name"
    sleep 0.5
  done
  echo "[시간 초과] $name이 ${timeout}초 안에 준비되지 않았습니다."; fail "$name"
}

http_ok()  { curl -sf -o /dev/null "$1"; }
log_has()  { grep -q "$2" "$LOG_DIR/$1.log"; }

# 끄기: 브리지 → worker → API → web → moto (값이 들어오는 쪽부터, 안내서 4.1)
stop_one() {
  local name="$1" pid="$2" limit="$3"
  kill -0 "$pid" 2>/dev/null || return 0
  [ "$name" = worker ] && echo "  worker 끄는 중 (최대 20초 걸릴 수 있음)..."
  kill -TERM -- "-$pid" 2>/dev/null
  for ((i = 0; i < limit * 2; i++)); do
    kill -0 "$pid" 2>/dev/null || { echo "  꺼짐: $name"; return 0; }
    sleep 0.5
  done
  kill -KILL -- "-$pid" 2>/dev/null
  echo "  강제로 끔: $name"
}

cleanup() {
  trap - EXIT INT TERM
  [ "$(cat "$PID_FILE" 2>/dev/null)" = "$$" ] && rm -f "$PID_FILE"
  [ "${#PIDS[@]}" -eq 0 ] && return
  echo; echo "전부 끄는 중..."
  local order=(bridge worker api web moto)
  for want in "${order[@]}"; do
    for idx in "${!NAMES[@]}"; do
      if [ "${NAMES[$idx]}" = "$want" ]; then
        local limit=5; [ "$want" = worker ] && limit=25   # worker는 최대 20초
        stop_one "$want" "${PIDS[$idx]}" "$limit"
      fi
    done
  done
  echo "끝. 로그는 $LOG_DIR 에 남아 있습니다. (Mosquitto는 켜 둠)"
}
trap cleanup EXIT
trap 'exit 130' INT TERM

# 0. 포트 확인 (안내서 1.9, P6): 이전에 띄운 게 남아 있으면 멈춤
busy=()
for p in 5000 8081 8000 5173; do port_open "$p" && busy+=("$p"); done
if [ "${#busy[@]}" -gt 0 ]; then
  echo "[오류] 이미 쓰는 포트: ${busy[*]} — 전에 띄운 것이 남아 있습니다 (안내서 P6)."
  echo "       끄기: bash local/stop.sh   (그래도 남으면 찾기: sudo lsof -i :${busy[0]})"
  exit 1
fi

mkdir -p "$(dirname "$PID_FILE")"
echo $$ >"$PID_FILE"

# Mosquitto (안내서 2.0)
if ! port_open 1883; then
  echo "Mosquitto 켜는 중 (비밀번호를 물을 수 있음)..."
  sudo service mosquitto start >/dev/null
  for _ in 1 2 3 4 5 6 7 8 9 10; do port_open 1883 && break; sleep 0.5; done
  port_open 1883 || { echo "[실패] Mosquitto가 안 켜집니다 (안내서 P1)."; exit 1; }
fi
echo "[완료] Mosquitto :1883"

# T1 moto
start moto moto_server -p 5000
wait_until "T1 moto :5000" 30 http_ok http://localhost:5000/moto-api/

# T2 init → 브리지
echo "대기 줄 · 장부 만드는 중 (init_aws.py)..."
python local/init_aws.py >"$LOG_DIR/init.log" 2>&1 || { NAMES+=(init); fail init; }
grep -E "새로 만듦|새로 넣음" "$LOG_DIR/init.log" | sed 's/^/    /'
start bridge python -u local/rule_bridge.py
wait_until "T2 브리지 (구독 시작)" 30 log_has bridge "구독 시작"

# T3 worker
start worker bash -c 'cd services/sensor-worker && exec python -u -m app.main'
wait_until "T3 worker :8081" 30 http_ok http://localhost:8081/healthz

# T4 dashboard-api
start api bash -c 'cd services/dashboard-api && exec uvicorn app.main:app --port 8000'
wait_until "T4 dashboard-api :8000" 30 http_ok http://localhost:8000/healthz

# T5 web
start web bash -c 'cd services/web && exec npm run dev'
wait_until "T5 web :5173" 60 http_ok http://localhost:5173/

echo
echo "화면: http://localhost:5173   로그: tail -f out/logs/<moto|bridge|worker|api|web>.log"
echo

cd simulator
case "$MODE" in
  sim)
    echo "T6 시뮬레이터를 켭니다. 여기에 list · set · drop ... 입력, 끝내려면 quit"
    echo "확인 명령(T7)은 다른 탭에서: cd ~/iot-cloud/iot-app && source .venv/bin/activate && source local/env.local.sh"
    python -m sim --publisher mqtt
    ;;
  verify)
    python -m sim.verify
    status=$?
    exit "$status"
    ;;
  services)
    echo "5개가 켜져 있습니다. 시뮬레이터 · 확인 명령은 다른 탭에서. 끄려면 여기서 Ctrl+C"
    while true; do sleep 3600 & wait $!; done
    ;;
esac
