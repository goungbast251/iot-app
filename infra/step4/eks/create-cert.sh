#!/usr/bin/env bash
# step4.8 ACM 인증서 iot.doloop.cloud (DNS 검증). 도메인은 가비아에 있다 → 확인용 CNAME은 사람이 가비아 콘솔에 넣는다
#   1. 인증서 요청 (이미 있으면 그대로: ISSUED · PENDING_VALIDATION 중 가장 최근 것)
#   2. 가비아에 넣을 확인용 CNAME (호스트 · 값)을 보여 준다 → 4.8 runbook 3장
#   --wait  : ISSUED가 될 때까지 기다린다 (가비아에 넣은 뒤 5 ~ 30분)
#   --delete: 인증서를 지운다 (4.9. ALB가 쓰고 있으면 지워지지 않는다 → 먼저 helm uninstall)
# 인증서 요금 없음 (ACM 공인 인증서). 갱신은 확인용 CNAME이 남아 있으면 ACM이 자동으로 한다
# 실행: bash infra/step4/eks/create-cert.sh [--wait | --delete]   (레포 맨 위, WSL)
set -euo pipefail
# shellcheck source-path=SCRIPTDIR source=env.sh
source "$(dirname "$0")/env.sh"
ZONE_APEX="${DOMAIN#*.}"          # doloop.cloud (가비아에 등록된 도메인)
find_arn() {
  aws acm list-certificates --certificate-statuses ISSUED PENDING_VALIDATION \
    --query "CertificateSummaryList[?DomainName=='$DOMAIN'].CertificateArn" --output text | tr '\t' '\n' | sed '/^None$/d;/^$/d' | tail -n 1
}

if [ "${1:-}" = --delete ]; then
  say "인증서 지우기 ($DOMAIN)"
  arn=$(find_arn)
  if [ -z "$arn" ]; then echo "없음      $DOMAIN"; exit 0; fi
  aws acm delete-certificate --certificate-arn "$arn"
  echo "지움      ${arn##*/} (가비아의 확인용 CNAME · iot CNAME은 가비아 콘솔에서 지운다)"
  exit 0
fi

say "1/2 ACM 인증서 $DOMAIN (DNS 검증, $AWS_REGION)"
arn=$(find_arn)
if [ -n "$arn" ]; then
  echo "있음      ${arn##*/}"
else
  arn=$(aws acm request-certificate --domain-name "$DOMAIN" --validation-method DNS \
          --key-algorithm RSA_2048 --tags "${TAGS_KV[@]}" --query CertificateArn --output text)
  echo "만듦      ${arn##*/} (확인용 CNAME이 나오기까지 몇 초)"
fi
for _ in $(seq 1 12); do       # 요청 직후에는 ResourceRecord가 비어 있다
  rr=$(aws acm describe-certificate --certificate-arn "$arn" \
         --query 'Certificate.DomainValidationOptions[0].ResourceRecord.[Name,Value]' --output text)
  [ -n "$rr" ] && [ "$rr" != "None" ] && break; sleep 5
done
read -r name value <<< "$rr"
st=$(aws acm describe-certificate --certificate-arn "$arn" --query Certificate.Status --output text)
echo "상태      $st"

say "2/2 가비아 DNS에 넣을 확인용 CNAME (도메인 $ZONE_APEX > DNS 설정 > 레코드 추가)"
host=${name%".$ZONE_APEX."}     # 가비아 호스트 칸에는 도메인 부분을 뺀다
printf '  %-8s %s\n' "타입" "CNAME" "호스트" "$host" "값" "$value" "TTL" "600 (기본값 그대로 둬도 된다)"
echo
if [ "$st" = ISSUED ]; then
  echo "ISSUED → 확인용 CNAME은 지우지 않는다 (ACM 자동 갱신에 쓴다). 다음: bash infra/step4/eks/deploy.sh"
  exit 0
fi
if [ "${1:-}" != --wait ]; then
  echo "가비아에 넣은 뒤: bash infra/step4/eks/create-cert.sh --wait   (ISSUED까지 5 ~ 30분)"
  exit 0
fi

say "ISSUED 기다리기 (최대 60분, 1분마다)"
t0=$(date +%s)
while :; do
  st=$(aws acm describe-certificate --certificate-arn "$arn" --query Certificate.Status --output text)
  vs=$(aws acm describe-certificate --certificate-arn "$arn" --query 'Certificate.DomainValidationOptions[0].ValidationStatus' --output text)
  printf '  %3d분  %s (검증 %s)\n' $(( ($(date +%s) - t0) / 60 )) "$st" "$vs"
  [ "$st" = ISSUED ] && break
  [ "$st" = FAILED ] || [ "$st" = VALIDATION_TIMED_OUT ] && { echo "$st → 9장 (4.8 runbook)" >&2; exit 1; }
  (( $(date +%s) - t0 > 3600 )) && { echo "60분 안에 ISSUED가 안 됐다 → 9장 (가비아 CNAME 확인)" >&2; exit 1; }
  sleep 60
done
aws acm describe-certificate --certificate-arn "$arn" \
  --query 'Certificate.[DomainName,Status,Issuer,KeyAlgorithm,NotAfter,RenewalEligibility]' --output text \
  | awk -F'\t' '{printf "  이름 %s · %s · 발급 %s · %s · 만료 %s · 자동 갱신 %s\n", $1, $2, $3, $4, $5, $6}'
echo
echo "다음: bash infra/step4/eks/deploy.sh   (HTTPS 리스너에 이 인증서를 넣는다)"
