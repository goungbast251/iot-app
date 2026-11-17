#!/usr/bin/env bash
# 빌드 시간 · 크기 측정 (step2.2에서 만듦, step2.3에서 재료 · 크기 열 보강).
# 이미지 5개 × 경우 4개 (a)~(d)를 차례로 빌드하고 걸린 시간을 표로 남긴다.
#
# 레포 맨 위에서:
#   bash docker/measure.sh                         # 지금 코드(main)를 잼. 결과 이름: now
#   bash docker/measure.sh ../iot-app-step2.1 전    # 다른 폴더에 꺼낸 옛 코드를 잼 (docs/step2x-runbook.md 2.4)
#
# 경우
#   (a) 처음 빌드     : 빌드 캐시를 모두 지운 뒤 빌드 (바탕 이미지 python:3.12 · node:22는 미리 받아 둔 것을 씀)
#   (b) 변경 없음     : 아무것도 안 바꾸고 다시 빌드
#   (c) 소스 한 줄    : 소스 파일 끝에 주석 한 줄을 붙이고 다시 빌드
#   (d) 부품 목록     : 부품 목록 파일(requirements · package.json)만 바꾸고 다시 빌드
# (c) · (d)에서 바꾼 파일은 빌드가 끝나면(중간에 멈춰도) 원래대로 돌려놓는다.
#
# 결과: out/measure/<이름>/times.tsv (시간표), logs/<이미지>-<경우>.log (빌드 기록, CACHED 줄 확인용)
# 주의: (a)마다 docker builder prune -af 로 "빌드 캐시"를 지운다 (이미지는 지우지 않는다).
# 일부 이미지만: IMAGES="sensor-worker dashboard-api web" bash docker/measure.sh  (이름에서 iot- 뺀 것)
# 빌드에 추가 옵션이 필요하면 BUILD_OPTS="--network host ..." bash docker/measure.sh
set -euo pipefail
HERE="$(cd "$(dirname "$0")/.." && pwd)"
REPO="$(cd "${1:-$HERE}" && pwd)"
NAME="${2:-now}"
OUT="$HERE/out/measure/$NAME"
mkdir -p "$OUT/logs"
TSV="$OUT/times.tsv"
read -r -a OPTS <<< "${BUILD_OPTS:-}"
IMAGES_ENV="${IMAGES:-}"   # 아래에서 IMAGES를 표로 다시 쓰므로 먼저 받아 둔다

# 이미지 이름 | Dockerfile | (c)에서 바꿀 소스 파일 | (c)에 붙일 주석
IMAGES=(
  "iot-local|local/Dockerfile|local/rule_bridge.py|#"
  "iot-sensor-worker|services/sensor-worker/Dockerfile|services/sensor-worker/app/main.py|#"
  "iot-dashboard-api|services/dashboard-api/Dockerfile|services/dashboard-api/app/main.py|#"
  "iot-simulator|simulator/Dockerfile|simulator/sim/__main__.py|#"
  "iot-web|services/web/Dockerfile|services/web/src/App.jsx|//"
)

# (d)에서 바꿀 부품 목록 파일
list_file() {
  case "$1" in
    iot-local)         if [ -f "$REPO/local/requirements-bridge.txt" ]; then echo local/requirements-bridge.txt
                       else echo local/requirements.txt; fi ;;   # step2.1까지는 따로 된 목록이 없다
    iot-sensor-worker) echo services/sensor-worker/requirements.txt ;;
    iot-dashboard-api) echo services/dashboard-api/requirements.txt ;;
    iot-simulator)     echo simulator/requirements.txt ;;
    iot-web)           echo services/web/package.json ;;
  esac
}

