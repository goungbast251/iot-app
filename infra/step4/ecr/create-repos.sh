#!/usr/bin/env bash
# step4.0.1 ECR 리포지토리 만들기: 이미지 4개 (앱 3 + verify)
#   리포지토리마다: 태그 덮어쓰기 금지 · push 때 스캔 · 오래된 이미지 자동 삭제 규칙 · 태그
#   여러 번 실행해도 된다 (이미 있으면 설정만 다시 맞춘다)
# 실행: bash infra/step4/ecr/create-repos.sh   (레포 맨 위, WSL)
set -euo pipefail
# shellcheck source-path=SCRIPTDIR source=env.sh
source "$(dirname "$0")/env.sh"

if [ -n "${AWS_ENDPOINT_URL:-}" ]; then
  echo "AWS_ENDPOINT_URL이 설정돼 있다 (step1 로컬 설정). 새 터미널에서 다시 실행한다." >&2; exit 1
fi

ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
REGISTRY="$ACCOUNT_ID.dkr.ecr.$AWS_REGION.amazonaws.com"
echo "계정 $ACCOUNT_ID · 리전 $AWS_REGION"

say "1/3 리포지토리 ${#REPOS[@]}개 (태그 덮어쓰기 금지 · push 때 스캔 · AES256 암호화)"
for repo in "${REPOS[@]}"; do
  if aws ecr describe-repositories --repository-names "$repo" > /dev/null 2>&1; then
    # 있으면 설정만 다시 맞춘다 (콘솔에서 바꿨어도 원래대로)
    aws ecr put-image-tag-mutability --repository-name "$repo" \
      --image-tag-mutability "$TAG_MUTABILITY" > /dev/null
    aws ecr put-image-scanning-configuration --repository-name "$repo" \
      --image-scanning-configuration scanOnPush=true > /dev/null
    echo "있음      $repo (설정 다시 맞춤)"
  else
    aws ecr create-repository --repository-name "$repo" \
      --image-tag-mutability "$TAG_MUTABILITY" \
      --image-scanning-configuration scanOnPush=true \
      --encryption-configuration encryptionType=AES256 \
      --tags "${TAGS_KV[@]}" > /dev/null
    echo "만듦      $repo"
  fi
done

say "2/3 자동 삭제 규칙 (태그 없는 이미지 1일 · 최근 10개만 남김)"
for repo in "${REPOS[@]}"; do
  aws ecr put-lifecycle-policy --repository-name "$repo" \
    --lifecycle-policy-text "file://$LIFECYCLE_FILE" > /dev/null
  echo "넣음      $repo"
done

say "3/3 결과"
aws ecr describe-repositories --repository-names "${REPOS[@]}" \
  --query 'repositories[].[repositoryName, imageTagMutability, imageScanningConfiguration.scanOnPush, encryptionConfiguration.encryptionType]' \
  --output table

say "완료"
echo "레지스트리 주소: $REGISTRY"
echo "  values.yaml · values-eks.yaml 의 image.registry 에 이 주소를 넣는다 (4.0.4 · 4.0.5)"
echo "다음: 안내서 4장 (만든 것 확인)"
