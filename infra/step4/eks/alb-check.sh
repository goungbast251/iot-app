#!/usr/bin/env bash
# step4.3 ALB 확인 (deploy.sh 다음. 아무것도 바꾸지 않는다)
#   1. Gateway iot-gw 가 Programmed (Auto Mode가 ALB를 만들었다) → 주소(ALB DNS 이름)
#   2. HTTPRoute iot 가 Accepted · ResolvedRefs (/api → dashboard-api, / → web)
#   3. ALB: 체계 · 보안 그룹이 허용하는 IP(내 IP · NAT 2개) · 대상 그룹 2개(Pod IP, 상태 확인 경로)의 대상이 모두 healthy
#   4. WSL에서 ALB 주소로 / · /api/thresholds · /api/sensors
#   step3.8: 노드 공인 IP:30080 (Envoy) → EKS: ALB DNS 이름:80
# 실행: bash infra/step4/eks/alb-check.sh   (레포 맨 위, WSL)
set -euo pipefail
# shellcheck source-path=SCRIPTDIR source=env.sh
source "$(dirname "$0")/env.sh"
T0=$(date +%s)
el() { printf '%dm%02ds' $(( ($(date +%s) - T0) / 60 )) $(( ($(date +%s) - T0) % 60 )); }

say "1/4 Gateway $GATEWAY_NAME (ALB 생성 2 ~ 5분)"
k wait --for=condition=Programmed "gateway/$GATEWAY_NAME" -n "$NS" --timeout=10m > /dev/null
ADDR=$(k get gateway "$GATEWAY_NAME" -n "$NS" -o jsonpath='{.status.addresses[0].value}')
k get gateway "$GATEWAY_NAME" -n "$NS"
echo "Programmed ($(el))  주소 $ADDR"

say "2/4 HTTPRoute iot"
conds=$(k get httproute iot -n "$NS" -o jsonpath='{range .status.parents[0].conditions[*]}{.type}={.status} {end}')
echo "  $conds"
for c in Accepted=True ResolvedRefs=True; do
  grep -q "$c" <<< "$conds" || { echo "HTTPRoute 조건 $c 가 아니다 → 10장" >&2; exit 1; }
done

say "3/4 ALB · 대상 그룹"
LB_ARN=$(aws elbv2 describe-load-balancers --query "LoadBalancers[?DNSName=='$ADDR'].LoadBalancerArn" --output text)
[ -n "$LB_ARN" ] && [ "$LB_ARN" != None ] || { echo "주소 $ADDR 의 ALB를 찾지 못했다" >&2; exit 1; }
# shellcheck disable=SC2016  # 백틱은 JMESPath 문자열이다 (셸이 풀지 않는다)
aws elbv2 describe-load-balancers --load-balancer-arns "$LB_ARN" \
  --query 'LoadBalancers[0].[Type,Scheme,State.Code,join(`,`,AvailabilityZones[].ZoneName)]' --output text \
  | awk '{printf "  유형 %s · 체계 %s · 상태 %s · 가용 영역 %s\n", $1, $2, $3, $4}'
sgs=$(aws elbv2 describe-load-balancers --load-balancer-arns "$LB_ARN" --query 'LoadBalancers[0].SecurityGroups' --output text)
# shellcheck disable=SC2086,SC2016  # 보안 그룹 ID 여러 개를 따로 넘긴다 · 백틱은 JMESPath
cidrs=$(aws ec2 describe-security-groups --group-ids $sgs \
          --query 'SecurityGroups[].IpPermissions[?ToPort==`80`][].IpRanges[].CidrIp' --output text | tr '\t' '\n' | sort -u | tr '\n' ' ')
echo "  80번 허용 IP: ${cidrs:-(없음)}"
case " $cidrs " in *" 0.0.0.0/0 "*) echo "  ⚠ 0.0.0.0/0 이 열려 있다 (전체 공개) → 10장" ;; esac
mapfile -t tgs < <(aws elbv2 describe-target-groups --load-balancer-arn "$LB_ARN" --query 'TargetGroups[].TargetGroupArn' --output text | tr '\t' '\n')
echo "  대상 그룹 ${#tgs[@]}개 (모두 healthy가 될 때까지 최대 5분)"
while :; do
  bad=0; out=""
  for tg in "${tgs[@]}"; do
    info=$(aws elbv2 describe-target-groups --target-group-arns "$tg" \
             --query 'TargetGroups[0].[TargetGroupName,TargetType,HealthCheckPath]' --output text)
    health=$(aws elbv2 describe-target-health --target-group-arn "$tg" \
               --query 'TargetHealthDescriptions[].[Target.Id,Target.Port,TargetHealth.State]' --output text | tr '\t' ':' | tr '\n' ' ')
    # Auto Mode는 대상 그룹 포트를 자리 표시용 1로 만들고, 실제 포트는 대상마다 둔다 → 대상 칸에 IP:포트
    #   이름(k8s-iot-iot-...)으로는 앱을 알 수 없다 → 상태 확인 경로로 표시 (/healthz = dashboard-api, / = web)
    read -r name type path <<< "$info"
    case "$path" in /healthz) app=dashboard-api ;; /) app=web ;; *) app='?' ;; esac
    out+=$(printf '  %-14s %-28s %-3s %-9s %s' "$app" "$name" "$type" "$path" "$health")$'\n'
    grep -qvE '^( *[0-9.]+:[0-9]+:healthy *)+$' <<< "${health:- }" && bad=1
  done
  [ "$bad" = 0 ] && break
  (( $(date +%s) - T0 > 900 )) && { printf '%s' "$out"; echo "대상이 healthy가 되지 않았다 → 10장" >&2; exit 1; }
  sleep 15
done
echo "  앱             대상 그룹 이름               유형 상태확인  대상(Pod IP:포트:상태)"
printf '%s' "$out"

say "4/4 WSL → ALB ($(el))"
for _ in $(seq 1 24); do        # 새 ALB의 DNS 이름이 퍼지기까지 1 ~ 2분
  getent hosts "$ADDR" > /dev/null && break; sleep 5
done
URL=$(app_url)      # 4.8 뒤: https://도메인 (http는 301로 넘어간다)
code() { curl -s -o /dev/null -m 10 -w '%{http_code} %{content_type}' "$URL$1"; }
printf '  %-16s %s\n' "/" "$(code /)"
printf '  %-16s %s\n' "/api/thresholds" "$(code /api/thresholds)"
printf '  %-16s %s\n' "/api/sensors" "$(curl -s -m 10 "$URL/api/sensors" \
  | python3 -c 'import json,sys; s=json.load(sys.stdin)["summary"]; print("total", s["total"], "online", s["online"], "offline", s["offline"])' 2>/dev/null || echo 응답 없음)"
echo
echo "브라우저: $URL"
