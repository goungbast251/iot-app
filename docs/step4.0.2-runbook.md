# step4.0.2 따라 하기: WSL → ECR push

WSL에서 이미지 4개를 **`linux/amd64`로 빌드**해 4.0.1에서 만든 ECR 리포지토리에 **Git 커밋 앞 7자리 태그**로 올린다. 올린 뒤 아키텍처 · 실행 사용자 · 커밋 라벨을 확인하고, **같은 태그로 다시 올리면 거절되는지**, push 때 스캔 결과까지 본다. 클러스터는 이번 단계에서 건드리지 않는다 (받는 것은 4.0.3).

| 이번에 하는 것 | 결과 |
| --- | --- |
| `push-images.sh` 한 번 실행 | ECR 로그인 → 빌드 → push → 스캔 대기, 이미지 4개가 같은 태그(커밋)로 올라감 |
| 올라간 것 확인 | 이미지 하나 = manifest 하나, `linux/amd64`, 비루트 사용자, 커밋 라벨 = `git rev-parse HEAD` |
| 같은 태그 다시 push | **거절** (`already exists` · `immutable`), ECR의 이미지는 그대로 |
| 스캔 결과 | 이미지마다 심각도별 개수, CRITICAL · HIGH 목록 |

- 회색 상자 안의 명령을 **복사해서 붙여 넣고 Enter**만 누르면 된다. 이번 단계는 **모두 WSL**에서 실행한다 (노드에 SSH 하지 않음).
- 상자마다 **"이렇게 보이면 성공"** 출력이 있다. 다르면 9. 문제 해결에서 같은 증상을 찾는다.
- 태그는 **실행할 때의 커밋**이라 내 화면과 다르다. 이 문서는 `a1b2c3d`로 적었다.

> **실제 결과 (11/23, 태그 `eeb9afa`):** 모든 확인을 통과했다. 예상과 달랐던 것은 ① 이미지 종류가 OCI manifest(5.1), ② 거절 메시지 문구(6장), ③ 스캔 CRITICAL이 앱 이미지에도 있음(7장, **기록만 하기로 함**)이다. 아래 출력은 실제 값으로 고쳤다.<br />
> 계정 ID(`111122223333`) · 태그 · digest · 크기 · 스캔 개수는 내 화면과 다르다. **굵은 글자**가 같으면 성공이다.<br />
> 화면 그림을 노션에 올릴 때 **계정 ID는 가린다.**

---

## 목차

- 0. 시작 전에
- 1. 이미지 흐름 (Docker Hub → ECR)
- 2. 태그 규칙 (Git 커밋 앞 7자리)
- 3. ECR 로그인
- 4. 빌드 · 태그 · push
- 5. 올라간 것 확인
- 6. 같은 태그 다시 push → 거절되는지
- 7. 스캔 결과
- 8. 요금
- 9. 문제 해결
- 10. 결과 요약

---

## 0. 시작 전에

| 항목 | 확인 (WSL) | 이렇게 나오면 됨 |
| --- | --- | --- |
| AWS CLI 관리자 자격 | `aws sts get-caller-identity --query Arn --output text` | 3.0에서 EC2를 만든 그 사용자 ARN |
| 로컬 설정이 꺼져 있는지 | `echo "${AWS_ENDPOINT_URL:-비어 있음}"` | **`비어 있음`** |
| Docker Engine | `docker info --format '{{.ServerVersion}}'` | 버전 숫자 (안 나오면 `sudo service docker start`) |
| 4.0.1 리포지토리 | `aws ecr describe-repositories --query 'repositories[].repositoryName' --output text \| tr '\t' '\n' \| sort` | **4줄**: `iot-dashboard-api` · `iot-sensor-worker` · `iot-simulator` · `iot-web` |
| 최신 코드 | `cd ~/iot-cloud/iot-app && git pull && ls infra/step4/ecr` | `create-repos.sh  delete-repos.sh  env.sh  lifecycle-policy.json  push-images.sh` |
| 빌드 재료가 커밋과 같은지 | `git status --short -- services simulator schema .dockerignore` | **아무것도 안 나옴** (2장) |

