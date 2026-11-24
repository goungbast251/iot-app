#!/usr/bin/env bash
# step4.4 데이터 기록 · 비교 (Pod · 노드를 바꾸기 전과 후)
#   save <이름>             : 지금 데이터를 ~/.iot-step4/data-<이름>.txt 에 적는다
#   compare <이름1> <이름2> : 두 기록을 줄마다 비교한다 (같음 / 다름)
#   적는 것 (= 비교하는 것)
#     DynamoDB  TTL 없는 테이블 4개의 건수 + 내용 지문(sha256 앞 12자리)   ← 클러스터 밖, 앱 Pod가 읽고 쓴다
#     EBS       PVC verify-results 의 볼륨 ID · 가용 영역                  ← 노드가 바뀌어도 같은 디스크인지
#     결과 파일 PVC 안의 verify-*.log 이름 · 크기 · 지문                    ← 디스크 안의 내용
#   참고로만 적는 것 (# 줄, 비교하지 않는다): 시각 · 노드 · Pod 이름 (바뀌는 것이 정상)
#   결과 파일은 verify Job과 같은 사용자(uid 10001 · fsGroup 10001)로 PVC를 붙인 Pod(data-check-results)로 읽고 지운다
#     읽기 전용(readOnly)으로 붙이면 안 된다: 노드(Bottlerocket)는 SELinux를 쓰고, 볼륨은 마지막에 붙은 Pod의
#     라벨이 붙어 있다. 읽기 전용이면 새 Pod 라벨로 바꿔 붙이지 못해 root도 cd /results 가 Permission denied
#     → 쓰기 가능하게 붙이고(라벨을 바꿔 붙인다) 명령은 읽기만 한다 (ls · wc · sha256sum)
#     → verify Job이 도는 중이면 멈춘다 (EBS는 한 노드에만 붙는다, RWO)
# 실행: bash infra/step4/eks/data-check.sh save 전
#       bash infra/step4/eks/data-check.sh compare 전 Pod교체후
set -euo pipefail
# shellcheck source-path=SCRIPTDIR source=env.sh
source "$(dirname "$0")/env.sh"
READER="data-check-results"
file() { echo "$DATA_DIR/data-$1.txt"; }
usage() { echo "사용: $0 save <이름> | compare <이름1> <이름2>" >&2; exit 2; }
cleanup() { k delete pod -n "$NS" "$READER" --ignore-not-found --wait=false > /dev/null 2>&1 || true; }

