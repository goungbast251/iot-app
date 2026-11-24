#!/usr/bin/env bash
# step4.5 Secrets Manager 비밀과 권한 확인 (create-secret.sh 다음. 시험 Pod는 끝나면 지운다)
#   1. 비밀 iot/verify-device-cert : 암호화 키 · 버전 · 회전 · 값의 지문이 로컬 파일(~/.iot-step3/certs)과 같은지
#      값은 화면에 찍지 않는다 (임시 파일 600 → 지문만 비교 → 지운다)
#   2. 역할 iot-step4-verify-role : 정책이 이 비밀 하나에 GetSecretValue 만인지 · 연결 iot/verify
#   3. Pod 2개로 GetSecretValue (VersionId만 받는다 = 값은 보지 않는다)
#        SA verify        → 성공
#        SA dashboard-api → AccessDeniedException (다른 앱의 역할로는 못 읽는다)
#   4. K8s Secret iot-device-cert 가 남아 있는지 (지우기 전이면 "아직 있음", runbook 4장에서 지운다)
# 실행: bash infra/step4/eks/secret-check.sh   (레포 맨 위, WSL)
set -euo pipefail
# shellcheck source-path=SCRIPTDIR source=env.sh
source "$(dirname "$0")/env.sh"
LBL="iot.step4/test=secret"
CERTS="$STEP3_STATE/certs"
ROLE=$(app_role "$VERIFY_SA")
BAD=0
row() { printf '  %-6s %-34s %s\n' "$1" "$2" "$3"; }
bad() { row "$1" "$2" "$3"; BAD=$((BAD + 1)); }
CUR=$(mktemp); chmod 600 "$CUR"
cleanup() { rm -f "$CUR"; k delete pod -n "$NS" -l "$LBL" --ignore-not-found --wait=false > /dev/null 2>&1 || true; }
trap cleanup EXIT

say "1/4 비밀 $VERIFY_SECRET_ID"
sm_exists || { echo "비밀 $VERIFY_SECRET_ID 가 없다 → create-secret.sh" >&2; exit 1; }
read -r kms rot nver < <(aws secretsmanager describe-secret --secret-id "$VERIFY_SECRET_ID" \
  --query '[KmsKeyId, RotationEnabled, length(keys(VersionIdsToStages))]' --output text)
row 있음 "$VERIFY_SECRET_ID" "버전 $nver개 · 회전 ${rot/None/False} · 키 ${kms/None/aws\/secretsmanager (기본)}"
aws secretsmanager get-secret-value --secret-id "$VERIFY_SECRET_ID" --query SecretString --output text > "$CUR"
python3 - "$CUR" "$CERTS" <<'PY' || BAD=$((BAD + 1))
import hashlib, json, sys
from pathlib import Path
d, c = json.load(open(sys.argv[1])), Path(sys.argv[2])
h = lambda b: hashlib.sha256(b).hexdigest()[:12]
bad = 0
for k, n in (("ca", "AmazonRootCA1.pem"), ("cert", "device.pem.crt"), ("key", "private.pem.key")):
    a, b = h(d.get(k, "").encode()), h((c / n).read_bytes())
    ok = a == b
    bad += not ok
    print("  %-6s %-34s 비밀 %s · 파일 %s" % ("같음" if ok else "다름", f"{k} = {n}", a, b))
extra = sorted(set(d) - {"ca", "cert", "key"})
if extra:
    print("  %-6s %-34s %s" % ("주의", "다른 키", ", ".join(extra)))
sys.exit(1 if bad else 0)
PY

say "2/4 역할 $ROLE 과 연결 $NS/$VERIFY_SA"
pol=$(aws iam get-role-policy --role-name "$ROLE" --policy-name "iot-step4-$VERIFY_SA" \
        --query 'PolicyDocument' --output json 2>/dev/null || true)
if [ -n "$pol" ]; then
  python3 -c 'import json,sys
d = json.loads(sys.argv[1])
for s in d["Statement"]:
    a = s["Action"] if isinstance(s["Action"], list) else [s["Action"]]
    r = s["Resource"] if isinstance(s["Resource"], list) else [s["Resource"]]
    print("  %-6s %-34s %s" % (s["Effect"], ", ".join(a), ", ".join(x.split(":secret:")[-1] for x in r)))' "$pol"
else bad 없음 "정책 iot-step4-$VERIFY_SA" "→ create-secret.sh"; fi
aid=$(aws eks list-pod-identity-associations --cluster-name "$CLUSTER" --namespace "$NS" \
        --service-account "$VERIFY_SA" --query 'associations[0].associationId' --output text)
arn=$( [ "$aid" != None ] && [ -n "$aid" ] && aws eks describe-pod-identity-association --cluster-name "$CLUSTER" \
        --association-id "$aid" --query 'association.roleArn' --output text || true)
if [ "${arn##*/}" = "$ROLE" ]; then row 있음 "연결 $NS/$VERIFY_SA" "$ROLE ($aid)"
else bad 없음 "연결 $NS/$VERIFY_SA" "${arn:-없음} → create-secret.sh"; fi

say "3/4 Pod → Secrets Manager (VersionId만 받는다)"
man=""
for sa in "$VERIFY_SA" dashboard-api; do
  man+="apiVersion: v1
kind: Pod
metadata: {name: sm-test-$sa, namespace: $NS, labels: {iot.step4/test: secret}}
spec:
  serviceAccountName: $sa
  automountServiceAccountToken: false
  terminationGracePeriodSeconds: 5
  containers:
  - name: aws-cli
    image: $AWS_CLI_IMAGE
    command: [\"sh\", \"-c\", \"trap 'exit 0' TERM; sleep infinity & wait\"]
    env:
    - {name: AWS_REGION, value: $AWS_REGION}
    resources:
      requests: {cpu: 100m, memory: 128Mi}
      limits: {memory: 256Mi}
---
"
done
k apply -f - > /dev/null <<< "$man"
k wait --for=condition=Ready pod -n "$NS" -l "$LBL" --timeout=5m > /dev/null
echo "  Ready     pod/sm-test-$VERIFY_SA · pod/sm-test-dashboard-api"
call() { k exec -n "$NS" "sm-test-$1" -- aws secretsmanager get-secret-value \
           --secret-id "$VERIFY_SECRET_ID" --query VersionId --output text 2>&1; }
out=$(call "$VERIFY_SA") && rc=0 || rc=$?
if [ "$rc" = 0 ]; then row 성공 "SA $VERIFY_SA" "VersionId $out"
else bad 이상 "SA $VERIFY_SA" "$(grep -m1 -o 'An error occurred.*' <<< "$out" | head -c 200)"; fi
out=$(call dashboard-api) && rc=0 || rc=$?
if [ "$rc" != 0 ] && grep -q 'AccessDeniedException' <<< "$out"; then
  row 거부 "SA dashboard-api" "AccessDeniedException (정상: 다른 역할로는 못 읽는다)"
else bad 이상 "SA dashboard-api" "rc=$rc $(head -c 200 <<< "$out")"; fi

say "4/4 K8s Secret $K8S_CERT_SECRET"
if k get secret -n "$NS" "$K8S_CERT_SECRET" > /dev/null 2>&1; then
  row 아직 "secret/$K8S_CERT_SECRET" "있음 → runbook 4장에서 지운다"
else row 없음 "secret/$K8S_CERT_SECRET" "지웠다 (verify는 Secrets Manager에서 받는다)"; fi

cleanup
echo
if [ "$BAD" = 0 ]; then echo "비밀 확인 통과"; else echo "예상과 다른 결과 ${BAD}개 → 10장 (4.5 runbook)"; exit 1; fi
