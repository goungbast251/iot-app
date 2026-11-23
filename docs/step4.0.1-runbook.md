# step4.0.1 따라 하기: ECR 리포지토리 만들기

WSL(개발) · EC2 클러스터(개발 · 테스트) · EKS(운영)가 **같이 쓰는 이미지 저장소**를 ECR에 만든다. 이번 단계는 **빈 리포지토리와 그 규칙만** 만든다. 이미지를 올리는 것은 4.0.2, 클러스터가 받는 것은 4.0.3이다.

| 이번에 하는 것 | 결과 |
| --- | --- |
| `create-repos.sh` 한 번 실행 | ECR 리포지토리 4개 (앱 3 + verify) |
| 리포지토리 설정 | 태그 덮어쓰기 금지 · push 때 스캔 · AES256 암호화 · 태그 `Organization=iot` `Project=step4` |
| 자동 삭제 규칙 | 태그 없는 이미지 1일 뒤 삭제 · 최근 10개만 남김 |
| 만든 것 확인 | 설정 · 규칙 · 태그 · 레지스트리 주소, 다시 실행해도 그대로인지 |

- 회색 상자 안의 명령을 **복사해서 붙여 넣고 Enter**만 누르면 된다. 이번 단계는 **모두 WSL**에서 실행한다 (노드에 SSH 하지 않음).
- 상자마다 **"이렇게 보이면 성공"** 출력이 있다. 다르면 6. 문제 해결에서 같은 증상을 찾는다.
- **AWS 리소스를 만든다.** 빈 리포지토리는 요금이 없고, 이미지를 올리면 저장한 용량만큼 과금된다 (5장).

> **실제 결과 (11/23):** 실제 AWS에서 실행했고 출력이 이 문서의 "이렇게 보이면 성공"과 **모두 같았다** (다른 점 없음). 화면 그림은 노션 runbook에 넣었고, 결과는 7장 표에 있다.<br />
> 계정 ID(`111122223333`)는 내 화면과 다르다. **굵은 글자**가 같으면 성공이다.<br />
> 화면 그림을 노션에 올릴 때 **계정 ID는 가린다.**

---

## 목차

- 0. 시작 전에
- 1. 왜 하나 (Docker Hub → ECR)
- 2. 만드는 자원과 설정
- 3. 만들기
- 4. 만든 것 확인
- 5. 요금
- 6. 문제 해결
- 7. 결과 요약

---

## 0. 시작 전에

| 항목 | 확인 (WSL) | 이렇게 나오면 됨 |
| --- | --- | --- |
| AWS CLI 관리자 자격 | `aws sts get-caller-identity --query Arn --output text` | 3.0에서 EC2를 만든 그 사용자 ARN |
| 리전 | `aws configure get region` | `ap-northeast-2` (비어 있어도 스크립트가 `ap-northeast-2`로 정함) |
| 로컬 설정이 꺼져 있는지 | `echo "${AWS_ENDPOINT_URL:-비어 있음}"` | **`비어 있음`** (step1의 `local/env.local.sh`를 읽은 터미널이면 새 터미널을 연다) |
| 최신 코드 | `cd ~/iot-cloud/iot-app && git pull && ls infra/step4/ecr` | `create-repos.sh  delete-repos.sh  env.sh  lifecycle-policy.json` |

> 클러스터(EC2)는 **꺼져 있어도 된다.** 이번 단계는 ECR과 WSL만 쓴다.

---

## 1. 왜 하나 (Docker Hub → ECR)

```txt
① WSL 2 (Docker)            ② EC2 kubeadm (개발 · 테스트)        ③ EKS (운영)
 docker build                  ECR에서 이미지 pull (4.0.3)          ECR에서 이미지 pull
     │ docker push (4.0.2)          ▲                                   ▲
     ▼                              │                                   │
 ┌──────────────── ECR (이번 단계: 빈 리포지토리 4개 + 규칙) ────────────────┐
 │ iot-sensor-worker · iot-dashboard-api · iot-web · iot-simulator(verify) │
 └──────────────────────────────────────────────────────────────────────┘
```

| 항목 | step3 (지금) | step4 (4.0.1 이후) |
| --- | --- | --- |
| 이미지 저장소 | Docker Hub `goungbast251/*` (공개) | **ECR** `<계정>.dkr.ecr.ap-northeast-2.amazonaws.com/*` (비공개) |
| 받을 수 있는 사람 | 누구나 | **IAM 권한이 있는 쪽만** (WSL 관리자 · 4.0.3 노드 역할 · EKS 노드) |
| 태그 | `step2.4` · `step3` (단계 이름) | **Git 커밋 앞 7자리** (4.0.2) |
| 같은 태그로 다시 올리기 | 된다 (덮어씀) | **안 된다** (IMMUTABLE) |

