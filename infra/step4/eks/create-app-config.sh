#!/usr/bin/env bash
# step4.2 namespace iot와 chart 밖 설정 (EKS용. step3의 deploy/kubectl/create-secrets.sh 를 EKS에 맞게)
#   1. namespace iot        : deploy/raw/00-namespace.yaml (step3와 같은 파일)
#   2. Secret iot-device-cert : verify Job의 IoT 인증서 3개 (4.5에서 Secrets Manager로 옮기기 전까지)
#      4.5 뒤(비밀 iot/verify-device-cert 가 있으면) 만들지 않는다 → 다시 실행해도 지운 Secret이 살아나지 않는다
#      ConfigMap iot-aws       : ALERT_TOPIC_ARN · SIM_MQTT_HOST (계정 ID · 엔드포인트라 Git에 넣지 않는다)
#      값은 레포 밖 ~/.iot-step3/ 에서 읽고 파일로 남기지 않는다 (step3와 같다)
#      ✗ Secret aws-sensor-worker · aws-dashboard-api (IAM 사용자 키) 는 만들지 않는다 → Pod Identity
#      ✗ AWS_REGION 은 넣지 않는다 → chart ConfigMap iot-app-config 에 이미 있다 (앱 boto3가 그 값을 쓴다)
#   3. PVC verify-results    : deploy/kubectl/pvc-verify-results-eks.yaml (StorageClass ebs)
#   여러 번 실행해도 된다 (server-side apply. 손으로 바꾼 값도 파일 값으로 되돌린다)
# 실행: bash infra/step4/eks/create-app-config.sh   (레포 맨 위, WSL)
set -euo pipefail
# shellcheck source-path=SCRIPTDIR source=env.sh
source "$(dirname "$0")/env.sh"
REPO="$(cd "$EKS_DIR/../../.." && pwd)"
S="$STEP3_STATE"
FM="iot-step4-config"          # server-side apply field manager
mark() { if k get "$1" -n "$NS" "$2" > /dev/null 2>&1; then echo "있음"; else echo "만듦"; fi; }

for f in certs/AmazonRootCA1.pem certs/device.pem.crt certs/private.pem.key aws.env; do
  [ -s "$S/$f" ] || { echo "$S/$f 가 없다. step3.5 create-resources.sh 로 만든 폴더가 필요하다 → 11장 (4.2 runbook)" >&2; exit 1; }
done

say "1/3 namespace $NS"
if k get namespace "$NS" > /dev/null 2>&1; then w=있음; else w=만듦; fi
k apply -f "$REPO/deploy/raw/00-namespace.yaml" > /dev/null
echo "$w      namespace/$NS"

say "2/3 Secret · ConfigMap (값은 $S 에서)"
if sm_exists; then SM=1; ws="안 만듦"; else SM=0; ws=$(mark secret iot-device-cert); fi
wc=$(mark configmap iot-aws)
python3 - "$S" "$NS" "$SM" <<'EOF' | k apply --server-side --force-conflicts --field-manager="$FM" -f - > /dev/null
import base64, json, sys
from pathlib import Path

s, ns, sm = Path(sys.argv[1]), sys.argv[2], sys.argv[3] == "1"
labels = {"app.kubernetes.io/part-of": "iot", "iot.step4/managed-by": "create-app-config.sh"}

def env_file(path):
    out = {}
    for line in path.read_text().splitlines():
        line = line.strip()
        if line and not line.startswith("#") and "=" in line:
            k, v = line.split("=", 1)
            out[k] = v
    return out

certs = s / "certs"
docs = [] if sm else [   # 4.5 뒤에는 Secrets Manager (create-secret.sh)
    {"apiVersion": "v1", "kind": "Secret", "type": "Opaque",
     "metadata": {"name": "iot-device-cert", "namespace": ns, "labels": labels},
     "data": {n: base64.b64encode((certs / n).read_bytes()).decode()
              for n in ("AmazonRootCA1.pem", "device.pem.crt", "private.pem.key")}},
]
aws = env_file(s / "aws.env")
docs.append({"apiVersion": "v1", "kind": "ConfigMap",
             "metadata": {"name": "iot-aws", "namespace": ns, "labels": labels},
             "data": {"ALERT_TOPIC_ARN": aws["ALERT_TOPIC_ARN"], "SIM_MQTT_HOST": aws["IOT_ENDPOINT"]}})
print(json.dumps({"apiVersion": "v1", "kind": "List", "items": docs}))
EOF
if [ "$SM" = 1 ]; then echo "$ws    secret/iot-device-cert   (4.5: Secrets Manager $VERIFY_SECRET_ID 를 쓴다)"
else echo "$ws      secret/iot-device-cert   (인증서 3개)"; fi
echo "$wc      configmap/iot-aws        (ALERT_TOPIC_ARN · SIM_MQTT_HOST)"
for old in aws-sensor-worker aws-dashboard-api; do
  if k get secret -n "$NS" "$old" > /dev/null 2>&1; then
    echo "주의      secret/$old 가 있다. EKS에서는 쓰지 않는다 (키가 Pod Identity보다 먼저 쓰인다) → 11장 (4.2 runbook)"
  else
    echo "안 만듦    secret/$old (Pod Identity로 대체)"
  fi
done

say "3/3 PVC verify-results (StorageClass $SC_NAME)"
wp=$(mark pvc verify-results)
k apply -f "$REPO/deploy/kubectl/pvc-verify-results-eks.yaml" > /dev/null
echo "$wp      pvc/verify-results"
k get pvc -n "$NS" verify-results
echo "Pending 이 정상이다 (WaitForFirstConsumer: 4.3에서 verify Job이 처음 놓일 때 EBS가 생긴다)"

echo
echo "== 확인 (값은 보이지 않고 이름 · 개수만)"
k get secret,configmap -n "$NS" -l iot.step4/managed-by=create-app-config.sh
