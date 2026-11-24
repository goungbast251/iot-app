#!/usr/bin/env bash
# step4.5 verify 인증서를 Secrets Manager로 옮기고, SA verify에 Pod Identity로 읽을 권한을 준다
#   1. 비밀 iot/verify-device-cert : JSON {"ca", "cert", "key"} (값은 ~/.iot-step3/certs, 4.2 K8s Secret과 같은 파일)
#      값은 화면 · 프로세스 목록 · 레포에 남기지 않는다 (임시 파일 600 → 넣고 바로 지운다). 화면에는 지문(sha256 앞 12자리)만
#      있으면 값을 비교해 같으면 그대로(있음), 다르면 새 버전(바꿈)
#   2. 역할 iot-step4-verify-role : 신뢰 = 4.2와 같은 pod-identity-trust.json
#      인라인 정책 iot-step4-verify = 이 비밀 하나에 GetSecretValue 만 (verify-secret-policy.json)
#   3. 연결 iot/verify → 역할 (chart verify Job의 init container fetch-cert 가 이 역할로 받는다)
#   K8s Secret iot-device-cert 는 이 스크립트가 지우지 않는다 → secret-check.sh 뒤 runbook 4장에서 지운다
# 실행: bash infra/step4/eks/create-secret.sh   (레포 맨 위, WSL)
set -euo pipefail
# shellcheck source-path=SCRIPTDIR source=env.sh
source "$(dirname "$0")/env.sh"
CERTS="$STEP3_STATE/certs"
ROLE=$(app_role "$VERIFY_SA")
ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
for f in AmazonRootCA1.pem device.pem.crt private.pem.key; do
  [ -s "$CERTS/$f" ] || { echo "$CERTS/$f 가 없다 → 4.2 runbook 11장 (step3.5 create-resources.sh)" >&2; exit 1; }
done
TMP=$(mktemp); chmod 600 "$TMP"; trap 'rm -f "$TMP"' EXIT
fp() { python3 -c 'import hashlib,json,sys; d=json.load(open(sys.argv[1])); [print("  %-5s %-18s 지문 %s  (%d바이트)" % (k, n, hashlib.sha256(d[k].encode()).hexdigest()[:12], len(d[k]))) for k, n in (("ca","AmazonRootCA1.pem"),("cert","device.pem.crt"),("key","private.pem.key"))]' "$1"; }

say "1/3 Secrets Manager 비밀 $VERIFY_SECRET_ID (값은 $CERTS)"
python3 - "$CERTS" > "$TMP" <<'EOF'
import json, sys
from pathlib import Path
c = Path(sys.argv[1])
print(json.dumps({"ca": (c / "AmazonRootCA1.pem").read_text(),
                  "cert": (c / "device.pem.crt").read_text(),
                  "key": (c / "private.pem.key").read_text()}))
EOF
if sm_exists; then
  CUR=$(mktemp); chmod 600 "$CUR"; trap 'rm -f "$TMP" "$CUR"' EXIT
  aws secretsmanager get-secret-value --secret-id "$VERIFY_SECRET_ID" --query SecretString --output text > "$CUR"
  if python3 -c 'import json,sys; sys.exit(0 if json.load(open(sys.argv[1])) == json.load(open(sys.argv[2])) else 1)' "$TMP" "$CUR"; then
    echo "있음      $VERIFY_SECRET_ID (값이 파일과 같다)"
  else
    aws secretsmanager put-secret-value --secret-id "$VERIFY_SECRET_ID" --secret-string "file://$TMP" > /dev/null
    echo "바꿈      $VERIFY_SECRET_ID (새 버전 AWSCURRENT)"
  fi
else
  aws secretsmanager create-secret --name "$VERIFY_SECRET_ID" \
    --description "step4.5 verify Job IoT device certificate (ca, cert, key)" \
    --secret-string "file://$TMP" --tags "${TAGS_KV[@]}" > /dev/null
  echo "만듦      $VERIFY_SECRET_ID"
fi
SECRET_ARN=$(aws secretsmanager describe-secret --secret-id "$VERIFY_SECRET_ID" --query ARN --output text)
kms=$(aws secretsmanager describe-secret --secret-id "$VERIFY_SECRET_ID" --query KmsKeyId --output text)
echo "ARN       $SECRET_ARN"
echo "암호화    ${kms/None/aws\/secretsmanager (AWS 관리 키, 기본)}"
echo "값 (지문만, 내용은 보이지 않는다)"
fp "$TMP"

say "2/3 역할 $ROLE (이 비밀 하나만 GetSecretValue)"
if aws iam get-role --role-name "$ROLE" > /dev/null 2>&1; then
  echo "있음      역할 $ROLE"
else
  aws iam create-role --role-name "$ROLE" \
    --assume-role-policy-document "file://$EKS_DIR/pod-identity-trust.json" \
    --description "step4.5 Pod Identity ($NS/$VERIFY_SA) Secrets Manager" --tags "${TAGS_KV[@]}" > /dev/null
  echo "만듦      역할 $ROLE"
fi
policy=$(sed -e "s|SECRET_ARN|$SECRET_ARN|" "$VERIFY_POLICY")
aws iam put-role-policy --role-name "$ROLE" --policy-name "iot-step4-$VERIFY_SA" --policy-document "$policy"
echo "넣음      인라인 정책 iot-step4-$VERIFY_SA (secretsmanager:GetSecretValue → $VERIFY_SECRET_ID)"

say "3/3 연결 $NS/$VERIFY_SA → $ROLE"
role_arn="arn:aws:iam::$ACCOUNT_ID:role/$ROLE"
aid=$(aws eks list-pod-identity-associations --cluster-name "$CLUSTER" \
        --namespace "$NS" --service-account "$VERIFY_SA" --query 'associations[0].associationId' --output text)
if [ "$aid" = None ] || [ -z "$aid" ]; then
  for try in 1 2 3; do           # 방금 만든 역할은 IAM에 퍼지기까지 몇 초 걸린다
    if aid=$(aws eks create-pod-identity-association --cluster-name "$CLUSTER" \
               --namespace "$NS" --service-account "$VERIFY_SA" --role-arn "$role_arn" \
               --tags "$TAGS_MAP" --query 'association.associationId' --output text); then
      break
    fi
    [ "$try" = 3 ] && { echo "연결을 만들지 못했다 → 10장 (4.5 runbook)" >&2; exit 1; }
    echo "  다시 시도 ($try/3, 10초 뒤)"; sleep 10
  done
  echo "만듦      연결 $NS/$VERIFY_SA ($aid)"
else
  cur=$(aws eks describe-pod-identity-association --cluster-name "$CLUSTER" --association-id "$aid" \
          --query 'association.roleArn' --output text)
  if [ "$cur" = "$role_arn" ]; then echo "있음      연결 $NS/$VERIFY_SA ($aid)"
  else
    aws eks update-pod-identity-association --cluster-name "$CLUSTER" --association-id "$aid" --role-arn "$role_arn" > /dev/null
    echo "바꿈      연결 $NS/$VERIFY_SA 의 역할 → $ROLE"
  fi
fi
echo
echo "확인: bash infra/step4/eks/secret-check.sh"
