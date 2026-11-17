# step2.1 따라 하기: 이미지 3개를 root가 아닌 사용자로 실행하기

step2에서 만든 이미지 중 **우리가 만든 서비스 3개**(sensor-worker, dashboard-api, web)를 root(관리자)가 아닌 일반 사용자로 실행하도록 바꾼다.
하는 일과 화면은 step2와 똑같고, **3개 컨테이너가 누구 권한으로 도는지만** 바뀐다.

| 컨테이너 | 로컬 이미지 이름 (step2 → step2.1) | Docker Hub에 올린 이름 (step2 → step2.1) |
|---|---|---|
| sensor-worker | `iot-sensor-worker:step2` → `iot-sensor-worker:step2.1` | `goungbast251/iot-sensor-worker:step2` → `goungbast251/iot-sensor-worker:step2.1` |
| dashboard-api | `iot-dashboard-api:step2` → `iot-dashboard-api:step2.1` | `goungbast251/iot-dashboard-api:step2` → `goungbast251/iot-dashboard-api:step2.1` |
| web | `iot-web:step2` → `iot-web:step2.1` | `goungbast251/iot-web:step2` → `goungbast251/iot-web:step2.1` |

나머지 컨테이너(bridge · tools · mosquitto · dynamodb · elasticmq · moto, 시뮬레이터)는 **step2 이미지를 그대로** 쓴다. step2.1 ~ 2.3은 위 3개만 대상으로 한다 (11/17 결정).

