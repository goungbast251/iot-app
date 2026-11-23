#!/usr/bin/env bash
# step4.0.3 노드에서 실행 (root): kubelet 이미지 자격 증명 플러그인 ecr-credential-provider 설치
#   1) 바이너리를 artifacts.k8s.io에서 받아 .sha256과 맞는지 확인 후 설치
#   2) 플러그인 설정 /etc/kubernetes/credential-provider-config.yaml
#   3) kubelet 플래그 2개를 /etc/sysconfig/kubelet 의 KUBELET_EXTRA_ARGS에 덧붙임 (--node-ip는 그대로)
#   4) kubelet 다시 시작 (돌고 있는 Pod는 그대로)
#   여러 번 실행해도 된다
# 실행: WSL에서 setup-ecr-pull.sh 가 scp로 보낸 뒤  sudo ECP_VERSION=v1.36.2 bash install-ecr-provider.sh
set -euo pipefail
VER="${ECP_VERSION:?ECP_VERSION 필요 (예: v1.36.2)}"
HERE="$(cd "$(dirname "$0")" && pwd)"
BIN_DIR=/usr/local/libexec/kubelet-credential-providers
CONF=/etc/kubernetes/credential-provider-config.yaml
SYSCONF=/etc/sysconfig/kubelet
URL="https://artifacts.k8s.io/binaries/cloud-provider-aws/$VER/linux/amd64/ecr-credential-provider-linux-amd64"

echo "[1/4] 플러그인 $VER 받기 · 체크섬 확인"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
curl -fsSL -o "$tmp/ecr-credential-provider" "$URL"
want=$(curl -fsSL "$URL.sha256" | awk '{print $1}')
got=$(sha256sum "$tmp/ecr-credential-provider" | awk '{print $1}')
if [ "$want" != "$got" ]; then echo "체크섬이 다르다 (받은 파일 $got / 공개 값 $want). 설치하지 않는다." >&2; exit 1; fi
install -D -m 0755 "$tmp/ecr-credential-provider" "$BIN_DIR/ecr-credential-provider"
echo "sha256 일치 ${got:0:16}... → $BIN_DIR/ecr-credential-provider"

echo "[2/4] 플러그인 설정 → $CONF"
install -D -m 0644 "$HERE/credential-provider-config.yaml" "$CONF"
grep -E '^\s*-\s*"|name:' "$CONF" | sed -e 's/ *#.*//' -e 's/^ */  /'

echo "[3/4] kubelet 플래그 → $SYSCONF"
ARGS="--image-credential-provider-config=$CONF --image-credential-provider-bin-dir=$BIN_DIR"
cp -p "$SYSCONF" "$SYSCONF.before-step4" 2>/dev/null || true   # 4/4에서 kubelet이 안 뜨면 되돌린다
if grep -q -- '--image-credential-provider-config' "$SYSCONF" 2>/dev/null; then
  echo "있음 (그대로 둔다)"
elif grep -q '^KUBELET_EXTRA_ARGS=' "$SYSCONF" 2>/dev/null; then
  sed -i "s|^KUBELET_EXTRA_ARGS=\(.*\)$|KUBELET_EXTRA_ARGS=\1 $ARGS|" "$SYSCONF"; echo "덧붙임"
else
  echo "KUBELET_EXTRA_ARGS=$ARGS" >> "$SYSCONF"; echo "새로 씀"
fi
sed 's/^/  /' "$SYSCONF"

echo "[4/4] kubelet 다시 시작"
systemctl restart kubelet
ok=""
for _ in $(seq 1 15); do sleep 2; systemctl is-active --quiet kubelet && ok=1 && break; done
if [ -z "$ok" ]; then
  echo "kubelet이 뜨지 않는다 → 플래그를 되돌리고 다시 시작한다" >&2
  journalctl -u kubelet -n 5 --no-pager >&2 || true
  [ -f "$SYSCONF.before-step4" ] && cp -p "$SYSCONF.before-step4" "$SYSCONF"
  systemctl restart kubelet; exit 1
fi
echo "kubelet $(systemctl is-active kubelet)"
rm -f "$HERE/credential-provider-config.yaml" "$HERE/install-ecr-provider.sh"
