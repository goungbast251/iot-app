#!/usr/bin/env bash
# step4.1 WSL에 kubectl · helm 설치 (sudo 없이 ~/.local/bin)
#   step3에서는 cp에 접속(ssh cp)해서 kubectl · helm을 썼다. EKS는 WSL에서 바로 쓴다 (IAM으로 인증)
#   kubectl: 클러스터와 같은 1.36의 최신 패치 / helm: cp와 같은 v4.3.1. 둘 다 sha256을 확인한 뒤 설치한다
#   이미 같은 버전이 있으면 건너뛴다
# 실행: bash infra/step4/eks/install-tools.sh   (WSL)
set -euo pipefail
# shellcheck source-path=SCRIPTDIR source=env.sh
source "$(dirname "$0")/env.sh"
mkdir -p "$BIN_DIR"
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT

say "1/3 kubectl $K8S_VERSION"
KV=$(curl -fsSL "https://dl.k8s.io/release/stable-$K8S_VERSION.txt")
if [ -x "$BIN_DIR/kubectl" ] && "$BIN_DIR/kubectl" version --client 2>/dev/null | grep -q "$KV"; then
  echo "있음      kubectl $KV"
else
  curl -fsSLo "$TMP/kubectl" "https://dl.k8s.io/release/$KV/bin/linux/amd64/kubectl"
  echo "$(curl -fsSL "https://dl.k8s.io/release/$KV/bin/linux/amd64/kubectl.sha256")  $TMP/kubectl" | sha256sum -c --quiet
  install -m 0755 "$TMP/kubectl" "$BIN_DIR/kubectl"
  echo "설치      kubectl $KV (sha256 확인)"
fi

say "2/3 helm $HELM_VERSION"
if [ -x "$BIN_DIR/helm" ] && "$BIN_DIR/helm" version --short 2>/dev/null | grep -q "$HELM_VERSION"; then
  echo "있음      helm $HELM_VERSION"
else
  f="helm-$HELM_VERSION-linux-amd64.tar.gz"
  curl -fsSLo "$TMP/$f" "https://get.helm.sh/$f"
  echo "$(curl -fsSL "https://get.helm.sh/$f.sha256sum" | awk '{print $1}')  $TMP/$f" | sha256sum -c --quiet
  tar -xzf "$TMP/$f" -C "$TMP"
  install -m 0755 "$TMP/linux-amd64/helm" "$BIN_DIR/helm"
  echo "설치      helm $HELM_VERSION (sha256 확인)"
fi

say "3/3 PATH"
# shellcheck disable=SC2016  # ~/.bashrc 에 $HOME · $PATH 를 그대로 적는다
line='export PATH="$HOME/.local/bin:$PATH"'
if grep -qxF "$line" "$HOME/.bashrc" 2>/dev/null; then
  echo "있음      ~/.bashrc 에 ~/.local/bin"
else
  echo "$line" >> "$HOME/.bashrc"
  echo "추가      ~/.bashrc 에 ~/.local/bin (새 터미널부터 적용)"
fi
export PATH="$BIN_DIR:$PATH"
echo
"$BIN_DIR/kubectl" version --client 2>/dev/null | head -n 1
"$BIN_DIR/helm" version --short
echo "지금 터미널에도 쓰려면: source ~/.bashrc"
