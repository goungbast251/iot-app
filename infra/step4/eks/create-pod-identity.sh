#!/usr/bin/env bash
# step4.2 Pod Identity: 앱별 IAM 역할 + 연결(association) — step3의 IAM 사용자 키 Secret을 대신한다
#   앱 2개만 (sensor-worker · dashboard-api). verify(MQTT 인증서 + HTTP) · web(nginx)은 AWS를 부르지 않아 연결하지 않는다
#   1. 역할 iot-step4-<앱>-role : 신뢰 pods.eks.amazonaws.com (sts:AssumeRole · sts:TagSession)
#      권한 = step3 정책 파일 그대로 (infra/step3/aws/iam/<앱>.json, REGION · ACCOUNT_ID만 채운 인라인 정책)
#   2. 연결: namespace iot + ServiceAccount <앱> (chart의 SA 이름) → 역할
#      SA가 아직 없어도 이름으로 만들 수 있다 (SA는 4.3에서 chart가 만든다)
#   여러 번 실행해도 된다 (역할 · 연결이 있으면 그대로, 정책은 파일 내용으로 다시 넣는다)
# 실행: bash infra/step4/eks/create-pod-identity.sh   (레포 맨 위, WSL)
set -euo pipefail
# shellcheck source-path=SCRIPTDIR source=env.sh
source "$(dirname "$0")/env.sh"
ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
echo "계정 $ACCOUNT_ID · 리전 $AWS_REGION · 클러스터 $CLUSTER"
n=${#POD_ID_APPS[@]}
i=0
for app in "${POD_ID_APPS[@]}"; do
  i=$((i + 1))
  role=$(app_role "$app")
  say "$i/$n $app → $role"

  if aws iam get-role --role-name "$role" > /dev/null 2>&1; then
    echo "있음      역할 $role"
  else
    aws iam create-role --role-name "$role" \
      --assume-role-policy-document "file://$EKS_DIR/pod-identity-trust.json" \
      --description "step4.2 Pod Identity ($NS/$app)" --tags "${TAGS_KV[@]}" > /dev/null
    echo "만듦      역할 $role"
  fi

  policy=$(sed -e "s/REGION/$AWS_REGION/g" -e "s/ACCOUNT_ID/$ACCOUNT_ID/g" "$STEP3_IAM_DIR/$app.json")
  aws iam put-role-policy --role-name "$role" --policy-name "iot-step4-$app" --policy-document "$policy"
  echo "넣음      인라인 정책 iot-step4-$app (= step3 $app.json)"
  role_arn="arn:aws:iam::$ACCOUNT_ID:role/$role"

  aid=$(aws eks list-pod-identity-associations --cluster-name "$CLUSTER" \
          --namespace "$NS" --service-account "$app" --query 'associations[0].associationId' --output text)
  if [ "$aid" = None ] || [ -z "$aid" ]; then
    # 방금 만든 역할은 IAM 전체에 퍼지기까지 몇 초 걸린다 → 실패하면 10초 뒤 다시 (최대 3번)
    for try in 1 2 3; do
      if aid=$(aws eks create-pod-identity-association --cluster-name "$CLUSTER" \
                 --namespace "$NS" --service-account "$app" --role-arn "$role_arn" \
                 --tags "$TAGS_MAP" --query 'association.associationId' --output text); then
        break
      fi
      [ "$try" = 3 ] && { echo "연결을 만들지 못했다 → 11장 (4.2 runbook)" >&2; exit 1; }
      echo "  다시 시도 ($try/3, 10초 뒤)"; sleep 10
    done
    echo "만듦      연결 $NS/$app ($aid)"
  else
    cur=$(aws eks describe-pod-identity-association --cluster-name "$CLUSTER" --association-id "$aid" \
            --query 'association.roleArn' --output text)
    if [ "$cur" = "$role_arn" ]; then
      echo "있음      연결 $NS/$app ($aid)"
    else
      aws eks update-pod-identity-association --cluster-name "$CLUSTER" --association-id "$aid" \
        --role-arn "$role_arn" > /dev/null
      echo "바꿈      연결 $NS/$app 의 역할 → $role"
    fi
  fi
done

say "연결 목록 (EKS API에 저장된다. kubectl이 아니라 aws로 본다)"
aws eks list-pod-identity-associations --cluster-name "$CLUSTER" --namespace "$NS" \
  --query 'associations[].[namespace,serviceAccount,associationId]' --output text \
  | awk '{printf "  %-5s %-15s %s\n", $1, $2, $3}'
echo "verify · web 은 연결하지 않는다 (AWS를 부르지 않는다)"
