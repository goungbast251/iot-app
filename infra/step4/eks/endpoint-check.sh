#!/usr/bin/env bash
# step4.4 DynamoDB 엔드포인트를 실제로 지나는지 확인 (create-endpoints.sh 다음. 시험 Pod는 끝나면 지운다)
#   1. 엔드포인트 상태 · 유형 · 정책
#   2. 사설 경로 테이블: DynamoDB 주소 목록(pl-...) → vpce-...   (나머지 0.0.0.0/0 → NAT 는 그대로)
#   3. DynamoDB 주소가 그 목록 안에 있는지 (= 이 경로를 탄다. 게이트웨이 엔드포인트는 DNS를 바꾸지 않는다)
#   4. 같은 SA(dashboard-api) · 같은 역할의 Pod 2개로 dynamodb scan iot_thresholds
#        ep-allow-test → 성공
#        ep-deny-test  → "explicit deny in a VPC endpoint policy" (엔드포인트 정책이 Pod 이름으로 막았다)
#      → 요청이 엔드포인트를 지난다는 증거 (NAT로 나갔다면 엔드포인트 정책이 적용되지 않는다)
# 실행: bash infra/step4/eks/endpoint-check.sh   (레포 맨 위, WSL)
set -euo pipefail
# shellcheck source-path=SCRIPTDIR source=env.sh
source "$(dirname "$0")/env.sh"
LBL="iot.step4/test=endpoint"
SA=dashboard-api                 # scan iot_thresholds 가 허용된 역할 (4.2)
BAD=0
row() { printf '  %-6s %-30s %s\n' "$1" "$2" "$3"; }
bad() { row "$1" "$2" "$3"; BAD=$((BAD + 1)); }
cleanup() { k delete pod -n "$NS" -l "$LBL" --ignore-not-found --wait=false > /dev/null 2>&1 || true; }
trap cleanup EXIT

say "1/4 엔드포인트"
VPC_ID=$(aws cloudformation describe-stacks --stack-name "$VPC_STACK" \
  --query "Stacks[0].Outputs[?OutputKey=='VpcId'].OutputValue" --output text)
read -r EP TYPE STATE < <(aws ec2 describe-vpc-endpoints \
  --filters "Name=vpc-id,Values=$VPC_ID" "Name=service-name,Values=$DDB_SERVICE" \
            "Name=vpc-endpoint-state,Values=available,pending" \
  --query 'VpcEndpoints[0].[VpcEndpointId,VpcEndpointType,State]' --output text)
[ -n "${EP:-}" ] && [ "$EP" != None ] || { echo "DynamoDB 엔드포인트가 없다 → create-endpoints.sh" >&2; exit 1; }
echo "  $EP · $TYPE · $STATE"
aws ec2 describe-vpc-endpoints --vpc-endpoint-ids "$EP" --query 'VpcEndpoints[0].PolicyDocument' --output text \
  | python3 -c 'import json,sys; [print("  정책 %-20s %s" % (s.get("Sid","-"), s["Effect"])) for s in json.load(sys.stdin)["Statement"]]'

say "2/4 사설 경로 테이블"
PL=$(aws ec2 describe-prefix-lists --filters "Name=prefix-list-name,Values=$DDB_SERVICE" \
       --query 'PrefixLists[0].PrefixListId' --output text)
mapfile -t RTBS < <(aws ec2 describe-vpc-endpoints --vpc-endpoint-ids "$EP" \
                      --query 'VpcEndpoints[0].RouteTableIds' --output text | tr '\t' '\n' | sed '/^$/d')
for r in "${RTBS[@]}"; do
  read -r g nat < <(aws ec2 describe-route-tables --route-table-ids "$r" \
    --query "RouteTables[0].[Routes[?DestinationPrefixListId=='$PL'].GatewayId|[0], Routes[?DestinationCidrBlock=='0.0.0.0/0'].NatGatewayId|[0]]" \
    --output text)
  if [ "$g" = "$EP" ]; then row 있음 "$r" "$PL → $g  (나머지 0.0.0.0/0 → $nat)"
  else bad 없음 "$r" "$PL → ${g:-없음}"; fi
done

say "3/4 DynamoDB 주소가 주소 목록 안에 있는지"
CIDRS=$(aws ec2 describe-prefix-lists --prefix-list-ids "$PL" --query 'PrefixLists[0].Cidrs' --output text | tr '\t' ' ')
echo "  $PL = $(wc -w <<< "$CIDRS")개 대역: $CIDRS"
python3 - "dynamodb.$AWS_REGION.amazonaws.com" "$CIDRS" <<'PY' || BAD=$((BAD + 1))
import ipaddress, socket, sys
host, cidrs = sys.argv[1], [ipaddress.ip_network(c) for c in sys.argv[2].split()]
ips = sorted({a[4][0] for a in socket.getaddrinfo(host, 443, socket.AF_INET)})
bad = 0
for ip in ips:
    net = next((c for c in cidrs if ipaddress.ip_address(ip) in c), None)
    print("  %-6s %-30s %s" % ("안" if net else "밖", f"{host} {ip}", net or "목록에 없다"))
    bad += net is None
sys.exit(1 if bad else 0)
PY

say "4/4 Pod → DynamoDB (SA $SA, 이름만 다른 Pod 2개)"
man=""
for p in "$EP_ALLOW_POD" "$EP_DENY_POD"; do
  man+="apiVersion: v1
kind: Pod
metadata: {name: $p, namespace: $NS, labels: {iot.step4/test: endpoint}}
spec:
  serviceAccountName: $SA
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
echo "  Ready     pod/$EP_ALLOW_POD · pod/$EP_DENY_POD"
call() { k exec -n "$NS" "$1" -- aws dynamodb scan --table-name iot_thresholds --select COUNT --query Count --output text 2>&1; }
out=$(call "$EP_ALLOW_POD") && rc=0 || rc=$?
if [ "$rc" = 0 ]; then row 성공 "$EP_ALLOW_POD" "scan iot_thresholds → Count $out"
else bad 이상 "$EP_ALLOW_POD" "$(grep -m1 -o 'An error occurred.*' <<< "$out" | head -c 200)"; fi
out=$(call "$EP_DENY_POD") && rc=0 || rc=$?
if [ "$rc" != 0 ] && grep -q 'explicit deny in a VPC endpoint policy' <<< "$out"; then
  row 거부 "$EP_DENY_POD" "explicit deny in a VPC endpoint policy (정상: 엔드포인트를 지났다)"
else bad 이상 "$EP_DENY_POD" "rc=$rc $(head -c 200 <<< "$out")"; fi

cleanup
echo
if [ "$BAD" = 0 ]; then echo "엔드포인트 확인 통과"; else echo "예상과 다른 결과 ${BAD}개 → 10장 (4.4 runbook)"; exit 1; fi