- 세 환경이 **같은 저장소의 같은 태그**를 쓰므로 "②에서 검증한 이미지 = ③에서 서비스하는 이미지"가 된다.
- Docker Hub 이미지는 **지우지 않는다** (step3 기록 그대로).

---

## 2. 만드는 자원과 설정

### 2.1 리포지토리 4개

리포지토리 이름은 chart `values.yaml`의 `image` 이름과 같게 했다. chart는 `registry/이름:태그`로 이미지 주소를 만들기 때문에(`_helpers.tpl`의 `iot.image`), 4.0.4에서 `registry` 한 줄만 바꾸면 된다.

| 리포지토리 | 쓰는 곳 | chart 값 |
| --- | --- | --- |
| `iot-sensor-worker` | 앱 (SQS → 판정 → DynamoDB · SNS) | `apps.sensorWorker.image` |
| `iot-dashboard-api` | 앱 (DynamoDB 읽기 API) | `apps.dashboardApi.image` |
| `iot-web` | 앱 (화면, nginx) | `apps.web.image` |
| `iot-simulator` | verify Job (16/16 검증) | `verify.image` |

### 2.2 리포지토리 설정

| 설정 | 값 | 이유 |
| --- | --- | --- |
| 태그 덮어쓰기 | **`IMMUTABLE`** (금지) | 태그 = Git 커밋. 같은 태그에 다른 이미지가 들어가면 "검증한 그 이미지"를 보장할 수 없다 |
| push 때 스캔 | **`scanOnPush=true`** (기본 스캔) | 올릴 때마다 알려진 취약점(CVE)을 자동으로 찾는다 → 4.0.2에서 결과를 본다 |
| 암호화 | `AES256` (ECR 기본 키) | 저장된 이미지를 암호화. KMS 키 요금 없음 |
| 태그 | `Organization=iot` · `Project=step4` | step3와 같은 규칙. 비용 · 정리할 때 찾기 쉽게 |

### 2.3 자동 삭제 규칙 (`lifecycle-policy.json`)

| 순서 | 대상 | 규칙 | 이유 |
| --- | --- | --- | --- |
| 1 | 태그 없는 이미지 | 올린 지 **1일** 뒤 삭제 | 빌드 중 실패 · 멀티 아키텍처 조각 등 쓰지 않는 것 |
| 2 | 모든 이미지 | 최근 **10개**만 남김 | 커밋마다 태그가 생기므로 쌓이지 않게. 저장 요금을 작게 |

> 규칙 2 때문에 **운영(EKS)에서 쓰는 태그보다 새 이미지가 10개 넘게 쌓이면 그 이미지가 지워질 수 있다.** 지금 프로젝트 속도면 넉넉하지만, 운영에 올린 태그는 4.0.5에서 기록해 둔다.

---

## 3. 만들기

**WSL**:

```bash
cd ~/iot-cloud/iot-app
bash infra/step4/ecr/create-repos.sh
```

**이렇게 보이면 성공** (10초 안쪽):

```txt
계정 111122223333 · 리전 ap-northeast-2

== 1/3 리포지토리 4개 (태그 덮어쓰기 금지 · push 때 스캔 · AES256 암호화)
만듦      iot-sensor-worker
만듦      iot-dashboard-api
만듦      iot-web
만듦      iot-simulator

== 2/3 자동 삭제 규칙 (태그 없는 이미지 1일 · 최근 10개만 남김)
넣음      iot-sensor-worker
넣음      iot-dashboard-api
넣음      iot-web
넣음      iot-simulator

== 3/3 결과
------------------------------------------------------
|                DescribeRepositories                |
+--------------------+-------------+-------+---------+
|  iot-sensor-worker |  IMMUTABLE  |  True |  AES256 |
|  iot-dashboard-api |  IMMUTABLE  |  True |  AES256 |
|  iot-web           |  IMMUTABLE  |  True |  AES256 |
|  iot-simulator     |  IMMUTABLE  |  True |  AES256 |
+--------------------+-------------+-------+---------+

== 완료
레지스트리 주소: 111122223333.dkr.ecr.ap-northeast-2.amazonaws.com
  values.yaml · values-eks.yaml 의 image.registry 에 이 주소를 넣는다 (4.0.4 · 4.0.5)
다음: 안내서 4장 (만든 것 확인)
```

