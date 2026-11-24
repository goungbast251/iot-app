# step4.8 도메인 · HTTPS

ALB에 **ACM 인증서**와 **HTTPS(443) 리스너**를 붙이고, 가비아 DNS에 **`iot.doloop.cloud`** 를 연결한다. `http://` 로 오면 `https://` 로 넘기고(301), ALB는 **누구나** 열 수 있게 한다(발표용). 마지막에 verify가 **`https://iot.doloop.cloud`** 로 16/16을 통과한다. 도메인이 가비아에 있으므로 DNS 레코드 2개는 **가비아 콘솔에서 직접** 넣는다.

| 이번에 하는 것 | 결과 |
| --- | --- |
| `create-cert.sh` → 가비아 확인용 CNAME → `--wait` | ACM 인증서 `iot.doloop.cloud` **ISSUED** |
| chart 수정 (iot-manifests) + `deploy.sh` | ALB에 **443 HTTPS**(TLS 1.3 · 1.2), **80 → 301 https**, 허용 **0.0.0.0/0**. **EC2 렌더링은 그대로**. chart **0.7.0** |
| 가비아 `iot` CNAME → ALB 주소 | `iot.doloop.cloud` 가 ALB를 가리킨다 |
| `domain-check.sh` · 브라우저 | `https://iot.doloop.cloud` **200**, 자물쇠, `http://` → **301** |
| `verify-eks.sh` | `DASHBOARD_API_URL=https://iot.doloop.cloud` → **16개 중 16개 통과** |

- 회색 상자 안의 명령을 **복사해서 붙여 넣고 Enter**만 누르면 된다. 명령은 **모두 WSL**에서, **레포 맨 위(`~/iot-cloud/iot-app`)**에서 실행한다. 가비아 작업은 **브라우저**에서 한다.
- 상자마다 **"이렇게 보이면 성공"** 출력이 있다. 다르면 9. 문제 해결에서 같은 증상을 찾는다.
- ACM 공인 인증서는 **요금이 없다**. ALB · 노드 요금은 4.7과 같다. **EC2 개발 클러스터는 정지 상태 그대로.**

> **각 장의 출력은 실행 전에 만든 예시다.** 11/25 실제 결과는 10장 "실제 실행 결과"에 있다 (ISSUED 4분, `https://iot.doloop.cloud` 로 verify 16/16).<br />
> 인증서 ID · 확인용 CNAME 값 · ALB 주소 · IP · 날짜는 내 화면과 다르다. **굵은 글자**가 같으면 성공이다.<br />
> 화면 그림을 노션에 올릴 때 **계정 ID는 가린다** (ARN · 이미지 주소). 가비아 화면의 개인 정보(이름 · 연락처)도 가린다.

---

## 목차

- 0장 시작 전에
- 1장 바꾸는 것
- 2장 ACM 인증서 요청 (`create-cert.sh`)
- 3장 가비아: 확인용 CNAME → ISSUED
- 4장 배포 (`deploy.sh`)
- 5장 가비아: `iot` CNAME → ALB
- 6장 확인 (`domain-check.sh` · 브라우저)
- 7장 verify 16/16 (HTTPS)
- 8장 step3과 비교 · 요금
- 9장 문제 해결
- 10장 결과 요약

---

## 0. 시작 전에

```bash
cd ~/iot-cloud/iot-app
git pull
git -C ../iot-manifests pull
ls infra/step4/eks
```

| 항목 | 확인 | 이렇게 나오면 됨 |
| --- | --- | --- |
| 최신 코드 | `ls infra/step4/eks` | 4.7 파일과 **`create-cert.sh  domain-check.sh`** |
| 최신 chart | `grep -A3 'https:' ../iot-manifests/charts/iot-app/values-eks.yaml` | **`enabled: true`** · **`host: iot.doloop.cloud`** (커밋 `a1f3c05`) |
| 4.7 끝 상태 | `kubectl --context iot-eks get deploy,hpa -n iot` | 3개 **`2/2`**, HPA **REPLICAS 2** |
| 가비아 로그인 | 브라우저 → 가비아 → My가비아 > 도메인 | **`doloop.cloud`** 가 보이고 **DNS 설정** 을 누를 수 있다 |
| 지금 도메인 | `getent hosts iot.doloop.cloud` | **아무것도 안 나온다** (아직 없다. 5장에서 넣는다) |
| EC2 개발 클러스터 | `aws ec2 describe-instances --filters Name=tag:Project,Values=step3 --query 'Reservations[].Instances[].State.Name' --output text` | **`stopped stopped stopped`** |