> 클러스터(EC2)는 **꺼져 있어도 된다.** 이번 단계는 ECR과 WSL만 쓴다.

---

## 1. 이미지 흐름 (Docker Hub → ECR)

```txt
 WSL (~/iot-cloud/iot-app, 커밋 a1b2c3d)
   docker build --platform linux/amd64  ─┬─ services/sensor-worker/Dockerfile → iot-sensor-worker
                                         ├─ services/dashboard-api/Dockerfile → iot-dashboard-api
                                         ├─ services/web/Dockerfile           → iot-web
                                         └─ simulator/Dockerfile              → iot-simulator (verify)
   docker push ──▶ <계정>.dkr.ecr.ap-northeast-2.amazonaws.com/iot-*:a1b2c3d
                     └ push 때 스캔 (CVE)          ──▶ (4.0.3) EC2 노드가 pull ──▶ (EKS) 운영 노드가 pull
```

| 항목 | step2 ~ 3 (`docker/push.sh`) | step4 (`infra/step4/ecr/push-images.sh`) |
| --- | --- | --- |
| 레지스트리 | Docker Hub `goungbast251` (공개) | **ECR** (비공개, IAM으로 로그인) |
| 이미지 | 5개 (`iot-local` 포함) | **4개** (앱 3 + verify. `iot-local`은 로컬 대체물이라 제외) |
| 태그 | `<단계>` · `<단계>-<커밋>` 2개 | **`<커밋 앞 7자리>` 1개** |
| 같은 태그 다시 올리기 | 덮어씀 | **거절** (4.0.1 `IMMUTABLE`) → 스크립트는 있으면 건너뜀 |
| 빌드 기록(attestation) | 붙음 (`unknown/unknown` 줄이 보였다) | **안 붙임** (`--provenance=false`) → 태그 하나 = 이미지 하나 |
| 커밋 기록 | 태그 이름에만 | 태그 + 이미지 라벨 `org.opencontainers.image.revision` (전체 커밋 번호) |

- Dockerfile · 앱 코드는 **바꾸지 않는다.** step2.3에서 최적화한 그대로 빌드한다.
- Docker Hub 이미지는 지우지 않는다.

---

## 2. 태그 규칙 (Git 커밋 앞 7자리)

```bash
cd ~/iot-cloud/iot-app
git rev-parse --short=7 HEAD
git log -1 --format='%h %s'
```

**이렇게 보이면 성공** — 7자리 커밋 번호 (이것이 이번에 올릴 태그):

```txt
a1b2c3d
a1b2c3d feat(step4.0.2): WSL → ECR push 스크립트 · 안내서
```

| 규칙 | 스크립트가 하는 일 | 이유 |
| --- | --- | --- |
| 태그 = `git rev-parse --short=7 HEAD` | 그대로 태그로 쓴다 | 이미지만 보고 어느 코드로 만들었는지 안다 |
| 빌드 재료가 커밋과 같아야 함 | `services` · `simulator` · `schema` · `.dockerignore`에 커밋하지 않은 변경이 있으면 **멈춘다** | 고친 채로 빌드하면 태그(커밋)와 내용이 달라진다 |
| 같은 커밋 이미지가 이미 있음 | **건너뛴다** (`있음 ... 건너뜀`) | IMMUTABLE이라 어차피 못 올리고, 같은 코드라 올릴 필요도 없다 |
| 라벨 | `org.opencontainers.image.revision=<전체 커밋 번호>` | 7자리가 겹치는 드문 경우에도 정확한 커밋을 남긴다 |

> **커밋마다 push하지 않는다.** 문서만 바뀐 커밋도 태그가 새로 생겨 4.0.1의 "최근 10개" 칸을 차지한다. **클러스터에 올릴 코드가 정해졌을 때만** 실행한다.

---

## 3. ECR 로그인

스크립트 1/4 단계가 아래를 대신한다. 손으로 할 때만 쓴다.

```bash
ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
aws ecr get-login-password --region ap-northeast-2 \
  | docker login --username AWS --password-stdin "$ACCOUNT_ID.dkr.ecr.ap-northeast-2.amazonaws.com"
```

**이렇게 보이면 성공**: **`Login Succeeded`**

