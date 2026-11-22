#!/usr/bin/env bash
# shellcheck disable=SC2029  # $NS · $pod 는 일부러 WSL 쪽에서 풀어 cp로 보낸다
# step3.11 Pod 안에서 본 권한 확인 (WSL에서 실행)
#   앱마다 Running Pod 하나를 골라 (종료 중인 Pod는 뺀다)
#     ① Pod 설정: serviceAccountName, automountServiceAccountToken(Pod · SA), 토큰 볼륨(kube-api-access-*) 유무
#     ② Pod 안: 토큰 폴더(/var/run/secrets/kubernetes.io/serviceaccount) 유무
#        토큰이 있으면 그 토큰으로 apiserver에 "나는 누구인가"(SelfSubjectReview) · Secret 목록을 물어본다
#     ③ Pod 안: 노드의 메타데이터 서비스(IMDS, 169.254.169.254)
#        v1 GET (토큰 없이) · v2 토큰 PUT (홉 제한 1이면 응답이 Pod까지 못 온다)
#        AWS SDK(botocore)에서 앱 키를 뺐을 때 다른 자격 증명(IMDS 등)을 찾는지
#   를 출력한다. Python이 없는 web(nginx)은 ① · ②의 폴더 확인만 한다.
#
#   사용: bash infra/step3/check/sa-check.sh [-a "앱 목록"] [이름표]
#     -a  기본 "dashboard-api sensor-worker web verify" (verify는 Job이 돌고 있을 때만)
#     이름표  결과를 /tmp/sa-<이름표>.txt 에도 남긴다 (기본 now)
#   Pod 안에서 쓰는 것은 kubectl exec 뿐이다 (이미지 · 앱 코드는 그대로)
set -euo pipefail

APPS="dashboard-api sensor-worker web verify"
while getopts "a:h" o; do
  case $o in
    a) APPS=$OPTARG ;;
    *) sed -n '2,17p' "$0"; exit 0 ;;
  esac
done
shift $((OPTIND - 1))
LABEL=${1:-now}
NS=iot
OUT=/tmp/sa-$LABEL.txt

# Pod 안에서 돌리는 확인 (Python 표준 라이브러리 + 있으면 botocore). 한 줄에 "이름<TAB>값"
PROBE=$(cat <<'PY'
import json, os, socket, ssl, urllib.error, urllib.request
D = "/var/run/secrets/kubernetes.io/serviceaccount"
def out(k, v): print(f"{k}\t{v}", flush=True)

if os.path.isdir(D):
    out("토큰 폴더", " ".join(sorted(n for n in os.listdir(D) if not n.startswith(".."))))
    tok = open(f"{D}/token").read().strip()
    ctx = ssl.create_default_context(cafile=f"{D}/ca.crt")
    base = f"https://{os.environ['KUBERNETES_SERVICE_HOST']}:{os.environ['KUBERNETES_SERVICE_PORT']}"
    def k8s(path, method="GET", body=None):
        req = urllib.request.Request(base + path, method=method,
                                     data=json.dumps(body).encode() if body else None,
                                     headers={"Authorization": f"Bearer {tok}", "Content-Type": "application/json"})
        try:
            with urllib.request.urlopen(req, context=ctx, timeout=3) as r:
                return r.status, json.load(r)
        except urllib.error.HTTPError as e:
            return e.code, None
        except Exception as e:
            return type(e).__name__, None
    code, body = k8s("/apis/authentication.k8s.io/v1/selfsubjectreviews", "POST",
                     {"apiVersion": "authentication.k8s.io/v1", "kind": "SelfSubjectReview"})
    out("토큰으로 나는 누구", body["status"]["userInfo"]["username"] if body else f"실패 {code}")
    ns = open(f"{D}/namespace").read().strip()
    code, _ = k8s(f"/api/v1/namespaces/{ns}/secrets")
    out("토큰으로 Secret 목록", {200: "200 (읽힘!)", 403: "403 거부"}.get(code, code))
else:
    out("토큰 폴더", "없음")

def imds(method, path, headers):
    req = urllib.request.Request("http://169.254.169.254" + path, method=method, headers=headers)
    try:
        with urllib.request.urlopen(req, timeout=2) as r:
            return f"{r.status} (받음!)"
    except urllib.error.HTTPError as e:
        return {401: "401 거부 (토큰 필요 = IMDSv2만)"}.get(e.code, str(e.code))
    except (TimeoutError, socket.timeout):
        return "응답 없음 (2초)"
    except urllib.error.URLError as e:
        return "응답 없음 (2초)" if isinstance(e.reason, (TimeoutError, socket.timeout)) else f"오류 {e.reason}"
out("IMDS v1 GET", imds("GET", "/latest/meta-data/", {}))
out("IMDS v2 토큰 PUT", imds("PUT", "/latest/api/token", {"X-aws-ec2-metadata-token-ttl-seconds": "60"}))

try:
    import botocore.session
except ImportError:
    out("SDK 자격 증명 (키 뺌)", "SDK 없음")
else:
    have = "AWS_ACCESS_KEY_ID" in os.environ
    for k in ("AWS_ACCESS_KEY_ID", "AWS_SECRET_ACCESS_KEY", "AWS_SESSION_TOKEN", "AWS_PROFILE"):
        os.environ.pop(k, None)
    os.environ.update(AWS_METADATA_SERVICE_TIMEOUT="2", AWS_METADATA_SERVICE_NUM_ATTEMPTS="1")
    c = botocore.session.get_session().get_credentials()
    out("앱 키 (Secret)", "있음" if have else "없음")
    out("SDK 자격 증명 (키 뺌)", f"{c.method} (찾음!)" if c else "없음")
PY
)

