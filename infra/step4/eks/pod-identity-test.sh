#!/usr/bin/env bash
# step4.2 Pod Identity 확인 (강의 lab01과 같은 방식, 끝나면 지운다)
#   namespace iot 에 aws-cli Pod 3개를 띄워 Pod 안에서 AWS를 불러 본다 (앱 이미지 · chart는 쓰지 않는다)
#     pi-sensor-worker  : SA sensor-worker (연결됨) → assumed-role, 허용 호출 성공, 허용 안 된 호출 거부
#     pi-dashboard-api  : SA dashboard-api (연결됨) → 위와 같다 (권한이 다르다)
#     pi-none           : SA default (연결 없음)    → 자격 증명을 못 얻는다
#   SA sensor-worker · dashboard-api 가 없으면 잠깐 만들고 끝나면 지운다
#     (4.3에서 chart가 같은 이름의 SA를 만들 때 "이미 있다"로 막히지 않게. 연결은 SA를 지워도 남는다)
#   step3.11 sa-check.sh 와 비교: 그때는 키가 Secret(환경 변수)에 있었고, 지금은 Pod에 키가 없다
#   사용: bash infra/step4/eks/pod-identity-test.sh   (레포 맨 위, WSL. 결과는 /tmp/pod-identity-test.txt 에도)
set -euo pipefail
# shellcheck source-path=SCRIPTDIR source=env.sh
source "$(dirname "$0")/env.sh"
LBL="iot.step4/test=pod-identity"
OUT=/tmp/pod-identity-test.txt
BAD=0
ok()  { printf '  %-6s %-34s %s\n' "$1" "$2" "$3"; }
bad() { ok "$1" "$2" "$3"; BAD=$((BAD + 1)); }

cleanup() {
  k delete pod,serviceaccount -n "$NS" -l "$LBL" --ignore-not-found --wait=true > /dev/null 2>&1 || true
}
trap cleanup EXIT