| 보이는 것 | 뜻 |
| --- | --- |
| 사용자 이름이 늘 `AWS` | ECR은 IAM 자격으로 **12시간짜리 토큰**을 받아 비밀번호로 쓴다 (내 IAM 키를 Docker에 주지 않는다) |
| `WARNING! Your credentials are stored unencrypted in '/home/<나>/.docker/config.json'` | WSL Docker Engine은 비밀번호 저장소가 없어 파일에 둔다. **12시간 뒤 만료**되는 토큰이라 길게 남지 않는다 (스크립트는 이 경고를 숨긴다) |
| 12시간 뒤 push가 `no basic auth credentials` | 토큰 만료 → 다시 로그인 (스크립트는 실행할 때마다 로그인한다) |

---

## 4. 빌드 · 태그 · push

**WSL**:

```bash
cd ~/iot-cloud/iot-app
bash infra/step4/ecr/push-images.sh
```

**이렇게 보이면 성공** (처음은 몇 분. 빌드 캐시가 있으면 더 빠르다):

```txt
계정 111122223333 · 리전 ap-northeast-2 · 커밋 a1b2c3d

== 1/4 ECR 로그인 (111122223333.dkr.ecr.ap-northeast-2.amazonaws.com, 12시간 유효)
Login Succeeded

== 2/4 빌드 · push (linux/amd64, 태그 a1b2c3d)
빌드 중   iot-sensor-worker ...
올림      iot-sensor-worker:a1b2c3d (linux/amd64 · 사용자 10001)
빌드 중   iot-dashboard-api ...
올림      iot-dashboard-api:a1b2c3d (linux/amd64 · 사용자 10001)
빌드 중   iot-web ...
올림      iot-web:a1b2c3d (linux/amd64 · 사용자 101)
빌드 중   iot-simulator ...
올림      iot-simulator:a1b2c3d (linux/amd64 · 사용자 10001)

== 3/4 스캔 결과 (push 때 스캔, 끝날 때까지 기다림)
IMAGE              STATUS    CRITICAL HIGH MEDIUM LOW (그 밖)
iot-sensor-worker  COMPLETE         1   13      7   0 (0)
iot-dashboard-api  COMPLETE         1   13      7   0 (0)
iot-web            COMPLETE         7   24     20   7 (0)
iot-simulator      COMPLETE        30  254    141  15 (453)

== 4/4 ECR에 올라간 이미지 (태그 a1b2c3d)
IMAGE              TAG       SIZE(MB)  DIGEST
iot-sensor-worker  a1b2c3d       35.6  sha256:156106ba9d9c...
iot-dashboard-api  a1b2c3d       46.9  sha256:a61e4548891b...
iot-web            a1b2c3d        5.3  sha256:ae451dc05dcb...
iot-simulator      a1b2c3d      397.1  sha256:bb003fc7eaef...

== 완료
이미지 주소: 111122223333.dkr.ecr.ap-northeast-2.amazonaws.com/<이름>:a1b2c3d
  4.0.4에서 values.yaml 의 image.registry · image.tag · verify.tag 에 쓴다
다음: 안내서 5장 (올라간 것 확인)
```

- **`올림` 4줄 모두 `linux/amd64`**, 사용자는 **`10001`**(web만 nginx 비루트 **`101`**). 스캔 **`COMPLETE`** 4줄.
- 스캔 개수 · 크기는 11/23 실제 값이다 (태그 `eeb9afa`, 빌드 · push 약 3분). 스캔 개수는 베이스 이미지 패치 상태에 따라 달라진다 (7장). 크기는 ECR에 저장된 **압축 크기**라 `docker images`의 크기보다 작다.
- 다시 실행하면 2/4가 **`있음 ... (같은 커밋 이미지가 이미 ECR에 있다 → 건너뜀)`** 4줄이 된다.