| 스크립트가 하는 일 | 명령 |
| --- | --- |
| 리포지토리가 없으면 만든다 | `aws ecr create-repository --image-tag-mutability IMMUTABLE --image-scanning-configuration scanOnPush=true --encryption-configuration encryptionType=AES256 --tags ...` |
| 있으면 설정만 다시 맞춘다 | `put-image-tag-mutability` · `put-image-scanning-configuration` |
| 자동 삭제 규칙 넣기 | `put-lifecycle-policy --lifecycle-policy-text file://lifecycle-policy.json` |

---

## 4. 만든 것 확인

### 4.1 리포지토리 주소

```bash
aws ecr describe-repositories \
  --repository-names iot-sensor-worker iot-dashboard-api iot-web iot-simulator \
  --query 'repositories[].[repositoryName, repositoryUri]' --output table
```

**이렇게 보이면 성공** — 4개 모두 **`<계정>.dkr.ecr.ap-northeast-2.amazonaws.com/<이름>`**:

```txt
----------------------------------------------------------------------------------------------
|                                    DescribeRepositories                                    |
+-------------------+------------------------------------------------------------------------+
|  iot-sensor-worker|  111122223333.dkr.ecr.ap-northeast-2.amazonaws.com/iot-sensor-worker   |
|  iot-dashboard-api|  111122223333.dkr.ecr.ap-northeast-2.amazonaws.com/iot-dashboard-api   |
|  iot-web          |  111122223333.dkr.ecr.ap-northeast-2.amazonaws.com/iot-web             |
|  iot-simulator    |  111122223333.dkr.ecr.ap-northeast-2.amazonaws.com/iot-simulator       |
+-------------------+------------------------------------------------------------------------+
```

### 4.2 자동 삭제 규칙

```bash
for r in iot-sensor-worker iot-dashboard-api iot-web iot-simulator; do
  printf '%-18s ' "$r"
  aws ecr get-lifecycle-policy --repository-name "$r" --query lifecyclePolicyText --output text \
    | python3 -c "import json,sys; print(' / '.join('%s: %s' % (x['rulePriority'], x['description']) for x in json.load(sys.stdin)['rules']))"
done
```

**이렇게 보이면 성공** — 4개 모두 **규칙 2개**:

```txt
iot-sensor-worker  1: 태그 없는 이미지는 올린 지 1일 뒤 삭제 / 2: 최근에 올린 10개만 남기고 삭제
iot-dashboard-api  1: 태그 없는 이미지는 올린 지 1일 뒤 삭제 / 2: 최근에 올린 10개만 남기고 삭제
iot-web            1: 태그 없는 이미지는 올린 지 1일 뒤 삭제 / 2: 최근에 올린 10개만 남기고 삭제
iot-simulator      1: 태그 없는 이미지는 올린 지 1일 뒤 삭제 / 2: 최근에 올린 10개만 남기고 삭제
```

### 4.3 태그

```bash
ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
aws ecr list-tags-for-resource \
  --resource-arn "arn:aws:ecr:ap-northeast-2:$ACCOUNT_ID:repository/iot-web" --output text
```

**이렇게 보이면 성공**:

```txt
TAGS	Organization	iot
TAGS	Project	step4
```

### 4.4 다시 실행해도 그대로인지

```bash
bash infra/step4/ecr/create-repos.sh | sed -n '3,8p'
```

**이렇게 보이면 성공** — 새로 만들지 않고 **`있음 ... (설정 다시 맞춤)`**:

```txt
== 1/3 리포지토리 4개 (태그 덮어쓰기 금지 · push 때 스캔 · AES256 암호화)
있음      iot-sensor-worker (설정 다시 맞춤)
있음      iot-dashboard-api (설정 다시 맞춤)
있음      iot-web (설정 다시 맞춤)
있음      iot-simulator (설정 다시 맞춤)
```

### 4.5 콘솔에서 보기 (화면 그림)

AWS 콘솔 → **Elastic Container Registry** → **Private registry** → **Repositories**에서 4개가 보이고, 리포지토리를 열어 **Tag immutability: Immutable** · **Scan on push: Enabled**를 확인한다. 계정 ID는 가리고 노션에 넣는다.

> **같은 태그로 다시 올리면 거절되는지**는 이미지가 있어야 볼 수 있다 → 4.0.2에서 확인한다.

---

## 5. 요금

