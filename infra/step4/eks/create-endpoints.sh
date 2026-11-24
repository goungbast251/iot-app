#!/usr/bin/env bash
# step4.4 DynamoDB 게이트웨이 엔드포인트 (사설 서브넷 → DynamoDB 가 NAT를 거치지 않는다)
#   1. VPC 스택 iot-step4-vpc 의 사설 서브넷 2개 → 그 서브넷의 경로 테이블 2개
#   2. 엔드포인트 정책 = dynamodb-endpoint-policy.json (iot_* 테이블만 + 시험 Pod ep-deny-test 거부)
#   3. 게이트웨이 엔드포인트를 만들고 경로 테이블 2개에 붙인다 (요금 없음)
#      경로 테이블에 "DynamoDB 주소 목록(pl-...) → vpce-..." 줄이 생긴다
#   다시 실행하면: 있으면 정책 · 경로 테이블만 맞춘다 (있음 / 바꿈)
#   --delete: 엔드포인트를 지운다 (4.9: VPC 스택보다 먼저)
# 실행: bash infra/step4/eks/create-endpoints.sh [--delete]   (레포 맨 위, WSL)
set -euo pipefail
# shellcheck source-path=SCRIPTDIR source=env.sh
source "$(dirname "$0")/env.sh"

find_ep() {   # 이 VPC의 DynamoDB 게이트웨이 엔드포인트 ID (지워지는 중 · 지운 것은 빼고)
  aws ec2 describe-vpc-endpoints \
    --filters "Name=vpc-id,Values=$VPC_ID" "Name=service-name,Values=$DDB_SERVICE" \
              "Name=vpc-endpoint-type,Values=Gateway" "Name=vpc-endpoint-state,Values=available,pending" \
    --query 'VpcEndpoints[0].VpcEndpointId' --output text
}

say "1/3 VPC · 사설 경로 테이블"
VPC_ID=$(aws cloudformation describe-stacks --stack-name "$VPC_STACK" \
  --query "Stacks[0].Outputs[?OutputKey=='VpcId'].OutputValue" --output text 2>/dev/null || true)
[ -n "$VPC_ID" ] && [ "$VPC_ID" != None ] || { echo "VPC 스택 $VPC_STACK 이 없다 → 4.1" >&2; exit 1; }
echo "VPC       $VPC_ID ($VPC_STACK)"

if [ "${1:-}" = --delete ]; then
  ep=$(find_ep)
  if [ "$ep" = None ] || [ -z "$ep" ]; then echo "없음      DynamoDB 엔드포인트"; exit 0; fi
  aws ec2 delete-vpc-endpoints --vpc-endpoint-ids "$ep" > /dev/null
  echo "지움      $ep (경로 테이블의 pl-... 줄도 함께 없어진다)"
  exit 0
fi

mapfile -t SUBNETS < <(aws ec2 describe-subnets \
  --filters "Name=vpc-id,Values=$VPC_ID" "Name=tag-key,Values=kubernetes.io/role/internal-elb" \
  --query 'sort_by(Subnets,&AvailabilityZone)[].SubnetId' --output text | tr '\t' '\n')
[ "${#SUBNETS[@]}" = 2 ] || { echo "사설 서브넷이 2개가 아니다 (${#SUBNETS[@]}개) → 4.1" >&2; exit 1; }
SUBNET_CSV=$(IFS=,; echo "${SUBNETS[*]}")
mapfile -t RTBS < <(aws ec2 describe-route-tables \
  --filters "Name=association.subnet-id,Values=$SUBNET_CSV" \
  --query 'RouteTables[].RouteTableId' --output text | tr '\t' '\n' | sort -u)
[ "${#RTBS[@]}" -ge 1 ] || { echo "사설 서브넷의 경로 테이블을 찾지 못했다" >&2; exit 1; }
for r in "${RTBS[@]}"; do
  # shellcheck disable=SC2016  # 백틱은 JMESPath
  info=$(aws ec2 describe-route-tables --route-table-ids "$r" \
    --query 'RouteTables[0].[join(`,`,Associations[].SubnetId), Routes[?DestinationCidrBlock==`0.0.0.0/0`]|[0].NatGatewayId]' \
    --output text)
  read -r sn nat <<< "$info"
  printf '경로표    %-24s 서브넷 %s · 0.0.0.0/0 → %s\n' "$r" "$sn" "$nat"