| 스크립트 단계 | 명령 | 포인트 |
| --- | --- | --- |
| 확인 | `git status --porcelain -- services simulator schema .dockerignore` | 변경이 있으면 멈춤 |
| 1/4 로그인 | `aws ecr get-login-password \| docker login --username AWS --password-stdin <레지스트리>` | 3장 |
| 2/4 빌드 | `docker build --platform linux/amd64 --provenance=false --label org.opencontainers.image.revision=<커밋> -f <Dockerfile> -t <레지스트리>/iot-<이름>:<태그> .` | 재료는 레포 맨 위(`.`), `.dockerignore` 그대로 |
| 2/4 push | `docker push <레지스트리>/iot-<이름>:<태그>` | 이미 있으면 건너뜀 (`describe-images`로 먼저 확인) |
| 3/4 스캔 | `aws ecr wait image-scan-complete` → `describe-image-scan-findings` | 4.0.1의 `scanOnPush`가 push 순간 시작 |
| 4/4 목록 | `aws ecr describe-images` | 압축 크기 · digest |

일부만 다시 올릴 때: `IMAGES="web" bash infra/step4/ecr/push-images.sh` (이름에서 `iot-` 뺀 것).

---

## 5. 올라간 것 확인

### 5.1 ECR: 태그 하나 = 이미지 하나

```bash
TAG=$(git rev-parse --short=7 HEAD)
for r in iot-sensor-worker iot-dashboard-api iot-web iot-simulator; do
  aws ecr describe-images --repository-name "$r" --image-ids imageTag="$TAG" \
    --query 'imageDetails[0].[repositoryName, imageTags[0], imageManifestMediaType, imagePushedAt]' --output text
done
```

**이렇게 보이면 성공** — 4줄, 태그가 **커밋 7자리**, 종류가 **`...image.manifest...`** (`index` · `manifest.list`가 아님):

```txt
iot-sensor-worker	a1b2c3d	application/vnd.oci.image.manifest.v1+json	2026-11-23T12:02:17.829000+09:00
iot-dashboard-api	a1b2c3d	application/vnd.oci.image.manifest.v1+json	2026-11-23T12:02:39.020000+09:00
iot-web	a1b2c3d	application/vnd.oci.image.manifest.v1+json	2026-11-23T12:02:47.572000+09:00
iot-simulator	a1b2c3d	application/vnd.oci.image.manifest.v1+json	2026-11-23T12:05:16.200000+09:00
```

> 실제(11/23)는 **OCI manifest**였다 (WSL Docker가 containerd 이미지 저장소를 쓴다). Docker 설정에 따라 `application/vnd.docker.distribution.manifest.v2+json`으로 나올 수도 있다. 둘 다 **이미지 하나**라는 뜻이라 같다. `...image.index...`나 `...manifest.list...`가 나오면 `--provenance=false`가 빠진 것이다 (9장).

### 5.2 아키텍처 · 실행 사용자 · 커밋 라벨

```bash
TAG=$(git rev-parse --short=7 HEAD)
REGISTRY=$(aws sts get-caller-identity --query Account --output text).dkr.ecr.ap-northeast-2.amazonaws.com
for n in sensor-worker dashboard-api web simulator; do
  printf '%-15s ' "$n"
  docker image inspect "$REGISTRY/iot-$n:$TAG" \
    --format '{{.Os}}/{{.Architecture}}  user={{.Config.User}}  rev={{index .Config.Labels "org.opencontainers.image.revision"}}'
done
echo "HEAD            $(git rev-parse HEAD)"
```

**이렇게 보이면 성공** — 4줄 모두 **`linux/amd64`**, 사용자 **`10001`**(web **`101`**), `rev`가 마지막 줄 **HEAD와 같다**:

```txt
sensor-worker   linux/amd64  user=10001  rev=a1b2c3d4e5f60718293a4b5c6d7e8f9012345678
dashboard-api   linux/amd64  user=10001  rev=a1b2c3d4e5f60718293a4b5c6d7e8f9012345678
web             linux/amd64  user=101  rev=a1b2c3d4e5f60718293a4b5c6d7e8f9012345678
simulator       linux/amd64  user=10001  rev=a1b2c3d4e5f60718293a4b5c6d7e8f9012345678
HEAD            a1b2c3d4e5f60718293a4b5c6d7e8f9012345678
```

