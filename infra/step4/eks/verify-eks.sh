#!/usr/bin/env bash
# step4.3 verify Job (TC-01 ~ 16)을 EKS에서 ALB 주소로 실행 (alb-check.sh 다음)
#   EC2(infra/step4/deploy/verify-job.sh)와 같은 Job을 렌더링만 해서 kubectl create (release 밖, 실행마다 새 Job)
#   다른 점: DASHBOARD_API_URL = http://<ALB 주소> (verify.apiUrl) → 클러스터 안 Pod가 NAT → ALB → 앱으로 부른다
#            결과 PVC verify-results 는 ebs → 첫 실행 때 EBS가 생기고 Bound 가 된다 (4.2)
#   WSL의 simulator가 켜져 있으면 결과가 섞이므로 먼저 끈다
# 실행: bash infra/step4/eks/verify-eks.sh   (레포 맨 위, WSL. 10 ~ 15분)
set -euo pipefail
cd "$(dirname "$0")/../../.."
# shellcheck source-path=SCRIPTDIR source=env.sh
source infra/step4/eks/env.sh
# shellcheck source=infra/step4/deploy/env.sh
source infra/step4/deploy/env.sh
VALUES_EKS="$CHART_LOCAL/iot-app/values-eks.yaml"

say "1/4 준비"
ADDR=$(k get gateway "$GATEWAY_NAME" -n "$NAMESPACE" -o jsonpath='{.status.addresses[0].value}' 2>/dev/null || true)
[ -n "$ADDR" ] || { echo "ALB 주소가 없다 → deploy.sh · alb-check.sh 먼저" >&2; exit 1; }
c=$(curl -s -o /dev/null -m 10 -w '%{http_code}' "http://$ADDR/api/thresholds")
[ "$c" = 200 ] || { echo "WSL → ALB /api/thresholds 가 $c 이다 → alb-check.sh" >&2; exit 1; }
echo "ALB       http://$ADDR (/api/thresholds 200)"
pkill -f 'python -m sim' 2> /dev/null && sleep 2 || true
if pgrep -f 'python -m sim' > /dev/null; then echo "simulator가 아직 켜져 있다" >&2; exit 1; fi
echo "꺼짐      WSL simulator"

say "2/4 verify Job 만들기 (DASHBOARD_API_URL = ALB)"
# 렌더링에는 허용 IP가 필요하다 (gateway 템플릿의 검사) → 이 Job만 뽑으므로 검사용 문서 주소를 넣는다
JOB=$(helm template "$RELEASE" "$CHART_LOCAL/iot-app" -n "$NAMESPACE" -f "$VALUES_EKS" \
        --set-json 'gateway.alb.sourceRanges=["192.0.2.1/32"]' \
        --set verify.job=true --set "verify.apiUrl=http://$ADDR" \
        --show-only templates/verify-job.yaml | k create -f - -o name)
echo "만듦      $JOB"
k get -n "$NAMESPACE" "$JOB" -o jsonpath='{range .spec.template.spec.containers[0].env[?(@.name=="DASHBOARD_API_URL")]}  {.name}={.value}{"\n"}{end}'
# 4.5: 인증서를 어디서 받는지 (init container fetch-cert 가 있으면 Secrets Manager)
init=$(k get -n "$NAMESPACE" "$JOB" -o jsonpath='{.spec.template.spec.initContainers[*].name}')
if [ "$init" = fetch-cert ]; then
  echo "  인증서 = Secrets Manager $(k get -n "$NAMESPACE" "$JOB" -o jsonpath='{.spec.template.spec.initContainers[0].env[?(@.name=="SECRET_ID")].value}') (init container fetch-cert → 메모리 볼륨 /certs)"
else
  echo "  인증서 = K8s Secret $(k get -n "$NAMESPACE" "$JOB" -o jsonpath='{.spec.template.spec.volumes[?(@.name=="certs")].secret.secretName}')"
fi

say "3/4 결과 (노드 · EBS 준비 1 ~ 3분 + 검증 10분 안팎)"
SEL="batch.kubernetes.io/job-name=${JOB#job.batch/}"
for _ in $(seq 1 60); do        # Pod가 시작해 로그가 나올 때까지 (EBS가 처음 붙는 시간 포함)
  k logs -n "$NAMESPACE" "$JOB" -c verify --tail=1 > /dev/null 2>&1 && break
  ic=$(k get pods -n "$NAMESPACE" -l "$SEL" \
         -o jsonpath='{.items[0].status.initContainerStatuses[0].state.terminated.exitCode}' 2>/dev/null || true)
  if [ -n "$ic" ] && [ "$ic" != 0 ]; then    # 4.5: 인증서를 못 받으면 verify가 시작하지 않는다
    echo "init container fetch-cert 실패 (종료 코드 $ic) → 10장 (4.5 runbook)"
    k logs -n "$NAMESPACE" -l "$SEL" -c fetch-cert --tail=20 || true
    exit 1
  fi
  sleep 5
done
if [ "$init" = fetch-cert ]; then
  k logs -n "$NAMESPACE" -l "$SEL" -c fetch-cert --tail=10 2>/dev/null | grep -m1 '받음' | sed 's/^/  /' || true
fi
LOG=$(mktemp); trap 'rm -f "$LOG"' EXIT
k logs -n "$NAMESPACE" -f "$JOB" -c verify --tail=-1 > "$LOG" 2>&1 || true
grep -E '^결과|FAIL' "$LOG" || true
for _ in $(seq 1 12); do        # Job 상태가 Complete / Failed 로 바뀔 때까지 (최대 1분)
  st=$(k get -n "$NAMESPACE" "$JOB" -o jsonpath='{.status.conditions[?(@.status=="True")].type}' 2>/dev/null || true)
  case " $st " in *" Complete "*|*" Failed "*) break ;; esac; sleep 5
done
k get -n "$NAMESPACE" "$JOB" -o custom-columns=NAME:.metadata.name,STATUS:.status.conditions[-1].type
if ! grep -q '^결과: .*16개 중 16개 통과' "$LOG"; then
  # 실패하면 걸러 내지 않고 그대로 보여 준다 (Traceback · 연결 실패 · /results 쓰기 실패도 보이게)
  code=$(k get pods -n "$NAMESPACE" -l "batch.kubernetes.io/job-name=${JOB#job.batch/}" \
           -o jsonpath='{.items[0].status.containerStatuses[0].state.terminated.exitCode}' 2>/dev/null || true)
  echo "-- 로그 마지막 30줄 (종료 코드 ${code:-?}: 1 실패 · 2 연결 실패 · 3 /results에 못 씀) → 10장"
  tail -n 30 "$LOG"
fi

say "4/4 결과 파일 PVC (ebs)"
k get pvc -n "$NAMESPACE" verify-results
pv=$(k get pvc -n "$NAMESPACE" verify-results -o jsonpath='{.spec.volumeName}')
if [ -n "$pv" ]; then
  k get pv "$pv" -o jsonpath='  EBS {.spec.csi.volumeHandle} · {.spec.capacity.storage} · 가용 영역 {.spec.nodeAffinity.required.nodeSelectorTerms[0].matchExpressions[0].values[0]}{"\n"}'
fi
k get pods -n "$NAMESPACE" -l "batch.kubernetes.io/job-name=${JOB#job.batch/}" \
  -o custom-columns=POD:.metadata.name,NODE:.spec.nodeName,IMAGE:.spec.containers[0].image