done

say "2/3 엔드포인트 정책 (iot_* 테이블만, 시험 Pod $EP_DENY_POD 거부)"
ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
POLICY=$(sed -e "s/REGION/$AWS_REGION/g" -e "s/ACCOUNT_ID/$ACCOUNT_ID/g" "$DDB_ENDPOINT_POLICY")
python3 -c '
import json, sys
for s in json.loads(sys.argv[1])["Statement"]:
    c = s.get("Condition")
    what = " · ".join(f"{k} = {v}" for o in c.values() for k, v in o.items()) if c else ", ".join(s["Resource"])
    print("  %-20s %-5s %s" % (s["Sid"], s["Effect"], what.replace("arn:aws:dynamodb:", "")))' "$POLICY"

say "3/3 게이트웨이 엔드포인트 $DDB_SERVICE"
ep=$(find_ep)
if [ "$ep" = None ] || [ -z "$ep" ]; then
  ep=$(aws ec2 create-vpc-endpoint --vpc-id "$VPC_ID" --vpc-endpoint-type Gateway \
         --service-name "$DDB_SERVICE" --route-table-ids "${RTBS[@]}" --policy-document "$POLICY" \
         --tag-specifications "ResourceType=vpc-endpoint,Tags=[{Key=Name,Value=$DDB_ENDPOINT_NAME},{Key=Organization,Value=$ORG},{Key=Project,Value=$PROJECT}]" \
         --query 'VpcEndpoint.VpcEndpointId' --output text)
  echo "만듦      $ep"
else
  # 있으면 정책 · 경로 테이블만 맞춘다
  cur_pol=$(aws ec2 describe-vpc-endpoints --vpc-endpoint-ids "$ep" --query 'VpcEndpoints[0].PolicyDocument' --output text)
  mapfile -t cur_rt < <(aws ec2 describe-vpc-endpoints --vpc-endpoint-ids "$ep" \
                          --query 'VpcEndpoints[0].RouteTableIds' --output text | tr '\t' '\n' | sed '/^$/d')
  add=()
  for r in "${RTBS[@]}"; do printf '%s\n' "${cur_rt[@]}" | grep -qx "$r" || add+=("$r"); done
  same=$(python3 -c 'import json,sys; print(json.loads(sys.argv[1]) == json.loads(sys.argv[2]))' "$cur_pol" "$POLICY")
  if [ "$same" = True ] && [ "${#add[@]}" = 0 ]; then
    echo "있음      $ep (정책 · 경로 테이블 그대로)"
  else
    args=()
    [ "$same" = True ] || args+=(--policy-document "$POLICY")
    [ "${#add[@]}" = 0 ] || args+=(--add-route-table-ids "${add[@]}")
    aws ec2 modify-vpc-endpoint --vpc-endpoint-id "$ep" "${args[@]}" > /dev/null
    what=(); [ "$same" = True ] || what+=(정책); [ "${#add[@]}" = 0 ] || what+=("경로 테이블 +${#add[@]}")
    echo "바꿈      $ep (${what[*]})"
  fi
fi
for _ in $(seq 1 24); do        # 보통 바로 available
  st=$(aws ec2 describe-vpc-endpoints --vpc-endpoint-ids "$ep" --query 'VpcEndpoints[0].State' --output text)
  [ "$st" = available ] && break; sleep 5
done
PL=$(aws ec2 describe-prefix-lists --filters "Name=prefix-list-name,Values=$DDB_SERVICE" \
       --query 'PrefixLists[0].PrefixListId' --output text)
echo "상태      $st · 주소 목록(prefix list) $PL"
for r in "${RTBS[@]}"; do
  for _ in $(seq 1 12); do      # 만든 직후에는 경로 줄이 늦게 보인다 (11/24 첫 실행: → None) → 최대 1분 기다린다
    g=$(aws ec2 describe-route-tables --route-table-ids "$r" \
          --query "RouteTables[0].Routes[?DestinationPrefixListId=='$PL'].GatewayId | [0]" --output text)
    [ "$g" = "$ep" ] && break; sleep 5
  done
  printf '경로      %-24s %s → %s\n' "$r" "$PL" "$g"
done
echo
echo "확인: bash infra/step4/eks/endpoint-check.sh"