save() {
  local name=$1 out t
  out=$(file "$name"); mkdir -p "$DATA_DIR"
  trap cleanup EXIT
  say "1/3 DynamoDB (TTL 없는 테이블 ${#DATA_TABLES[@]}개)"
  {
    echo "# 기록 $name $(date '+%F %T')"
    for t in "${DATA_TABLES[@]}"; do
      # 건수 + 내용 지문: 모든 항목을 키 순서로 정렬한 JSON의 sha256 (값이 하나라도 바뀌면 달라진다)
      aws dynamodb scan --table-name "$t" --output json \
        | python3 -c 'import hashlib,json,sys; it=json.load(sys.stdin)["Items"]; s=json.dumps(sorted(it,key=lambda i: json.dumps(i,sort_keys=True)),sort_keys=True); print("dynamodb %-18s 건수 %-5d 지문 %s" % (sys.argv[1], len(it), hashlib.sha256(s.encode()).hexdigest()[:12]))' "$t"
    done
  } > "$out.tmp"
  grep '^dynamodb' "$out.tmp"

  say "2/3 EBS (PVC $PVC_NAME)"
  pv=$(k get pvc -n "$NS" "$PVC_NAME" -o jsonpath='{.spec.volumeName}')
  [ -n "$pv" ] || { echo "PVC $PVC_NAME 가 아직 Bound가 아니다 → 4.3 verify-eks.sh" >&2; exit 1; }
  k get pv "$pv" -o jsonpath="ebs      $PVC_NAME "'{.spec.csi.volumeHandle} · {.spec.capacity.storage} · 가용 영역 {.spec.nodeAffinity.required.nodeSelectorTerms[0].matchExpressions[0].values[0]}{"\n"}' \
    | tee -a "$out.tmp"

  say "3/3 결과 파일 (verify와 같은 uid 10001로 PVC를 붙인 Pod $READER, 읽기만)"
  using=$(k get pods -n "$NS" -o json | python3 -c 'import json,sys; print(" ".join(p["metadata"]["name"] for p in json.load(sys.stdin)["items"] if p["status"].get("phase") in ("Pending","Running") and any((v.get("persistentVolumeClaim") or {}).get("claimName")==sys.argv[1] for v in p["spec"].get("volumes",[]))))' "$PVC_NAME")
  [ -z "$using" ] || { echo "PVC를 쓰는 Pod가 있다 ($using) → verify가 끝난 뒤 다시" >&2; exit 1; }
  cleanup; k wait --for=delete pod -n "$NS" "$READER" --timeout=60s > /dev/null 2>&1 || true
  k apply -f - > /dev/null <<EOF
apiVersion: v1
kind: Pod
metadata: {name: $READER, namespace: $NS, labels: {iot.step4/test: data-check}}
spec:
  automountServiceAccountToken: false
  terminationGracePeriodSeconds: 5
  securityContext:                       # verify Job과 같다 (chart verify-job.yaml)
    runAsNonRoot: true
    runAsUser: 10001
    runAsGroup: 10001
    fsGroup: 10001
    seccompProfile: {type: RuntimeDefault}
  containers:
  - name: ls
    image: $AWS_CLI_IMAGE
    command: ["sh", "-c", "trap 'exit 0' TERM; sleep infinity & wait"]
    securityContext:
      allowPrivilegeEscalation: false
      capabilities: {drop: [ALL]}
    volumeMounts: [{name: results, mountPath: /results}]
    resources:
      requests: {cpu: 50m, memory: 64Mi}
      limits: {memory: 128Mi}
  volumes:
  - name: results
    persistentVolumeClaim: {claimName: $PVC_NAME}
EOF
  echo "  EBS가 붙을 노드를 기다린다 (그 가용 영역에 노드가 없으면 Auto Mode가 만든다, 1 ~ 3분)"
  k wait --for=condition=Ready pod -n "$NS" "$READER" --timeout=5m > /dev/null
  node=$(k get pod -n "$NS" "$READER" -o jsonpath='{.spec.nodeName}')
  # shellcheck disable=SC2016  # Pod 안의 sh 가 푼다
  k exec -n "$NS" "$READER" -- sh -c 'cd /results && for f in verify-*.log; do [ -e "$f" ] || continue; printf "파일     %-36s %6s 바이트 지문 %s\n" "$f" "$(wc -c < "$f")" "$(sha256sum "$f" | cut -c1-12)"; done' \
    | tee -a "$out.tmp"
  n=$(grep -c '^파일' "$out.tmp" || true)
  echo "  (${n}개, 읽은 노드 $node)"
  cleanup

  {
    echo "# 노드 $(k get nodes --no-headers -L topology.kubernetes.io/zone 2>/dev/null | awk '{printf "%s(%s) ", $1, $NF}')"
    echo "# Pod $(k get pods -n "$NS" -l app.kubernetes.io/part-of=iot --no-headers -o custom-columns=N:.metadata.name 2>/dev/null | tr '\n' ' ')"
  } >> "$out.tmp"
  mv "$out.tmp" "$out"
  echo
  echo "기록      $out"
}

compare() {
  local a b; a=$(file "$1"); b=$(file "$2")
  [ -f "$a" ] || { echo "기록 $a 가 없다 → save $1" >&2; exit 1; }
  [ -f "$b" ] || { echo "기록 $b 가 없다 → save $2" >&2; exit 1; }
  say "비교 $1 → $2"
  python3 - "$a" "$b" "$1" "$2" <<'PY'
import sys
def load(p):
    d, info = {}, []
    for line in open(p, encoding="utf-8"):
        line = line.rstrip("\n")
        if not line: continue
        if line.startswith("#"): info.append(line); continue
        kind, key, rest = (line.split(None, 2) + ["", ""])[:3]
        d[f"{kind} {key}"] = rest
    return d, info
(a, ia), (b, ib), na, nb = load(sys.argv[1]), load(sys.argv[2]), sys.argv[3], sys.argv[4]
same = diff = 0
for k in sorted(set(a) | set(b), key=lambda k: (k.split()[0] != "dynamodb", k.split()[0] != "ebs", k)):
    if k not in a:   st = "새로";  diff += k.split()[0] != "파일"   # 결과 파일이 늘어난 것은 정상 (verify를 또 돌렸다)
    elif k not in b: st = "없어짐"; diff += 1
    elif a[k] == b[k]: st = "같음"; same += 1
    else: st = "다름"; diff += 1
    print(f"  {st:<6} {k:<44} {b.get(k, a.get(k))}")
    if st == "다름": print(f"  {'':<6} {'':<44} (전: {a[k]})")
print()
for tag, info in ((na, ia), (nb, ib)):
    for i in info:
        if i.startswith(("# 노드", "# Pod")): print(f"  [{tag}] {i[2:]}")
print()
if diff == 0: print(f"데이터 그대로 ({same}개 같음)")
else: print(f"다른 곳 {diff}개 → 10장 (4.4 runbook)"); sys.exit(1)
PY
}

case "${1:-}" in
  save)    [ $# = 2 ] || usage; save "$2" ;;
  compare) [ $# = 3 ] || usage; compare "$2" "$3" ;;
  *)       usage ;;
esac
