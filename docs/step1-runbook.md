# step1 따라 하기: 명령을 복사해서 붙여 넣기만 하면 되는 안내서

이 문서만 있으면 **개발을 몰라도** step1(센서 모니터링 시스템 전체)을 내 컴퓨터에 띄우고, 모든 기능이 제대로 도는지 직접 확인할 수 있다.

- 회색 상자 안의 명령을 **복사해서 붙여 넣고 Enter**만 누르면 된다. 고쳐 쓸 곳은 없다.
- 상자마다 **"이렇게 보이면 성공"** 그림이 있다. 내 화면과 그림을 비교해서 같으면 다음으로 넘어간다.
- 다르면 그 자리에서 멈추고 [6장 문제 해결](#6-문제-해결)에서 같은 증상을 찾는다.

> 그림 속 화면은 2026-11-16에 새로 받은 레포에서 이 문서의 명령을 그대로 실행해 찍은 **실제 화면**이다.
> 시각, 온도 같은 숫자와 사용자 이름(`user@PC`)은 내 화면과 다를 수 있다. **모양과 굵은 글자**가 같으면 성공이다.
> 노란 글자(`← ...`)와 노란 테두리는 설명을 위해 덧붙인 것이다. "설명 그림"이라고 적힌 그림은 따로 그린 그림이다.

**step1 과제와 문서**

| 과제 | 완성 기준 | 문서 |
|---|---|---|
| 워크로드 분석 | 구성도, 실행 조건(언어 · 런타임 · 포트), 데이터 저장 위치, 외부 설정 항목 | [워크로드 분석](workload-analysis.md) |
| 테스트 환경 | WSL 2 Ubuntu에서 소스를 빌드하고 실행, 문서만 보고 같은 환경을 만듦 | **이 문서** (1장 준비 · 2장 띄우기) |
| 테스트 시나리오 | 기능 확인 항목과 기대 결과, 이후 모든 단계에서 같은 시나리오로 확인 | [테스트 시나리오](test-scenarios.md) + 이 문서 3장 (3.10 자동 검증) |

---

## 목차

- [0. 시작 전에 알아 둘 것](#0-시작-전에-알아-둘-것)
- [1. 준비하기 (처음 한 번만)](#1-준비하기-처음-한-번만)
- [2. 띄우기 (할 때마다)](#2-띄우기-할-때마다)
- [3. 기능 하나씩 확인하기 (시나리오 9개)](#3-기능-하나씩-확인하기-시나리오-9개)
- [4. 끄기와 다시 켜기](#4-끄기와-다시-켜기)
- [5. 자동 테스트](#5-자동-테스트)
- [6. 문제 해결](#6-문제-해결)
- [7. 용어 풀이](#7-용어-풀이)
- [8. 한눈에 보기 (부록)](#8-한눈에-보기-부록)

---

## 0. 시작 전에 알아 둘 것

### 0.1 이 문서의 순서

![이 문서의 순서](images/runbook/order.png)

| 부분 | 처음 | 두 번째부터 |
|---|---|---|
| 1장 준비 (설치) | 30분쯤 | 안 함 |
| 2장 띄우기 | 10분 | 3분 |
| 3장 기능 확인 (눈으로 S1~S9) | 15분 | 15분 |
| 3.10 자동 검증 (TC-01~16) | 5분 | 5분 |

### 0.2 무엇을 띄우는가

센서 6개(가짜)가 보내는 값을 받아서, 이상하면 알림을 보내고, 화면에 보여주는 시스템이다. 식당에 비유하면 이렇다.

![step1 전체 흐름: 식당 비유](images/runbook/flow.png)

프로그램 6개를 각자 다른 터미널 탭에 띄운다. 7번째 탭은 확인할 때 쓴다.

![터미널 7개를 이렇게 쓴다](images/runbook/terminals.png)

### 0.3 터미널 기본 조작

**터미널**은 글자로 컴퓨터에 명령을 내리는 검은 창이다. 이 문서에서는 Windows의 **Ubuntu** 창을 쓴다.

![터미널 기본 조작](images/runbook/keys.png)

![명령 복사해서 붙여 넣기](images/runbook/copy-paste.png)

꼭 기억할 세 가지:

1. 붙여 넣기는 **마우스 오른쪽 클릭** (또는 `Ctrl` + `Shift` + `V`). `Ctrl` + `V`는 안 된다.
2. `Ctrl` + `C`는 터미널에서 **복사가 아니라 끄기**다.
3. `sudo`가 비밀번호를 물으면 **쳐도 화면에 안 보이는 게 정상**이다. 그냥 치고 Enter.

### 0.4 다 끝났는지 판단하는 기준

아래 16개를 모두 체크하면 step1을 혼자 해낸 것이다. (14 · 15 · 16은 준비 · 검증 순서상 다른 자리에서 체크한다)

- [ ] 1. 자동 테스트 4묶음 통과 (8 · 28 · 24 · 11개)
- [ ] 2. 프로그램 6개를 띄우고 각자 "이렇게 보이면 성공" 확인
- [ ] 3. 브라우저 화면에 센서 6개가 "모두 정상"으로 보임
- [ ] 4. 1회 튄 값(spike)은 알림 없음
- [ ] 5. 계속 높은 값(sustained) → 위험 알림 → 되돌리면 복구 알림
- [ ] 6. 5분 안에 같은 알림이 반복되면 "알림 생략"
- [ ] 7. 서서히 오르는 값(drift) → 경고 알림 → 위험(악화) 알림
- [ ] 8. 잘못된 메시지(invalid)는 걸러짐
- [ ] 9. 중복 · 순서 뒤바뀐 메시지가 상태를 망가뜨리지 않음
- [ ] 10. 한꺼번에 많이(burst) 와도 다 처리됨
- [ ] 11. 센서 하나가 끊기면(drop) 15초 뒤 "지연", 60초 뒤 "응답 없음"
- [ ] 12. 센서 전부가 끊기면 "수집 경로 장애"
- [ ] 13. 모두 끄고 다시 켜서 같은 화면이 나옴
- [ ] 14. WSL 2에서 Ubuntu가 돈다 (`VERSION 2`, 커널 이름에 `WSL2`) — 1.0 · 1.1
- [ ] 15. 화면 프로그램 빌드 성공 (`✓ built in ...`) — 1.7
- [ ] 16. 자동 검증 **16개 중 16개 통과** — 3.10

---

## 1. 준비하기 (처음 한 번만)

### 1.0 WSL 2와 Ubuntu 준비 (Windows에서)

이 프로젝트는 Windows의 **WSL 2** 위 **Ubuntu**에서 돈다. 이미 Ubuntu를 쓰고 있었다면 맨 아래 "버전 확인"만 한다.

![WSL 2 준비](images/runbook/wsl.png)

**① 설치 (처음 한 번만)** — 시작 버튼에서 **PowerShell**을 찾아 마우스 오른쪽 → **관리자 권한으로 실행** → 아래를 붙여 넣는다:

```powershell
wsl --install -d Ubuntu-24.04
```

설치가 끝나고 "다시 시작"하라는 말이 나오면 컴퓨터를 다시 시작한다. 그다음 시작 메뉴에서 **Ubuntu**를 열면 사용자 이름(영어 소문자)과 비밀번호를 정하라고 한다. 비밀번호는 쳐도 화면에 안 보이는 게 정상이다. 이 비밀번호는 앞으로 `sudo`가 물을 때 쓴다.

**② 버전 확인** — PowerShell(관리자 아니어도 됨)에 붙여 넣는다:

```powershell
wsl -l -v
```

이렇게 보이면 성공 — **VERSION이 2** (이름은 `Ubuntu`처럼 다를 수 있다):

```
  NAME            STATE           VERSION
* Ubuntu-24.04    Running         2
```

VERSION이 1이면 [P14](#p14-wsl-버전이-1이다). → **완료 기준 14번** (1.1에서 한 번 더 확인)

이제부터는 **Ubuntu 창**에서 한다. Windows **시작 메뉴**에서 **Ubuntu**를 찾아 연다. 검은 창이 뜨고 맨 아래에 `이름@컴퓨터:~$` 같은 줄이 보이면 준비된 것이다.
이 장의 명령은 모두 **이 창 하나**에서 차례로 실행한다.

### 1.1 Ubuntu와 Python 버전 확인

```bash
lsb_release -ds
python3 --version
uname -r
```

이렇게 보이면 성공 (숫자는 달라도 된다):

![Python 버전 확인](images/runbook/s-python.png)

`Ubuntu 22.04` 이상, `Python 3.10` 이상이면 된다. 세 번째 줄(`uname -r`)은 그림에 없지만, 내 화면에서는 **끝이 `microsoft-standard-WSL2`** 로 끝나야 한다 (예: `6.6.87.2-microsoft-standard-WSL2`). 그래야 WSL 2 안의 Ubuntu다.

### 1.2 필요한 프로그램 설치

비밀번호를 물으면 Ubuntu 비밀번호를 친다 (화면에 안 보여도 정상).

```bash
sudo apt update
sudo apt install -y git curl python3-venv python3-pip mosquitto mosquitto-clients psmisc
```

글자가 많이 지나가고, 마지막에 `$`가 다시 나오면 끝이다. `E:`로 시작하는 줄이 없으면 성공이다.

> 설치하는 것: `git`(레포 받기), `curl`(웹 주소 확인), `python3-venv`(Python 작업 공간), `mosquitto`(센서 값을 받는 창구), `psmisc`(문제 해결용 도구)

### 1.3 Mosquitto(센서 값 접수 창구) 켜고 시험하기

```bash
sudo service mosquitto start
service mosquitto status
```

`mosquitto is running` 또는 `active (running)`이 보이면 켜진 것이다.

보내고 받기가 되는지 시험한다. 아래 상자를 **통째로** 붙여 넣는다:

```bash
mosquitto_sub -h localhost -t test -C 1 &
sleep 1
mosquitto_pub -h localhost -t test -m hello
sleep 1
```

이렇게 보이면 성공:

```
[1] 12345
hello
[1]+  Done                    mosquitto_sub -h localhost -t test -C 1
```

`hello`가 한 번 나오면 된다 (숫자 `12345`는 매번 다르다). 안 나오면 [P1](#p1-mqtt-연결-실패--mosquitto가-안-켜짐).

### 1.4 Node.js 설치 (화면 프로그램용)

아래 상자를 통째로 붙여 넣는다. 1~2분 걸린다.

```bash
curl -o- https://raw.githubusercontent.com/nvm-sh/nvm/v0.40.3/install.sh | bash
source ~/.bashrc
nvm install 22
```

확인:

```bash
node --version
npm --version
```

이렇게 보이면 성공:

```
v22.x.x
10.x.x
```

`v22`로 시작하면 된다. `nvm: command not found`가 나오면 Ubuntu 창을 **닫았다가 다시 열고** `nvm install 22`부터 다시 한다.

### 1.5 레포(프로젝트 파일) 받기

**둘 중 내 상황에 맞는 것 하나만** 한다.

**(가) 지금까지 작업하던 노트북** (이미 `~/iot-cloud/iot-app`이 있음):

```bash
cd ~/iot-cloud/iot-app
git pull
```

`Already up to date.` 또는 바뀐 파일 목록이 나오면 성공. `error`가 나오면 [P11](#p11-git-pull이-안-됨).

**(나) 새 컴퓨터** (아직 아무것도 없음). 비공개 레포라서 GitHub 로그인이 먼저 필요하다:

```bash
sudo apt install -y gh
gh auth login
```

`gh auth login`이 묻는 질문에는 방향키로 고르고 Enter:

| 질문 | 고를 것 |
|---|---|
| Where do you use GitHub? | `GitHub.com` |
| What is your preferred protocol? | `HTTPS` |
| Authenticate Git with your GitHub credentials? | `Y` |
| How would you like to authenticate? | `Login with a web browser` |

화면에 나온 8자리 코드를 적어 두고 Enter → 브라우저가 열리면 코드를 입력하고 승인한다. `Logged in as goungbast251`이 나오면 다음 상자:

```bash
mkdir -p ~/iot-cloud
cd ~/iot-cloud
gh repo clone goungbast251/iot-app
```

**(가)(나) 둘 다** 마지막에 확인:

```bash
cd ~/iot-cloud/iot-app
git log --oneline -1
ls
```

이렇게 보이면 성공 (맨 위 커밋 번호와 글은 달라도 된다):

![레포 받기 확인](images/runbook/s-repo.png)

`local`, `services`, `simulator` 폴더가 보여야 한다.

### 1.6 Python 작업 공간(가상환경) 만들고 부품 설치

```bash
cd ~/iot-cloud/iot-app
python3 -m venv .venv
source .venv/bin/activate
pip install --upgrade pip
```

이렇게 보이면 성공 — 줄 맨 앞에 **`(.venv)`** 가 붙는다:

![가상환경 만들기](images/runbook/s-venv.png)

이어서 부품(패키지)을 설치한다. 아래 상자를 **통째로** 붙여 넣는다. 1~3분 걸린다.

```bash
cd ~/iot-cloud/iot-app
source .venv/bin/activate
pip install -r local/requirements.txt \
  -r simulator/requirements.txt -r simulator/requirements-dev.txt \
  -r services/sensor-worker/requirements.txt -r services/sensor-worker/requirements-dev.txt \
  -r services/dashboard-api/requirements.txt -r services/dashboard-api/requirements-dev.txt
which moto_server uvicorn pytest
```

이렇게 보이면 성공 — `Successfully installed ...`와, 마지막에 `.venv/bin/...` 3줄:

![패키지 설치](images/runbook/s-pip.png)

### 1.7 화면 프로그램 부품 설치

```bash
cd ~/iot-cloud/iot-app/services/web
npm install
```

이렇게 보이면 성공 (`found 0 vulnerabilities`):

![npm install](images/runbook/s-npm.png)

이어서 화면 프로그램을 **빌드**한다 (소스를 브라우저가 바로 읽는 파일로 바꾸기). 실제 서비스(step2 이후)에서 쓰는 방식이라, 여기서 빌드가 되는지 먼저 확인해 둔다:

```bash
cd ~/iot-cloud/iot-app/services/web
npm run build
```

이렇게 보이면 성공 — 맨 아래 **`✓ built in ...`**:

![화면 빌드](images/runbook/s-build.png)

빌드 결과는 `services/web/dist/` 폴더에 생긴다. 2장의 개발 서버(`npm run dev`)는 빌드 없이도 돌지만, 빌드가 실패하면 다음 단계에서 이미지를 만들 수 없다. → **완료 기준 15번**

### 1.8 자동 테스트로 설치 확인

설치가 제대로 됐는지 프로그램이 스스로 검사한다 (아무것도 띄우지 않은 상태에서). 상자를 **통째로** 붙여 넣는다:

```bash
cd ~/iot-cloud/iot-app
source .venv/bin/activate
python -m pytest -q local/tests
cd ~/iot-cloud/iot-app/simulator && python -m pytest -q
cd ~/iot-cloud/iot-app/services/sensor-worker && python -m pytest -q
cd ~/iot-cloud/iot-app/services/dashboard-api && python -m pytest -q
cd ~/iot-cloud/iot-app && python schema/validate_examples.py
```

이렇게 보이면 성공 — **`8 passed`, `28 passed`, `24 passed`, `11 passed`**, `PASS` 4줄:

![자동 테스트](images/runbook/s-tests.png)

`11 passed, 1 warning`의 warning은 부품 쪽 안내 문구라 무시해도 된다. → **완료 기준 1번 체크**

`failed`나 `error`가 보이면 [P4](#p4-modulenotfounderror), `no tests ran`이면 [P10](#p10-no-tests-ran).

### 1.9 사용할 포트(통로 번호)가 비었는지 확인

```bash
ss -ltn | grep -E ':(5000|8000|8081|5173) ' ; echo 검사 끝
```

`검사 끝` **한 줄만** 나오면 성공이다. 그 위에 다른 줄이 있으면 [P6](#p6-address-already-in-use-포트-사용-중).

준비 끝. 이 Ubuntu 창은 닫아도 된다.

---

## 2. 띄우기 (할 때마다)

프로그램을 **T1 → T6 순서대로** 하나씩 띄우고, 띄울 때마다 "이렇게 보이면 성공"을 확인한다.
띄운 탭은 **닫지 말고 그대로 둔다** (닫으면 그 프로그램이 꺼진다).

### 2.0 탭 7개 열기

1. 시작 메뉴에서 **Ubuntu**를 연다 → 이 창이 **T1**
2. `Ctrl` + `Shift` + `T`를 6번 눌러 탭을 6개 더 연다 → 왼쪽부터 **T2, T3, T4, T5, T6, T7**
3. 탭을 오가며 아래 명령을 넣는다

> **중요:** T1~T7 명령 상자는 대부분 맨 앞 세 줄이 똑같다 (`cd ~/iot-cloud/iot-app`, `source .venv/bin/activate`, `source local/env.local.sh`).
> 이 세 줄은 "프로젝트 폴더로 가서, Python 작업 공간을 켜고, 연습용 설정을 불러오는 것"이다. **빠뜨리면 프로그램이 진짜 AWS로 접속하려 한다** ([P3](#p3-resourcenotfoundexception--테이블--큐가-없음)).
> 그래서 상자를 **통째로** 붙여 넣어야 한다.

먼저 **T1** 에서 Mosquitto를 켠다 (이미 켜져 있어도 괜찮다):

```bash
sudo service mosquitto start
```

### 2.1 T1: moto 서버 (가짜 AWS)

**T1** 탭에 붙여 넣는다:

```bash
cd ~/iot-cloud/iot-app
source .venv/bin/activate
source local/env.local.sh
moto_server -p 5000
```

이렇게 보이면 성공 — **`Running on http://127.0.0.1:5000`**:

![T1 moto 서버](images/runbook/r-t1.png)

`WARNING: This is a development server`는 "연습용 서버"라는 안내라 무시한다. 이 탭은 계속 글자가 늘어나는데 정상이다.

### 2.2 T2: 대기 줄 · 장부 만들기 → 브리지 켜기

**T2** 탭에 붙여 넣는다:

```bash
cd ~/iot-cloud/iot-app
source .venv/bin/activate
source local/env.local.sh
python local/init_aws.py
python local/rule_bridge.py
```

이렇게 보이면 성공 — **`새로 만듦 6개`**, **`새로 넣음 3건`**, **`구독 시작`**:

![T2 init과 브리지](images/runbook/r-t2.png)

> `init_aws.py`는 가짜 AWS 안에 대기 줄(큐), 장부(테이블 6개), 알림 기준(임계치 3개)을 만든다. moto를 끄지 않고 두 번째 실행하면 `새로 만듦 0개`가 정상이다 (이미 있으니까).

`AWS_ENDPOINT_URL이 비어 있습니다`가 나오면 [P5](#p5-aws_endpoint_url이-비어-있습니다).

### 2.3 T3: worker (값 처리 담당)

**T3** 탭에 붙여 넣는다:

```bash
cd ~/iot-cloud/iot-app
source .venv/bin/activate
source local/env.local.sh
cd services/sensor-worker
python -m app.main
```

이렇게 보이면 성공 — **`HTTP :8081`**, **`시작: 큐 ...`**:

![T3 worker](images/runbook/r-t3.png)

`시작 실패`가 나오고 바로 `$`로 돌아오면 [P9](#p9-worker가-시작-실패를-찍고-꺼짐--오류가-계속-찍힘).

### 2.4 T4: dashboard-api (장부를 읽어 화면에 전달)

**T4** 탭에 붙여 넣는다:

```bash
cd ~/iot-cloud/iot-app
source .venv/bin/activate
source local/env.local.sh
cd services/dashboard-api
uvicorn app.main:app --port 8000
```

이렇게 보이면 성공 — **`Uvicorn running on http://127.0.0.1:8000`**:

![T4 dashboard-api](images/runbook/r-t4.png)

### 2.5 T5: web (화면)

**T5** 탭에 붙여 넣는다 (이 탭만 세 줄이 다르다):

```bash
cd ~/iot-cloud/iot-app/services/web
npm run dev
```

이렇게 보이면 성공 — **`Local: http://localhost:5173/`**:

![T5 web](images/runbook/r-t5.png)

이제 **Windows의 Chrome이나 Edge**를 열고 주소창에 아래를 입력한다:

```
http://localhost:5173
```

아직 센서를 안 켰으므로 이렇게 보이면 성공:

![센서 켜기 전 화면](images/runbook/web-empty.png)

빨간 띠로 "dashboard-api에 연결할 수 없습니다"가 보이면 [P2](#p2-화면에-api-연결-실패--응답-500).

### 2.6 T6: 시뮬레이터 (가짜 센서 6개)

**T6** 탭에 붙여 넣는다:

```bash
cd ~/iot-cloud/iot-app
source .venv/bin/activate
source local/env.local.sh
cd simulator
python -m sim --publisher mqtt
```

**`MQTT 연결됨`** 과 **`시작: 센서 6개, 주기 5.0초`** 가 나오면 성공이다. 이어서 이 탭에 `list`를 **입력하고 Enter**:

```
list
```

이렇게 보이면 성공 — 센서 6개가 모두 `normal`:

![T6 시뮬레이터](images/runbook/r-t6.png)

> **T6은 명령 입력 창이다.** 3장의 시나리오 명령(`set ...`, `drop ...`)은 모두 여기에 입력한다.

### 2.7 T7: 처음부터 끝까지 이어졌는지 확인

시뮬레이터를 켜고 **10초 기다린 뒤**, **T7** 탭에 붙여 넣는다:

```bash
cd ~/iot-cloud/iot-app
source .venv/bin/activate
source local/env.local.sh
curl -s localhost:8081/healthz; echo
curl -s localhost:8000/healthz; echo
python local/sqs_tool.py stats
python local/show.py state
curl -s localhost:8081/metrics | grep -E '^sensor_worker_(messages|failures)_total'
```

이렇게 보이면 성공:

![T7 확인](images/runbook/r-t7.png)

| 줄 | 뜻 | 성공 기준 |
|---|---|---|
| `ok`, `{"status":"ok"}` | worker와 API가 살아 있다 | 그대로 나옴 |
| `iot-ingest-queue 대기 0` | 대기 줄에 밀린 값이 없다 (worker가 바로 가져감) | 0 근처 |
| `iot-ingest-dlq 대기 0` | 처리에 3번 실패한 값이 없다 | 0 |
| 센서 6줄 `ok` | 6개 센서 모두 정상, 몇 초 전에 받음 | 6줄 모두 ok |
| `processed` / `failures_total 0.0` | 처리한 수 / 실패한 수 | 실패 0 |

브라우저(30초쯤 뒤):

![모두 정상인 화면](images/runbook/web-normal.png)

| 번호 | 무엇 |
|---|---|
| ① | 한 줄 요약. 지금은 "센서 6개 모두 정상입니다" |
| ② | 랙(서버 선반) 이름. 위 줄이 랙 r01, 아래 줄이 랙 r02 |
| ③ | 측정 종류. 왼쪽부터 온도 · 습도 · 전력, 옆에 경고 · 위험 기준 |
| ④ | 이상징후 목록 (아직 없음). 맨 아래 "지금 값 표로 보기" |
| ⑤ | 센서 한 칸: 센서 이름, 지금 값, 상태(● 정상), 최근 5분 그래프. 노란 가로선이 경고 기준 |
| ⑥ | 상태별 개수 (위험 · 경고 · 지연 · 응답 없음 · 정상) |
| ⑦ | 그래프 기간 (5분 · 15분 · 60분) |

→ **완료 기준 2번, 3번 체크**

---

## 3. 기능 하나씩 확인하기 (시나리오 9개)

확인할 항목과 기대 결과는 [테스트 시나리오 문서](test-scenarios.md)에 TC-01 ~ TC-16으로 정해 두었다. 이 장에서는 두 가지 방법으로 확인한다.

| 방법 | 무엇 | 언제 |
|---|---|---|
| **눈으로 (S1 ~ S9)** | 시뮬레이터에 명령을 넣고 화면 · 알림을 직접 본다 | 처음 배울 때 |
| **자동 검증 (3.10)** | 명령 한 줄로 TC-01 ~ TC-16을 차례로 실행하고 PASS/FAIL을 찍는다 | 매번, 그리고 다음 단계(step2 ~ 4)에서도 **같은 명령**으로 |

눈으로 하는 S1 ~ S9가 어느 TC에 해당하는지:

| 이 문서 | S1 | S2 | S3 | S4 | S5 | S6 | S7 | S8 | S9 |
|---|---|---|---|---|---|---|---|---|---|
| 테스트 시나리오 | TC-06 | TC-07 · 08 | TC-09 | TC-10 | TC-04 | TC-05 | TC-12 | TC-13 | TC-14 |

(TC-01 · 02 · 03 · 15 · 16은 2.7 확인과 "화면에서 더 해 볼 것"의 API 설명서로 눈으로 볼 수 있고, 3.10 자동 검증이 모두 확인한다.)

### 3.0 확인하는 방법

1. **T6(시뮬레이터)** 에 시나리오 명령을 **입력하고 Enter**
2. 적힌 시간만큼 **기다린다** (센서는 5초마다 값을 보내고, 알림은 "3번 연속"이라 15초쯤 걸린다)
3. **T7** 에 확인 명령을 붙여 넣고, **브라우저**를 본다

T6에 명령을 넣으면 이렇게 대답한다 (오타면 "알 수 없는 ..."이라고 알려 준다):

![T6에 명령 입력하는 모습](images/runbook/sc-t6.png)

> **알림은 어디서 보나?** 실제로는 Slack · 이메일로 가지만, 연습용이라 컴퓨터 안의 "알림함"에 쌓인다.
> `python local/show.py alerts`로 꺼내 본다. **한 번 꺼낸 알림은 지워진다.**

센서 이름 6개: `temp-r01-01` `humidity-r01-01` `power-r01-01` `temp-r02-01` `humidity-r02-01` `power-r02-01`
(temp = 온도, humidity = 습도, power = 전력, r01 = 랙 1번)

알림 기준: 온도 경고 30도 · 위험 33도 / 습도 경고 30% 이하 또는 70% 이상 · 위험 20% 이하 또는 78% 이상 / 전력 경고 6kW · 위험 7kW

> T7 확인 상자는 맨 앞 세 줄이 붙어 있다. T7 탭을 새로 열었거나 다른 명령을 쳤어도 그대로 붙여 넣으면 된다.

### S1. 한 번 튄 값은 알림 없음 (spike)

**T6** 에 입력:

```
set temp-r01-01 spike
```

**12초** 기다린 뒤 **T7**:

```bash
cd ~/iot-cloud/iot-app
source .venv/bin/activate
source local/env.local.sh
python local/show.py alerts
```

이렇게 보이면 성공 — **`알림 0건`**:

![S1 결과](images/runbook/sc-s1.png)

35도가 **한 번** 들어갔지만 "3번 연속"이 아니라서 알림을 안 보냈다. spike는 한 번 보내고 저절로 정상으로 돌아간다. → **완료 기준 4번**

### S2. 계속 높으면 위험 알림, 되돌리면 복구 알림 (sustained)

**T6** 에 입력:

```
set temp-r01-01 sustained
```

**9초** 뒤 **T7**:

```bash
cd ~/iot-cloud/iot-app
source .venv/bin/activate
source local/env.local.sh
python local/show.py state
```

![S2 9초 뒤](images/runbook/sc-s2a.png)

`temp-r01-01` 줄이 **`crit  ok  2`** = 수준은 위험인데, 아직 2번째라 알림은 안 갔다.

**9초 더** 기다린 뒤 **T7**:

```bash
cd ~/iot-cloud/iot-app
source .venv/bin/activate
source local/env.local.sh
python local/show.py alerts
```

이렇게 보이면 성공 — **`[CRIT] temp-r01-01`**:

![S2 위험 알림](images/runbook/sc-s2b.png)

브라우저:

![위험 화면](images/runbook/web-crit.png)

이제 정상으로 되돌린다. **T6** 에 입력:

```
set temp-r01-01 normal
```

**7초** 뒤 **T7**:

```bash
cd ~/iot-cloud/iot-app
source .venv/bin/activate
source local/env.local.sh
python local/show.py alerts
python local/show.py anomalies
```

이렇게 보이면 성공 — **`[RESOLVED]`** 알림, 이상징후에 **`opened`(발생)** 와 **`resolved`(복구)**:

![S2 복구 알림](images/runbook/sc-s2c.png)

![복구 후 이상징후 목록](images/runbook/web-resolved.png)

→ **완료 기준 5번**

### S3. 5분 안에 또 생기면 알림 생략 (중복 방지)

**S2를 끝내고 5분이 지나기 전에** **T6** 에 입력:

```
set temp-r01-01 sustained
```

**20초** 뒤 **T7**:

```bash
cd ~/iot-cloud/iot-app
source .venv/bin/activate
source local/env.local.sh
python local/show.py alerts
python local/show.py anomalies
```

이렇게 보이면 성공 — 알림은 **`0건`**, 이상징후 맨 아래에 **`알림=생략(중복 방지)`**:

![S3 결과](images/runbook/sc-s3.png)

![알림 생략 표시](images/runbook/web-dedup.png)

같은 일이 5분 안에 반복되면 기록은 남기되 알림은 다시 안 보낸다 (알림 폭탄 방지). → **완료 기준 6번**

**T6** 에 입력 (다음을 위해 되돌리기):

```
set temp-r01-01 normal
```

### S4. 서서히 오르면 경고 → 위험 (drift)

**T6** 에 입력:

```
set temp-r02-01 drift
```

drift는 5초마다 0.5도씩 오른다. **1분쯤 뒤 경고**, **1분 30초쯤 뒤 위험**이 된다.
기다리는 동안 **S5, S6을 먼저 해도 된다** (다른 센서라 서로 영향이 없다).

**1분 40초** 뒤 **T7**:

```bash
cd ~/iot-cloud/iot-app
source .venv/bin/activate
source local/env.local.sh
python local/show.py alerts
```

이렇게 보이면 성공 — **`[WARN]`** 다음에 **`[CRIT]` ... 더 나빠져**:

![S4 결과](images/runbook/sc-s4.png)

![drift 화면](images/runbook/web-drift.png)

→ **완료 기준 7번**

**T6** 에 입력 (계속 오르므로 꼭 되돌린다):

```
set temp-r02-01 normal
```

### S5. 잘못된 메시지 거르기 (invalid)

**T6** 에 입력:

```
set power-r01-01 invalid
```

invalid는 잘못된 메시지 6종류를 5초마다 하나씩 보낸다. **35초** 뒤 **T6** 에 입력:

```
set power-r01-01 normal
```

**T7**:

```bash
cd ~/iot-cloud/iot-app
source .venv/bin/activate
source local/env.local.sh
cat out/iot-rule-errors.jsonl
curl -s localhost:8081/metrics | grep -E '^invalid_messages_total'
```

이렇게 보이면 성공 — **`JSONParseError`** 1줄, 이유별 숫자 5줄:

![S5 결과](images/runbook/sc-s5.png)

| 어디서 걸렀나 | 무엇 |
|---|---|
| 브리지 (`iot-rule-errors.jsonl`) | 아예 JSON 형식이 아닌 것 1종류 |
| worker (`invalid_messages_total`) | 형식은 맞지만 내용이 틀린 것 5종류 (값 빠짐, 단위 틀림, 숫자가 아님, 불가능한 값, 시각 형식 틀림) |

> 숫자가 2가 될 수도 있다 (타이밍에 따라 한 바퀴 더 돈 경우). 5종류가 모두 1 이상이면 성공이다.

→ **완료 기준 8번**

### S6. 중복 · 순서가 뒤바뀐 메시지 (duplicate · out_of_order)

**T6** 에 두 줄을 차례로 입력 (한 줄 입력하고 Enter, 다음 줄 입력하고 Enter):

```
set humidity-r01-01 duplicate
```
```
set power-r02-01 out_of_order
```

**20초** 뒤 **T6** 에 두 줄:

```
set humidity-r01-01 normal
```
```
set power-r02-01 normal
```

**T7**:

```bash
cd ~/iot-cloud/iot-app
source .venv/bin/activate
source local/env.local.sh
curl -s localhost:8081/metrics | grep -E '^sensor_worker_messages_total'
python local/show.py state
```

이렇게 보이면 성공 — **`duplicate`** 와 **`stale`** 이 0보다 크고, 센서 6줄 모두 `ok`:

![S6 결과](images/runbook/sc-s6.png)

같은 메시지가 두 번 오거나(duplicate) 늦게 도착해도(stale) 한 번만 반영되고, 상태가 망가지지 않는다. → **완료 기준 9번**

### S7. 한꺼번에 많이 (burst)

**T7** 에서 지금 처리 건수를 본다:

```bash
cd ~/iot-cloud/iot-app
source .venv/bin/activate
source local/env.local.sh
curl -s localhost:8081/metrics | grep 'messages_total{result="processed"'
```

**T6** 에 입력:

```
set power-r02-01 burst
```

**6초** 뒤 **T6** 에 입력:

```
set power-r02-01 normal
```

**T7**:

```bash
cd ~/iot-cloud/iot-app
source .venv/bin/activate
source local/env.local.sh
curl -s localhost:8081/metrics | grep 'messages_total{result="processed"'
python local/sqs_tool.py stats
```

이렇게 보이면 성공 — 숫자가 **50 넘게** 늘고, 대기 줄은 다시 **0**:

![S7 결과](images/runbook/sc-s7.png)

→ **완료 기준 10번**

### S8. 센서 하나가 끊김 (drop)

**T6** 에 입력:

```
drop humidity-r02-01
```

**20초** 뒤 **T7**:

```bash
cd ~/iot-cloud/iot-app
source .venv/bin/activate
source local/env.local.sh
python local/check_sensors.py
```

`humidity-r02-01 stale` 이 보이면 성공 (stale = 지연). 브라우저:

![지연 화면](images/runbook/web-stale.png)

**1분** 더 기다린 뒤 **T7** 에서 같은 상자:

```bash
cd ~/iot-cloud/iot-app
source .venv/bin/activate
source local/env.local.sh
python local/check_sensors.py
```

![S8 결과](images/runbook/sc-s8.png)

`humidity-r02-01 offline` 이 보이면 성공 (offline = 응답 없음). 브라우저:

![응답 없음 화면](images/runbook/web-offline.png)

센서가 고장 나면 값이 낮아지는 게 아니라 **값이 아예 안 온다.** 그래서 "마지막으로 받은 지 얼마나 됐나"로 판단한다: 15초 넘으면 지연, 60초 넘으면 응답 없음. → **완료 기준 11번**

**T6** 에 입력 (되돌리기):

```
resume humidity-r02-01
```

### S9. 센서 전부가 끊김 (수집 경로 장애)

**T6** 에 입력:

```
drop all
```

**1분 10초** 뒤 **T7**:

```bash
cd ~/iot-cloud/iot-app
source .venv/bin/activate
source local/env.local.sh
python local/check_sensors.py summary
```

이렇게 보이면 성공 — **`'offline': 6`**, **`'pipeline_down': True`**:

![S9 결과](images/runbook/sc-s9.png)

![수집 경로 장애 화면](images/runbook/web-pipeline.png)

센서 6개가 동시에 고장 날 가능성은 낮다. 그래서 화면이 "센서가 아니라 **중간 경로**(시뮬레이터 → Mosquitto → 브리지 → 대기 줄 → worker)를 먼저 확인하라"고 알려 준다. → **완료 기준 12번**

**T6** 에 두 줄을 차례로 입력 (모두 되돌리기):

```
resume all
```
```
set all normal
```

10초 뒤 브라우저가 다시 "센서 6개 모두 정상입니다"가 되면 눈으로 하는 확인 끝.

### 3.10 자동 검증: 시나리오 16개를 한 번에

[테스트 시나리오](test-scenarios.md)의 TC-01 ~ TC-16을 프로그램이 차례로 실행하고, 기대 결과와 같은지 **dashboard-api에 물어서** 확인한다. 자동 검증이 센서 역할을 직접 하므로 **시뮬레이터를 먼저 끈다.**

**T6(시뮬레이터)** 에 입력:

```
quit
```

`$`가 나오면 **같은 T6** 에 붙여 넣는다:

```bash
cd ~/iot-cloud/iot-app
source .venv/bin/activate
source local/env.local.sh
cd simulator
python -m sim.verify
```

약 4분 걸린다. TC-13 · TC-14에서 "약 70초 기다립니다"가 나오면 그대로 기다린다.
최근 5분 안에 알림이 있었으면 (S1 ~ S9를 방금 했다면) 처음에 "N초 기다립니다"가 나오고 그만큼 더 걸린다. 알림 중복 방지(5분) 때문이다.

이렇게 보이면 성공 — 줄마다 **`[PASS]`**, 맨 아래 **`결과: 16개 중 16개 통과`**:

![자동 검증 결과](images/runbook/sc-verify.png)

브라우저의 이상징후 목록에는 자동 검증이 일으킨 알림(TC-07 ~ TC-11)이 남는다:

![자동 검증 뒤 화면](images/runbook/web-verified.png)

`[FAIL]`이 있으면 [P15](#p15-자동-검증에-fail이-있다). → **완료 기준 16번**

끝나면 센서가 모두 멈춘 상태다. 화면을 계속 보려면 **T6** 에서 시뮬레이터를 다시 켠다:

```bash
cd ~/iot-cloud/iot-app
source .venv/bin/activate
source local/env.local.sh
cd simulator
python -m sim --publisher mqtt
```

### 화면에서 더 해 볼 것

- 그래프 하나에 **마우스를 올리면 6개 그래프가 같은 시각을 짚고**, 칸마다 그 시각의 값이 뜬다

  ![같은 시각을 짚는 6개 그래프](images/runbook/web-hover.png)

- 위쪽 **5분 · 15분 · 60분** 을 누르면 6개 그래프의 기간이 함께 바뀐다
- 오른쪽 아래 **지금 값 표로 보기** 를 누르면 표로 보인다
- 브라우저 주소창에 `http://localhost:8000/api/docs` 를 넣으면 API 설명서가 열린다 (각 줄을 눌러 `Try it out` → `Execute`로 실행해 볼 수 있다)

  ![API 설명서](images/runbook/api-docs.png)

---

## 4. 끄기와 다시 켜기

### 4.1 끄는 순서

값이 **들어오는 쪽부터** 끈다.

| 순서 | 탭 | 하는 일 | 걸리는 시간 |
|---|---|---|---|
| 1 | T6 시뮬레이터 | `quit` 입력하고 Enter | 바로 |
| 2 | T2 브리지 | `Ctrl` + `C` | 1~2초 |
| 3 | T3 worker | `Ctrl` + `C` | **최대 20초** (기다리던 중이면) |
| 4 | T4 API | `Ctrl` + `C` | 바로 |
| 5 | T5 web | `Ctrl` + `C` | 바로 |
| 6 | T1 moto | `Ctrl` + `C` | 바로 |

T6에서 `quit`:

```
quit
```

![시뮬레이터 끄기](images/runbook/stop-t6.png)

각 탭에 `$`가 다시 나오면 꺼진 것이다. 이제 창을 닫아도 된다.

> **T1 moto를 끄면 대기 줄 · 장부 · 알림이 전부 사라진다** (메모리에만 저장하는 연습용이라서). 다시 켤 때 `init_aws.py`로 다시 만든다.

Mosquitto는 켜 둬도 된다. 끄고 싶으면:

```bash
sudo service mosquitto stop
```

### 4.2 다시 켜기

[2장](#2-띄우기-할-때마다)을 **2.0부터 그대로** 다시 하면 된다. T2의 `init_aws.py`가 `새로 만듦 6개`를 다시 보여 준다.
같은 화면이 나오면 → **완료 기준 13번 체크**

### 4.3 moto(T1)만 꺼졌을 때

다른 탭은 **그대로 두고** 두 가지만 한다.

**T1** 에 붙여 넣는다:

```bash
cd ~/iot-cloud/iot-app
source .venv/bin/activate
source local/env.local.sh
moto_server -p 5000
```

**T7** 에 붙여 넣는다:

```bash
cd ~/iot-cloud/iot-app
source .venv/bin/activate
source local/env.local.sh
python local/init_aws.py
sleep 10
python local/show.py state
```

![moto 다시 켠 뒤](images/runbook/p2-fix.png)

센서 6줄이 다시 나오면 끝. 브리지 · worker · API는 **다시 켜지 않아도** 저절로 다시 붙는다.

---

## 5. 자동 테스트

코드를 고쳤을 때 망가뜨린 게 없는지 프로그램이 스스로 검사한다. 아무것도 띄워 두지 않아도 된다. 아무 탭에서 상자를 통째로 붙여 넣는다:

```bash
cd ~/iot-cloud/iot-app
source .venv/bin/activate
python -m pytest -q local/tests
cd ~/iot-cloud/iot-app/simulator && python -m pytest -q
cd ~/iot-cloud/iot-app/services/sensor-worker && python -m pytest -q
cd ~/iot-cloud/iot-app/services/dashboard-api && python -m pytest -q
cd ~/iot-cloud/iot-app
```

`8 passed`, `28 passed`, `24 passed`, `11 passed`가 나오면 성공 (합계 71개). 그림은 [1.8](#18-자동-테스트로-설치-확인)과 같다.

| 테스트 | 검사하는 것 |
|---|---|
| `local/tests` | 브리지, 대기 줄 · 장부 만들기 |
| `simulator` | 시나리오, 메시지 형식이 약속(스키마)과 맞는지, 자동 검증 목록이 TC-01 ~ 16과 맞는지 |
| `sensor-worker` | 알림 판단(3번 연속, 악화, 복구), 중복 방지, 늦은 · 중복 메시지 |
| `dashboard-api` | 끊김 판정, 그래프 기간, 오류 응답 |

---

## 6. 문제 해결

**증상**으로 찾는다. 먼저 **어느 탭에 무엇이 찍혔는지** 본다. 오류는 보통 **맨 마지막 줄**이 핵심이다.

### P1. MQTT 연결 실패 / Mosquitto가 안 켜짐

**증상:** T6에 `MQTT 연결됨` 대신 `15초 안에 localhost:1883에 연결하지 못했습니다`, 또는 T2에 `구독 시작`이 안 나옴. 1.3 시험에서 `hello`가 안 나옴.

**해결:** 아무 탭에서:

```bash
sudo service mosquitto start
service mosquitto status
```

`running`이 보이면 T2와 T6을 끄고(`Ctrl` + `C`, T6은 `quit`) 2.2, 2.6의 상자를 다시 붙여 넣는다.

### P2. 화면에 "API 연결 실패" / 응답 500

**증상:** 화면을 **새로 열었으면** 빨간 띠, **열어 둔 화면이면** 오른쪽 위에 빨간 글자.

![새로 열었을 때](images/runbook/web-moto-down-new.png)

![열어 둔 화면](images/runbook/web-moto-down-open.png)

**원인 찾기:** T4(API) 탭의 **맨 아래 줄**을 본다.

| T4 맨 아래 줄 | 원인 | 해결 |
|---|---|---|
| `EndpointConnectionError: Could not connect to the endpoint URL: "http://localhost:5000/"` | **T1 moto가 꺼짐** | [4.3](#43-motot1만-꺼졌을-때) |
| `ResourceNotFoundException` | 장부가 없음 | [P3](#p3-resourcenotfoundexception--테이블--큐가-없음) |
| T4 탭에 `$`가 보임 | **T4가 꺼짐** | 2.4 상자를 다시 붙여 넣는다 |

moto가 꺼지면 T3(worker)에도 같은 오류가 계속 찍힌다:

![moto가 꺼졌을 때 worker](images/runbook/p2-worker.png)

> moto가 꺼져 있던 동안 들어온 센서 값은 대기 줄에 못 들어가고 버려진다 (T2에 `SQS 전송 실패`, `out/iot-rule-errors.jsonl`에 기록). 진짜 AWS의 대기 줄은 꺼지지 않으므로 연습 환경에서만 생기는 일이다.

### P3. ResourceNotFoundException / 테이블 · 큐가 없음

**증상:** 오류 맨 아래 줄에 `ResourceNotFoundException`(장부 없음) 또는 `NonExistentQueue`(대기 줄 없음).

**원인 찾기:** 오류가 난 **그 탭**에서 (프로그램이 이미 꺼져 `$`가 보일 때):

```bash
echo $AWS_ENDPOINT_URL
```

| 결과 | 원인 | 해결 |
|---|---|---|
| 빈 줄만 나옴 | 그 탭에서 맨 앞 세 줄(`source local/env.local.sh`)을 빠뜨려서 **진짜 AWS**로 갔다 (거기엔 장부가 없다) | 2장의 그 탭 상자를 **처음부터 통째로** 다시 붙여 넣는다 |
| `http://localhost:5000` | moto를 다시 켰는데 `init_aws.py`를 안 했다 | [4.3](#43-motot1만-꺼졌을-때)의 T7 상자 |

### P4. ModuleNotFoundError

**증상:** `ModuleNotFoundError: No module named '...'`

**원인:** 줄 맨 앞에 `(.venv)`가 없다 (Python 작업 공간이 안 켜짐), 또는 1.6 설치를 안 했다.

**해결:** 그 탭에서 `Ctrl` + `C` 후 2장의 그 탭 상자를 처음부터 다시 붙여 넣는다. 그래도 같으면 [1.6](#16-python-작업-공간가상환경-만들고-부품-설치)의 두 번째 상자(설치)를 다시 한다.

### P5. AWS_ENDPOINT_URL이 비어 있습니다

**증상:** `init_aws.py`, `rule_bridge.py`, `show.py`, `sqs_tool.py`가 이 말을 하고 멈춤.

**원인:** 진짜 AWS를 건드리지 않으려고 스스로 멈춘 것이다. 그 탭에서 맨 앞 세 줄을 빠뜨렸다.

**해결:** 그 탭에 붙여 넣고 원래 명령을 다시 한다:

```bash
cd ~/iot-cloud/iot-app
source .venv/bin/activate
source local/env.local.sh
```

### P6. Address already in use (포트 사용 중)

**증상:** `[Errno 98] Address already in use`, 또는 T5가 `Port 5173 is in use, trying another one...` 후 5174로 뜸.

**원인:** 전에 띄운 프로그램이 다른 탭(또는 닫은 창)에 남아 있다.

**해결:** 이 시스템이 쓰는 통로를 차지한 프로그램을 모두 끈다:

```bash
fuser -k 5000/tcp 8000/tcp 8081/tcp 5173/tcp ; echo 정리 끝
```

`정리 끝`이 나오면 2장을 2.0부터 다시 한다. (`fuser: command not found`가 나오면 `sudo apt install -y psmisc` 후 다시)

### P7. 화면이 "불러오는 중"에서 안 바뀜 / 그래프가 비어 있음

아래를 **T7** 에 붙여 넣고 위에서부터 본다:

```bash
cd ~/iot-cloud/iot-app
source .venv/bin/activate
source local/env.local.sh
curl -s localhost:8000/healthz; echo
python local/show.py state
```

| 결과 | 원인 | 해결 |
|---|---|---|
| 첫 줄이 `{"status":"ok"}`가 아님 | T4(API)가 꺼짐 | 2.4 |
| 센서 줄이 없음 | 센서 값이 안 들어옴 | T6이 켜져 있는지, T2 · T3에 오류가 없는지 본다 |
| 둘 다 정상 | 화면이 옛 상태 | 브라우저에서 `Ctrl` + `F5` |

막 켰을 때 그래프가 칸 **오른쪽에만** 조금 그려지는 건 정상이다. 시간이 지나면 왼쪽으로 채워진다.

### P8. 알림이 안 옴

- **3번 연속**이 필요하다. 5초 주기라 15초 넘게 기다렸나?
- 같은 센서 · 같은 수준은 **5분 동안 다시 안 보낸다** (S3). `python local/show.py anomalies`에 `알림=생략(중복 방지)`이 있으면 정상 동작이다.
- `show.py alerts`는 **꺼내면서 지운다.** 한 번 본 알림은 다시 안 나온다.
- 빨리 보고 싶으면 센서를 1초마다 보내게 한다: T6에서 `quit` 입력 후 아래를 붙여 넣는다.

```bash
cd ~/iot-cloud/iot-app
source .venv/bin/activate
source local/env.local.sh
cd simulator
python -m sim --publisher mqtt --interval 1
```

### P9. worker가 "시작 실패"를 찍고 꺼짐 / 오류가 계속 찍힘

| T3에 보이는 것 | 원인 | 해결 |
|---|---|---|
| `시작 실패: ... NonExistentQueue ...` 후 바로 `$` | 대기 줄이 없을 때 worker를 켰다 (`init_aws.py`보다 먼저, 또는 moto를 다시 켜고 init 안 함) | T7에서 4.3의 T7 상자 → T3에서 2.3 상자 다시 |
| `EndpointConnectionError` 반복 | moto 꺼짐 | [4.3](#43-motot1만-꺼졌을-때) |
| `ResourceNotFoundException` 반복 | 장부 없음 | 4.3의 T7 상자 (worker는 그대로) |
| `처리 실패 → 지우지 않음` 반복 | 3번 실패하면 DLQ로 간다 | T7에서 `python local/sqs_tool.py stats`로 DLQ 확인, T3 오류 맨 아래 줄을 본다 |

### P10. no tests ran

테스트 파일이 없다는 뜻이다. 보통 레포를 최신으로 안 받았다:

```bash
cd ~/iot-cloud/iot-app
git pull
```

그리고 1.8 상자를 **통째로** 다시 붙여 넣는다 (테스트마다 들어가야 하는 폴더가 다르다).

### P11. git pull이 안 됨

**증상:** `Your local changes ... would be overwritten`

**원인:** 내가 고친 파일이 있다. 고친 내용을 잠시 치워 두고 받는다:

```bash
cd ~/iot-cloud/iot-app
git stash
git pull
```

치운 내용을 다시 꺼내려면 `git stash pop`.

### P12. npm: command not found / node 버전 오류

Ubuntu 창을 닫았다 다시 연 뒤:

```bash
nvm install 22
nvm use 22
node --version
```

`v22`가 나오면 2.5 상자를 다시 붙여 넣는다. `nvm: command not found`면 1.4를 다시 한다.

### P13. 시뮬레이터에 명령을 넣어도 반응이 없음

- 명령은 **T6** 에 넣는다 (T7 아님).
- 글자가 지나가는 중이어도 그냥 입력하고 Enter.
- 오타면 `알 수 없는 명령` / `알 수 없는 시나리오`가 나온다. `help`를 입력하면 목록이 나온다.
- T6에 `$`가 보이면 시뮬레이터가 꺼진 것이다. 2.6 상자를 다시 붙여 넣는다.

### P14. WSL 버전이 1이다

`wsl -l -v`의 VERSION이 1이면, PowerShell(관리자)에 붙여 넣는다:

```powershell
wsl --set-default-version 2
wsl --install -d Ubuntu-24.04
```

새로 생긴 **Ubuntu-24.04** 를 시작 메뉴에서 열어 사용자 이름 · 비밀번호를 정하고, 1.1부터 이 Ubuntu에서 한다. (예전 Ubuntu는 그대로 남는다)

`wsl` 명령 자체가 없거나 "가상화를 사용하도록 설정"하라는 말이 나오면, Windows 업데이트를 모두 한 뒤 다시 한다.

### P15. 자동 검증에 FAIL이 있다

| 보이는 것 | 원인 | 해결 |
|---|---|---|
| 처음에 `dashboard-api(...)에 연결하지 못했습니다` | T4가 꺼짐 | 2.4 상자 |
| 처음에 `MQTT 연결 실패` | Mosquitto가 꺼짐 | [P1](#p1-mqtt-연결-실패--mosquitto가-안-켜짐) |
| 여러 TC가 FAIL, `연결 정상인 센서 0/6개` 등 | 브리지(T2) 또는 worker(T3)가 꺼짐 | T2 · T3 확인 후 다시 |
| 결과가 들쑥날쑥, 값이 기대와 조금씩 다름 | **시뮬레이터가 켜져 있음** (둘이 같은 이름으로 연결해서 서로 끊음) | T6에서 `quit`, 다른 탭에도 시뮬레이터가 없는지 확인 후 다시 |
| TC-07 · 08 · 10 · 11만 FAIL | 알림 쪽 문제 | T3에 오류가 있는지 확인. 없으면 5분 기다렸다 다시 |

FAIL 줄 바로 아래 줄에 **실제로 나온 값과 기대한 값**이 적혀 있다. 그 줄을 보고 위 표에서 찾는다.


---

## 7. 용어 풀이

| 용어 | 쉬운 말 |
|---|---|
| 터미널 | 글자로 컴퓨터에 명령하는 검은 창 |
| WSL 2 | Windows 안에서 진짜 Linux(Ubuntu)를 돌리는 기능 |
| 빌드 | 소스 코드를 실행 · 배포할 수 있는 결과물로 바꾸는 일 (화면: `npm run build` → `dist/`) |
| 자동 검증 · TC | 정해 둔 확인 항목(TC = Test Case)을 프로그램이 차례로 실행해 PASS/FAIL을 알려 주는 것 (`python -m sim.verify`) |
| 명령 | 터미널에 붙여 넣는 한 줄. Enter를 누르면 실행된다 |
| `~` | 내 홈 폴더 (`/home/내이름`) |
| `cd` | 폴더 이동 (`cd ~/iot-cloud/iot-app` = 프로젝트 폴더로 가기) |
| 레포 (repository) | 프로젝트 파일 묶음. GitHub에 올라가 있다 |
| 가상환경 (`.venv`) | 이 프로젝트 전용 Python 작업 공간. 켜지면 줄 앞에 `(.venv)` |
| 패키지 | 프로그램이 쓰는 부품. `pip`(Python), `npm`(화면)으로 설치 |
| 포트 | 프로그램끼리 통하는 통로 번호 (5000, 8000 등) |
| localhost | "이 컴퓨터 자신" |
| 센서 · 시뮬레이터 | 온도 등을 재는 장치 · 그걸 흉내 내는 프로그램 |
| MQTT · Mosquitto | 센서가 값을 보내는 방식 · 그 값을 받는 창구 프로그램 (AWS의 IoT Core 역할) |
| 브리지 (IoT Rule) | 받은 값에 받은 시각을 붙여 대기 줄로 넘기는 프로그램 |
| 큐 (SQS) | 처리할 값이 기다리는 대기 줄. DLQ는 3번 실패한 값을 따로 모아 두는 줄 |
| worker | 대기 줄에서 값을 꺼내 확인 · 기록 · 알림하는 프로그램 |
| 테이블 (DynamoDB) | 기록 장부 |
| 알림 (SNS) | 위험 · 복구를 알리는 통로. 실제로는 Slack · 이메일 |
| API | 화면이 데이터를 달라고 부르는 창구 |
| moto | 가짜 AWS. 위 대기 줄 · 장부 · 알림을 내 컴퓨터에서 흉내 냄 |
| 시나리오 | 센서가 어떤 식으로 값을 보낼지 정한 연습 상황 (normal, spike, ...) |
| 임계치 | 경고 · 위험을 가르는 기준 값 (온도 30도, 33도 등) |
| 로그 | 프로그램이 터미널에 찍는 기록 |
| 환경 변수 | 프로그램에게 주는 설정 값. `source local/env.local.sh`가 한꺼번에 넣어 준다 |

---

## 8. 한눈에 보기 (부록)

### 8.1 탭별 명령

| 탭 | 맨 앞 세 줄 다음에 오는 명령 | 성공 표시 |
|---|---|---|
| T1 | `moto_server -p 5000` | `Running on http://127.0.0.1:5000` |
| T2 | `python local/init_aws.py` → `python local/rule_bridge.py` | `구독 시작` |
| T3 | `cd services/sensor-worker` → `python -m app.main` | `시작: 큐 ...` |
| T4 | `cd services/dashboard-api` → `uvicorn app.main:app --port 8000` | `Uvicorn running on ...:8000` |
| T5 | (세 줄 대신) `cd ~/iot-cloud/iot-app/services/web` → `npm run dev` | `Local: http://localhost:5173/` |
| T6 | `cd simulator` → `python -m sim --publisher mqtt` | `시작: 센서 6개, 주기 5.0초` |
| T7 | 확인 명령 | |

맨 앞 세 줄 (T5 제외):

```bash
cd ~/iot-cloud/iot-app
source .venv/bin/activate
source local/env.local.sh
```

### 8.2 확인 명령 (T7, 맨 앞 세 줄 다음에)

| 명령 | 보여 주는 것 |
|---|---|
| `python local/show.py state` | 센서별 지금 값 · 수준 · 알림 · 연속 횟수 · 마지막 수신 |
| `python local/show.py alerts` | 보낸 알림 (꺼내면서 지움) |
| `python local/show.py anomalies` | 오늘 이상징후 (UTC 날짜 기준) |
| `python local/show.py thresholds` | 알림 기준 |
| `python local/check_sensors.py` | 센서별 연결 상태 (online · stale · offline) |
| `python local/check_sensors.py summary` | 요약 (전체 끊김이면 `pipeline_down: True`) |
| `python local/sqs_tool.py stats` | 대기 줄 · DLQ 건수 |
| `cd simulator` → `python -m sim.verify` | 시나리오 TC-01 ~ 16 자동 검증 (시뮬레이터를 끄고, T6에서) |
| `cat out/iot-rule-errors.jsonl` | 브리지에서 걸러진 메시지 |
| `curl -s localhost:8081/metrics \| grep _total` | worker가 센 숫자들 |

### 8.3 시뮬레이터 명령 (T6)

| 입력 | 뜻 |
|---|---|
| `set 센서이름 시나리오` | 그 센서를 그 시나리오로 (센서이름 자리에 `all`이면 전부) |
| `drop 센서이름` / `resume 센서이름` | 그 센서 끊기 / 다시 보내기 (`all` 가능) |
| `list` | 센서별 지금 시나리오 |
| `scenarios` | 시나리오 목록 |
| `help` | 도움말 |
| `quit` | 끄기 |

| 시나리오 | 동작 |
|---|---|
| `normal` | 정상 범위 |
| `spike` | 한 번만 높게, 저절로 normal |
| `sustained` | 계속 높게 (온도 35, 습도 80, 전력 7.5) |
| `drift` | 5초마다 조금씩 오름 |
| `invalid` | 잘못된 메시지 6종류를 돌아가며 |
| `duplicate` | 같은 메시지 두 번씩 |
| `out_of_order` | 두 개씩 순서 뒤집기 |
| `burst` | 5초마다 50개씩 |

### 8.4 주소

| 주소 | 무엇 |
|---|---|
| http://localhost:5173 | 대시보드 화면 |
| http://localhost:8000/api/docs | API 설명서 |
| http://localhost:8081/metrics | worker 숫자 |

### 8.5 더 알고 싶으면

- 구성 · 실행 조건 · 저장 위치 · 설정 항목: [workload-analysis.md](workload-analysis.md)
- 확인 항목과 기대 결과 (모든 단계 공통): [test-scenarios.md](test-scenarios.md)
- 기능별 규칙: [functional-spec.md](functional-spec.md)
- 왜 이렇게 만들었는지, 검증 결과: [step1-report.md](step1-report.md)
- 각 프로그램 설명: `simulator/README.md`, `local/README.md`, `services/*/README.md`