---

## 1. 바꾸는 것

```txt
 브라우저 · verify Job
   │ https://iot.doloop.cloud
   ▼
 가비아 DNS: iot.doloop.cloud  CNAME → k8s-iot-iotgw-....elb.amazonaws.com   (5장)
             _xxxx.iot         CNAME → _yyyy.acm-validations.aws.           (3장, ACM 확인 · 자동 갱신용)
   ▼
 ALB (보안 그룹 0.0.0.0/0)
   ├ 443 HTTPS  인증서 ACM iot.doloop.cloud · TLS 1.3/1.2 → TLS를 여기서 푼다 → HTTPRoute iot → web · dashboard-api (HTTP)
   └  80 HTTP   HTTPRoute iot-redirect → 301 https://같은 주소
```

| 정한 값 | 이유 |
| --- | --- |
| 인증서 = **ACM**, 이름 **`iot.doloop.cloud` 하나** | ALB에 바로 붙고 요금이 없고 자동으로 갱신된다. 쓸 주소 하나만 넣는다 (와일드카드 `*.doloop.cloud` 는 다른 하위 주소에도 쓸 수 있지만 이번엔 필요 없다) |
| 검증 = **DNS** (가비아 CNAME) | 이메일 검증은 도메인 관리자 메일을 받아야 한다. DNS 검증 CNAME을 **남겨 두면 ACM이 만료 전에 알아서 갱신**한다 |
| 인증서 ARN은 **Git에 넣지 않는다** | 계정 ID가 들어 있고 계정마다 다르다 → `deploy.sh` 가 ISSUED 인증서를 찾아 `--set` 으로 넣는다 (4.3 허용 IP와 같은 방식) |
| TLS 정책 **`ELBSecurityPolicy-TLS13-1-2-2021-06`** | TLS 1.3 · 1.2만 받는다 (ALB 권장값). 오래된 TLS 1.0 · 1.1은 막는다 |
| **http → https 301** | 주소창에 `http://` 로 적어도 HTTPS로 열린다. 앱으로 가는 암호화 안 된 길이 남지 않는다 |
| ALB 허용 **0.0.0.0/0** (모두) | 발표 때 누구나 `https://iot.doloop.cloud` 로 열 수 있게. 대신 **인터넷 전체에 열린다**: 로그인이 없고, 화면 · API는 **읽기 전용**(임계치 · 상태 · 이상징후 조회). 발표가 끝나면 4.9에서 지운다. 다시 내 IP만으로 돌리려면 `env.sh` 의 `ALB_SOURCE=mine` → `deploy.sh` |
| TLS는 **ALB에서 푼다** (Pod까지는 HTTP) | 인증서를 클러스터 안에 둘 필요가 없다. ALB → Pod 구간은 VPC 안 사설망 |
| `iot` 은 **CNAME** → ALB 주소 | ALB IP는 바뀐다 → IP(A 레코드)가 아니라 이름으로 가리킨다. 가비아는 Route 53 별칭(Alias)이 없어 CNAME을 쓴다 (루트 `doloop.cloud` 가 아니라 하위 주소라 CNAME이 된다) |
| EC2(step3)는 **그대로** | `gateway.alb.https` 는 ALB일 때만. EC2 렌더링은 4.8 전과 **한 줄도 다르지 않다** |

---

## 2. ACM 인증서 요청 (`create-cert.sh`)

```bash
bash infra/step4/eks/create-cert.sh
```

**이렇게 보이면 성공** — 인증서 **`만듦`**, 상태 **`PENDING_VALIDATION`**, 가비아에 넣을 **호스트 · 값** 이 나온다:

```txt
== 1/2 ACM 인증서 iot.doloop.cloud (DNS 검증, ap-northeast-2)
만듦      3f2a9c1e-7b4d-4e8a-9c21-5d6e7f8a9b0c (확인용 CNAME이 나오기까지 몇 초)
상태      PENDING_VALIDATION

== 2/2 가비아 DNS에 넣을 확인용 CNAME (도메인 doloop.cloud > DNS 설정 > 레코드 추가)
  타입   CNAME
  호스트 _8f3c2a1b9d0e7f6a5b4c3d2e1f0a9b8c.iot
  값      _1a2b3c4d5e6f7a8b9c0d1e2f3a4b5c6d.xlfgrmvvlj.acm-validations.aws.
  TTL      600 (기본값 그대로 둬도 된다)

가비아에 넣은 뒤: bash infra/step4/eks/create-cert.sh --wait   (ISSUED까지 5 ~ 30분)
```

| 보이는 것 | 뜻 |
| --- | --- |
| `호스트 _xxxx.iot` | ACM이 준 이름 `_xxxx.iot.doloop.cloud.` 에서 **도메인 부분(`.doloop.cloud.`)을 뺀 것**. 가비아 호스트 칸은 도메인 뒤를 자동으로 붙인다 |
| `값 ....acm-validations.aws.` | 이 CNAME이 있으면 "이 도메인의 주인이 맞다"로 본다 |
| 다시 실행하면 | **`있음`** 으로 같은 인증서 · 같은 CNAME을 다시 보여 준다 (새로 만들지 않는다) |

콘솔: Certificate Manager > 인증서 > `iot.doloop.cloud` — 상태 **검증 대기 중**, 도메인 표의 CNAME 이름 · 값이 위와 같다.

---

## 3. 가비아: 확인용 CNAME → ISSUED

가비아에서 (브라우저):

1. 가비아 로그인 → **My가비아** → **도메인** → `doloop.cloud` 의 **관리** → **DNS 정보** > **DNS 관리** (또는 **DNS 설정**)
2. **레코드 추가** → 타입 **CNAME**, 호스트 **2장의 `호스트`**, 값/위치 **2장의 `값`** (끝의 `.` 까지), TTL **600**
3. **확인** → **저장** (저장을 누르기 전에는 반영되지 않는다)

```bash
bash infra/step4/eks/create-cert.sh --wait
```

**이렇게 보이면 성공** — 1분마다 상태가 찍히다가 **`ISSUED (검증 SUCCESS)`**, 마지막에 **발급 Amazon · 자동 갱신 ELIGIBLE**:

```txt
== ISSUED 기다리기 (최대 60분, 1분마다)
    0분  PENDING_VALIDATION (검증 PENDING_VALIDATION)
    6분  PENDING_VALIDATION (검증 PENDING_VALIDATION)
    7분  ISSUED (검증 SUCCESS)
  이름 iot.doloop.cloud · ISSUED · 발급 Amazon · RSA_2048 · 만료 2027-12-23T23:59:59+09:00 · 자동 갱신 ELIGIBLE

다음: bash infra/step4/eks/deploy.sh   (HTTPS 리스너에 이 인증서를 넣는다)
```

| 보이는 것 | 뜻 |
| --- | --- |
| 몇 분 동안 `PENDING_VALIDATION` | 가비아 레코드가 퍼지는 시간 + ACM이 몇 분마다 확인한다. 보통 5 ~ 30분 |
| `만료` 약 6.5개월 뒤 | 11/25 실제 발급분은 **2027-06-10 만료** (예시의 13개월보다 짧다). 만료 전에 ACM이 **자동 갱신**한다 (확인용 CNAME이 남아 있어야 한다) |
| `자동 갱신 INELIGIBLE` | 발급 직후에는 쓰는 곳이 없어서 그렇다. ALB에 붙으면(6장 `쓰는 곳 1개`) 갱신 대상이 된다 |

> 확인용 CNAME은 **지우지 않는다** (자동 갱신에 쓴다). 4.9에서 인증서를 지울 때 같이 지운다.<br />
> 가비아에서 바로 확인: `getent hosts _xxxx.iot.doloop.cloud` 는 아무것도 안 나와도 정상이다 (CNAME 끝이 IP가 아니다). `nslookup -type=CNAME _xxxx.iot.doloop.cloud` 로 값이 나오면 들어간 것.

---

## 4. 배포 (`deploy.sh`)

```bash
bash infra/step4/eks/deploy.sh
```