| 확인 | 왜 |
| --- | --- |
| `linux/amd64` | EC2 · EKS 노드가 x86_64. 다른 아키텍처면 Pod가 `exec format error`로 죽는다 |
| 사용자가 숫자(비루트) | 3.x chart의 `runAsNonRoot`가 이미지만 보고 판단한다 (step2.1) |
| `rev` = HEAD | 이 이미지가 정확히 이 커밋으로 만들어졌다 |

---

## 6. 같은 태그 다시 push → 거절되는지

ECR에 있는 `iot-web:<태그>`와 **내용이 다른 이미지**(라벨 하나 추가)를 같은 이름으로 만들어 올려 본다.

```bash
TAG=$(git rev-parse --short=7 HEAD)
REGISTRY=$(aws sts get-caller-identity --query Account --output text).dkr.ecr.ap-northeast-2.amazonaws.com
IMG="$REGISTRY/iot-web:$TAG"
echo "전  $(aws ecr describe-images --repository-name iot-web --image-ids imageTag="$TAG" --query 'imageDetails[0].imageDigest' --output text)"
echo "FROM $IMG" | docker build --label test=overwrite -q -t "$IMG" - > /dev/null
docker push "$IMG"
echo "후  $(aws ecr describe-images --repository-name iot-web --image-ids imageTag="$TAG" --query 'imageDetails[0].imageDigest' --output text)"
```

**이렇게 보이면 성공** — push가 **`already exists`** · **`immutable`** 로 거절되고, ECR digest가 **전 = 후**:

```txt
전  sha256:ae451dc05dcb759eca2d140469791c11d13b5ae2cc0c4741bed7a34f255309af
The push refers to repository [111122223333.dkr.ecr.ap-northeast-2.amazonaws.com/iot-web]
576fe098e846: Layer already exists
2ff4f29d8258: Pushed
...
d85e5dda2deb: Layer already exists
error from registry: The image tag 'a1b2c3d' already exists in the 'iot-web' repository and cannot be overwritten because the tag is immutable.
후  sha256:ae451dc05dcb759eca2d140469791c11d13b5ae2cc0c4741bed7a34f255309af
```

> 레이어 몇 개가 `Pushed`로 나와도 된다. 레이어를 먼저 올리고 **마지막에 태그를 붙이는 순간 거절**되므로, 태그가 가리키는 이미지(digest)는 바뀌지 않는다.

내 WSL의 `iot-web:<태그>`는 방금 만든 시험용 이미지로 바뀌었으므로 ECR 것으로 되돌린다 (WSL에서 **pull도 되는지** 함께 확인):

```bash
docker pull "$IMG" | tail -1
docker image inspect "$IMG" --format 'test 라벨: {{index .Config.Labels "test"}}'
```

**이렇게 보이면 성공** — ECR 이미지를 받아 **`test` 라벨이 비어 있다** (`overwrite`가 아님):

```txt
111122223333.dkr.ecr.ap-northeast-2.amazonaws.com/iot-web:a1b2c3d
test 라벨:
```

> **같은 태그 = 같은 이미지**가 ECR에서 강제된다. 누가 같은 커밋 태그로 다른 내용을 올리려 해도 막히므로, 4.0.4(개발)에서 검증한 태그를 EKS(운영)에 그대로 써도 된다.

---

## 7. 스캔 결과

4장 3/4가 심각도별 개수를 보여 줬다. CRITICAL · HIGH만 이름을 본다:

```bash
TAG=$(git rev-parse --short=7 HEAD)
for r in iot-sensor-worker iot-dashboard-api iot-web iot-simulator; do
  echo "== $r"
  aws ecr describe-image-scan-findings --repository-name "$r" --image-id imageTag="$TAG" \
    --query 'imageScanFindings.findings[?severity==`CRITICAL` || severity==`HIGH`].[severity, name, attributes[?key==`package_name`].value | [0]]' \
    --output text | sort | head -10
done
```

**이렇게 보이면 성공** — 이미지마다 `심각도  CVE 번호  패키지` 줄 (없으면 빈 줄). 실제(11/23, 일부):

