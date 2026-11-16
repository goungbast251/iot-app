#!/usr/bin/env bash
# step1 한 번에 끄기
#
#   bash local/stop.sh               # 시뮬레이터 · 브리지 · worker · API · web · moto 끄기 (Mosquitto는 켜 둠)
#   bash local/stop.sh --mosquitto   # Mosquitto까지 끄기
#
# start.sh로 띄웠든, 탭 7개에 하나씩 띄웠든 상관없이 끈다.
# 순서는 안내서 4.1과 같다: 값이 들어오는 쪽부터 (시뮬레이터 → 브리지 → worker → API → web → moto)
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PID_FILE="$ROOT/out/pids/start.pid"
STOP_MOSQUITTO=0
found_any=0
case "${1:-}" in
  "") ;;
  --mosquitto) STOP_MOSQUITTO=1 ;;
  *) echo "사용법: bash local/stop.sh [--mosquitto]"; exit 2 ;;
esac

# 1. start.sh가 돌고 있으면 그쪽에 끄라고 알림 → start.sh가 순서대로 정리함
if [ -f "$PID_FILE" ]; then
  spid="$(cat "$PID_FILE")"
  if kill -0 "$spid" 2>/dev/null && grep -q "start.sh" "/proc/$spid/cmdline" 2>/dev/null; then
    echo "start.sh(PID $spid)에 끄라고 알리는 중... (worker 때문에 최대 20초)"
    # 시뮬레이터를 먼저 끄면 start.sh가 스스로 정리를 시작함
    pkill -TERM -u "$(id -u)" -f "python -m sim( |$)" 2>/dev/null
    kill -TERM "$spid" 2>/dev/null
    found_any=1
    for ((i = 0; i < 80; i++)); do kill -0 "$spid" 2>/dev/null || break; sleep 0.5; done
    if kill -0 "$spid" 2>/dev/null; then echo "  start.sh가 40초 안에 안 끝나서 아래에서 직접 끕니다."
    else echo "  꺼짐: start.sh로 띄운 프로그램 전부"; fi
  fi
  rm -f "$PID_FILE"
fi

# 2. 남은 것 직접 끄기 (탭에 하나씩 띄운 경우도 여기서 꺼짐)
#    이름 | 찾는 패턴(명령줄) | 기다릴 최대 초
targets=(
  "시뮬레이터|python (-u )?-m sim( |\.verify|$)|5"
  "브리지|local/rule_bridge\.py|5"
  "worker|python (-u )?-m app\.main|25"
  "dashboard-api|uvicorn app\.main:app|5"
  "web|npm run dev|node_modules/\.bin/vite|vite$|5"
  "moto|moto_server|5"
)

for t in "${targets[@]}"; do
  name="${t%%|*}"; rest="${t#*|}"
  limit="${rest##*|}"; pattern="${rest%|*}"
  pids="$(pgrep -u "$(id -u)" -f "$pattern" | grep -v "^$$\$" || true)"
  [ -z "$pids" ] && continue
  found_any=1
  [ "$name" = worker ] && echo "  worker 끄는 중 (최대 20초 걸릴 수 있음)..."
  kill -TERM $pids 2>/dev/null
  for ((i = 0; i < limit * 2; i++)); do
    alive=""; for p in $pids; do kill -0 "$p" 2>/dev/null && alive+="$p "; done
    [ -z "$alive" ] && break
    sleep 0.5
  done
  if [ -n "${alive:-}" ]; then
    kill -KILL $alive 2>/dev/null; echo "  강제로 끔: $name"
  else
    echo "  꺼짐: $name"
  fi
  alive=""
done

# 3. Mosquitto (선택)
if [ "$STOP_MOSQUITTO" = 1 ]; then
  sudo service mosquitto stop >/dev/null 2>&1
fi

# 4. 확인: 포트가 비었는지
port_open() { (exec 3<>"/dev/tcp/127.0.0.1/$1") 2>/dev/null; }
if [ "$STOP_MOSQUITTO" = 1 ]; then
  sleep 0.5
  # systemd가 없는 WSL에서는 service stop이 PID 파일을 못 찾아 안 꺼질 때가 있음 → 직접 끔
  if port_open 1883; then
    sudo pkill -TERM -x mosquitto 2>/dev/null
    for _ in 1 2 3 4 5 6; do port_open 1883 || break; sleep 0.5; done
  fi
  if port_open 1883; then echo "[주의] Mosquitto(1883)가 아직 켜져 있습니다. 확인: service mosquitto status"
  else echo "  꺼짐: Mosquitto"; fi
fi
left=()
for p in 5000 8081 8000 5173; do port_open "$p" && left+=("$p"); done
if [ "${#left[@]}" -gt 0 ]; then
  echo "[주의] 아직 쓰는 포트: ${left[*]} — 다른 프로그램일 수 있습니다. 찾기: sudo lsof -i :${left[0]}"
  exit 1
fi
[ "$found_any" = 0 ] && echo "켜져 있는 프로그램이 없습니다."
echo "끝. 포트 5000 · 8081 · 8000 · 5173 모두 비어 있습니다."
[ "$STOP_MOSQUITTO" = 0 ] && echo "(Mosquitto는 켜 둠. 끄려면: bash local/stop.sh --mosquitto)"
exit 0