**이렇게 보이면 성공** — **`인증서 iot.doloop.cloud ISSUED`**, **`허용 0.0.0.0/0`**, 차트 **`iot-app-0.7.0`** · **`deployed`**, 마지막에 가비아에 넣을 **ALB 주소**:

```txt
== 3/5 ALB 허용 IP · HTTPS 인증서
인증서    iot.doloop.cloud ISSUED (3f2a9c1e-7b4d-4e8a-9c21-5d6e7f8a9b0c)
허용      0.0.0.0/0 (모두. env.sh ALB_SOURCE=all)

== 4/5 helm upgrade --install iot (3 ~ 10분: 노드가 생기고 Pod가 Ready가 될 때까지)
Release "iot" has been upgraded. Happy Helming!
STATUS: deployed
REVISION: 8
deployed  (0m40s)
...
8         Tue Nov 24 21:30:00 2026  deployed  iot-app-0.7.0  eeb9afa      iot-manifests@a1f3c05 (eks)

ALB는 Gateway를 만든 뒤 Auto Mode가 따로 만든다 (2 ~ 5분) → bash infra/step4/eks/alb-check.sh
도메인    가비아 DNS: iot.doloop.cloud CNAME → k8s-iot-iotgw-53a56e6d48-1262713597.ap-northeast-2.elb.amazonaws.com (4.8 runbook 5장) → bash infra/step4/eks/domain-check.sh
```

| 보이는 것 | 뜻 |
| --- | --- |
| ALB 주소가 **4.3과 같다** | ALB를 새로 만들지 않고 리스너(443) · 보안 그룹만 바꾼다 (Gateway 이름이 같다). 1 ~ 2분 안에 반영 |
| `허용 0.0.0.0/0` | 내 IP · NAT IP 대신 모두. 이제 verify Job도 NAT 주소를 따로 허용할 필요가 없다 |

콘솔 (그림을 남긴다): EC2 > 로드 밸런서 > `k8s-iot-iotgw-...` > **리스너 및 규칙** — **HTTP:80** (규칙: https로 리디렉션 301), **HTTPS:443** (인증서 `iot.doloop.cloud`, 보안 정책 `ELBSecurityPolicy-TLS13-1-2-2021-06`). **보안** 탭 → 인바운드 80 · 443 **0.0.0.0/0**.

---

## 5. 가비아: `iot` CNAME → ALB

가비아 DNS 관리에서 (3장과 같은 화면):

1. **레코드 추가** → 타입 **CNAME**, 호스트 **`iot`**, 값/위치 **4장 마지막 줄의 ALB 주소** + 끝에 **`.`** (예: `k8s-iot-iotgw-53a56e6d48-1262713597.ap-northeast-2.elb.amazonaws.com.`), TTL **600**
2. **확인** → **저장**

```bash
getent hosts iot.doloop.cloud
```

**이렇게 보이면 성공** — IP 1 ~ 2개와 **ALB 주소**가 나온다 (몇 분 걸릴 수 있다):

```txt
3.38.120.11     k8s-iot-iotgw-53a56e6d48-1262713597.ap-northeast-2.elb.amazonaws.com iot.doloop.cloud
```

> 같은 호스트(`iot`)에 A 레코드가 이미 있으면 CNAME을 넣을 수 없다 → 그 A 레코드를 먼저 지운다.<br />
> 나중에 ALB가 지워졌다 다시 생기면(4.9 뒤 다시 만들기) 주소가 바뀐다 → 이 CNAME 값만 새 주소로 바꾼다.

---

## 6. 확인 (`domain-check.sh` · 브라우저)

```bash
bash infra/step4/eks/domain-check.sh
```

**이렇게 보이면 성공** — 인증서 **ISSUED** · 쓰는 곳 **1개**, 리스너 **443 HTTPS 인증서 같음**, 보안 그룹 **0.0.0.0/0**, DNS **CNAME → ALB** · **ALB와 같음**, `https /` · `https /api/thresholds` **200**, `http` **301 → https://**, 받은 인증서 **iot.doloop.cloud · Amazon · TLSv1.3**, **`도메인 · HTTPS 확인 통과`**:

```txt
== 1/4 ACM 인증서 iot.doloop.cloud
  ISSUED 3f2a9c1e-7b4d-4e8a-9c21-5d6e7f8a9b0c 만료 2027-12-23 · 쓰는 곳 1개

== 2/4 ALB 리스너 · 보안 그룹
  80     HTTP                     기본 동작 fixed-response (규칙으로 301일 수 있다)
  443    HTTPS                    인증서 3f2a9c1e-7b4d-4e8a-9c21-5d6e7f8a9b0c · ELBSecurityPolicy-TLS13-1-2-2021-06
  허용 보안 그룹 (포트 · CIDR)   443	0.0.0.0/0 80	0.0.0.0/0

== 3/4 DNS iot.doloop.cloud
  CNAME  iot.doloop.cloud         k8s-iot-iotgw-53a56e6d48-1262713597.ap-northeast-2.elb.amazonaws.com
  IP     3.38.120.11, 43.201.5.77  ALB와 같음

== 4/4 WSL → https://iot.doloop.cloud
  200    https /
  200    https /api/thresholds
  301    http /api/thresholds     → https://iot.doloop.cloud:443/api/thresholds
  인증서 iot.doloop.cloud         발급 Amazon · 만료 Dec 23 23:59:59 2027 GMT · TLSv1.3

도메인 · HTTPS 확인 통과
```

| 보이는 것 | 뜻 |
| --- | --- |
| `80 기본 동작 fixed-response` | Gateway는 리스너 기본 동작이 아니라 **규칙**으로 보낸다. 실제 301은 4/4의 `http` 줄로 본다 |
| `301 → https://...:443/...` | ALB가 주소의 앞부분만 https로 바꿔 넘긴다 (`:443` 은 https 기본 포트라 브라우저가 지운다) |
| `TLSv1.3` | TLS 정책대로 1.3으로 연결됐다 |

브라우저 (그림을 남긴다):
- **`https://iot.doloop.cloud`** → 대시보드, 주소창 **자물쇠** → 인증서 보기: 발급 대상 `iot.doloop.cloud`, 발급자 **Amazon RSA 2048 M0x**
- **`http://iot.doloop.cloud`** → 자동으로 `https://` 로 바뀐다
- 휴대폰(와이파이 끄고 LTE)으로도 열린다 = **모두 허용**

---

## 7. verify 16/16 (HTTPS)

```bash
bash infra/step4/eks/verify-eks.sh
```

**이렇게 보이면 성공** — **`ALB https://iot.doloop.cloud (/api/thresholds 200)`**, **`DASHBOARD_API_URL=https://iot.doloop.cloud`**, **`결과: 16개 중 16개 통과`** · **`Complete`**:

```txt
== 1/4 준비
ALB       https://iot.doloop.cloud (/api/thresholds 200)
꺼짐      WSL simulator

== 2/4 verify Job 만들기 (DASHBOARD_API_URL = ALB)
만듦      job.batch/verify-h3k9q
  DASHBOARD_API_URL=https://iot.doloop.cloud
  인증서 = Secrets Manager iot/verify-device-cert (init container fetch-cert → 메모리 볼륨 /certs)

== 3/4 결과 (노드 · EBS 준비 1 ~ 3분 + 검증 10분 안팎)
  인증서 3개 받음 (Secrets Manager iot/verify-device-cert)
결과 파일: /results/verify-20261124T124500Z.log (노드 i-010556080d28731d3, uid 10001)
결과: 16개 중 16개 통과
```