| 항목 | 요금 |
| --- | --- |
| 빈 리포지토리 · 자동 삭제 규칙 | 없음 |
| 저장 | 저장한 용량만큼 (GB당 월 약 0.1달러, 서울 리전 기준 — 실제 요금은 AWS 요금 페이지에서 확인) |
| 기본 스캔 (`scanOnPush`) | 없음 |
| 같은 리전 EC2 · EKS가 받기 (pull) | 데이터 전송 요금 없음 (같은 리전 안) |

- 이번 단계에서 **시간당 요금이 붙는 것은 없다.** 클러스터도 켜지 않았으므로 `stop-step.sh`는 필요 없다.
- 리포지토리는 개발 · 운영이 함께 쓰므로 **평소에는 지우지 않는다.** 프로젝트를 완전히 끝낼 때만 `delete-repos.sh` (안의 이미지까지 지운다, `delete`를 입력해야 실행).

---

## 6. 문제 해결

| 증상 | 원인 | 해결 |
| --- | --- | --- |
| `AWS_ENDPOINT_URL이 설정돼 있다` | step1 로컬 설정을 읽은 터미널 | 새 터미널을 열고 다시 실행 |
| `AccessDeniedException ... ecr:CreateRepository` | 지금 AWS CLI 사용자에게 ECR 권한이 없다 | `aws sts get-caller-identity`로 3.0의 관리자 사용자인지 확인 |
| `Unable to locate credentials` | AWS CLI 자격이 없다 | `aws configure`로 3.0의 관리자 키를 다시 넣는다 |
| 주소의 리전이 `ap-northeast-2`가 아님 | 다른 리전 설정 | `export AWS_REGION=ap-northeast-2` 후 다시 실행 (다른 리전에 생긴 것은 그 리전에서 `delete-repos.sh`) |
| `InvalidParameterException ... lifecycle` | `lifecycle-policy.json`을 잘못 고쳤다 | `git checkout infra/step4/ecr/lifecycle-policy.json` 후 다시 실행 |
| 4.3에서 `RepositoryNotFoundException` | 계정 ID나 이름이 틀림 | 4.1의 주소에서 계정 ID를 그대로 쓴다 |

---

## 7. 결과 요약

| 확인 | 결과 | 장 |
| --- | --- | --- |
| 만들기 | `create-repos.sh` 3단계 끝, 리포지토리 **4개** | 3장 |
| 설정 | 4개 모두 **`IMMUTABLE` · 스캔 `True` · `AES256`** | 3장 |
| 주소 | `<계정>.dkr.ecr.ap-northeast-2.amazonaws.com/<이름>` | 4.1 |
| 자동 삭제 규칙 | 4개 모두 규칙 2개 (태그 없음 1일 · 최근 10개) | 4.2 |
| 태그 | `Organization=iot` · `Project=step4` | 4.3 |
| 다시 실행 | 새로 만들지 않고 `있음 (설정 다시 맞춤)` | 4.4 |

### 상태 (시작 → 끝)

| 항목 | 시작 (3.14 끝) | 끝 (4.0.1) |
| --- | --- | --- |
| 클러스터 | 3노드 (정지) | 변화 없음 |
| 이미지 저장소 | Docker Hub `goungbast251/*` | + **ECR 리포지토리 4개 (비어 있음)** |
| chart | `image.registry: goungbast251` | 변화 없음 (4.0.4에서 바꿈) |
| 시간당 요금 | 없음 | 없음 |

### 실제 실행 결과 (11/23)

| 항목 | 결과 |
| --- | --- |
| 실행 날짜 | 2026-11-23 (리포지토리 생성 11:40:02 ~ 11:40:08, 약 6초) |
| 3장 만들기 | 4개 모두 `만듦`, **`IMMUTABLE` · `True` · `AES256`** |
| 레지스트리 주소 | `<계정>.dkr.ecr.ap-northeast-2.amazonaws.com` |
| 4.2 자동 삭제 규칙 | 4개 모두 규칙 2개 (태그 없음 1일 · 최근 10개) |
| 4.3 태그 | `Organization=iot` · `Project=step4` |
| 4.4 다시 실행 | 4개 모두 `있음 (설정 다시 맞춤)` |
| 콘솔 화면 | 프라이빗 리포지토리 (4), 변경 불가능 · 푸시할 때 스캔 · AES-256, 수명 주기 규칙 2개 · 태그 2개 |
| 예상과 다른 점 | 없음 |

다음 단계: **4.0.2 WSL → ECR push** (ECR 로그인, `linux/amd64` 빌드, Git 커밋 앞 7자리 태그로 push, 같은 태그 재push 거절 확인, 스캔 결과 확인).