check() {
  local app=$1 pod spec
  pod=$(ssh cp "kubectl get pods -n $NS -l app.kubernetes.io/name=$app --field-selector=status.phase=Running \
          -o custom-columns=N:.metadata.name,D:.metadata.deletionTimestamp --no-headers 2>/dev/null" \
        | awk '$2=="<none>"{print $1; exit}')
  echo "== $app"
  if [ -z "$pod" ]; then echo "  (Running Pod 없음 → 건너뜀)"; return; fi
  # SA 이름 · Pod의 automount · 볼륨 이름 · 노드
  spec=$(ssh cp "kubectl get pod -n $NS $pod -o jsonpath='{.spec.serviceAccountName}|{.spec.automountServiceAccountToken}|{.spec.volumes[*].name}|{.spec.nodeName}'")
  IFS='|' read -r sa pauto vols node <<< "$spec"
  sauto=$(ssh cp "kubectl get sa -n $NS $sa -o jsonpath='{.automountServiceAccountToken}'")
  printf '  %s: %s (%s)\n' "Pod" "$pod" "$node"
  printf '  %s: %s\n' "SA" "$sa"
  printf '  %s: Pod %s · SA %s\n' "토큰 자동 마운트 설정" "${pauto:-(없음)}" "${sauto:-(없음)}"
  printf '  %s: %s\n' "토큰 볼륨" "$(tr ' ' '\n' <<< "$vols" | grep -m1 '^kube-api-access-' || echo 없음)"
  if [ "$app" = web ]; then   # nginx 이미지: Python 없음 → 폴더만 본다
    local tdir
    # 폴더가 없으면 ls가 아무것도 안 낸다 → 빈 값이면 "없음" (sed는 빈 입력에 줄을 만들지 않으므로 셸 기본값으로)
    tdir=$(ssh cp "kubectl exec -n $NS $pod -c web -- sh -c 'ls /var/run/secrets/kubernetes.io/serviceaccount 2>/dev/null | tr \"\n\" \" \" || true'" | sed 's/ *$//')
    printf '  %s: %s\n' "토큰 폴더" "${tdir:-없음}"
    printf '  %s: %s\n' "IMDS · SDK" "(Python 없음 · AWS를 안 부름 → 건너뜀)"
    return
  fi
  ssh cp "kubectl exec -i -n $NS $pod -c $app -- python -" <<< "$PROBE" \
    | while IFS=$'\t' read -r k v; do printf '  %s: %s\n' "$k" "$v"; done || echo "  (kubectl exec 실패)"
}

{
  echo "sa-check ($LABEL)  $(date '+%F %T')"
  for a in $APPS; do check "$a"; done
} | tee "$OUT"
echo "(결과 파일 $OUT)"
