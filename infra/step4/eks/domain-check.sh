#!/usr/bin/env bash
# step4.8 도메인 · HTTPS 확인 (deploy.sh + 가비아 iot CNAME 다음. 아무것도 바꾸지 않는다)
#   1. ACM 인증서: ISSUED · 만료 · 쓰는 곳(ALB)
#   2. ALB 리스너: 80 = https로 301, 443 = 이 인증서 · TLS 정책. 보안 그룹 허용 범위
#   3. DNS: iot.doloop.cloud → (CNAME) → ALB 주소, IP가 ALB와 같은지
#   4. WSL → https://도메인: / · /api/thresholds 200, http:// → 301 https://, 받은 인증서(이름 · 발급자 · 만료 · TLS 버전)
# 실행: bash infra/step4/eks/domain-check.sh   (레포 맨 위, WSL)
set -euo pipefail
# shellcheck source-path=SCRIPTDIR source=env.sh
source "$(dirname "$0")/env.sh"
BAD=0
row() { printf '  %-6s %-24s %s\n' "$1" "$2" "$3"; }
bad() { row "$1" "$2" "$3"; BAD=$((BAD + 1)); }

say "1/4 ACM 인증서 $DOMAIN"
CERT=$(cert_arn)
if [ -z "$CERT" ]; then bad 없음 "ISSUED 인증서" "→ create-cert.sh"; else
  read -r na use <<< "$(aws acm describe-certificate --certificate-arn "$CERT" \
                         --query 'Certificate.[NotAfter, length(InUseBy)]' --output text)"
  row ISSUED "${CERT##*/}" "만료 ${na%%T*} · 쓰는 곳 ${use}개"
  [ "$use" -ge 1 ] || bad 안씀 "ALB" "아직 ALB가 이 인증서를 쓰지 않는다 → deploy.sh"
fi

say "2/4 ALB 리스너 · 보안 그룹"
ADDR=$(k get gateway "$GATEWAY_NAME" -n "$NS" -o jsonpath='{.status.addresses[0].value}' 2>/dev/null || true)
[ -n "$ADDR" ] || { echo "ALB 주소가 없다 → deploy.sh" >&2; exit 1; }
LB_ARN=$(aws elbv2 describe-load-balancers --query "LoadBalancers[?DNSName=='$ADDR'].LoadBalancerArn" --output text)
aws elbv2 describe-listeners --load-balancer-arn "$LB_ARN" --output json > /tmp/listeners.json
python3 - /tmp/listeners.json "$CERT" <<'PY' || BAD=$((BAD + 1))
import json, sys
ls, cert = json.load(open(sys.argv[1]))["Listeners"], sys.argv[2]
bad = 0
by = {l["Port"]: l for l in ls}
l80, l443 = by.get(80), by.get(443)
if l80:
    a = l80["DefaultActions"][0]
    r = a.get("RedirectConfig") or {}
    ok = a["Type"] == "redirect" and r.get("Protocol") == "HTTPS" and r.get("StatusCode") == "HTTP_301"
    # LBC는 규칙(rule)으로 넣을 수도 있다 → 기본 동작이 redirect가 아니면 규칙은 describe-rules로 본다
    print("  %-6s %-24s %s" % ("80", "HTTP", "기본 동작 → https 301" if ok else "기본 동작 %s (규칙으로 301일 수 있다)" % a["Type"]))
else:
    print("  %-6s %-24s %s" % ("없음", "80 리스너", "")); bad += 1
if l443:
    c = (l443.get("Certificates") or [{}])[0].get("CertificateArn", "")
    ok = l443["Protocol"] == "HTTPS" and c == cert
    print("  %-6s %-24s %s" % ("443" if ok else "다름", l443["Protocol"], "인증서 %s · %s" % (c.rsplit("/", 1)[-1], l443.get("SslPolicy"))))
    bad += not ok
else:
    print("  %-6s %-24s %s" % ("없음", "443 리스너", "→ deploy.sh (chart 0.7.0 · 인증서)")); bad += 1
sys.exit(1 if bad else 0)
PY
sg=$(aws elbv2 describe-load-balancers --load-balancer-arns "$LB_ARN" --query 'LoadBalancers[0].SecurityGroups' --output text)
# shellcheck disable=SC2086,SC2016  # 보안 그룹 여러 개를 인자로 · 백틱은 JMESPath
open=$(aws ec2 describe-security-groups --group-ids $sg \
         --query 'SecurityGroups[].IpPermissions[].[FromPort, join(`,`, IpRanges[].CidrIp)]' --output text | sort -u | tr '\n' ' ')
row 허용 "보안 그룹 (포트 · CIDR)" "$open"

say "3/4 DNS $DOMAIN"
python3 - "$DOMAIN" "$ADDR" <<'PY' || BAD=$((BAD + 1))
import socket, sys
d, alb = sys.argv[1:]
try:
    cn, aliases, ips = socket.gethostbyname_ex(d)
except OSError as e:
    print("  %-6s %-24s %s" % ("없음", d, "이름을 못 찾는다 (%s) → 가비아 CNAME (4.8 runbook 5장)" % e)); sys.exit(1)
alb_ips = set(socket.gethostbyname_ex(alb)[2])
same = set(ips) & alb_ips
print("  %-6s %-24s %s" % ("CNAME", d, cn))
print("  %-6s %-24s %s" % ("IP", ", ".join(sorted(ips)), "ALB와 같음" if same else "ALB(%s)와 다르다" % ", ".join(sorted(alb_ips))))
sys.exit(0 if cn.lower() == alb.lower() or same else 1)
PY

say "4/4 WSL → $PUBLIC_URL"
for p in / /api/thresholds; do
  c=$(curl -s -o /dev/null -m 10 -w '%{http_code}' "$PUBLIC_URL$p" || true)
  if [ "$c" = 200 ]; then row 200 "https $p" ""; else bad "$c" "https $p" "→ 9장"; fi
done
read -r c loc <<< "$(curl -s -o /dev/null -m 10 -w '%{http_code} %{redirect_url}' "http://$DOMAIN/api/thresholds" || true)"
if [ "$c" = 301 ] && [[ "$loc" == https://* ]]; then row 301 "http /api/thresholds" "→ $loc"
else bad "$c" "http /api/thresholds" "301 https:// 가 아니다 → 9장"; fi
python3 - "$DOMAIN" <<'PY' || BAD=$((BAD + 1))
import socket, ssl, sys
d = sys.argv[1]
ctx = ssl.create_default_context()
with socket.create_connection((d, 443), timeout=10) as s, ctx.wrap_socket(s, server_hostname=d) as t:
    c = t.getpeercert()
    sub = dict(x[0] for x in c["subject"]).get("commonName")
    iss = dict(x[0] for x in c["issuer"]).get("organizationName")
    print("  %-6s %-24s %s" % ("인증서", sub, "발급 %s · 만료 %s · %s" % (iss, c["notAfter"], t.version())))
PY

echo
if [ "$BAD" = 0 ]; then echo "도메인 · HTTPS 확인 통과"; else echo "예상과 다른 결과 ${BAD}개 → 9장 (4.8 runbook)"; exit 1; fi