# 바꾼 파일 되돌리기 (백업 → 원래 자리)
BACKUP="$(mktemp -d)"
restore() { for f in "$BACKUP"/*; do [ -e "$f" ] || continue; cp "$f" "$REPO/$(basename "$f" | tr '%' '/')"; rm "$f"; done; }
trap 'restore; rm -rf "$BACKUP"' EXIT
backup() { cp "$REPO/$1" "$BACKUP/$(echo "$1" | tr '/' '%')"; }

# build <이미지> <Dockerfile> <경우> → 걸린 초를 출력
build() {
  local log="$OUT/logs/$1-$3.log" s e
  s=$(date +%s.%N)
  docker build --progress=plain "${OPTS[@]}" -f "$REPO/$2" -t "$1:measure-$NAME" "$REPO" > "$log" 2>&1 \
    || { echo "빌드 실패: $1 ($3) → $log" >&2; tail -20 "$log" >&2; exit 1; }
  e=$(date +%s.%N)
  awk -v s="$s" -v e="$e" 'BEGIN { printf "%.1f", e - s }'
}

printf '이미지\t(a) 처음\t(b) 변경 없음\t(c) 소스 한 줄\t(d) 부품 목록\t(c) CACHED 단계\t크기\t보낸 재료(a)\n' > "$TSV"
ONLY=" $IMAGES_ENV "
for row in "${IMAGES[@]}"; do
  IFS='|' read -r img df src mark <<< "$row"
  if [ "$ONLY" != "  " ] && [[ "$ONLY" != *" ${img#iot-} "* ]]; then continue; fi
  lst=$(list_file "$img")
  echo "== $img"
  docker builder prune -af > /dev/null
  a=$(build "$img" "$df" a);  echo "  (a) 처음        ${a}초"
  b=$(build "$img" "$df" b);  echo "  (b) 변경 없음   ${b}초"
  backup "$src";  echo "$mark measure: 소스 한 줄 변경" >> "$REPO/$src"
  c=$(build "$img" "$df" c);  restore
  echo "  (c) 소스 한 줄  ${c}초  ($src)"
  backup "$lst"
  if [ "$img" = iot-web ]; then   # JSON이라 주석을 못 붙인다 → version 값만 바꾼다 (부품은 그대로)
    sed -i 's/"version": "\([0-9.]*\)"/"version": "\1-measure"/' "$REPO/$lst"
  else
    echo "# measure: 부품 목록 변경" >> "$REPO/$lst"
  fi
  d=$(build "$img" "$df" d);  restore
  echo "  (d) 부품 목록   ${d}초  ($lst)"
  # (c) 빌드 기록에서 다시 쓴 단계(CACHED) 수 / 전체 단계 수 (FROM 줄은 빼고 센다)
  read -r cached steps < <(awk '
    /^#[0-9]+ \[[^]]*[0-9]+\/[0-9]+\]/ {   # 예: "#8 [4/6] RUN ...", 캐시 마운트를 쓰면 "#8 [stage-0 4/6] RUN ..."
      id = substr($1, 2); l = $0; sub(/^#[0-9]+ \[/, "", l); sub(/\].*/, "", l)
      k = split(l, w, " "); split(w[k], nm, "/")
      if (nm[1] + 0 >= 2 && !(id in st)) { st[id] = 1; total++ } }
    / CACHED$/ { if (substr($1, 2) in st) c++ }
    END { print c + 0, total + 0 }' "$OUT/logs/$img-c.log")
  # 크기: 1GB 이상은 GB, 아래는 MB (docker images와 같은 1000 단위)
  size=$(docker image inspect "$img:measure-$NAME" --format '{{.Size}}' \
    | awk '{ m = $1 / 1e6; if (m >= 1000) printf "%.2fGB", m / 1000; else printf "%.0fMB", m }')
  # 보낸 재료(a): docker build 맨 끝 "."에서 Docker로 보낸 파일 크기 (.dockerignore에 적은 것은 빠짐)
  ctx=$(awk '/transferring context:/ { v = $4 } END { print (v == "" ? "-" : v) }' "$OUT/logs/$img-a.log")
  printf '%s\t%s\t%s\t%s\t%s\t%s/%s\t%s\t%s\n' "$img" "$a" "$b" "$c" "$d" "$cached" "$steps" "$size" "$ctx" >> "$TSV"
done

echo
echo "== 결과 ($NAME, $(hostname), $(date '+%Y-%m-%d %H:%M'))  단위: 초"
echo "(a) 처음  (b) 변경 없음  (c) 소스 한 줄  (d) 부품 목록  CACHED(c) = (c)에서 다시 쓴 단계 / 전체 단계(FROM 빼고)"
echo "보낸 재료(a) = (a)에서 Docker로 보낸 빌드 재료 크기 (.dockerignore에 적은 것은 빠짐)"
echo "이미지                (a)    (b)    (c)    (d)  CACHED(c)     크기  보낸 재료(a)"
awk -F'\t' 'NR > 1 { printf "%-18s %6s %6s %6s %6s %10s %8s %12s\n", $1, $2, $3, $4, $5, $6, $7, $8 }' "$TSV"
echo "빌드 기록: $OUT/logs/"
