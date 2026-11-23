#!/usr/bin/env bash
# step4.0.1 ECR 리포지토리 지우기: 안에 든 이미지까지 모두 지운다 (되돌릴 수 없다)
#   프로젝트를 완전히 끝낼 때만 쓴다. 개발 · 운영 클러스터가 이 이미지를 받으므로 평소에는 지우지 않는다
# 실행: bash infra/step4/ecr/delete-repos.sh   (레포 맨 위, WSL)
set -euo pipefail
# shellcheck source-path=SCRIPTDIR source=env.sh
source "$(dirname "$0")/env.sh"

ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
echo "계정 $ACCOUNT_ID · 리전 $AWS_REGION"
echo "지울 리포지토리: ${REPOS[*]} (안의 이미지 포함)"
read -r -p "정말 지우려면 delete 를 입력: " answer
[ "$answer" = "delete" ] || { echo "취소"; exit 1; }

say "리포지토리 지우기"
for repo in "${REPOS[@]}"; do
  if aws ecr describe-repositories --repository-names "$repo" > /dev/null 2>&1; then
    aws ecr delete-repository --repository-name "$repo" --force > /dev/null
    echo "지움      $repo"
  else
    echo "없음      $repo"
  fi
done

say "남은 것 (아무것도 없어야 한다)"
left=$(aws ecr describe-repositories --query "repositories[?starts_with(repositoryName, '$ORG-')].repositoryName" --output text)
echo "${left:-없음}"
