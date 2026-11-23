#!/usr/bin/env bash
# step4.0.3 노드 IAM 역할: worker가 ECR에서 iot-* 이미지를 받을 수 있게
#   역할 iot-step4-node-ecr-role (EC2만 맡을 수 있음) + 인라인 정책 (ECR 토큰 + iot-* 리포지토리 pull 3가지만)
#   같은 이름의 인스턴스 프로필을 만들어 worker1 · worker2 에 붙인다 (cp에는 안 붙인다)
#   여러 번 실행해도 된다 (있으면 그대로 두고, 정책만 다시 넣는다). 노드가 꺼져 있어도 붙일 수 있다
# 실행: bash infra/step4/node/create-node-role.sh   (레포 맨 위, WSL)
set -euo pipefail
# shellcheck source-path=SCRIPTDIR source=env.sh
source "$(dirname "$0")/env.sh"

ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
echo "계정 $ACCOUNT_ID · 리전 $AWS_REGION"

say "1/3 IAM 역할 $NODE_ROLE (EC2만 맡을 수 있음) + 정책 $NODE_POLICY (ECR 토큰 · iot-* pull만)"
if aws iam get-role --role-name "$NODE_ROLE" > /dev/null 2>&1; then
  echo "있음      $NODE_ROLE"
else
  aws iam create-role --role-name "$NODE_ROLE" \
    --assume-role-policy-document "file://$NODE_DIR/ec2-trust.json" \
    --description "step4.0.3 worker node: pull iot-* images from ECR" \
    --tags "${STEP4_TAGS[@]}" > /dev/null
  echo "만듦      $NODE_ROLE"
fi
policy=$(sed -e "s/REGION/$AWS_REGION/g" -e "s/ACCOUNT_ID/$ACCOUNT_ID/g" "$NODE_DIR/node-ecr-policy.json")
aws iam put-role-policy --role-name "$NODE_ROLE" --policy-name "$NODE_POLICY" --policy-document "$policy"
echo "넣음      $NODE_POLICY → arn:aws:ecr:$AWS_REGION:$ACCOUNT_ID:repository/iot-*"

say "2/3 인스턴스 프로필 $NODE_ROLE (EC2에 역할을 붙이는 껍데기)"
if aws iam get-instance-profile --instance-profile-name "$NODE_ROLE" > /dev/null 2>&1; then
  echo "있음      $NODE_ROLE"
else
  aws iam create-instance-profile --instance-profile-name "$NODE_ROLE" --tags "${STEP4_TAGS[@]}" > /dev/null
  echo "만듦      $NODE_ROLE"
fi
if aws iam get-instance-profile --instance-profile-name "$NODE_ROLE" \
     --query "InstanceProfile.Roles[?RoleName=='$NODE_ROLE'] | length(@)" --output text | grep -q '^0$'; then
  aws iam add-role-to-instance-profile --instance-profile-name "$NODE_ROLE" --role-name "$NODE_ROLE"
  echo "역할 넣음 $NODE_ROLE → 프로필"
fi

say "3/3 worker에 붙이기 (${ROLE_NODES[*]})"
profile_of() {   # 인스턴스 ID → 붙어 있는 프로필 이름 (없으면 빈 값)
  aws ec2 describe-iam-instance-profile-associations \
    --filters "Name=instance-id,Values=$1" "Name=state,Values=associating,associated" \
    --query 'IamInstanceProfileAssociations[0].IamInstanceProfile.Arn' --output text | sed -e 's#.*/##' -e 's/^None$//'
}
for n in "${ROLE_NODES[@]}"; do
  id=$(ids pending,running,stopping,stopped "$n")
  [ -n "$id" ] || { echo "$n 인스턴스가 없다 (3.0)" >&2; exit 1; }
  cur=$(profile_of "$id")
  if [ "$cur" = "$NODE_ROLE" ]; then echo "있음      $n ($id)"; continue; fi
  if [ -n "$cur" ]; then echo "$n 에 다른 프로필($cur)이 붙어 있다. 확인 후 다시 실행한다." >&2; exit 1; fi
  # 방금 만든 프로필은 EC2가 알아보기까지 몇 초 걸린다 → 5초 간격으로 최대 12번
  for i in $(seq 1 12); do
    if aws ec2 associate-iam-instance-profile --instance-id "$id" \
         --iam-instance-profile "Name=$NODE_ROLE" > /dev/null 2>&1; then
      echo "붙임      $n ($id)"; break
    fi
    [ "$i" = 12 ] && { echo "$n 붙이기 실패 (프로필 전파 대기 60초 초과)" >&2; exit 1; }
    echo "프로필 전파 대기 중 ($i/12)"; sleep 5
  done
done

say "결과 (노드별 IAM 역할)"
for n in cp worker1 worker2; do
  id=$(ids pending,running,stopping,stopped "$n")
  printf '%-8s %-20s %s\n' "$n" "$id" "$(p=$(profile_of "$id"); echo "${p:-없음}")"
done

say "완료"
echo "다음: 안내서 4장 (setup-ecr-pull.sh 로 worker kubelet에 플러그인 설치)"