- 회색 상자 안의 명령을 **복사해서 붙여 넣고 Enter**만 누르면 된다. 고쳐 쓸 곳은 없다.
- 상자마다 **"이렇게 보이면 성공"** 그림이 있다. 내 화면과 같으면 다음으로 넘어간다.
- 다르면 그 자리에서 멈추고 [9장 문제 해결](#9-문제-해결)에서 같은 증상을 찾는다.

> 그림 속 화면은 2026-11-17에 이 문서의 명령을 그대로 실행해 찍은 **실제 화면**이다.
> 컨테이너 ID, 시각, 크기는 내 화면과 다를 수 있다. **모양과 굵은 글자**가 같으면 성공이다.
> 노란 글자(`← ...`)와 노란 테두리는 설명을 위해 덧붙인 것이다.
> [step2 안내서](step2-runbook.md)를 끝까지 해 봤다고 생각하고 쓴 문서다 (WSL 2 Ubuntu, Docker Engine, 레포 위치 `~/iot-cloud/iot-app`). 터미널은 2개(T1 · T2)를 쓴다.

---

## 목차

- [0. 왜 하나](#0-왜-하나)
- [1. 무엇이 바뀌나](#1-무엇이-바뀌나)
- [2. step2 코드 꺼내기](#2-step2-코드-꺼내기)
- [3. step2 이미지 확인](#3-step2-이미지-확인)
- [4. Dockerfile 3개 바꾸기](#4-dockerfile-3개-바꾸기)
- [5. 이미지 3개 만들기](#5-이미지-3개-만들기)
- [6. 적용 전: step2로 띄우고 실행 사용자 보기](#6-적용-전-step2로-띄우고-실행-사용자-보기)
- [7. 적용 후: 3개를 step2.1로 바꿔 띄우기](#7-적용-후-3개를-step21로-바꿔-띄우기)
  - [7.1 바꿔 띄우기](#71-바꿔-띄우기)
  - [7.2 실행 사용자 확인](#72-실행-사용자-확인)
  - [7.3 root가 아니면 무엇이 막히나](#73-root가-아니면-무엇이-막히나)
  - [7.4 화면 확인](#74-화면-확인)
  - [7.5 자동 검증 (시나리오 16개)](#75-자동-검증-시나리오-16개)
- [8. (선택) Docker Hub에 올리기](#8-선택-docker-hub에-올리기)
- [9. 문제 해결](#9-문제-해결)
- [10. 끄기 · 정리](#10-끄기--정리)
- [11. 결과 정리](#11-결과-정리)

---

## 0. 왜 하나

컨테이너 안의 프로그램은 따로 정하지 않으면 **root(관리자, UID 0)** 로 돈다. step2 이미지가 모두 그랬다.

| | root로 실행 (step2) | 일반 사용자로 실행 (step2.1) |
|---|---|---|
| 프로그램이 뚫리면 | 컨테이너 안 모든 파일을 고치고, 부품을 바꿔 끼울 수 있다 | 고칠 수 있는 파일이 없다 (읽기 · 실행만) |
| Kubernetes (step3 · 4) | `runAsNonRoot: true` 정책이 있으면 **실행 거부** | 통과 |
| 1024 아래 포트(80 등) | 열 수 있다 | 열 수 없다 → web은 8080 사용 |

비유: 가게 직원에게 **마스터키**(root) 대신 **출입증**(일반 사용자)만 준다. 출입증을 잃어버려도 금고는 열리지 않는다.

이 3개를 고르는 이유: 실제 서비스로 Kubernetes(step3 · 4)에 올라가는 것이 이 3개다. bridge · tools · 시뮬레이터는 로컬에서 AWS 대신 쓰는 도구라 step3부터는 쓰지 않는다.

---

## 1. 무엇이 바뀌나

Dockerfile 3개만 바뀐다. 앱 코드, 다른 이미지, 설정 파일(`docker/env.docker`)은 그대로다.

![step2.1에서 Dockerfile 3개가 바뀐 곳 한눈에 보기](images/runbook21/b-diff-summary.png)

파일별로 step2(왼쪽)와 step2.1(오른쪽)을 나란히 놓은 그림은 [4장](#4-dockerfile-3개-바꾸기)에 있다.

**sensor-worker · dashboard-api** (Python): Dockerfile 끝부분에 두 줄이 늘었다.

```dockerfile
# 전용 사용자 app(UID 10001)을 만든다
RUN useradd --uid 10001 --user-group --create-home --shell /usr/sbin/nologin app
# 이 줄 아래와 컨테이너 실행은 모두 UID 10001로
USER 10001
```

**web** (Node): node 이미지에 처음부터 있는 사용자 `node`(UID 1000)를 쓰고, 포트를 80 → 8080으로 바꾼다.

```dockerfile
EXPOSE 8080                                            # 80 → 8080 (비루트는 80을 못 연다)
HEALTHCHECK ... fetch('http://localhost:8080/')        # 상태 확인 주소도 8080
RUN mkdir -p /app/node_modules/.vite-temp && chown 1000:1000 /app/node_modules/.vite-temp
USER 1000
CMD ["npx", "vite", "preview", "--host", "0.0.0.0", "--port", "8080", "--strictPort"]
```

| 결정 | 이유 |
|---|---|
| `USER 10001`처럼 **숫자**로 적는다 | Kubernetes는 이미지 안의 사용자 목록을 읽지 않는다. 이름(`app`)으로 적으면 root인지 아닌지 판단하지 못해 `runAsNonRoot`에서 거부한다 |
| UID 10001 | 바탕 이미지에 이미 있는 사용자(0 ~ 999, node의 1000)와 겹치지 않게 큰 수 |
| 앱 파일은 **root 소유 그대로** | `COPY` · `pip install` · `npm ci`는 root로 했으므로 실행 사용자는 읽고 실행만, 고치지는 못한다 |
| web만 폴더 하나를 node 사용자 것으로 | `vite preview`는 시작할 때 설정 파일을 변환해 `node_modules/.vite-temp`에 임시로 쓴다. 이 폴더가 root 것이면 **`EACCES: permission denied`로 꺼진다** ([P1](#p1-web이-꺼짐-eacces-permission-denied)) |
| web 포트 80 → 8080 | 1024 아래 포트는 root만 열 수 있다. 내 컴퓨터 쪽은 step2와 같은 8080이라 **브라우저 주소는 그대로** `localhost:8080` |
| 사용자 만들기는 **설치 뒤**에 둔다 | step2.1은 "누구로 실행하나"만 바꾼다. 명령 순서 · 캐시는 step2.2에서 |

| 컨테이너 | step2 | step2.1 |
|---|---|---|
| sensor-worker | root(0) | **app(10001)** |
| dashboard-api | root(0) | **app(10001)** |
| web | root(0), 컨테이너 포트 80 | **node(1000)**, 컨테이너 포트 8080 |
| bridge · tools · mosquitto · dynamodb · elasticmq · moto · 시뮬레이터 | 그대로 | 그대로 |

---

## 2. step2 코드 꺼내기

main 브랜치는 이후 단계(step2.2 등)로 계속 바뀐다. 그래서 **step2 시점 코드**(커밋 `87293bb`)를 옆 폴더 `~/iot-cloud/iot-app-step2.1`에 꺼내 그 위에서 작업한다. 원래 폴더 `iot-app`은 건드리지 않는다.

**T1**에서:

```bash
cd ~/iot-cloud/iot-app
git switch main
git pull
git worktree add ../iot-app-step2.1 87293bb
cd ../iot-app-step2.1
git log --oneline -1
```

**이렇게 보이면 성공**: 마지막 줄이 `87293bb docs: 문서 전체 점검 ...`.

> `git worktree add` = 같은 레포의 다른 시점을 **다른 폴더에** 꺼내는 명령. 두 폴더는 기록을 같이 쓰지만 파일은 따로다.

`fatal: '../iot-app-step2.1' already exists`가 나오면 [P5](#p5-fatal-iot-app-step21-already-exists).

---

## 3. step2 이미지 확인

step2.1은 나머지 컨테이너에 **step2 이미지를 그대로** 쓴다. step2 이미지 5개가 내 컴퓨터에 있는지 본다.

```bash
docker images --format '{{.Repository}}:{{.Tag}}' | grep ':step2$' | sort
```

**이렇게 보이면 성공** (5줄):

```
iot-dashboard-api:step2
iot-local:step2
iot-sensor-worker:step2
iot-simulator:step2
iot-web:step2
```

5줄이 아니면 **지금 이 폴더에서**(아직 Dockerfile을 바꾸기 전이다) step2 이미지를 만든다. 5 ~ 10분 걸린다:

```bash
bash docker/build.sh
```

> 반드시 4장보다 **먼저** 해야 한다. 4장에서 Dockerfile을 바꾼 뒤에 `build.sh`를 하면 바뀐 Dockerfile이 `:step2` 이름으로 만들어져 비교가 틀어진다.

---

## 4. Dockerfile 3개 바꾸기

step2.1용 Dockerfile 3개는 레포 커밋 `93506dc`에 들어 있다. 그 3개 파일만 가져온다.

```bash
git checkout 93506dc -- services/sensor-worker/Dockerfile services/dashboard-api/Dockerfile services/web/Dockerfile
git status --short
```

**이렇게 보이면 성공**: 3줄 모두 `M`(바뀜)이고, 다른 파일은 없다.

![step2 코드 꺼내고 Dockerfile 3개 바꾸기](images/runbook21/b-setup.png)

바뀐 내용을 눈으로 확인한다 (`q`를 누르면 나온다):

```bash
git diff --staged
```

`+`(늘어난 줄)에 `useradd --uid 10001`, `USER 10001`(2개 파일), `USER 1000` · `8080` · `.vite-temp`(web)가 보이면 된다. 1장의 표와 같은 내용이다.

아래 그림은 같은 차이를 파일별로 나란히 놓은 것이다. 왼쪽이 step2, 오른쪽이 step2.1이다. 빨간 줄은 지운 줄, 초록 줄은 늘어나거나 바뀐 줄이다. 빨간 동그라미 번호는 그림 아래 설명과 짝이다.

**sensor-worker**: 사용자 만들기 + `USER 10001` 두 줄이 늘었다 (나머지는 주석).

![sensor-worker Dockerfile 변경](images/runbook21/b-diff-sensor-worker.png)

**dashboard-api**: sensor-worker와 같은 두 줄이다.

![dashboard-api Dockerfile 변경](images/runbook21/b-diff-dashboard-api.png)

**web**: 사용자는 node 이미지에 원래 있는 `node`(1000)를 쓰고, 포트가 80 → 8080으로 바뀌어 `EXPOSE` · HEALTHCHECK · `CMD` 세 곳이 함께 바뀌었다. `.vite-temp` 폴더 한 줄이 늘었다.

![web Dockerfile 변경](images/runbook21/b-diff-web.png)

---

## 5. 이미지 3개 만들기

```bash
docker build -f services/sensor-worker/Dockerfile -t iot-sensor-worker:step2.1 .
docker build -f services/dashboard-api/Dockerfile -t iot-dashboard-api:step2.1 .
docker build -f services/web/Dockerfile           -t iot-web:step2.1 .
docker images --format '{{.Repository}}:{{.Tag}}  {{.Size}}' | grep -E "iot-(sensor-worker|dashboard-api|web)" | sort
```

처음이면 3 ~ 6분 걸린다. 맨 끝 줄 끝에 `.`(점)이 있어야 한다 (레포 전체를 재료로 쓴다는 뜻).

**이렇게 보이면 성공**: `:step2`와 `:step2.1`이 3개씩, 크기는 거의 같다.

![step2.1 이미지 3개](images/runbook21/b-build.png)

크기가 그대로인 이유: 사용자를 만드는 층(약 70KB)과 폴더 층만 늘었다. 크기 줄이기는 step2.3에서 한다.

---

## 6. 적용 전: step2로 띄우고 실행 사용자 보기

먼저 **step2 그대로** 9개를 띄운다 (step2 안내서와 같은 스크립트).

```bash
bash docker/down.sh
bash docker/up.sh
sleep 40
```

`down.sh`는 혹시 켜져 있는 것을 먼저 지운다 (`모두 지움`이 나오면 된다). `up.sh`가 끝나면 컨테이너 9개 표가 나온다.

이제 3개 컨테이너가 **누구로 도는지** 본다. 아래 상자를 통째로 복사해 붙여 넣는다 (7.2에서도 똑같이 쓴다):

```bash
for c in sensor-worker dashboard-api web; do
  printf '%-14s %-26s USER=%-7s exec=%-12s PID1=%s\n' "$c" "$(docker inspect -f '{{.Config.Image}}' $c)" "[$(docker inspect -f '{{.Config.User}}' $c)]" "$(docker exec $c id -un)($(docker exec $c id -u))" "$(docker exec $c awk '/^Uid:/{print $2}' /proc/1/status)"
done
```

| 열 | 뜻 | 어떻게 알아내나 |
|---|---|---|
| `USER=[...]` | 이미지에 적힌 `USER`. 비어 있으면 root | `docker inspect` (이미지 설정) |
| `exec=` | `docker exec`로 들어갔을 때의 사용자 | 컨테이너 안에서 `id` |
| `PID1=` | 컨테이너의 주 프로그램이 **실제로** 도는 사용자 번호 | 컨테이너 안 `/proc/1/status` |

**이렇게 보이면 성공** (적용 전이라 3개 모두 root):

![적용 전: 3개 모두 root(0)](images/runbook21/b-before.png)

root라서 앱 폴더에 파일을 만들 수 **있다**는 것도 확인해 둔다:

```bash
docker exec web touch /app/test.txt && echo "web: /app 쓰기 됨 (root)"
docker exec web rm /app/test.txt
```

`web: /app 쓰기 됨 (root)`이 나오면 된다.

---

## 7. 적용 후: 3개를 step2.1로 바꿔 띄우기

### 7.1 바꿔 띄우기

나머지 6개(mosquitto · dynamodb · elasticmq · moto · tools · bridge)는 **그대로 두고**, 3개만 지우고 `:step2.1`로 다시 띄운다.

```bash
docker rm -f sensor-worker dashboard-api web
docker run -d --name sensor-worker --network iot-net --env-file docker/env.docker -p 8081:8081 iot-sensor-worker:step2.1
docker run -d --name dashboard-api --network iot-net --env-file docker/env.docker -p 8000:8000 iot-dashboard-api:step2.1
docker run -d --name web           --network iot-net -p 8080:8080 iot-web:step2.1
sleep 40
docker ps --format 'table {{.Names}}\t{{.Image}}\t{{.Status}}\t{{.Ports}}'
```

step2와 달라진 곳은 **이미지 태그 `:step2.1`** 과 **web의 `-p 8080:8080`**(step2는 `8080:80`) 두 가지뿐이다.

**이렇게 보이면 성공**: 3개가 `:step2.1`이고 `(healthy)`, web 포트가 **`8080->8080`**, 나머지 6개는 `:step2`나 공개 이미지 그대로.

![3개를 step2.1로 바꾼 뒤](images/runbook21/b-ps.png)

`(health: starting)`이면 10초 뒤 마지막 줄만 다시 실행한다. web이 목록에 없거나 `(unhealthy)`면 [P1](#p1-web이-꺼짐-eacces-permission-denied).

### 7.2 실행 사용자 확인

6장의 확인 명령을 **똑같이** 다시 붙여 넣는다:

```bash
for c in sensor-worker dashboard-api web; do
  printf '%-14s %-26s USER=%-7s exec=%-12s PID1=%s\n' "$c" "$(docker inspect -f '{{.Config.Image}}' $c)" "[$(docker inspect -f '{{.Config.User}}' $c)]" "$(docker exec $c id -un)($(docker exec $c id -u))" "$(docker exec $c awk '/^Uid:/{print $2}' /proc/1/status)"
done
```

**이렇게 보이면 성공**: `root(0)`가 없다. sensor-worker · dashboard-api는 `app(10001)`, web은 `node(1000)`. 세 열(USER · exec · PID1)의 숫자가 모두 같다.

![적용 후: 10001 / 1000](images/runbook21/b-after.png)

### 7.3 root가 아니면 무엇이 막히나

6장에서는 됐던 "앱 폴더에 파일 만들기"를 3개 모두에서 해 본다:

```bash
docker exec sensor-worker touch /app/test.txt
docker exec dashboard-api touch /app/test.txt
docker exec web touch /app/test.txt
```

**이렇게 보이면 성공**: 3개 모두 `Permission denied` (권한 없음). 프로그램이 뚫려도 앱 파일을 고칠 수 없다는 뜻이다.

![/app 쓰기가 막힘](images/runbook21/b-deny.png)

### 7.4 화면 확인

**T2**에서 시뮬레이터를 띄운다 (시뮬레이터는 step2 이미지 그대로):

```bash
cd ~/iot-cloud/iot-app-step2.1
docker run -it --rm --name simulator --network iot-net --env-file docker/env.docker iot-simulator:step2
```

30초쯤 뒤 **Windows의 Chrome이나 Edge**에서 연다 (주소는 step2와 같다):

```
http://localhost:8080
```

**이렇게 보이면 성공**: "센서 6개 모두 정상입니다", 그래프 6개가 움직인다. 화면의 숫자 · 이상징후 목록은 시각에 따라 다르다.

![step2.1 대시보드](images/runbook21/b-web.png)

확인했으면 **T2**에서 `quit` 입력 후 Enter로 시뮬레이터를 끈다.

### 7.5 자동 검증 (시나리오 16개)

시뮬레이터가 꺼진 상태에서 **T1**:

```bash
docker run --rm --name verify --network iot-net --env-file docker/env.docker iot-simulator:step2 python -m sim.verify
```

3분 20초쯤 걸린다. **이렇게 보이면 성공**: 마지막 줄 `결과: 16개 중 16개 통과`.

![자동 검증 16/16](images/runbook21/b-verify.png)

step2와 같은 시나리오(TC-01 ~ 16)가 그대로 통과한다 = 실행 사용자를 바꿔도 기능은 같다.

---

## 8. (선택) Docker Hub에 올리기

step2 안내서 7장에서 `docker login`을 해 둔 상태라면, 3개를 `goungbast251/...:step2.1`로 올릴 수 있다. WSL 2(x86_64)에서 만든 이미지는 이미 **linux/amd64**라 그대로 올리면 된다.

```bash
for s in sensor-worker dashboard-api web; do
  docker tag iot-$s:step2.1 goungbast251/iot-$s:step2.1
  docker push goungbast251/iot-$s:step2.1
done
docker image inspect --format '{{.RepoTags}} {{.Os}}/{{.Architecture}}' iot-sensor-worker:step2.1 iot-dashboard-api:step2.1 iot-web:step2.1
```

**이렇게 보이면 성공**: `push` 마다 맨 끝에 `step2.1: digest: sha256:... size: ...`, 마지막 3줄이 모두 `linux/amd64`.
처음 올릴 때는 바탕 이미지 층까지 올라가 이미지마다 몇 분 걸리고, step2를 이미 올렸다면 같은 층은 `Layer already exists`로 건너뛴다.

올라간 것 확인: 브라우저에서 `https://hub.docker.com/r/goungbast251/iot-web/tags` → `step2`와 `step2.1`이 둘 다 보이면 된다.

> 이 장은 작업 환경에서 연습용 레지스트리(`localhost:5001`)로 같은 순서를 확인했다. Docker Hub 업로드는 본인 계정으로 직접 한다.

---

## 9. 문제 해결

#### P1. web이 꺼짐: `EACCES: permission denied`

```bash
docker logs web 2>&1 | grep -i eacces
```

`/app/node_modules/.vite-temp/...`가 보이면 Vite 미리보기가 시작할 때 쓰는 폴더를 node 사용자가 못 쓰는 것이다. Dockerfile에 아래 줄이 `USER 1000` **위에** 있는지 확인한다.

```bash
grep -n "vite-temp\|USER" services/web/Dockerfile
```

```
RUN mkdir -p /app/node_modules/.vite-temp && chown 1000:1000 /app/node_modules/.vite-temp
USER 1000
```

없으면 4장 `git checkout 93506dc -- ...`을 다시 하고 5장의 web 빌드 → 7.1을 다시 한다.

#### P2. 화면이 안 열림 (사이트에 연결할 수 없음)

```bash
docker ps --format '{{.Names}} {{.Image}} {{.Ports}}' | grep web
```

- `iot-web:step2.1 0.0.0.0:8080->80/tcp` → step2.1 web을 `-p 8080:80`으로 띄웠다. step2.1 web은 컨테이너 안에서 **8080**을 연다. `docker rm -f web` 후 7.1의 web 줄(`-p 8080:8080`)을 다시 실행.
- `iot-web:step2 ...` → 아직 step2 web이다. 7.1을 처음부터.

#### P3. `Conflict. The container name "/web" is already in use`

7.1의 첫 줄(`docker rm -f ...`)을 빠뜨렸다. 7.1 상자를 처음부터 다시 붙여 넣는다.

#### P4. 확인 결과에 아직 `root(0)`가 나옴

이미지 열이 `:step2`면 바꿔 띄우기 전이다 → 7.1. 이미지 열이 `:step2.1`인데 root면, 4장 전에 이미지를 만든 것이다 → 4장 `git status --short`에서 `M` 3줄을 확인하고 5장부터 다시.

#### P5. `fatal: '../iot-app-step2.1' already exists`

전에 꺼내 둔 폴더가 있다. 그 폴더를 그대로 쓰려면:

```bash
cd ~/iot-cloud/iot-app-step2.1
git log --oneline -1
```

`87293bb`면 3장으로 넘어간다. 아니면 지우고 2장을 다시 한다:

```bash
cd ~/iot-cloud/iot-app
git worktree remove --force ../iot-app-step2.1
```

#### P6. `fatal: invalid reference: 87293bb` / `93506dc`

레포가 오래된 상태다. `cd ~/iot-cloud/iot-app && git pull` 후 2장부터.

#### P7. sensor-worker가 `(unhealthy)`

```bash
docker logs sensor-worker 2>&1 | tail -5
```

`Permission denied`가 보이면 알려 달라 (작업 환경 확인에서는 나오지 않았다). 그 밖의 오류(큐 없음 등)는 step2 안내서 문제 해결과 같다: `bash docker/down.sh` → 6장 → 7.1.

#### P8. 5장 빌드 중 `pip install ... did not complete successfully: exit code: 2`

```bash
docker build --progress=plain -f services/sensor-worker/Dockerfile -t iot-sensor-worker:step2.1 . 2>&1 | tail -5
```

(실패한 이미지 이름으로 바꿔 실행) 마지막 줄에 `ReadTimeoutError: HTTPSConnectionPool(host='files.pythonhosted.org', port=443): Read timed out.`가 보이면 부품을 내려받다가 **인터넷 응답이 늦어 끊긴 것**이다. Dockerfile 문제가 아니다.

1. 같은 `docker build` 명령을 **그대로 한 번 더** 실행한다 (대부분 이걸로 된다).
2. 두세 번 연속 같으면 빌드할 때 내 컴퓨터 네트워크를 그대로 쓴다: `docker build --network host -f ...` (나머지는 같음).
3. 그래도 같으면 인터넷 자체를 확인한다: `curl -sI https://files.pythonhosted.org | head -1` → `HTTP/2 200`이 아니면 Wi-Fi · VPN을 확인한다.

> step2 이미지가 이미 있는데 왜 다시 내려받나? `COPY services/sensor-worker/ /app/`가 **Dockerfile이 들어 있는 폴더 전체**를 복사하기 때문이다. step2.1에서 Dockerfile(주석 포함)이 바뀌었으니 이 COPY 층이 달라지고, 그 아래 `pip install`도 처음부터 다시 한다. 이것을 고치는 것이 step2.2(명령 순서 · 빌드 캐시)다.

---

## 10. 끄기 · 정리

**T1**:

```bash
cd ~/iot-cloud/iot-app-step2.1
bash docker/down.sh
```

`모두 지움`이 나오면 성공. 이미지(`:step2`, `:step2.1`)는 지워지지 않는다 (다음 단계 비교용).

다음에 다시 띄울 때는 6장(`up.sh`) → 7.1만 하면 된다.

꺼낸 폴더가 더 필요 없으면 (이미지는 남는다):

```bash
cd ~/iot-cloud/iot-app
git worktree remove --force ../iot-app-step2.1
```

---

## 11. 결과 정리

2026-11-17 작업 환경에서 이 문서대로 실행한 결과.

| 컨테이너 | 적용 전 (`:step2`) USER / exec / PID1 | 적용 후 (`:step2.1`) USER / exec / PID1 |
|---|---|---|
| sensor-worker | (비어 있음) / root(0) / 0 | **10001 / app(10001) / 10001** |
| dashboard-api | (비어 있음) / root(0) / 0 | **10001 / app(10001) / 10001** |
| web | (비어 있음) / root(0) / 0 | **1000 / node(1000) / 1000** |

| 확인 | 결과 |
|---|---|
| `/app`에 파일 만들기 | 적용 전 됨 → 적용 후 3개 모두 `Permission denied` |
| 상태 | 3개 모두 `(healthy)`, web `0.0.0.0:8080->8080/tcp` |
| 화면 `http://localhost:8080` | 200, `/api` 프록시 200, 센서 6개 정상 |
| 시나리오 자동 검증 | **16개 중 16개 통과** (3분 17초) |
| 이미지 크기 | step2와 거의 같음 (사용자 · 폴더 층만 추가) |
| 진행 중 발견 | web(Vite 미리보기)이 시작할 때 `node_modules/.vite-temp`에 씀 → 그 폴더만 node 소유로 해결 |

다음 단계: step2.2 (같은 3개 이미지의 빌드 속도: 명령 순서 · 빌드 캐시).