| 보이는 것 | 뜻 |
| --- | --- |
| `DASHBOARD_API_URL=https://...` | verify Pod가 클러스터 안 → NAT → 인터넷 → **도메인 · HTTPS** → ALB → 앱으로 부른다 (실제 사용자와 같은 길). Pod 안 python이 Amazon 인증서를 확인한다 |
| 16/16 | 4.3(http://ALB 주소)과 같은 시험이 HTTPS로 그대로 통과 |

> 4.6 `failover-test.sh` · 4.3 `alb-check.sh` 도 이제 `https://iot.doloop.cloud` 를 부른다 (Gateway에 https 리스너가 있으면).

---

## 8. step3과 비교 · 요금

| 항목 | EC2 (step3) | EKS (4.3 ~ 4.7) | EKS (4.8) |
| --- | --- | --- | --- |
| 주소 | `http://<노드 IP>:30080` | `http://k8s-iot-iotgw-....elb.amazonaws.com` | **`https://iot.doloop.cloud`** |
| 암호화 | 없음 | 없음 | **TLS 1.3 · 1.2** (ACM) |
| 인증서 관리 | - | - | ACM **자동 갱신** (DNS CNAME) |
| http 접속 | 그대로 | 그대로 | **301 → https** |
| 누가 열 수 있나 | 보안 그룹 내 IP | 내 IP + NAT | **모두 (0.0.0.0/0)** |

| 자원 | 요금 (서울, 대략) | 4.8 끝 상태 |
| --- | --- | --- |
| ACM 공인 인증서 | **없음** | 1개 |
| 가비아 DNS 레코드 | 없음 (도메인 요금만) | CNAME 2개 |
| ALB | 리스너 · 규칙 추가 요금 없음 (LCU는 쓴 만큼) | 그대로 |
| 나머지 | 4.7과 같음 | 그대로 |
| **합계** | **4.7과 같다 (시간당 약 \$0.45)** | 4.9에서 청구서로 확인 |

```bash
bash infra/step4/eks/status.sh
```

**이렇게 보이면 성공** — 노드 **2대**, EBS **1개**, NAT **2개**, 로드밸런서 **1개** (4.7과 같다).

---

## 9. 문제 해결

| 증상 | 원인 | 해결 |
| --- | --- | --- |
| 2장 `request-certificate` `AccessDeniedException` | WSL IAM 사용자에게 ACM 권한이 없다 | `aws sts get-caller-identity` → 그 사용자에 `acm:*` (실습 계정 관리자) |
| 3장 60분 넘게 `PENDING_VALIDATION` | 가비아 레코드 오타 · 저장 안 함 · 호스트에 도메인까지 넣었다(`_xxxx.iot.doloop.cloud.doloop.cloud`) | `nslookup -type=CNAME _xxxx.iot.doloop.cloud` 로 값이 나오는지. 호스트는 **`_xxxx.iot`** 까지만 |
| 3장 가비아가 값 끝의 `.` 을 받지 않는다 | 가비아 입력 규칙 | 끝의 `.` 을 빼고 넣는다 (가비아가 알아서 붙인다) |
| 3장 `FAILED` · `VALIDATION_TIMED_OUT` (72시간) | 확인 CNAME이 끝내 안 보였다 | `bash infra/step4/eks/create-cert.sh --delete` → 2장부터 (CNAME 값이 바뀐다) |
| 4장 `ISSUED ACM 인증서가 없다` | 3장이 안 끝났다 · 다른 리전에 만들었다 | `create-cert.sh --wait`, `aws configure get region` 이 `ap-northeast-2` 인지 |
| 4장 helm 오류 `tls ... must be specified` (Gateway 검사) | 이 클러스터 Gateway API가 HTTPS 리스너에 `tls` 를 요구한다 | 그 오류 글을 그대로 알려 준다 → chart에 `tls: {mode: Terminate}` 를 더한다 |
| 4장 뒤 `https` 가 안 열림 · 443 리스너가 없다 | Auto Mode가 아직 반영 중 · 인증서 ARN이 안 들어갔다 | 1 ~ 2분 뒤 `domain-check.sh`. `kubectl --context iot-eks describe gateway -n iot iot-gw` 의 Conditions · Events |
| 5장 `getent hosts iot.doloop.cloud` 가 비어 있다 | 가비아 반영 전 · WSL DNS 캐시 | 몇 분 기다린다. `nslookup iot.doloop.cloud 8.8.8.8` 로 바로 확인 |
| 6장 브라우저 `NET::ERR_CERT_COMMON_NAME_INVALID` | ALB 주소(`k8s-iot-...elb.amazonaws.com`)로 https를 열었다 | 인증서는 `iot.doloop.cloud` 이름에만 맞다 → 도메인으로 연다 |
| 6장 `http` 가 301이 아니라 200 | 리디렉트 HTTPRoute가 없다 (chart 0.7.0 전 · 인증서 ARN 없이 배포) | 4장 다시. `kubectl --context iot-eks get httproute -n iot` 에 **`iot-redirect`** |
| 6장 · 7장 `403` | 허용 IP가 아직 내 IP만 | `env.sh` `ALB_SOURCE=all` 인지 → `deploy.sh` |
| 7장 verify가 `SSL: CERTIFICATE_VERIFY_FAILED` | 도메인이 아직 ALB를 안 가리킨다 · 다른 주소로 불렀다 | 6장 통과 뒤 다시. `DASHBOARD_API_URL` 이 `https://iot.doloop.cloud` 인지 |

> **되돌리기** (4.8 것만): values-eks.yaml의 `gateway.alb.https.enabled: false`, `env.sh` `ALB_SOURCE=mine` → `deploy.sh` → http://ALB 주소 · 내 IP만. 인증서는 `create-cert.sh --delete`, 가비아 CNAME 2개는 콘솔에서 지운다. EC2는 바뀐 것이 없다.

---

## 10. 결과 요약

| 확인 | 결과 | 장 |
| --- | --- | --- |
| ACM 인증서 | `iot.doloop.cloud` **ISSUED** (DNS 검증, 자동 갱신 가능) | 2 · 3장 |
| ALB | **443 HTTPS** (TLS 1.3 · 1.2), **80 → 301**, 허용 **0.0.0.0/0** | 4장 |
| DNS | `iot.doloop.cloud` **CNAME → ALB** | 5장 |
| HTTPS | `/` · `/api/thresholds` **200**, 브라우저 자물쇠 | 6장 |
| verify | `https://iot.doloop.cloud` 로 **16개 중 16개 통과** | 7장 |

### 상태 (시작 → 끝)

| 항목 | 시작 (4.7 끝) | 끝 (4.8) |
| --- | --- | --- |
| 주소 | `http://k8s-iot-iotgw-....elb.amazonaws.com` | **`https://iot.doloop.cloud`** |
| ALB 리스너 | 80 HTTP | **80 (→ 301) · 443 HTTPS** |
| ALB 허용 | 내 IP + NAT 2개 | **0.0.0.0/0** |
| ACM 인증서 · 가비아 레코드 | 없음 | **인증서 1 · CNAME 2** |
| release chart | 0.6.0 | **0.7.0** |
| 노드 · EBS · 비밀 · HPA | 4.7 끝 | **그대로** |

### 실제 실행 결과 (11/25)

| 항목 | 결과 |
| --- | --- |
| 실행 날짜 | 2026-11-25 (KST 06시 30분 ~ 07시 10분) |
| 3장 ISSUED까지 걸린 시간 · 만료일 | `--wait` 시작 뒤 **4분** ISSUED (검증 SUCCESS), 인증서 `51157ed5-...`, RSA-2048, 만료 **2027-06-10**. 발급 직후 자동 갱신 INELIGIBLE (쓰는 곳 없음) |
| 4장 차트 · 허용 범위 · ALB 주소 | `iot-app-0.7.0` deployed 46초 (REVISION 8, `iot-manifests@a1f3c05`), 허용 **0.0.0.0/0**, ALB `k8s-iot-iotgw-53a56e6d48-...` (4.3과 같음) |
| 5장 DNS (CNAME · IP) | `iot.doloop.cloud` → ALB 주소, IP `15.165.143.1` · `15.164.88.12` |
| 6장 https 200 · http 301 · TLS 버전 · 브라우저 | 인증서 쓰는 곳 1개, 443 = 이 인증서 · TLS13-1-2, 보안 그룹 80 · 443 0.0.0.0/0, `https /` · `/api/thresholds` **200**, `http` **301** → https, **TLSv1.3** → 통과. 브라우저: 발급 기관 Amazon RSA 2048 M01, 2026-11-24 ~ 2027-06-10 |
| 7장 verify 결과 | `DASHBOARD_API_URL=https://iot.doloop.cloud` → **16개 중 16개 통과** (`verify-j85sf`, 2b 노드, `verify-20261124T220507Z.log`) |
| 8장 시간당 자원 (`status.sh`) | 4.7과 같다 (ACM · 가비아 레코드는 요금 없음) |

다음 단계: **4.9 정리 · 비용** — 과금 자원과 삭제 순서를 정리하고, 발표 후 모두 삭제해 **남은 자원이 없는지** 확인한다.