{
say "1/5 준비"
k get namespace "$NS" > /dev/null 2>&1 || { echo "namespace $NS 가 없다. create-app-config.sh 먼저" >&2; exit 1; }
for app in "${POD_ID_APPS[@]}"; do
  aid=$(aws eks list-pod-identity-associations --cluster-name "$CLUSTER" --namespace "$NS" \
          --service-account "$app" --query 'associations[0].associationId' --output text)
  if [ "$aid" = None ] || [ -z "$aid" ]; then
    echo "연결 $NS/$app 이 없다. create-pod-identity.sh 먼저" >&2; exit 1
  fi
  echo "있음      연결 $NS/$app → $(app_role "$app")"
done

say "2/5 테스트 Pod 3개 배포 ($AWS_CLI_IMAGE)"
man=""
for app in "${POD_ID_APPS[@]}"; do
  if k get serviceaccount -n "$NS" "$app" > /dev/null 2>&1; then
    echo "있음      serviceaccount/$app (그대로 쓰고 지우지 않는다)"
  else
    man+="apiVersion: v1
kind: ServiceAccount
metadata: {name: $app, namespace: $NS, labels: {iot.step4/test: pod-identity}}
automountServiceAccountToken: false
---
"
    echo "만듦      serviceaccount/$app (테스트 동안만)"
  fi
done
for p in pi-sensor-worker:sensor-worker pi-dashboard-api:dashboard-api pi-none:default; do
  man+="apiVersion: v1
kind: Pod
metadata: {name: ${p%%:*}, namespace: $NS, labels: {iot.step4/test: pod-identity}}
spec:
  serviceAccountName: ${p#*:}
  automountServiceAccountToken: false      # chart와 같다 (Kubernetes API 토큰은 붙이지 않는다)
  terminationGracePeriodSeconds: 5
  containers:
  - name: aws-cli
    image: $AWS_CLI_IMAGE
    command: [\"sh\", \"-c\", \"trap 'exit 0' TERM; sleep infinity & wait\"]
    env:
    - {name: AWS_REGION, value: $AWS_REGION}               # Auto Mode Pod는 IMDS로 리전을 못 읽는다
    - {name: AWS_METADATA_SERVICE_TIMEOUT, value: \"2\"}     # 연결 없는 Pod가 IMDS를 오래 기다리지 않게
    - {name: AWS_METADATA_SERVICE_NUM_ATTEMPTS, value: \"1\"}
    resources:
      requests: {cpu: 100m, memory: 128Mi}
      limits: {memory: 256Mi}
---
"
done
k apply -f - > /dev/null <<< "$man"
echo "배포함    pod/pi-sensor-worker · pi-dashboard-api · pi-none (노드가 없으면 Auto Mode가 만든다, 1 ~ 3분)"
k wait --for=condition=Ready pod -n "$NS" -l "$LBL" --timeout=5m > /dev/null
echo "Ready     3개"

say "3/5 EKS가 Pod에 넣은 것 (매니페스트에는 AWS_REGION 등만 적었다)"
for pod in pi-sensor-worker pi-dashboard-api pi-none; do
  envs=$(k get pod -n "$NS" "$pod" -o jsonpath='{range .spec.containers[0].env[*]}{.name}{" "}{end}' \
         | tr ' ' '\n' | grep '^AWS_CONTAINER_' | tr '\n' ' ' || true)
  vol=$(k get pod -n "$NS" "$pod" -o jsonpath='{.spec.volumes[*].name}' | tr ' ' '\n' | grep -m1 '^eks-pod-identity-token$' || true)
  printf '  %-17s 환경 변수: %-70s 볼륨: %s\n' "$pod" "${envs:-(없음)}" "${vol:-(없음)}"
done

say "4/5 Pod 안에서 AWS 부르기"
# Pod 안에서 명령 하나 실행 (출력 + 종료 코드. 실패해도 스크립트를 멈추지 않는다)
run() { local pod=$1; shift; k exec -n "$NS" "$pod" -- "$@" 2>&1; }
who() {     # 연결된 역할의 임시 자격 증명인지 (sts get-caller-identity 는 권한 없이 된다)
  local pod=$1 role=$2 out rc
  echo "[$pod]"
  out=$(run "$pod" aws sts get-caller-identity --query Arn --output text) && rc=0 || rc=$?
  if [ $rc = 0 ] && grep -q "assumed-role/$role/" <<< "$out"; then ok 성공 "나는 누구 (sts)" "$out"
  else bad 이상 "나는 누구 (sts)" "$(head -c 200 <<< "$out")"; fi
}
allow() {   # 정책에 있는 호출 → 성공해야 한다
  local pod=$1 desc=$2 out rc; shift 2
  out=$(run "$pod" "$@") && rc=0 || rc=$?
  if [ $rc = 0 ]; then ok 성공 "$desc" "$(head -c 120 <<< "$out")"
  else bad 이상 "$desc" "$(grep -m1 -o 'An error occurred.*' <<< "$out" | head -c 160)"; fi
}
deny() {    # 정책에 없는 호출 → 거부여야 한다
  #   SQS는 권한이 없으면 AccessDenied 대신 NonExistentQueue("큐가 없거나 권한이 없다")로 답한다 (큐가 있는지도 숨긴다)
  #   큐가 실제로 있는지는 sensor-worker의 허용 호출(get-queue-url 성공)로 같은 실행에서 확인한다
  local pod=$1 desc=$2 out rc; shift 2
  out=$(run "$pod" "$@") && rc=0 || rc=$?
  if [ "$rc" != 0 ] && grep -qE 'AccessDenied|not authorized' <<< "$out"; then ok 거부 "$desc" "AccessDenied (정상: 정책에 없다)"
  elif [ "$rc" != 0 ] && grep -q 'NonExistentQueue' <<< "$out"; then ok 거부 "$desc" "NonExistentQueue (정상: SQS는 권한이 없으면 이렇게 답한다)"
  else bad 이상 "$desc" "$(head -c 160 <<< "$out")"; fi
}
who   pi-sensor-worker "$(app_role sensor-worker)"
allow pi-sensor-worker "sqs get-queue-url" \
  aws sqs get-queue-url --queue-name iot-ingest-queue --query QueueUrl --output text
deny  pi-sensor-worker "dynamodb scan iot_sensor_state" \
  aws dynamodb scan --table-name iot_sensor_state --select COUNT
who   pi-dashboard-api "$(app_role dashboard-api)"
allow pi-dashboard-api "dynamodb scan iot_thresholds" \
  aws dynamodb scan --table-name iot_thresholds --select COUNT --query Count --output text
deny  pi-dashboard-api "sqs get-queue-url" \
  aws sqs get-queue-url --queue-name iot-ingest-queue
echo "[pi-none]"
t=$(date +%s)
out=$(run pi-none aws sts get-caller-identity) && rc=0 || rc=$?
if [ "$rc" != 0 ] && grep -q 'Unable to locate credentials' <<< "$out"; then
  ok 없음 "자격 증명 (SA default)" "Unable to locate credentials ($(( $(date +%s) - t ))초, 정상: 연결 없음)"
else bad 이상 "자격 증명 (SA default)" "$(head -c 160 <<< "$out")"; fi

say "5/5 테스트 지우기"
cleanup
echo "지움      pod 3개 · 테스트 동안 만든 serviceaccount (연결은 남는다 → 4.3에서 chart의 SA가 쓴다)"
echo
if [ "$BAD" = 0 ]; then echo "Pod Identity 확인 통과"; else echo "예상과 다른 결과 ${BAD}개 → 11장 (4.2 runbook)"; exit 1; fi
} 2>&1 | tee "$OUT" || rc=$?
echo "(결과 파일 $OUT)"
exit "${rc:-0}"
