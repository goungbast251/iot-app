# step1 실행 안내서: 이 문서만 보고 혼자 따라 하기

이 문서는 **빈 WSL(Ubuntu)에서 시작해** step1 전체를 띄우고, 모든 시나리오가 설계대로 동작하는지 직접 확인하는 순서를 적은 것이다.
명령은 위에서 아래로 **적힌 순서대로** 실행한다. 각 단계 끝의 **"확인"** 이 기대한 대로 나와야 다음 단계로 넘어간다.
안 되면 그 자리에서 [6. 문제 해결](#6-문제-해결)을 본다.

> 이 문서의 명령과 "정상 출력 예"는 2026-11-16에 새로 받은 레포(커밋 `c2f0158`)에서 그대로 실행해 확인한 것이다.
> 값(온도, 시각, seq 등)은 매번 달라지므로 **형태**가 같으면 정상이다.

---

## 0. 시작 전에

### 0.1 완료 기준

아래 13개를 모두 확인하면 step1을 혼자 해낸 것이다. 끝나면 체크해 본다.

- [ ] 1. 자동 테스트 4묶음이 모두 통과 (8 · 27 · 24 · 11개)
- [ ] 2. 프로세스 6개(moto, 브리지, worker, API, web, 시뮬레이터)를 띄우고 각자 정상 출력 확인
- [ ] 3. 브라우저 대시보드에 센서 6개가 "모두 정상"으로 보임
- [ ] 4. spike: 1회 튄 값은 알림 없음
- [ ] 5. sustained: 약 15초 뒤 위험 알림 → normal로 바꾸면 복구 알림
- [ ] 6. 5분 안에 같은 알림 반복 → "알림 생략(중복 방지)"
- [ ] 7. drift: 경고 알림 → 위험(악화) 알림
- [ ] 8. invalid: JSON 아닌 메시지는 규칙 에러 로그, 나머지 5종은 worker가 버림
- [ ] 9. duplicate · out_of_order: 중복 · 늦은 메시지로 집계되고 상태는 안 망가짐
- [ ] 10. burst: 처리 건수가 한 번에 50 넘게 늘어남
- [ ] 11. drop: 15초 뒤 지연, 60초 뒤 응답 없음
- [ ] 12. drop all: 60초 뒤 "수집 경로 장애"
- [ ] 13. 모두 끄고, 다시 켜서 같은 화면이 나옴

### 0.2 걸리는 시간

| 부분 | 처음 | 두 번째부터 |
|---|---|---|
| 1. 준비 (설치) | 20~30분 | 없음 |
| 2. 실행 | 10분 | 3분 |
| 3. 시나리오 확인 | 15분 | 15분 |

### 0.3 전체 그림

```
T6 시뮬레이터 ──MQTT──▶ Mosquitto(:1883) ──▶ T2 브리지 ──▶ [SQS] ──▶ T3 worker ──▶ [DynamoDB 6개]
  (센서 6개)             (= IoT Core)       (= IoT Rule)     │                 │            ▲
                                                             │                 └─▶ [SNS] ─▶ [알림 확인 큐]
                                                    T1 moto(:5000) = SQS · SNS · DynamoDB를 대신함
                                                                                              │
                                     브라우저 ◀── T5 web(:5173) ◀── T4 dashboard-api(:8000) ◀──┘
```

### 0.4 이 문서의 표기

| 표기 | 뜻 |
|---|---|
| **T1 ~ T7** | 터미널 번호. WSL 터미널 창(또는 탭)을 7개 쓴다. 각 프로세스는 자기 터미널에 계속 떠 있어야 한다 |
| `$` 없는 코드 블록 | 그대로 복사해서 붙여 넣는 명령. **한 줄씩** 붙여 넣는다 (긴 블록을 한 번에 붙이면 줄이 잘리는 일이 있었다) |
| "정상 출력 예" | 명령을 실행했을 때 화면에 나와야 하는 모양 |
| "확인" | 다음으로 넘어가기 전에 반드시 맞춰 볼 것 |
| `<...>` | 내 값으로 바꿔 넣는 자리 |

사용하는 포트: **1883** Mosquitto, **5000** moto, **8081** worker, **8000** dashboard-api, **5173** web

---

## 1. 준비 (처음 한 번만)

### 1.1 WSL Ubuntu 확인

Windows 시작 메뉴에서 **Ubuntu**를 열고 실행한다.

```bash
lsb_release -ds
python3 --version
```

정상 출력 예:
```
Ubuntu 24.04.1 LTS
Python 3.12.3
```

확인: Python이 **3.10 이상**이면 된다.

### 1.2 기본 패키지 설치

```bash
sudo apt update
sudo apt install -y git curl python3-venv python3-pip mosquitto mosquitto-clients
```

`sudo` 비밀번호는 Ubuntu 사용자 비밀번호다. 마지막 줄에 오류 없이 끝나면 된다.

### 1.3 Mosquitto(로컬 MQTT 브로커) 켜고 확인

Mosquitto는 실제 AWS IoT Core를 대신하는 MQTT 브로커다. 설치하면 보통 자동으로 켜진다.

```bash
sudo service mosquitto start
service mosquitto status
```

정상 출력 예 (둘 중 하나):
```
 * mosquitto is running
```
```
● mosquitto.service - Mosquitto MQTT Broker
     Active: active (running) ...
```

보내고 받기가 되는지 시험한다. 첫 줄을 실행하고 **1초쯤 기다렸다가** 둘째 줄을 실행한다:

```bash
mosquitto_sub -h localhost -t test -C 1 &
mosquitto_pub -h localhost -t test -m hello
```

정상 출력 예:
```
hello
```

확인: `hello`가 한 번 나오면 브로커가 동작한다. 안 나오면 [문제 해결 P1](#p1-mqtt-연결-실패--mosquitto가-안-켜짐).

### 1.4 Node.js 22 설치 (화면용)

Ubuntu의 기본 nodejs는 너무 오래돼서 nvm으로 설치한다. 세 줄을 차례로:

```bash
curl -o- https://raw.githubusercontent.com/nvm-sh/nvm/v0.40.3/install.sh | bash
source ~/.bashrc
nvm install 22
```

```bash
node --version
npm --version
```

정상 출력 예:
```
v22.x.x
10.x.x
```

확인: node가 **v22**로 시작한다. `nvm: command not found`면 터미널을 닫고 다시 연 뒤 `nvm install 22`부터.

### 1.5 레포 받기

레포 위치는 `~/iot-cloud/iot-app`으로 한다. **둘 중 해당하는 쪽만** 한다.

**(가) 이미 받아 둔 경우** (지금까지 작업한 노트북):

```bash
cd ~/iot-cloud/iot-app
git status
git pull
```

확인: `git status`에 `Your branch is up to date` 또는 바뀐 파일 없이 나오고, `git pull`이 오류 없이 끝난다.
내가 고친 파일이 있다고 나오면 [문제 해결 P11](#p11-git-pull이-안-됨).

**(나) 처음 받는 경우** (새 컴퓨터). Private 레포라서 GitHub 로그인이 먼저 필요하다:

```bash
sudo apt install -y gh
gh auth login
```

질문에는 차례로 `GitHub.com` → `HTTPS` → `Y` → `Login with a web browser`를 고르고, 화면의 코드를 브라우저에 입력한다.

```bash
mkdir -p ~/iot-cloud
cd ~/iot-cloud
gh repo clone goungbast251/iot-app
cd iot-app
```

두 경우 모두 확인:

```bash
cd ~/iot-cloud/iot-app
git log --oneline -1
ls
```

정상 출력 예:
```
c2f0158 feat(web): 대시보드 다시 설계 - 한 화면에 센서 6개 전부
Jenkinsfile  README.md  docs  local  schema  scripts  services  simulator
```

확인: 커밋이 `c2f0158`이거나 그보다 최신이고, `local`, `services`, `simulator` 폴더가 보인다.

### 1.6 Python 가상환경과 패키지

레포 안에 가상환경 하나(`.venv`)를 만들고 모든 Python 구성 요소의 패키지를 넣는다.

```bash
cd ~/iot-cloud/iot-app
python3 -m venv .venv
source .venv/bin/activate
pip install --upgrade pip
```

확인: 프롬프트 맨 앞에 `(.venv)`가 붙는다.

패키지 설치 (한 줄이 길지만 한 번에 붙여 넣는다. 끝의 `\`가 줄을 이어 준다):

```bash
pip install -r local/requirements.txt \
  -r simulator/requirements.txt -r simulator/requirements-dev.txt \
  -r services/sensor-worker/requirements.txt -r services/sensor-worker/requirements-dev.txt \
  -r services/dashboard-api/requirements.txt -r services/dashboard-api/requirements-dev.txt
```

확인 (실행 파일 3개의 위치가 나와야 한다):

```bash
which moto_server uvicorn pytest
```

정상 출력 예:
```
/home/<사용자>/iot-cloud/iot-app/.venv/bin/moto_server
/home/<사용자>/iot-cloud/iot-app/.venv/bin/uvicorn
/home/<사용자>/iot-cloud/iot-app/.venv/bin/pytest
```

### 1.7 web 패키지

```bash
cd ~/iot-cloud/iot-app/services/web
npm install
cd ~/iot-cloud/iot-app
```

정상 출력 예:
```
added 21 packages in 3s
found 0 vulnerabilities
```

### 1.8 자동 테스트로 설치 확인

아무것도 띄우지 않은 상태에서 한다. 테스트는 메모리 안에 가짜 AWS를 만들어 코드를 검사한다.

```bash
cd ~/iot-cloud/iot-app
source .venv/bin/activate
python -m pytest -q local/tests
```
```bash
cd ~/iot-cloud/iot-app/simulator && python -m pytest -q
```
```bash
cd ~/iot-cloud/iot-app/services/sensor-worker && python -m pytest -q
```
```bash
cd ~/iot-cloud/iot-app/services/dashboard-api && python -m pytest -q
```
```bash
cd ~/iot-cloud/iot-app && python schema/validate_examples.py
```

정상 출력 예 (각 명령의 마지막 줄):
```
8 passed
27 passed
24 passed
11 passed, 1 warning      ← warning은 라이브러리 안내 문구라 무시해도 된다
PASS  ... (4줄 모두 PASS)
```

확인: 완료 기준 1번 체크. `no tests ran`이 나오면 [P10](#p10-no-tests-ran).

### 1.9 포트가 비었는지 확인

```bash
ss -ltn | grep -E ':(5000|8000|8081|5173) '
```

확인: **아무것도 안 나오면** 정상이다 (1883은 Mosquitto라 떠 있는 게 맞다). 뭔가 나오면 [P6](#p6-address-already-in-use-포트-사용-중).

---

## 2. 실행 (매번 이 순서대로)

### 2.0 터미널 준비

Ubuntu 터미널을 **7개** 연다 (Windows Terminal이면 `Ctrl+Shift+T`로 탭 추가).
**모든 터미널에서 먼저** 아래 세 줄을 실행한다. 이걸 빠뜨리면 프로그램이 로컬이 아니라 실제 AWS로 접속하려 한다 ([P3](#p3-resourcenotfoundexception--테이블--큐가-없음)).

```bash
cd ~/iot-cloud/iot-app
source .venv/bin/activate
source local/env.local.sh
```

확인 (아무 터미널에서나):

```bash
echo $AWS_ENDPOINT_URL
```

정상 출력:
```
http://localhost:5000
```

시작 전 Mosquitto가 켜져 있는지 한 번 더:

```bash
sudo service mosquitto start
```

### 2.1 T1: moto 서버 (SQS · SNS · DynamoDB 대신)

```bash
moto_server -p 5000
```

정상 출력 예:
```
WARNING: This is a development server. Do not use it in a production deployment...
 * Running on http://127.0.0.1:5000
Press CTRL+C to quit
```

확인: `Running on http://127.0.0.1:5000`. 이 터미널은 그대로 둔다 (요청이 올 때마다 로그가 쌓인다).

### 2.2 T2: 큐 · 테이블 만들기 → 브리지 (IoT Rule 대신)

먼저 큐, 토픽, 테이블 6개, 임계치를 만든다.

```bash
python local/init_aws.py
```

정상 출력 예:
```
endpoint   http://localhost:5000
queue      http://localhost:5000/123456789012/iot-ingest-queue  (보관 4일, maxReceiveCount 3)
dlq        http://localhost:5000/123456789012/iot-ingest-dlq
sns topic  arn:aws:sns:ap-northeast-2:123456789012:iot-alert-topic
inbox      http://localhost:5000/123456789012/iot-alert-inbox  (로컬 전용: 알림 확인용)
tables     새로 만듦 6개, 전체 6개
thresholds 새로 넣음 3건
```

확인: `tables 새로 만듦 6개`, `thresholds 새로 넣음 3건`. (두 번째 실행부터는 `0개`, `0건`이 정상이다.)
`AWS_ENDPOINT_URL이 비어 있습니다`가 나오면 2.0의 세 줄을 이 터미널에서 다시 실행한다.

이어서 같은 터미널에서 브리지를 띄운다.

```bash
python local/rule_bridge.py
```

정상 출력 예:
```
... INFO rule_bridge: 구독 시작: sensors/+/telemetry (브로커 localhost:1883) → SQS http://localhost:5000/123456789012/iot-ingest-queue
```

확인: `구독 시작` 줄. `MQTT 연결 거부`나 아무 줄도 안 나오면 [P1](#p1-mqtt-연결-실패--mosquitto가-안-켜짐).

### 2.3 T3: sensor-worker

```bash
cd services/sensor-worker
python -m app.main
```

정상 출력 예:
```
... INFO sensor_worker: HTTP :8081 (/healthz, /metrics)
... INFO sensor_worker: 시작: 큐 http://localhost:5000/123456789012/iot-ingest-queue
```

확인 (**T7**에서):

```bash
curl -s localhost:8081/healthz; echo
```

정상 출력:
```
ok
```

### 2.4 T4: dashboard-api

```bash
cd services/dashboard-api
uvicorn app.main:app --port 8000
```

정상 출력 예:
```
INFO:     Application startup complete.
INFO:     Uvicorn running on http://127.0.0.1:8000 (Press CTRL+C to quit)
```

확인 (**T7**에서):

```bash
curl -s localhost:8000/healthz; echo
curl -s localhost:8000/api/sensors; echo
```

정상 출력 예 (센서가 아직 없어서 `"sensors":[]`가 맞다):
```
{"status":"ok"}
{"summary":{"total":0,"online":0,"stale":0,"offline":0,"alerting":0,"pipeline_down":false,...},"sensors":[]}
```

확인: 두 번째 줄이 `{"summary":...`로 시작한다. `Internal Server Error`면 [P2](#p2-api-500--endpointconnectionerror--moto가-꺼짐).

### 2.5 T5: web (대시보드 화면)

```bash
cd services/web
npm run dev
```

정상 출력 예:
```
  VITE v8.x.x  ready in 212 ms
  ➜  Local:   http://localhost:5173/
```

확인: Windows 브라우저(Chrome, Edge)에서 **http://localhost:5173** 을 연다.
아직 센서가 없으므로 상단에 **"아직 들어온 센서 데이터가 없습니다. 시뮬레이터를 실행하세요"** 가 나오면 정상이다.
빨간 띠로 **"dashboard-api에 연결할 수 없습니다"** 가 나오면 [P2](#p2-api-500--endpointconnectionerror--moto가-꺼짐).

### 2.6 T6: 시뮬레이터 (센서 6개)

```bash
cd simulator
python -m sim --publisher mqtt
```

정상 출력 예:
```
... INFO sim.publishers.mqtt: MQTT 연결됨: localhost:1883 (TLS=False)
명령:
  set <sensor_id|all> <scenario>   시나리오 전환
  drop <sensor_id|all>             발행 중지 (센서 끊김)
  resume <sensor_id|all>           발행 재개
  list                             센서별 현재 상태
  scenarios                        시나리오 목록
  help                             이 도움말
  quit                             종료
... INFO sim.simulator: 시작: 센서 6개, 주기 5.0초, seq 시작값 1794791464248
```

확인: `MQTT 연결됨`과 `시작: 센서 6개, 주기 5.0초`.
이 터미널은 **명령 입력 창**이다. 3장의 시나리오 명령을 여기에 입력하고 Enter를 누른다.
바로 `list`를 입력해 본다:

```
list
```

정상 출력 예:
```
  sensor           scenario
  temp-r01-01      normal
  humidity-r01-01  normal
  power-r01-01     normal
  temp-r02-01      normal
  humidity-r02-01  normal
  power-r02-01     normal
```

### 2.7 T7: 전체가 이어졌는지 확인

시뮬레이터를 켜고 **10초쯤 기다린 뒤** T7에서 차례로:

```bash
python local/sqs_tool.py stats
```

정상 출력 예:
```
iot-ingest-queue     대기      0  처리중    0
iot-ingest-dlq       대기      0  처리중    0
```

확인: 대기가 0 근처 (worker가 바로바로 가져감), DLQ 0.

```bash
python local/show.py state
```

정상 출력 예:
```
sensor                  값 수준    알림      연속      마지막 수신
humidity-r01-01     51.4% ok    ok       0         2초 전
humidity-r02-01     49.8% ok    ok       0         2초 전
power-r01-01       3.94kW ok    ok       0         2초 전
power-r02-01       3.88kW ok    ok       0         2초 전
temp-r01-01         24.2C ok    ok       0         2초 전
temp-r02-01         24.1C ok    ok       0         2초 전
```

확인: 센서 6개, 모두 `ok`, 마지막 수신이 5초 이내.

```bash
curl -s localhost:8081/metrics | grep -E '^sensor_worker_(messages|failures)'
```

정상 출력 예:
```
sensor_worker_messages_total{result="processed"} 18.0
sensor_worker_failures_total 0.0
```

확인: processed가 5초마다 6씩 늘고, failures는 0.

**브라우저**를 보면 상단이 **"● 센서 6개 모두 정상입니다"**, 아래에 랙 r01 · r02 × 온도 · 습도 · 전력 6칸에 그래프가 그려진다.
→ 완료 기준 2, 3번 체크.

---

## 3. 시나리오 확인

**T6(시뮬레이터)에 명령을 입력**하고, 적힌 시간만큼 기다린 뒤 **T7과 브라우저**에서 확인한다.
시뮬레이터 주기는 5초, 알림은 "연속 3회"라서 판정에 약 15초가 걸린다.
알림은 실제 Slack · 이메일 대신 로컬 큐에 쌓이고 `python local/show.py alerts`로 꺼내 본다 (꺼낸 알림은 지워진다).

센서 ID: `temp-r01-01` `humidity-r01-01` `power-r01-01` `temp-r02-01` `humidity-r02-01` `power-r02-01`

임계치: 온도 경고 30 · 위험 33 / 습도 경고 30↓ 70↑ · 위험 20↓ 78↑ / 전력 경고 6 · 위험 7

### S1. spike: 1회 튄 값은 알림 없음

T6:
```
set temp-r01-01 spike
```

12초 뒤 T7:
```bash
python local/show.py alerts
```

정상 출력:
```
-- 알림 0건 (꺼내서 삭제함)
```

확인: 35도가 한 번 들어갔지만 연속 3회가 아니라서 알림이 없다. spike는 한 번 보내고 저절로 normal로 돌아간다. → 완료 기준 4번.

### S2. sustained: 위험 알림 → 복구 알림

T6:
```
set temp-r01-01 sustained
```

**9초 뒤** T7 (아직 알림 전):
```bash
python local/show.py state
```
```
temp-r01-01         34.9C crit  ok       2         0초 전
```
→ `수준 crit`, `알림 ok`, `연속 2`: 넘었지만 아직 3회가 안 됐다.

**18초 뒤** T7:
```bash
python local/show.py alerts
```

정상 출력 예:
```
2026-11-16T01:11:54.338Z  :red_circle: [CRIT] temp-r01-01 34.9C
    랙 r01 온도 센서(temp-r01-01)가 34.9C로 위험 기준(33C)을 3회 연속 넘었습니다.
-- 알림 1건 (꺼내서 삭제함)
```

브라우저: 온도 · r01 칸 위에 빨간 테두리, **◆ 위험**, 상단 "센서 6개 중 위험 1개", 오른쪽 이상징후에 "발생 위험".

이제 정상으로 되돌린다. T6:
```
set temp-r01-01 normal
```

7초 뒤 T7:
```bash
python local/show.py alerts
python local/show.py anomalies
```

정상 출력 예:
```
2026-11-16T01:12:04.295Z  :white_check_mark: [RESOLVED] temp-r01-01 23.5C
    랙 r01 온도 센서(temp-r01-01)가 23.5C로 정상 범위로 돌아왔습니다. (이전 수준: 위험)
-- 알림 1건 (꺼내서 삭제함)
01:11:54Z  opened    temp-r01-01      ok→crit 값=34.9C  알림=보냄
01:12:04Z  resolved  temp-r01-01      crit→ok   값=23.5C  알림=보냄
```

확인: 발생(opened)과 복구(resolved)가 하나씩. → 완료 기준 5번.

### S3. 5분 안에 반복 → 알림 생략

**S2를 끝낸 지 5분이 안 됐을 때** T6:
```
set temp-r01-01 sustained
```

20초 뒤 T7:
```bash
python local/show.py alerts
python local/show.py anomalies
```

정상 출력 예:
```
-- 알림 0건 (꺼내서 삭제함)
...
01:12:34Z  opened    temp-r01-01      ok→crit 값=34.9C  알림=생략(중복 방지)
```

확인: 이상징후 기록은 남지만 알림은 다시 보내지 않았다. 브라우저 이상징후에도 "알림 생략 (5분 안 중복)". → 완료 기준 6번.

T6 (다음 시나리오를 위해 되돌린다):
```
set temp-r01-01 normal
```

### S4. drift: 경고 → 위험 (악화)

T6:
```
set temp-r02-01 drift
```

drift는 5초마다 0.5도씩 오른다. 24도에서 시작하면 **약 1분 뒤 경고**, **약 1분 30초 뒤 위험**이 된다.
그동안 S5, S6을 먼저 해도 된다 (센서가 달라서 서로 영향이 없다).

**1분 40초쯤 뒤** T7:
```bash
python local/show.py alerts
```

정상 출력 예:
```
2026-11-16T01:13:34.334Z  :warning: [WARN] temp-r02-01 31.4C
    랙 r02 온도 센서(temp-r02-01)가 31.4C로 경고 기준(30C)을 3회 연속 넘었습니다.
2026-11-16T01:13:54.334Z  :red_circle: [CRIT] temp-r02-01 33.5C
    랙 r02 온도 센서(temp-r02-01)가 더 나빠져 33.5C로 위험 기준(33C)을 3회 연속 넘었습니다.
-- 알림 2건 (꺼내서 삭제함)
```

브라우저: 온도 · r02 칸 그래프가 대각선으로 올라가고, 온도 열에 빨간 위험선(33)이 새로 나타난다.
확인: 경고(WARN) 다음에 위험(CRIT, "더 나빠져"). → 완료 기준 7번.

T6 (계속 오르므로 꼭 되돌린다):
```
set temp-r02-01 normal
```

### S5. invalid: 잘못된 메시지 거르기

T6:
```
set power-r01-01 invalid
```

invalid는 6종류를 5초마다 하나씩 돌아가며 보낸다. **35초 뒤** T6:
```
set power-r01-01 normal
```

T7:
```bash
cat out/iot-rule-errors.jsonl
curl -s localhost:8081/metrics | grep -E '^invalid_messages_total'
```

정상 출력 예:
```
{"time": "...", "ruleName": "iot_ingest_to_sqs", "topic": "sensors/power-r01-01/telemetry", "error": "JSONParseError: Expecting value: line 1 column 1 (char 0)", "payloadBase64": "dGhpcyBpcyBub3QganNvbg=="}
invalid_messages_total{reason="required"} 1.0
invalid_messages_total{reason="const"} 1.0
invalid_messages_total{reason="type"} 1.0
invalid_messages_total{reason="maximum"} 1.0
invalid_messages_total{reason="pattern"} 1.0
```

확인:
- JSON이 아닌 1종은 **브리지(IoT Rule)** 에서 걸려 SQS로 가지 않았다 → 규칙 에러 로그 1줄
- 나머지 5종(seq 누락 · 단위 불일치 · 값 타입 · 범위 밖 · ts 형식)은 **worker**가 스키마 검증으로 버렸다 → 이유별 1건씩
- DLQ는 0 그대로 (`python local/sqs_tool.py stats`). 스키마 위반은 재시도해도 같아서 DLQ로 보내지 않는다

→ 완료 기준 8번.

### S6. duplicate · out_of_order: 중복 · 늦은 메시지

T6 (두 줄):
```
set humidity-r01-01 duplicate
set power-r02-01 out_of_order
```

20초 뒤 T6 (두 줄):
```
set humidity-r01-01 normal
set power-r02-01 normal
```

T7:
```bash
curl -s localhost:8081/metrics | grep -E '^sensor_worker_messages_total'
python local/show.py state
```

정상 출력 예:
```
sensor_worker_messages_total{result="processed"} 123.0
sensor_worker_messages_total{result="duplicate"} 4.0
sensor_worker_messages_total{result="invalid"} 5.0
sensor_worker_messages_total{result="stale"} 2.0
```

확인: `duplicate`(같은 메시지 두 번)와 `stale`(순서가 뒤바뀌어 늦게 온 메시지)이 0보다 크고, 두 센서 모두 state가 정상(`ok`)이다. 상태는 seq가 더 클 때만 바뀌므로 망가지지 않는다. → 완료 기준 9번.

### S7. burst: 한꺼번에 많이

T7에서 지금 처리 건수를 본다:
```bash
curl -s localhost:8081/metrics | grep 'result="processed"'
```

T6:
```
set power-r02-01 burst
```

6초 뒤 T6:
```
set power-r02-01 normal
```

T7에서 다시:
```bash
curl -s localhost:8081/metrics | grep 'result="processed"'
python local/sqs_tool.py stats
```

확인: processed가 **50 넘게** 늘었다 (예: 135 → 195). 큐 대기는 다시 0, DLQ 0. → 완료 기준 10번.

### S8. drop: 센서 하나 끊김

T6:
```
drop humidity-r02-01
```

**20초 뒤** T7:
```bash
curl -s localhost:8000/api/sensors | python -c "import json,sys; [print(s['sensor_id'], s['connection'], s['seconds_since_seen']) for s in json.load(sys.stdin)['sensors']]"
```

정상 출력 예:
```
humidity-r01-01 online 2.1
humidity-r02-01 stale 20.3
...
```

브라우저: 습도 · r02 칸에 **◑ 마지막 수신 20초 전**.

**1분 뒤** 같은 명령:
```
humidity-r02-01 offline 67.9
```

브라우저: 칸에 빗금, **⊘ 응답 없음**, 그래프 선이 끊김. 상단 "응답 없음 1개".
확인: 15초 넘으면 stale(지연), 60초 넘으면 offline(응답 없음). → 완료 기준 11번.

T6:
```
resume humidity-r02-01
```

### S9. drop all: 수집 경로 장애

T6:
```
drop all
```

**1분 5초 뒤** T7:
```bash
curl -s localhost:8000/api/sensors | python -c "import json,sys; print(json.load(sys.stdin)['summary'])"
```

정상 출력 예:
```
{'total': 6, 'online': 0, 'stale': 0, 'offline': 6, 'alerting': 0, 'pipeline_down': True, ...}
```

브라우저: 상단 "⊘ 모든 센서에서 60초 넘게 데이터가 오지 않습니다" + 빗금 띠 **"수집 경로 장애 가능성"** (확인 순서 안내).
확인: `pipeline_down: True`. 센서 6개가 동시에 고장 날 가능성은 낮으므로 센서가 아니라 수집 경로를 의심하라는 표시다. → 완료 기준 12번.

T6 (되돌리기, 두 줄):
```
resume all
set all normal
```

8초 뒤 브라우저가 다시 "모두 정상"이면 시나리오 확인 끝.

### 화면에서 더 해 볼 것

- 그래프 하나에 마우스를 올리면 **6개 그래프가 같은 시각을 짚고**, 칸마다 그 시각의 값이 뜬다
- 상단 **5분 · 15분 · 60분**을 누르면 6개 그래프의 기간이 함께 바뀐다
- 오른쪽 아래 **지금 값 표로 보기**
- API 문서: http://localhost:8000/api/docs (각 API를 눌러 실행해 볼 수 있다)
- 브로커에 들어오는 원본 보기 (T7, 끝낼 때 `Ctrl+C`): `mosquitto_sub -h localhost -t 'sensors/+/telemetry' -v`

---

## 4. 자동 테스트 (코드를 고친 뒤마다)

프로세스를 띄워 두지 않아도 된다. 아무 터미널에서:

```bash
cd ~/iot-cloud/iot-app && source .venv/bin/activate
python -m pytest -q local/tests
cd simulator && python -m pytest -q && cd ..
cd services/sensor-worker && python -m pytest -q && cd ../..
cd services/dashboard-api && python -m pytest -q && cd ../..
```

기대: `8 passed`, `27 passed`, `24 passed`, `11 passed` (합계 70개).

| 테스트 | 검사하는 것 |
|---|---|
| `local/tests` | 브리지(`received_at` 붙이기, JSON 아님 → 에러 로그), 큐 4일 · DLQ 3회, 테이블 6개 · TTL, 임계치 초기값 보존 |
| `simulator` | 시나리오별 동작, seq, 콘솔 명령, 메시지가 `schema/telemetry.v1.json`을 통과하는지 |
| `sensor-worker` | 알림 판정(연속 3회, 악화, 복구), 중복 방지 5분, 늦은 · 중복 메시지, SNS 실패 후 재전달, SQS 삭제 |
| `dashboard-api` | 끊김 판정, 수집 경로 장애, 그래프 시간 범위, UTC 날짜 경계, 오류 응답 |

---

## 5. 끄기와 다시 켜기

### 5.1 끄는 순서

들어오는 쪽부터 끈다. 각 터미널에서:

| 순서 | 터미널 | 방법 | 걸리는 시간 |
|---|---|---|---|
| 1 | T6 시뮬레이터 | `quit` 입력 (또는 `Ctrl+C`) | 바로. `종료: 총 N건 발행` |
| 2 | T2 브리지 | `Ctrl+C` | 1~2초. `종료: SQS 전송 N건, 규칙 에러 N건` |
| 3 | T3 worker | `Ctrl+C` | **최대 20초** (SQS를 기다리던 중이면). `종료` |
| 4 | T4 API | `Ctrl+C` | 바로 |
| 5 | T5 web | `Ctrl+C` | 바로 |
| 6 | T1 moto | `Ctrl+C` | 바로. **큐 · 테이블 · 알림이 전부 사라진다** (메모리 저장) |

Mosquitto는 켜 둬도 된다 (끄려면 `sudo service mosquitto stop`).

### 5.2 다시 켜기

2장을 **2.0부터 그대로** 다시 하면 된다. moto를 껐다 켰으므로 `python local/init_aws.py`는 꼭 다시 실행한다 (`tables 새로 만듦 6개`가 다시 나온다).

### 5.3 moto만 다시 켜야 할 때

moto(T1)만 꺼졌거나 다시 켰을 때는 **브리지 · worker를 다시 시작할 필요가 없다.** 큐 주소가 같아서 저절로 다시 붙는다.

1. T1: `moto_server -p 5000`
2. T7: `python local/init_aws.py`
3. 10초 뒤 `python local/show.py state`에 센서 6개가 다시 나오면 끝

moto가 꺼져 있는 동안 T3(worker)에는 `EndpointConnectionError`와 `SQS 수신 실패, 5초 뒤 재시도`가 반복되고, 화면은 "API 연결 실패"가 된다. 위 1~2를 하면 사라진다.

---

## 6. 문제 해결

증상으로 찾는다. **어느 터미널에 무엇이 찍혔는지**를 먼저 본다.

### P1. MQTT 연결 실패 / Mosquitto가 안 켜짐

증상: T6에 `MQTT 연결됨`이 안 나오고 `15초 안에 localhost:1883에 연결하지 못했습니다`, 또는 T2에 `구독 시작`이 안 나옴.

```bash
service mosquitto status
sudo service mosquitto start
ss -ltn | grep 1883
```

확인: 마지막 명령에 `127.0.0.1:1883`(또는 `[::1]:1883`)이 보이면 켜진 것이다. 그다음 T2 · T6을 `Ctrl+C`로 끄고 다시 실행한다.

### P2. API 500 / EndpointConnectionError → moto가 꺼짐

증상:
- 브라우저: 빨간 띠 "dashboard-api에 연결할 수 없습니다 … /api/sensors 응답 500"
- T4: 긴 오류의 **맨 마지막 줄**이 `botocore.exceptions.EndpointConnectionError: Could not connect to the endpoint URL: "http://localhost:5000/"`

원인: T1(moto)이 꺼져 있다. moto는 꺼지면 데이터도 사라진다.

해결: [5.3](#53-moto만-다시-켜야-할-때)대로 moto를 켜고 `init_aws.py`. API · 브리지 · worker는 다시 시작하지 않아도 된다.

### P3. ResourceNotFoundException / 테이블 · 큐가 없음

증상: 오류 마지막 줄에 `ResourceNotFoundException`(테이블 없음) 또는 `NonExistentQueue`(큐 없음). 화면은 P2와 같이 "응답 500".

원인은 둘 중 하나다. **그 터미널에서** 먼저 확인한다:

```bash
echo $AWS_ENDPOINT_URL
```

| 결과 | 원인 | 해결 |
|---|---|---|
| 아무것도 안 나옴 | `source local/env.local.sh`를 빠뜨려서 노트북의 **실제 AWS** 자격 증명(`aws configure`)으로 실제 AWS에 접속했다 (거기엔 테이블이 없다) | 그 터미널에서 `Ctrl+C` → 2.0의 세 줄 → 다시 실행 |
| `http://localhost:5000` | moto를 다시 켰는데 `init_aws.py`를 안 해서 moto 안에 테이블 · 큐가 없다 | T7에서 `python local/init_aws.py`. API는 다시 시작하지 않아도 바로 정상이 된다 |

### P4. `ModuleNotFoundError: No module named ...`

원인: 가상환경이 켜져 있지 않다 (프롬프트에 `(.venv)`가 없음), 또는 1.6의 `pip install`을 안 했다.

해결: `source ~/iot-cloud/iot-app/.venv/bin/activate` 후 다시. 그래도 같으면 1.6의 `pip install`을 다시 실행한다.

### P5. `AWS_ENDPOINT_URL이 비어 있습니다`

`init_aws.py`, `sqs_tool.py`, `show.py`, `rule_bridge.py`가 실제 AWS를 건드리지 않으려고 멈춘 것이다. 그 터미널에서 `source local/env.local.sh` 후 다시.

### P6. Address already in use (포트 사용 중)

증상: `[Errno 98] Address already in use`, 또는 Vite가 `Port 5173 is in use, trying another one...` 후 5174로 뜸.

원인: 전에 띄운 프로세스가 다른 터미널(또는 닫은 창)에 남아 있다.

```bash
ss -ltnp | grep -E ':(5000|8000|8081|5173) '
```

출력의 `pid=12345`를 확인하고:

```bash
kill <pid>
```

그래도 남으면 `kill -9 <pid>`. Vite가 5174로 떴다면 `Ctrl+C`로 끄고 5173을 비운 뒤 다시 띄운다 (API 프록시 설정은 포트와 무관하지만 문서 주소와 맞추기 위해).

### P7. 화면이 "센서 상태를 불러오는 중입니다"에서 안 바뀜 / 그래프가 비어 있음

순서대로 확인:

1. T4(API)가 떠 있나: `curl -s localhost:8000/healthz` → `{"status":"ok"}`
2. 센서가 들어왔나: `python local/show.py state` → 6줄
3. 비어 있으면 T6(시뮬레이터)이 떠 있는지, T2 · T3 로그에 오류가 없는지
4. 브라우저 새로고침 (`Ctrl+F5`)

막 시작했으면 그래프가 칸 오른쪽에만 조금 그려지는 게 정상이다. 데이터가 쌓이면 왼쪽으로 채워진다.

### P8. 알림이 안 옴

- **연속 3회**가 필요하다. 5초 주기면 15초 넘게 기다렸는지 확인
- 같은 센서 · 같은 수준은 **5분 동안 다시 안 보낸다** (S3). `python local/show.py anomalies`에 `알림=생략(중복 방지)`가 있으면 정상 동작
- `show.py alerts`는 꺼내면서 지운다. 한 번 본 알림은 다시 안 나온다
- 빨리 보고 싶으면 시뮬레이터를 1초 주기로: T6에서 `quit` → `python -m sim --publisher mqtt --interval 1`

### P9. worker 로그에 오류가 계속 찍힘

- `EndpointConnectionError` → P2 (moto 꺼짐)
- `시작 실패: ... (AWS.SimpleQueueService.NonExistentQueue) ...` 를 찍고 worker가 **바로 꺼짐** → 큐가 없을 때 worker를 띄웠다 (`init_aws.py`보다 먼저 띄웠거나, moto를 다시 켜고 init을 안 함). T7에서 `python local/init_aws.py` 후 T3에서 `python -m app.main`을 다시 실행
- 실행 중에 `ResourceNotFoundException` → moto를 다시 켜고 `init_aws.py`를 안 했다. T7에서 `python local/init_aws.py` (worker는 그대로 둬도 된다)
- `처리 실패 → 지우지 않음` 이 반복 → 메시지가 3번 실패하면 DLQ로 간다. `python local/sqs_tool.py stats`로 DLQ 확인 후 오류 내용을 본다

### P10. `no tests ran`

테스트 파일이 없는 것이다. 보통 `git pull` 전이다. `cd ~/iot-cloud/iot-app && git pull` 후 다시. 그리고 각 테스트는 **적힌 폴더 안에서** 실행해야 한다 (1.8).

### P11. git pull이 안 됨

`Your local changes ... would be overwritten`: 내가 고친 파일이 있다.

```bash
git status
git stash
git pull
```

`git stash`는 내 변경을 잠시 치워 둔다. 다시 꺼내려면 `git stash pop`.

### P12. `npm: command not found` / Vite가 Node 버전 오류

1.4를 다시 한다. 새 터미널에서 `node --version`이 v22가 아니면 `nvm use 22`.

### P13. 시뮬레이터에 명령을 쳐도 반응이 없음

명령은 **T6(시뮬레이터 터미널)** 에 입력한다. 출력이 흘러도 그냥 입력하고 Enter. 오타면 `알 수 없는 명령` / `알 수 없는 시나리오`가 나온다. `help`로 목록 확인.

---

## 7. 부록

### 7.1 터미널 한눈에

| 터미널 | 폴더 | 명령 | 정상 표시 |
|---|---|---|---|
| (모두) | `~/iot-cloud/iot-app` | `source .venv/bin/activate` → `source local/env.local.sh` | `(.venv)` |
| T1 | 레포 루트 | `moto_server -p 5000` | `Running on http://127.0.0.1:5000` |
| T2 | 레포 루트 | `python local/init_aws.py` → `python local/rule_bridge.py` | `구독 시작` |
| T3 | `services/sensor-worker` | `python -m app.main` | `시작: 큐 ...` |
| T4 | `services/dashboard-api` | `uvicorn app.main:app --port 8000` | `Uvicorn running on ...:8000` |
| T5 | `services/web` | `npm run dev` | `Local: http://localhost:5173/` |
| T6 | `simulator` | `python -m sim --publisher mqtt` | `시작: 센서 6개, 주기 5.0초` |
| T7 | 레포 루트 | 확인 명령 | |

### 7.2 확인 명령 모음 (T7)

| 명령 | 보는 것 |
|---|---|
| `python local/sqs_tool.py stats` | 큐 · DLQ 대기 건수 |
| `python local/show.py state` | 센서별 현재 값 · 수준 · 알림 · 연속 · 마지막 수신 |
| `python local/show.py alerts` | 보낸 알림 (꺼내면서 지움) |
| `python local/show.py anomalies` | 오늘(UTC) 이상징후 |
| `python local/show.py thresholds` | 임계치 |
| `cat out/iot-rule-errors.jsonl` | IoT Rule(브리지)에서 걸러진 메시지 |
| `curl -s localhost:8081/metrics \| grep -E '^(sensor_worker\|invalid)'` | worker 처리 건수 · 실패 · 알림 |
| `curl -s localhost:8000/api/sensors` | 대시보드가 받는 데이터 (끊김 판정 포함) |
| `python local/sqs_tool.py drain -n 5` | 큐 메시지 꺼내 보기. **worker를 끈 상태에서만** (켜 두면 나눠 가져감) |

### 7.3 시뮬레이터 명령

| 명령 | 뜻 |
|---|---|
| `set <센서ID\|all> <시나리오>` | 시나리오 전환 |
| `drop <센서ID\|all>` / `resume <센서ID\|all>` | 발행 중지 / 재개 |
| `list` / `scenarios` / `help` / `quit` | 상태 / 시나리오 목록 / 도움말 / 종료 |

| 시나리오 | 동작 |
|---|---|
| `normal` | 정상 범위 |
| `spike` | 1회만 임계 초과, 저절로 normal |
| `sustained` | 계속 초과 (온도 35, 습도 80, 전력 7.5) |
| `drift` | 5초마다 상승 (온도 +0.5) |
| `invalid` | 스키마 위반 6종을 돌아가며 |
| `duplicate` | 같은 메시지 2번 |
| `out_of_order` | 2건씩 순서 뒤집기 |
| `burst` | 주기당 50건 |

실행 옵션: `--interval 1` (1초 주기), `--set temp-r01-01=drift` (시작 시나리오), `--publisher stdout` (브로커 없이 화면에 출력만)

### 7.4 환경 변수 (`local/env.local.sh`)

| 변수 | 값 | 쓰는 곳 |
|---|---|---|
| `AWS_ENDPOINT_URL` | `http://localhost:5000` | 모든 AWS 호출을 moto로 (실제 AWS에서는 비움) |
| `AWS_DEFAULT_REGION` | `ap-northeast-2` | |
| `AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY` | `test` / `test` | moto용 가짜 값 |
| `MQTT_HOST` · `SIM_MQTT_HOST` / `MQTT_PORT` · `SIM_MQTT_PORT` | `localhost` / `1883` | 브리지 · 시뮬레이터 → Mosquitto |
| `INGEST_QUEUE_NAME` / `INGEST_DLQ_NAME` | `iot-ingest-queue` / `iot-ingest-dlq` | |
| `ALERT_TOPIC_NAME` / `ALERT_TOPIC_ARN` | `iot-alert-topic` / `arn:aws:sns:ap-northeast-2:123456789012:iot-alert-topic` | worker 알림 |
| `TABLE_PREFIX` | `iot_` | DynamoDB 테이블 이름 앞 |
| `WORKER_HTTP_PORT` | `8081` | worker `/healthz`, `/metrics` |

### 7.5 파일 지도

| 경로 | 내용 |
|---|---|
| `schema/telemetry.v1.json` | 메시지 형식 (시뮬레이터와 worker의 약속) |
| `simulator/` | 가상 센서 · 시나리오 |
| `local/` | step1 전용: `init_aws.py`(생성), `rule_bridge.py`(IoT Rule 대신), `sqs_tool.py` · `show.py`(확인), `env.local.sh` |
| `services/sensor-worker/` | 검증 · 저장 · 임계치 감지 · 알림. 임계치 초기값 `thresholds.json` |
| `services/dashboard-api/` | 대시보드용 읽기 API |
| `services/web/` | 대시보드 화면 |
| `out/` | 실행 중 생기는 파일 (규칙 에러 로그). Git에 안 올라감 |
| `docs/step1-report.md` | step1 결과 보고서 (설계 이유, 검증 결과, 문제와 해결) |