```txt
== iot-sensor-worker
CRITICAL	CVE-2026-4738	zlib
HIGH	CVE-2026-107496	openssl
HIGH	CVE-2026-107778	krb5
...
== iot-dashboard-api
CRITICAL	CVE-2026-4738	zlib
HIGH	CVE-2026-107496	openssl
...
== iot-web
CRITICAL	CVE-2025-15467	openssl
CRITICAL	CVE-2026-4738	zlib
...
== iot-simulator
CRITICAL	CVE-2026-31536	linux
CRITICAL	CVE-2026-49261	mariadb
...
```

| 이미지 | 베이스 | CRITICAL / HIGH (11/23) | 주요 패키지 |
| --- | --- | --- | --- |
| `iot-sensor-worker` | `python:3.12-alpine` | **1 / 13** | zlib · openssl · krb5 |
| `iot-dashboard-api` | `python:3.12-alpine` | **1 / 13** | zlib · openssl · krb5 |
| `iot-web` | `nginxinc/nginx-unprivileged:1.27-alpine-slim` | **7 / 24** | openssl · zlib |
| `iot-simulator` | `python:3.12` (Debian 전체) | **30 / 254** | linux · mariadb · tiff 등 |

- 기본 스캔은 **운영체제 패키지의 알려진 취약점(CVE)**을 찾는다. 앱 코드(파이썬 패키지)의 취약점이 아니라 **베이스 이미지 안의 패키지**다.
- 예상(alpine은 적음)보다 많았다. 추정 원인 두 가지 (확인 안 함): ① `docker build`에 `--pull`이 없어 WSL에 **11/17쯤 받아 둔 베이스 이미지**를 그대로 써서 그 뒤 보안 패치가 빠졌다, ② web의 **nginx 1.27**이 오래된 버전이다.
- **결정 (11/23): 이번 단계에서는 기록만 한다** (배포를 막지 않음). 줄이려면 스크립트에 `--pull` 추가 → 새 커밋(새 태그)으로 다시 push, nginx 버전 올리기는 Dockerfile 변경이라 따로 정한다.
- `iot-simulator`는 서비스가 아니라 **verify Job**(확인할 때만 4분)이다. 줄이려면 step2.3처럼 `python:3.12-slim` · 멀티 스테이지로 바꾸면 되지만, Dockerfile은 이번 단계에서 바꾸지 않는다.
- 콘솔: **ECR → 리포지토리 → iot-simulator → 이미지 태그 → 취약성** 에서 같은 목록이 보인다 (화면 그림).

---

## 8. 요금

| 항목 | 요금 |
| --- | --- |
| push (ECR로 들어오는 전송) | 없음 |
| 저장 | ECR 압축 크기 합계 × GB당 월 약 0.1달러. 11/23 합계 약 **485 MB** → 월 약 0.05달러 |
| 기본 스캔 | 없음 |
| WSL에서 pull (6장) | 인터넷으로 나가는 전송 요금. 이미지 하나 크기만큼이라 매우 작다 |

- 시간당 요금이 붙는 것은 없다. 클러스터도 켜지 않았으므로 `stop-step.sh`는 필요 없다.
- 커밋마다 올리지 않는다 (2장). 오래된 것은 4.0.1의 자동 삭제 규칙(최근 10개)이 지운다.

---

## 9. 문제 해결

| 증상 | 원인 | 해결 |
| --- | --- | --- |
| `빌드 재료에 커밋하지 않은 변경이 있다` | `services` · `simulator` · `schema` · `.dockerignore`를 고친 채로 실행 | 커밋하거나 `git checkout -- <파일>`로 되돌린 뒤 다시 실행 |
| `Cannot connect to the Docker daemon` | WSL의 Docker Engine이 꺼짐 | `sudo service docker start` |
| `no basic auth credentials` · `denied: Your authorization token has expired` | 로그인 안 함 · 토큰 12시간 만료 | 스크립트를 다시 실행 (로그인부터 한다) 또는 3장 |
| `name unknown: The repository with name 'iot-...' does not exist` | 4.0.1을 안 했거나 다른 리전 | `bash infra/step4/ecr/create-repos.sh` |
| `tag invalid ... immutable` 이 **4장**에서 나옴 | 스크립트 밖에서 같은 태그를 먼저 올렸다 | 정상이다 (이미 있음). 다시 실행하면 `있음 ... 건너뜀` |
| 5.1 종류가 `image.index` · `manifest.list` | `--provenance=false` 없이 손으로 `docker buildx build --push` 함 | 그 태그는 IMMUTABLE이라 못 바꾼다 → 다음 커밋에서 스크립트로 올린다 |
| 5.2 아키텍처가 `arm64` | ARM 컴퓨터에서 `--platform` 없이 빌드 | 스크립트로 빌드 (`--platform linux/amd64` 고정) |
| 3/4 STATUS가 `없음` · `FAILED` | 스캔이 아직 안 끝남 · 지원하지 않는 이미지 | 1 ~ 2분 뒤 7장 명령으로 다시 본다 |
| 6장 push가 **성공**함 | 리포지토리가 `MUTABLE` | 4.0.1 4.4 (`create-repos.sh` 다시 실행이 `IMMUTABLE`로 되돌린다). 덮어쓴 태그는 다음 커밋으로 다시 올린다 |

