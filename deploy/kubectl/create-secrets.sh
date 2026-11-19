#!/usr/bin/env bash
# shellcheck disable=SC2029  # $NS 는 일부러 WSL 쪽에서 풀어 cp로 보낸다
# step3.6 chart 밖에서 직접 관리하는 것: Secret 3개 + ConfigMap iot-aws
#   값은 레포 밖 ~/.iot-step3/ (3.5 create-resources.sh 가 만듦)에서 읽고, 파일로 남기지 않고 cp의 kubectl로 바로 넘긴다
#     Secret aws-sensor-worker · aws-dashboard-api : keys/aws-<앱>.env (AWS_ACCESS_KEY_ID · AWS_SECRET_ACCESS_KEY)
#     Secret iot-device-cert                       : certs/AmazonRootCA1.pem · device.pem.crt · private.pem.key (verify Job)
#     ConfigMap iot-aws                            : ALERT_TOPIC_ARN · SIM_MQTT_HOST (계정 ID · 엔드포인트라 Git에 넣지 않음)
#   Helm · Kustomize로 바꿔도(3.12 · 3.13) 지워지지 않게 chart 밖에 둔다 (11/18 결정)
#   여러 번 실행해도 된다 (server-side apply. 손으로 바꾼 값도 파일 값으로 되돌린다)
# 실행: bash deploy/kubectl/create-secrets.sh   (WSL, 레포 맨 위에서. 네임스페이스 iot가 먼저 있어야 한다)
set -euo pipefail

S="$HOME/.iot-step3"
NS="iot"
for f in keys/aws-sensor-worker.env keys/aws-dashboard-api.env \
         certs/AmazonRootCA1.pem certs/device.pem.crt certs/private.pem.key aws.env; do
  [ -s "$S/$f" ] || { echo "$S/$f 가 없다. 3.5 create-resources.sh 를 먼저 실행한다" >&2; exit 1; }
done
ssh cp "kubectl get namespace $NS -o name" > /dev/null || { echo "네임스페이스 $NS 가 없다. deploy/raw/00-namespace.yaml 먼저" >&2; exit 1; }

python3 - "$S" "$NS" <<'EOF' | ssh cp "kubectl apply --server-side --force-conflicts --field-manager=iot-secrets -f -"
import base64, json, sys
from pathlib import Path

s, ns = Path(sys.argv[1]), sys.argv[2]
labels = {"app.kubernetes.io/part-of": "iot", "iot.step3/managed-by": "create-secrets.sh"}

def env_file(path):
    out = {}
    for line in path.read_text().splitlines():
        line = line.strip()
        if line and not line.startswith("#") and "=" in line:
            k, v = line.split("=", 1)
            out[k] = v
    return out

def b64(data: bytes) -> str:
    return base64.b64encode(data).decode()

docs = []
for app in ("sensor-worker", "dashboard-api"):
    kv = env_file(s / "keys" / f"aws-{app}.env")
    assert set(kv) == {"AWS_ACCESS_KEY_ID", "AWS_SECRET_ACCESS_KEY"}, f"aws-{app}.env 형식이 다르다"
    docs.append({"apiVersion": "v1", "kind": "Secret", "type": "Opaque",
                 "metadata": {"name": f"aws-{app}", "namespace": ns, "labels": labels},
                 "data": {k: b64(v.encode()) for k, v in kv.items()}})

certs = s / "certs"
docs.append({"apiVersion": "v1", "kind": "Secret", "type": "Opaque",
             "metadata": {"name": "iot-device-cert", "namespace": ns, "labels": labels},
             "data": {n: b64((certs / n).read_bytes())
                      for n in ("AmazonRootCA1.pem", "device.pem.crt", "private.pem.key")}})

aws = env_file(s / "aws.env")
docs.append({"apiVersion": "v1", "kind": "ConfigMap",
             "metadata": {"name": "iot-aws", "namespace": ns, "labels": labels},
             "data": {"ALERT_TOPIC_ARN": aws["ALERT_TOPIC_ARN"], "SIM_MQTT_HOST": aws["IOT_ENDPOINT"]}})

# kubectl은 JSON도 받는다. List 하나로 보내면 문서 구분자를 신경 쓸 필요가 없다
print(json.dumps({"apiVersion": "v1", "kind": "List", "items": docs}))
EOF

echo
echo "== 확인 (값은 보이지 않고 키 이름 · 크기만)"
ssh cp "kubectl get secret,configmap -n $NS -l iot.step3/managed-by=create-secrets.sh"