---

## 10. 결과 요약

| 확인 | 결과 | 장 |
| --- | --- | --- |
| 태그 | **Git 커밋 앞 7자리**, 빌드 재료에 변경이 있으면 멈춤 | 2장 |
| 로그인 | `Login Succeeded` (12시간 토큰) | 3장 |
| push | 이미지 **4개**, 같은 태그 | 4장 |
| 이미지 하나 = manifest 하나 | `vnd.oci.image.manifest.v1+json` (`index` · `manifest.list` 아님) | 5.1 |
| 아키텍처 · 사용자 · 라벨 | **`linux/amd64`**, `10001`(web `101`), `rev` = HEAD | 5.2 |
| 같은 태그 다시 push | **거절** (`error from registry: ... already exists ... tag is immutable`), digest 전 = 후 | 6장 |
| WSL pull | ECR 이미지로 되돌아옴 (`test` 라벨 없음) | 6장 |
| 스캔 | 4개 `COMPLETE`, CRITICAL 1 · 1 · 7 · 30 → **기록만** | 7장 |

### 상태 (시작 → 끝)

| 항목 | 시작 (4.0.1 끝) | 끝 (4.0.2) |
| --- | --- | --- |
| ECR | 리포지토리 4개 (비어 있음) | 리포지토리마다 **이미지 1개** (태그 = 커밋) |
| chart | `image.registry: goungbast251` | 변화 없음 (4.0.4에서 바꿈) |
| 클러스터 | 3노드 (정지) | 변화 없음 |
| 시간당 요금 | 없음 | 없음 (저장 용량만큼) |

### 실제 실행 결과 (11/23)

| 항목 | 결과 |
| --- | --- |
| 실행 날짜 · 태그(커밋) | 2026-11-23 · **`eeb9afa`** |
| 빌드 · push 걸린 시간 | 약 3분 (push 시각 12:02:17 ~ 12:05:16) |
| 이미지별 크기(MB) | sensor-worker 35.6 · dashboard-api 46.9 · web 5.3 · simulator 397.1 (합계 약 485) |
| 5.1 manifest 종류 | 4개 모두 `application/vnd.oci.image.manifest.v1+json` |
| 5.2 아키텍처 · 사용자 · 라벨 | 4개 모두 `linux/amd64`, 10001 (web 101), `rev` = HEAD `eeb9afa2a80b...` |
| 6장 거절 메시지 | `error from registry: The image tag 'eeb9afa' already exists in the 'iot-web' repository and cannot be overwritten because the tag is immutable.` digest 전 = 후 `ae451dc0...` |
| 6장 WSL pull | `test` 라벨 비어 있음 (ECR 이미지로 돌아옴) |
| 스캔 CRITICAL / HIGH | sensor-worker 1 / 13 · dashboard-api 1 / 13 · web 7 / 24 · simulator 30 / 254 → **기록만** |
| 예상과 다른 점 | OCI manifest, 거절 문구, 스캔 개수 (위 각 장에 반영) |

다음 단계: **4.0.3 EC2 클러스터 → ECR pull** (노드 IAM 역할 + `ecr-credential-provider`, 테스트 Pod로 pull 확인, Pod에서 노드 역할에 닿지 않는지 3.11 재확인).
