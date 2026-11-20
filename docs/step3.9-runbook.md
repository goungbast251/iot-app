# step3.9 따라 하기: 무중단 롤링 업데이트 (probe · preStop · 롤아웃 실패와 되돌리기)

3.8에서 Gateway(`<노드 공인 IP>:30080`)로 항상 열린 입구가 생겼다. 이번 단계는 **앱을 바꿔 끼우는 동안(롤링 업데이트) 그 입구로 오는 요청이 하나도 실패하지 않게** 만든다. 먼저 지금 설정에서 몇 건이 실패하는지 **재고(기준선)**, 설정을 고친 뒤 **0건**이 되는지 다시 잰다. sensor-worker는 요청을 받지 않으므로 대신 **교체하는 동안 데이터가 빠지지 않는지** seq로 확인한다.

| 이번에 하는 것 | 결과 |
| --- | --- |
| 측정 도구 2개 | `probe-loop.sh` (요청 실패 세기), `check-seq.py` (seq 빠짐 세기) |
| 기준선 ① 지금 그대로 (readiness 10초 · preStop 없음) | 교체 중 실패 **0건** (3회), 교체 약 15초 |
| 기준선 ② probe 없음 | `/api` 실패 **10건** (새 Pod가 포트를 열기 전) |
| 실측: 새 Pod가 포트를 여는 시간 · 옛 Pod로 요청이 언제까지 오나 | api **약 3초**, web 0.2초 안 · SIGTERM 뒤 요청 **없음** |
| 개선 (실측으로 정한 값): maxUnavailable 0 · maxSurge 1 · minReadySeconds 5 · **startupProbe(api) · readiness 1초 · preStop sleep 2** | 교체 중 **실패 0건** (2회), 교체 약 11초 (①보다 4초 빠름) |
| sensor-worker 교체 (grace 30초, 실측 확인) | **빠진 seq 0**, 큐 · DLQ 0 |
| 실패한 롤아웃 (없는 이미지 태그) | 120초 뒤 **`ProgressDeadlineExceeded`**, 그동안도 실패 0건 → **`rollout undo`** → Git과 같은지 확인 |

- 회색 상자 안의 명령을 **복사해서 붙여 넣고 Enter**만 누르면 된다. **모두 WSL**에서, **같은 터미널 하나**에서 실행한다 (4장에서 만든 `measure` 함수를 끝까지 쓴다).
- 상자마다 **"이렇게 보이면 성공"** 출력이 있다. 다르면 11. 문제 해결에서 같은 증상을 찾는다.
- 새 AWS 리소스는 없다. simulator는 **7장에서만** 켜고 바로 끈다. 끝나면 **10장 `stop-step.sh`** 로 요금을 멈춘다.

> **이 문서의 출력은 11/20 실제 실행 결과로 바꿨다** (3 ~ 8장). preStop `sleep` 동작은 Kubernetes 1.32부터 정식, 1.36에서 그대로 쓴다.<br />
> 노드 공인 IP · Pod 이름 뒤 글자 · 시각 · 요청 수는 내 화면과 다르다. **굵은 글자**가 같으면 성공이다. 기준선의 실패 건수는 **매번 다르다** (타이밍 경쟁이라서). 0이 나와도 이상한 것이 아니다.<br />
> 화면 그림을 노션에 올릴 때 **계정 ID는 가린다**. 노드 공인 IP는 보여도 된다.

---

## 목차

- 0\. 시작 전에
- 1\. 왜 하나 (교체할 때 요청이 실패하는 이유)
- 2\. 설계: 바꾸는 값 · 파일 · 재는 방법
- 3\. 측정 도구 준비
- 4\. 기준선 ① 지금 그대로
- 5\. 기준선 ② probe 없음
- 6\. 개선 적용과 다시 재기
- 7\. sensor-worker 교체: 데이터 누락 확인
- 8\. 실패한 롤아웃 → rollout undo → Git과 맞추기
- 9\. 결과를 보는 다른 방법 · 다음 단계로 넘기는 것
- 10\. 단계를 마칠 때: 요금 멈추기
- 11\. 문제 해결
- 12\. 결과 요약

---

## 0. 시작 전에

| 항목 | 확인 (WSL) | 이렇게 나오면 됨 |
| --- | --- | --- |
| 클러스터 켜기 | `cd ~/iot-cloud/iot-app && bash infra/step3/ec2/start-cluster.sh` | 노드 표가 나오고 보안 그룹이 지금 내 IP로 바뀜 |
| 노드 | `ssh cp kubectl get nodes` | 3대 **`Ready`** |
| 앱 | `ssh cp kubectl get pods -n iot` | 앱 3개 **`Running`** `1/1` (끝난 verify Pod는 있어도 됨) |
| Gateway | `ssh cp kubectl get gateway -n iot` | `iot-gw` **`PROGRAMMED True`** (3.8) |
| 최신 코드 | `git pull && ls infra/step3/check` | `check-seq.py  probe-loop.sh` |
| Python 환경 | `.venv/bin/python -c "import boto3; print('ok')"` | `ok` (3.5와 같은 `.venv`) |
| simulator 꺼짐 | `pgrep -f 'python -m sim' >/dev/null && echo 켜짐 \|\| echo 꺼짐` | **`꺼짐`** (7장에서 잠깐만 켠다) |

> **아직 `deploy/raw`를 cp로 복사하지 않는다.** 4 · 5장의 기준선은 **클러스터에 지금 들어 있는 3.6 매니페스트**로 잰다. 새 매니페스트는 6장에서 복사 · 적용한다.

---

## 1. 왜 하나 (교체할 때 요청이 실패하는 이유)

이미지를 바꾸거나 `rollout restart`를 하면 Deployment는 **새 Pod를 띄우고 옛 Pod를 지운다**. 요청이 실패하는 곳은 두 군데다.

| 언제 | 무슨 일 | 막는 것 |
| --- | --- | --- |
| **새 Pod가 뜰 때** | 아직 포트를 열지 않았는데 Ready로 쳐서 요청이 들어감 → 연결 거부 | **readinessProbe** (통과해야 Endpoint에 들어감) |
| **옛 Pod가 내려갈 때** | "Endpoint에서 빼라"와 "SIGTERM"이 **동시에** 출발한다. Envoy가 목록을 고쳐 받기 전에 이미 닫힌 Pod로 보냄 → `503` | **preStop sleep** (SIGTERM을 몇 초 늦춤) |
| 교체 순서 | 옛 Pod를 먼저 내리면 잠깐 0개 | **maxUnavailable 0 · maxSurge 1** (새것이 Ready가 된 뒤 옛것을 내림) |

```mermaid
sequenceDiagram
  participant K as kubelet (옛 Pod)
  participant A as 앱 (옛 Pod)
  participant E as EndpointSlice
  participant V as Envoy
  Note over K,V: 옛 Pod 삭제 시작 (Terminating)
  par 동시에 출발
    K->>K: preStop sleep 2초
  and
    E->>E: 옛 Pod 주소를 serving=false로
    E-->>V: 컨트롤러가 새 목록을 내려보냄 (조금 걸림)
  end
  Note over V: 이제 새 Pod로만 보냄
  K->>A: SIGTERM (2초 뒤)
  A->>A: 받던 요청만 마치고 종료
```

- preStop이 **없으면** SIGTERM이 바로 가서, Envoy가 아직 옛 Pod로 보내는 동안 앱이 포트를 닫는다 → `503`.
- preStop은 그 "목록이 Envoy까지 가는 시간"을 기다려 주는 것이다. 몇 초가 필요한지는 **5.1에서 잰다** (이 클러스터는 0.3초 안 → 여유분 2초). 앱 코드는 바꾸지 않는다.
- sensor-worker는 요청을 받지 않는다 (SQS에서 **가져온다**). 대신 **SIGTERM 뒤 지금 받은 묶음을 끝까지 처리 · 삭제할 시간**(grace)이 필요하다. 시간이 모자라 강제로 죽어도 SQS가 30초 뒤 다시 주므로 **빠지지는 않지만** 늦어지고 같은 메시지를 두 번 처리한다.

---

## 2. 설계: 바꾸는 값 · 파일 · 재는 방법

### 2.1 바꾸는 값 (`deploy/raw/apps/*.yaml`)

| 설정 | 지금 (3.6) | 바꾼 값 | 대상 | 이유 |
| --- | --- | --- | --- | --- |
| `strategy.rollingUpdate` | 기본 `25%` · `25%` | **`maxUnavailable: 0` · `maxSurge: 1`** | 3개 모두 | 기본값도 replicas 1에서는 반올림으로 0 · 1이 되지만, 3.10에서 replicas 2로 늘려도 같게 **숫자로 적는다** |
| `minReadySeconds` | 0 | **5** | 3개 모두 | Ready 직후 바로 죽는 Pod를 "다 됐다"로 치지 않는다. 요청 실패와는 상관없고 교체 시간만 5초 늘린다. replicas 1에서 새 Pod가 뜨자마자 죽으면 옛 Pod는 이미 없으므로 이 보호는 남긴다 |
| `progressDeadlineSeconds` | 600 | **120** | 3개 모두 | 막힌 롤아웃을 2분 안에 실패로 표시 (8장) |
| `revisionHistoryLimit` | 10 | **5** | 3개 모두 | undo로 돌아갈 옛 ReplicaSet 수 |
| `startupProbe` | 없음 | **1초마다, 최대 30번** | api | 실측 시작 약 3초. 포트를 연 뒤 1초 안에 시작 확인, 느려져도 30초까지 기다림. 통과 전엔 readiness · liveness가 돌지 않아 `initialDelaySeconds` 추측이 필요 없다 |
| readinessProbe | 10초마다 | **1초마다, 3번 실패면 빠짐, 응답 1초** | api · web | 새 Pod가 뜨고 1초 안에 요청을 받고, 고장 난 Pod는 3초 안에 빠진다 |
| livenessProbe (api) | 10초 뒤부터 20초마다 | **10초마다** (`initialDelaySeconds` 없음) | api | startupProbe가 시작을 지켜 주므로 지연을 추측하지 않는다 |
| `lifecycle.preStop` | 없음 | **`sleep: {seconds: 2}`** | api · web | 실측으로는 0.3초 안에 Envoy가 반영 → 부하 · Envoy 2대(3.10)를 위한 여유 2초. kubelet이 기다리므로 이미지에 `sleep` 명령이 없어도 된다 |
| `terminationGracePeriodSeconds` | 30 (기본) | **30** (3개 모두 적어 둠) | 3개 | api · web: preStop 2초 + 마무리(실측 0.1초). worker: long poll 최대 20초 + 처리 → 30초로 충분 (7.3에서 실측 확인) |

sensor-worker의 readiness(`/healthz` = 90초 안에 SQS를 받아 봤나)는 그대로 둔다. 요청이 오지 않으므로 롤아웃 진행에만 쓰인다.

### 2.2 파일

| 파일 | 내용 |
| --- | --- |
| `deploy/raw/apps/{sensor-worker,dashboard-api,web}.yaml` | 2.1의 값 |
| `infra/step3/check/probe-loop.sh` | WSL → `$GW/api/sensors` · `$GW/`를 번갈아 0.2초마다. 200이 아니면 시각 · 코드 출력, 끝에 경로별 요청 · 실패 수. 한 줄 요약을 `~/.iot-step3/probe-summary.txt`에 쌓는다 |
| `infra/step3/check/check-seq.py` | 시간대를 주면 `iot_sensor_readings`를 센서별로 읽어 seq가 1씩 이어지는지 확인. 빠진 seq 목록 출력 |

### 2.3 재는 방법

| 무엇을 | 어떻게 | 성공 기준 |
| --- | --- | --- |
| api · web 교체 | `probe-loop.sh`를 90초 돌리는 동안 `rollout restart` (4 · 5 · 6장, 같은 `measure` 함수) | **실패 0건** |
| sensor-worker 교체 | simulator를 켜 둔 채 `rollout restart` → 끈 뒤 그 시간대를 `check-seq.py` | **빠진 seq 0**, 큐 · DLQ 0 |
| 롤아웃 실패 | 없는 태그로 `set image`하는 동안 `probe-loop.sh` | `ProgressDeadlineExceeded` + **실패 0건** |

> `probe-loop.sh`는 초당 약 4~5번 `/api/sensors`를 부르고 그때마다 dashboard-api가 DynamoDB를 읽는다. 90초에 약 400번, 요금은 1원도 안 된다 (온디맨드 읽기).

---

## 3. 측정 도구 준비

Gateway 주소를 만들고, **아무것도 바꾸지 않을 때** 실패가 0인지 먼저 본다 (도구 · 네트워크 자체가 실패를 만들지 않는지).

```bash
cd ~/iot-cloud/iot-app
GW="http://$(ssh -G worker1 | awk '/^hostname /{print $2}'):30080"; echo "$GW"
bash infra/step3/check/probe-loop.sh -d 20 -l idle
```

**이렇게 보이면 성공**:

```txt
http://13.x.x.x:30080
probe-loop 시작 11:41:33  http://13.x.x.x:30080  (20초, 0.2초 간격, 이름 idle)
11:41:43  진행 10초  요청 66 · 실패 0
11:41:53  진행 20초  요청 124 · 실패 0

== probe-loop 결과 (idle) ==
주소      http://13.x.x.x:30080
시간      11:41:33 ~ 11:41:53
/api/sensors  요청 62 · 실패 0
/             요청 62 · 실패 0
합계          요청 124 · 실패 0
```

- **실패 0** 이어야 다음 측정의 실패를 "교체 탓"이라고 말할 수 있다. 여기서 실패가 나면 11장.
- `시작 실패: ... → 000` 이 나오면 Gateway에 처음부터 못 붙은 것이다 (보안 그룹 · `start-cluster.sh`).

지금 Deployment 설정을 기록한다:

```bash
ssh cp 'kubectl get deploy -n iot -o custom-columns=NAME:.metadata.name,SURGE:.spec.strategy.rollingUpdate.maxSurge,UNAVAIL:.spec.strategy.rollingUpdate.maxUnavailable,MINREADY:.spec.minReadySeconds,DEADLINE:.spec.progressDeadlineSeconds,GRACE:.spec.template.spec.terminationGracePeriodSeconds,PRESTOP:.spec.template.spec.containers[0].lifecycle.preStop'
```

**이렇게 보이면 성공**:

```txt
NAME            SURGE   UNAVAIL   MINREADY   DEADLINE   GRACE   PRESTOP
dashboard-api   25%     25%       <none>     600        30      <none>
sensor-worker   25%     25%       <none>     600        30      <none>
web             25%     25%       <none>     600        30      <none>
```

- **`25%` · `25%`** = 기본값. replicas 1이면 maxSurge는 올림(1), maxUnavailable은 내림(0)이라 **이미 "새것 먼저 띄우기"** 다. 그래서 기준선에서 실패가 난다면 **옛 Pod가 내려갈 때**(1장 둘째 줄)일 것으로 예상했다 (실제로는 0건, 4장).
- **`PRESTOP <none>`** = 1장의 문제가 그대로 있다.

측정 함수를 만든다 (이 터미널에서 4 · 5 · 6장에 그대로 쓴다):

```bash
measure() {  # $1 = 이름표. probe-loop 90초를 돌리며 api · web를 교체하고 결과를 보여 준다
  bash infra/step3/check/probe-loop.sh -d 90 -l "$1" -u "$GW" > "/tmp/probe-$1.log" 2>&1 &
  local p=$!
  sleep 5
  ssh cp 'time (kubectl rollout restart -n iot deploy/dashboard-api deploy/web \
    && kubectl rollout status -n iot deploy/dashboard-api --timeout=3m \
    && kubectl rollout status -n iot deploy/web --timeout=3m)'
  echo "probe-loop 끝날 때까지 기다림..."; wait "$p"
  grep '실패  ' "/tmp/probe-$1.log" | head -n 20
  sed -n '/== probe-loop 결과/,$p' "/tmp/probe-$1.log"
}
```

아무 출력이 없으면 성공 (함수만 만들었다).

---

## 4. 기준선 ① 지금 그대로

readiness는 있고(10초마다) preStop은 없는 3.6 상태 그대로 교체한다.

```bash
measure base-now
```

**이렇게 보이면 성공** (11/20 실제 결과):

```txt
deployment.apps/dashboard-api restarted
deployment.apps/web restarted
Waiting for deployment "dashboard-api" rollout to finish: 0 out of 1 new replicas have been updated...
Waiting for deployment "dashboard-api" rollout to finish: 1 old replicas are pending termination...
deployment "dashboard-api" successfully rolled out
deployment "web" successfully rolled out

real	0m15.190s
...
probe-loop 끝날 때까지 기다림...
== probe-loop 결과 (base-now) ==
시간      11:47:08 ~ 11:48:38
/api/sensors  요청 254 · 실패 0
/             요청 254 · 실패 0
합계          요청 508 · 실패 0
```

| 보이는 것 | 뜻 |
| --- | --- |
| `real` **15.2초** (`base-now-2` 14.5초) | 교체에 걸린 시간 (새 Pod init → readiness 통과(10초 간격이라 최대 10초 기다림) → 옛 Pod 삭제) |
| **실패 0** (`base-now-2`도 0) | 옛 Pod가 내려갈 때 생길 것으로 예상한 `503`이 나오지 않았다. 원인은 5.1 ②에서 잰다 |
| 실패가 있었다면 코드 **`503`** | Envoy까지는 왔다 (Gateway는 멀쩡). Envoy가 뒤 Pod에 연결하지 못했거나 연결이 끊겼다. `000`이면 Envoy에도 못 간 것 |

> **실패가 0이 나와도 된다.** 기준선은 "실패할 수 있다"를 보는 것이므로 0이면 한 번 더 (`measure base-now-2`). 두 번 다 0이면 그대로 기록하고 넘어간다.

### 4.1 (선택) 더 촘촘히 재 보기

두 번 다 0이면 간격을 **0.05초**로 줄여 한 번 더 잰다. 실패가 나는 틈은 수십~수백 ms라, 기본 0.2초 간격(경로마다 약 0.4초에 한 번)으로는 지나칠 수 있다.

```bash
bash infra/step3/check/probe-loop.sh -d 60 -i 0.05 -l base-now-fast -u "$GW" > /tmp/probe-fast.log 2>&1 & P=$!
sleep 5; ssh cp 'kubectl rollout restart -n iot deploy/dashboard-api deploy/web && kubectl rollout status -n iot deploy/dashboard-api && kubectl rollout status -n iot deploy/web'
wait $P; grep '실패  ' /tmp/probe-fast.log | head -n 20; sed -n '/== probe-loop 결과/,$p' /tmp/probe-fast.log
```

**이렇게 보이면 성공**: 60초에 합계 700건 안팎(경로마다 350건 안팎). 실패가 있으면 시각 · 코드가 나온다.

> 요청 수는 생각만큼 늘지 않는다. 한 번 부를 때 `curl` 응답에 약 60ms가 걸려, 쉬는 시간을 0.05초로 줄여도 실제 간격은 약 0.08초다 (11/20 실제: 60초에 714건, 경로마다 약 0.17초에 한 번).

- 실패가 나오면 = preStop 없이 옛 Pod가 내려갈 때 **짧은 틈이 실제로 있다**. 6장에서 같은 간격으로 다시 재 비교한다 (`-l improved-fast`).
- 이렇게 해도 0이면 = **이 클러스터에서는 preStop이 없어도 실패가 드물다**가 결과다. 6장 개선 효과는 5장(probe 없음)과 비교해서 보여 준다.
- 11/20 실제 결과: `base-now` · `base-now-2` · `base-now-fast` **모두 실패 0**. 이 클러스터는 preStop이 없어도 옛 Pod가 내려갈 때의 틈이 매우 짧다 → 개선 효과는 5장(probe 없음)과 비교해서 본다.
- dashboard-api가 DynamoDB를 60초에 약 350번 읽는다. 요금은 1원도 안 된다.

---

## 5. 기준선 ② probe 없음

readiness · liveness를 **클러스터에서만** 잠깐 지운다 (Git 파일은 그대로. 6장 apply로 되돌아온다). 이 patch도 템플릿을 바꾸므로 교체가 한 번 일어난다. 그것이 끝난 뒤에 잰다.

```bash
for d in dashboard-api web; do
  ssh cp "kubectl patch deploy -n iot $d --type json -p '[{\"op\":\"remove\",\"path\":\"/spec/template/spec/containers/0/readinessProbe\"},{\"op\":\"remove\",\"path\":\"/spec/template/spec/containers/0/livenessProbe\"}]'"
done
ssh cp 'kubectl rollout status -n iot deploy/dashboard-api --timeout=3m && kubectl rollout status -n iot deploy/web --timeout=3m'
ssh cp 'kubectl get deploy -n iot dashboard-api web -o custom-columns=NAME:.metadata.name,READINESS:.spec.template.spec.containers[0].readinessProbe'
```

**이렇게 보이면 성공**:

```txt
deployment.apps/dashboard-api patched
deployment.apps/web patched
deployment "dashboard-api" successfully rolled out
deployment "web" successfully rolled out
NAME            READINESS
dashboard-api   <none>
web             <none>
```

이제 같은 방법으로 잰다:

```bash
measure base-noprobe
```

**이렇게 보이면 성공** (11/20 실제 결과. ①보다 실패가 많다):

```txt
real	0m3.770s
...
12:02:33.438  실패  /api/sensors  503
12:02:33.703  실패  /api/sensors  503
...
12:02:35.889  실패  /api/sensors  503
== probe-loop 결과 (base-noprobe) ==
시간      12:02:24 ~ 12:03:54
/api/sensors  요청 286 · 실패 10
/             요청 286 · 실패 0
합계          요청 572 · 실패 10
실패 구간   12:02:33.438 ~ 12:02:35.889
실패 코드  503 ×10
```

| ①과 다른 점 | 이유 |
| --- | --- |
| 교체가 **빠르다** (`real` 3.8초) | readiness가 없으니 컨테이너가 시작되자마자 Ready로 친다 → 바로 옛 Pod를 지운다 |
| `/api/sensors` **10건이 2.5초 동안 몰림** | dashboard-api(uvicorn)는 프로세스가 떠도 약 2.5초 뒤에 포트를 연다. 그 사이 새 Pod로 간 요청이 모두 `503` |
| `/`는 **0** | nginx는 시작하자마자 포트를 열어 "새 Pod가 늦게 여는" 틈이 거의 없다 |

> ①(실패 0, 3회)과 합치면: 이 클러스터에서 교체 중 실패를 만드는 것은 **옛 Pod가 내려갈 때가 아니라 새 Pod가 준비 전에 요청을 받을 때**다. 6장에서 startupProbe · readiness(1초)를 넣으면 이 10건이 0이 되는지 본다.

> 기준선 기록: `cat ~/.iot-step3/probe-summary.txt` (한 줄씩 쌓여 있다).

### 5.1 실측: 새 Pod가 뜨는 시간 · 옛 Pod로 요청이 언제까지 오나

6장의 값(readiness 간격, startupProbe, preStop 길이)을 **추측하지 않고 이 서비스에서 잰 값으로** 정한다. probe가 없는 지금 상태가 앱 자체의 시작 · 종료를 보기에 알맞다.

**① 새 Pod가 포트를 여는 시간**

```bash
ssh cp 'for d in dashboard-api web; do p=$(kubectl get pod -n iot -l app.kubernetes.io/name=$d -o jsonpath="{.items[0].metadata.name}"); echo "== $d"; kubectl get pod -n iot $p -o jsonpath="started {.status.containerStatuses[0].state.running.startedAt}{\"\n\"}"; kubectl logs -n iot $p -c $d --timestamps | head -n 6; done'
```

**11/20 실제 결과**:

```txt
== dashboard-api
started 2026-11-20T03:02:34Z
2026-11-20T03:02:37.023316733Z INFO:     Started server process [1]
2026-11-20T03:02:37.023423040Z INFO:     Waiting for application startup.
2026-11-20T03:02:37.024144614Z INFO:     Application startup complete.
2026-11-20T03:02:37.042306111Z INFO:     Uvicorn running on http://0.0.0.0:8000 (Press CTRL+C to quit)
2026-11-20T03:02:37.380613862Z INFO:     10.244.235.143:46528 - "GET /api/sensors HTTP/1.1" 200 OK
== web
started 2026-11-20T03:02:32Z
2026-11-20T03:02:32.182226025Z /docker-entrypoint.sh: /docker-entrypoint.d/ is not empty, will attempt to perform configuration
...
```

| 앱 | 컨테이너 시작 → 포트 열림 | 뜻 |
| --- | --- | --- |
| dashboard-api | **약 3초** (34초 → `Uvicorn running` 37.04초) | Python이 FastAPI · boto3를 읽는 시간. 5장 실패 2.5초와 맞는다. 노드가 바쁘면 더 길어질 수 있다 → **startupProbe** |
| web | **0.2초 안** (entrypoint → `ready for start up`) | 사실상 바로 뜬다 → readiness만 |

**② 옛 Pod로 요청이 언제까지 오나**

옛 Pod의 앱 로그에는 받은 요청과 종료 신호 시각이 둘 다 찍힌다. 지금은 preStop이 없어서 **Terminating이 되는 순간 SIGTERM이 간다**. SIGTERM 뒤에도 요청이 오면, 그 시간만큼 preStop이 필요하다.

```bash
OLD_API=$(ssh cp 'kubectl get pod -n iot -l app.kubernetes.io/name=dashboard-api -o jsonpath="{.items[0].metadata.name}"')
OLD_WEB=$(ssh cp 'kubectl get pod -n iot -l app.kubernetes.io/name=web -o jsonpath="{.items[0].metadata.name}"')
ssh cp "kubectl logs -n iot -f --timestamps $OLD_API" > /tmp/old-api.log 2>&1 &
ssh cp "kubectl logs -n iot -f --timestamps $OLD_WEB -c web" > /tmp/old-web.log 2>&1 &
sleep 2; measure term-check
echo "== api (옛 Pod)"; grep -E 'Shutting down|Finished server|GET /api' /tmp/old-api.log | tail -n 6
echo "== web (옛 Pod)"; grep -E 'SIGQUIT|SIGTERM|exiting|GET / ' /tmp/old-web.log | tail -n 6
ssh cp 'p=$(kubectl get pod -n iot -l app.kubernetes.io/name=web -o jsonpath="{.items[0].metadata.name}"); kubectl logs -n iot $p -c web --timestamps | grep -m1 -E "start worker process|ready for start up"'
```

**11/20 실제 결과** (probe가 없어서 `measure` 자체는 `/api` 실패 8건. 이번에 보는 것은 옛 Pod 로그):

```txt
== api (옛 Pod)
2026-11-20T03:15:12.259238308Z INFO:     10.244.235.143:39890 - "GET /api/sensors HTTP/1.1" 200 OK
2026-11-20T03:15:12.348434857Z INFO:     Shutting down
2026-11-20T03:15:12.451860597Z INFO:     Finished server process [1]
== web (옛 Pod)
2026-11-20T03:15:10.140433731Z 10.244.235.143 - - [20/Nov/2026:03:15:10 +0000] "GET / HTTP/1.1" 200 1043 ...
2026-11-20T03:15:10.348850454Z 2026/11/20 03:15:10 [notice] 1#1: signal 3 (SIGQUIT) received, shutting down
2026-11-20T03:15:10.358316815Z 2026/11/20 03:15:10 [notice] 29#29: exiting
2026-11-20T03:15:10.323118121Z /docker-entrypoint.sh: Configuration complete; ready for start up
```

| 앱 | 마지막 요청 → 종료 신호 | 종료 신호 → 프로세스 끝 | 뜻 |
| --- | --- | --- | --- |
| dashboard-api | 0.09초 **전** (SIGTERM **뒤 요청 없음**) | 0.10초 | Envoy가 SIGTERM과 거의 동시에 옛 Pod를 뺐다. 다음 `/api` 요청(약 0.28초 뒤)은 이미 새 Pod로 갔다 |
| web | 0.21초 **전** (SIGQUIT **뒤 요청 없음**) | 0.01초 | 같다. nginx도 받던 요청만 끝내고 바로 끝난다 |

- **8건 실패는 새 Pod 쪽**이다. 12:15:12.46 ~ 14.44 = 옛 api가 끝난(12.45) 뒤 새 api가 포트를 열기 전까지 약 2초 → ①의 시작 시간(약 3초) 안에 든다 (새 Pod는 옛 Pod가 끝나기 전에 이미 시작했다). readiness가 막아야 할 실패다.
- 이 클러스터에서 Envoy 반영은 **probe 간격(약 0.28초)보다 빠르다**. 그래서 4장에서 preStop 없이도 실패 0이었다.

**③ 이 측정으로 정한 값** (`deploy/raw/apps/*.yaml`)

| 값 | 정한 것 | 근거 |
| --- | --- | --- |
| api `startupProbe` | 1초마다, 최대 30번 | 시작 약 3초 → 포트를 연 뒤 1초 안에 확인. 느려져도 30초까지는 죽이지 않는다 |
| api · web readiness | **1초마다**, 3번 실패면 빠짐 | 2초 간격이면 최대 2초를 그냥 기다린다. 1초 간격의 비용은 `/healthz` 초당 1번뿐 |
| api liveness | `initialDelaySeconds` 없앰, 10초마다 | startupProbe가 시작을 지켜 준다 |
| api · web preStop | **2초** (처음 계획 5초) | 필요한 시간은 0.3초 안. 요청이 몰릴 때 · Envoy 2대(3.10)에서 반영이 늦어질 때를 위한 여유만 둔다 |
| grace (3개) | 30초 (worker 45 → 30) | api · web 종료 0.1초 이하. worker는 long poll 상한 20초 + 처리 → 30초 안 (7.3에서 실측 확인) |
| minReadySeconds | 5 그대로 | 요청 실패와 무관한 "뜨자마자 죽는 Pod" 보호. 교체 시간만 늘린다 |

---

## 6. 개선 적용과 다시 재기

### 6.1 적용

```bash
cd ~/iot-cloud/iot-app
ssh cp 'rm -rf ~/k8s/raw' && scp -r deploy/raw cp:k8s/
ssh cp 'kubectl explain pod.spec.containers.lifecycle.preStop.sleep | head -n 6'
ssh cp 'kubectl apply -f k8s/raw/apps/'
ssh cp 'for d in sensor-worker dashboard-api web; do kubectl rollout status -n iot deploy/$d --timeout=3m; done'
ssh cp 'kubectl get deploy -n iot -o custom-columns=NAME:.metadata.name,SURGE:.spec.strategy.rollingUpdate.maxSurge,UNAVAIL:.spec.strategy.rollingUpdate.maxUnavailable,MINREADY:.spec.minReadySeconds,DEADLINE:.spec.progressDeadlineSeconds,GRACE:.spec.template.spec.terminationGracePeriodSeconds,PRESTOP:.spec.template.spec.containers[0].lifecycle.preStop'
```

**이렇게 보이면 성공**:

```txt
KIND:       Pod
VERSION:    v1

FIELD: sleep <SleepAction>

DESCRIPTION:
...
configmap/web-nginx-template unchanged
deployment.apps/dashboard-api configured
service/dashboard-api unchanged
deployment.apps/sensor-worker configured
service/sensor-worker unchanged
deployment.apps/web configured
service/web unchanged
deployment "sensor-worker" successfully rolled out
deployment "dashboard-api" successfully rolled out
deployment "web" successfully rolled out
NAME            SURGE   UNAVAIL   MINREADY   DEADLINE   GRACE   PRESTOP
dashboard-api   1       0         5          120        30      map[sleep:map[seconds:2]]
sensor-worker   1       0         5          120        30      <none>
web             1       0         5          120        30      map[sleep:map[seconds:2]]
```

readiness 간격도 함께 확인한다:

```bash
ssh cp 'for d in dashboard-api web; do printf "%-14s " $d; kubectl get deploy -n iot $d -o jsonpath="{.spec.template.spec.containers[0].lifecycle} startup={.spec.template.spec.containers[0].startupProbe.periodSeconds}s readiness={.spec.template.spec.containers[0].readinessProbe.periodSeconds}s{\"\n\"}"; done'
```

**이렇게 보이면 성공**:

```txt
dashboard-api  {"preStop":{"sleep":{"seconds":2}}} startup=1s readiness=1s
web            {"preStop":{"sleep":{"seconds":2}}} startup=s readiness=1s
```

- **`kubectl explain`이 `FIELD: sleep`** 을 보여 주면 이 클러스터가 preStop `sleep`을 안다. `field "sleep" does not exist`면 11장.
- `configured` = 템플릿이 바뀌어 **이 apply 자체가 교체를 한 번 일으켰다**. 이때 내려간 옛 Pod는 preStop이 없던 Pod이므로 **이번 교체는 재지 않는다.** 다음 교체부터가 개선 후다.
- 5장에서 지운 probe도 이 apply로 돌아왔다 (`readiness=1s`). web의 `startup=s`(빈 값) = web에는 startupProbe를 넣지 않았다.

### 6.2 다시 재기

```bash
measure improved
```

**이렇게 보이면 성공**:

```txt
deployment.apps/dashboard-api restarted
deployment.apps/web restarted
Waiting for deployment "dashboard-api" rollout to finish: 1 old replicas are pending termination...
deployment "dashboard-api" successfully rolled out
deployment "web" successfully rolled out

real	0m11.456s
...
probe-loop 끝날 때까지 기다림...
== probe-loop 결과 (improved) ==
시간      13:35:19 ~ 13:36:49
/api/sensors  요청 286 · 실패 0
/             요청 286 · 실패 0
합계          요청 572 · 실패 0
```

- **`실패 0`** = 교체하는 동안 밖에서 본 요청이 하나도 실패하지 않았다. **3.9 완료 기준.**
- `real` **11.5초** (`improved-2` 11.0초) = ①(15.2 · 14.5초)보다 **약 4초 빠르다**. readiness가 10초 간격에서 1초 간격이 되어, 포트를 연 뒤 Ready까지 기다리는 시간이 줄었다. minReadySeconds 5초를 더했는데도 빠르다. preStop 2초는 옛 Pod가 내려가는 동안이라 사용자 요청에는 영향이 없다.
- **결과: 실패는 0으로 지키면서 교체는 더 빨라졌다.**

한 번 더 돌려 우연이 아닌지 본다:

```bash
measure improved-2
cat ~/.iot-step3/probe-summary.txt
```

**이렇게 보이면 성공** (11/20 실제 결과):

```txt
real	0m11.034s
...
== probe-loop 결과 (improved-2) ==
/api/sensors  요청 294 · 실패 0
/             요청 294 · 실패 0
합계          요청 588 · 실패 0
2026-11-20 11:41:53  idle  요청 124  실패 0
2026-11-20 11:48:38  base-now  요청 508  실패 0
2026-11-20 11:51:12  base-now-2  요청 550  실패 0
2026-11-20 11:58:52  base-now-fast  요청 714  실패 0
2026-11-20 12:03:54  base-noprobe  요청 572  실패 10
2026-11-20 12:16:31  term-check  요청 550  실패 8
2026-11-20 13:32:27  term-check  요청 540  실패 7
2026-11-20 13:36:49  improved  요청 572  실패 0
2026-11-20 13:39:07  improved-2  요청 588  실패 0
```

- **`improved` · `improved-2` 모두 실패 0.** `term-check`는 5.1 ②(probe 없는 상태)라 실패가 있는 것이 맞다.

### 6.3 (선택) 교체 순서를 눈으로 보기

다른 WSL 터미널에서 지켜보고, 이 터미널에서 `ssh cp 'kubectl rollout restart -n iot deploy/dashboard-api'`:

```bash
ssh cp 'kubectl get pods -n iot -l app.kubernetes.io/name=dashboard-api -w'
```

| 순서 | 보이는 것 | 설정 |
| --- | --- | --- |
| 1 | 새 Pod `Pending` → `Init:0/1` → `PodInitializing` | maxSurge 1 (옛 Pod는 그대로 `1/1 Running`) |
| 2 | 새 Pod `Running 0/1` → 약 3초 뒤 `1/1` | startupProbe · readiness 1초 (포트를 연 뒤 1초 안) |
| 3 | 5초 동안 둘 다 `1/1` | minReadySeconds 5 |
| 4 | 옛 Pod `Terminating` (약 2초 남아 있음) | preStop sleep 2 → SIGTERM → 0.1초 안에 종료 |
| 5 | 옛 Pod `Completed` `0/1` → 목록에서 사라짐 | (11/20 실제: 새 Pod `Running 0/1` 4초 → `1/1` 7초, 옛 Pod `Terminating` → `Completed` 2초) |

Ctrl+C로 지켜보기를 멈춘다.

---

## 7. sensor-worker 교체: 데이터 누락 확인

sensor-worker는 Gateway로 요청을 받지 않으므로 `probe-loop.sh`로 볼 수 없다. **simulator를 켜 둔 채 교체**하고, 그 시간대의 seq가 이어지는지 본다.

### 7.1 simulator 켜고 교체

```bash
cd ~/iot-cloud/iot-app/simulator && source ../.venv/bin/activate && set -a && source ~/.iot-step3/sim.env && set +a
nohup python -m sim --publisher mqtt --no-console > ~/.iot-step3/sim.log 2>&1 &
deactivate; cd ~/iot-cloud/iot-app
START=$(date +%H:%M:%S); echo "simulator 켬 $START"; sleep 40

OLD=$(ssh cp 'kubectl get pod -n iot -l app.kubernetes.io/name=sensor-worker -o jsonpath="{.items[0].metadata.name}"'); echo "옛 Pod $OLD"
ssh cp "kubectl logs -n iot -f $OLD" > /tmp/old-worker.log 2>&1 &
sleep 2
ssh cp 'kubectl rollout restart -n iot deploy/sensor-worker && sleep 3 && kubectl get pods -n iot -l app.kubernetes.io/name=sensor-worker -o wide && kubectl rollout status -n iot deploy/sensor-worker --timeout=3m'
sleep 60
pkill -f 'python -m sim'; END=$(date +%H:%M:%S); echo "simulator 끔 $END"
sleep 30
```

**이렇게 보이면 성공**:

```txt
simulator 켬 13:41:36
옛 Pod sensor-worker-55768c6884-xskjt
deployment.apps/sensor-worker restarted
NAME                             READY   STATUS    RESTARTS       AGE   IP              NODE
sensor-worker-55768c6884-xskjt   1/1     Running   2 (170m ago)   13h   10.244.189.77   worker2
sensor-worker-77b45f5f84-bwv6h   0/1     Running   0              3s    10.244.189.103  worker2
Waiting for deployment "sensor-worker" rollout to finish: 1 old replicas are pending termination...
deployment "sensor-worker" successfully rolled out
simulator 끔 13:43:42
```

- 새 worker는 init container가 없어 바로 `Running`이다. readiness(10초 간격)를 통과할 때까지 `0/1`.
- 잠깐 **worker가 2개** 동시에 SQS에서 가져간다 (maxSurge 1). 같은 큐를 여럿이 읽어도 SQS가 메시지를 하나씩만 나눠 주므로 괜찮다.
- 마지막 `sleep 30` = simulator를 끈 뒤 큐에 남은 것을 새 worker가 다 처리할 시간.

### 7.2 빠진 seq 확인

```bash
.venv/bin/python infra/step3/check/check-seq.py --start "$START" --end "$END"
for q in iot-ingest-queue iot-ingest-dlq; do v=$(aws sqs get-queue-attributes --queue-url "$(aws sqs get-queue-url --queue-name $q --query QueueUrl --output text | tr -d '\r')" --attribute-names ApproximateNumberOfMessages ApproximateNumberOfMessagesNotVisible --query 'Attributes.[ApproximateNumberOfMessages,ApproximateNumberOfMessagesNotVisible]' --output text | tr -d '\r'); printf '%-18s %s\n' "$q" "$v"; done
```

**이렇게 보이면 성공**:

```txt
구간 13:41:36 ~ 13:43:42 (126초)  테이블 iot_sensor_readings
센서                  건수            첫 seq            끝 seq  구간  빠짐
humidity-r01-01       24    1795149696752    1795149696775     1  0
humidity-r02-01       24    1795149696752    1795149696775     1  0
power-r01-01          24    1795149696752    1795149696775     1  0
power-r02-01          24    1795149696752    1795149696775     1  0
temp-r01-01           24    1795149696752    1795149696775     1  0
temp-r02-01           24    1795149696752    1795149696775     1  0
합계 144건 · 빠진 seq 0
iot-ingest-queue   0	0
iot-ingest-dlq     0	0
```

> 11/20 실제 실행에서는 큐 두 줄이 `0	0t-queue`처럼 깨져 보였다 (aws 출력 끝의 `\r`이 줄 앞으로 커서를 돌려 이름을 덮어씀). 값은 `0 0`으로 맞다. 위 명령은 `tr -d '\r'`로 고친 것이다.

| 보이는 것 | 뜻 |
| --- | --- |
| 센서마다 **24건** | 126초 ÷ 5초. simulator가 켜진 동안 보낸 것 (seq …752 ~ …775, 24개가 빠짐없이 이어짐) |
| **`구간 1`** | simulator가 한 번만 켜졌다 (재시작하면 seq가 새로 시작해 2가 된다) |
| **`빠진 seq 0`** | 교체하는 동안에도 모든 메시지가 DynamoDB에 들어갔다. **3.9 완료 기준** |
| 큐 **`0 0`**, DLQ **`0 0`** | 남은 메시지 · 처리 중 메시지 · 실패해서 옮겨진 메시지 모두 없다 |

### 7.3 옛 worker가 어떻게 끝났나

```bash
grep -E '종료 신호|종료$|처리 실패' /tmp/old-worker.log
```

**이렇게 보이면 성공**:

```txt
2026-11-20 04:42:40,044 INFO sensor_worker: 종료 신호: 지금 받은 묶음까지 처리하고 멈춤
2026-11-20 04:42:40,555 INFO sensor_worker: 종료
```

- **`종료 신호` → `종료`** 가 둘 다 있다 = SIGTERM을 받고 **지금 기다리던 SQS long poll(최대 20초)을 끝내고, 받은 것을 처리 · 삭제한 뒤** 스스로 끝났다. 11/20 실제는 **0.5초**. simulator가 켜져 있어 long poll이 메시지를 받자마자 돌아왔기 때문이다. 메시지가 없을 때의 상한은 long poll 20초 + 처리라 grace 30초 안에 끝난다 → 강제 종료(SIGKILL)되지 않는다. 45초는 필요 없었다.
- 시각이 UTC(앱 로그)라 내 시계보다 9시간 이르다.
- `종료`가 없으면 grace 안에 못 끝나 **강제로 죽은 것**이다. 그래도 SQS가 30초 뒤 다시 주므로 빠지지는 않는다 (7.2가 0이면 된다). 계속 그러면 같은 메시지가 3번 넘게 돌아 **DLQ로 간다** (3.5 `maxReceiveCount 3`). grace를 넉넉히 두는 이유다.

---

## 8. 실패한 롤아웃 → rollout undo → Git과 맞추기

없는 이미지 태그로 바꿔 **롤아웃이 막히는** 상황을 만든다. maxUnavailable 0이라 **옛 Pod가 계속 응답**해야 하고, 120초 뒤 실패로 표시돼야 한다.

### 8.1 망가뜨리기

```bash
bash infra/step3/check/probe-loop.sh -d 150 -l failed-rollout -u "$GW" > /tmp/probe-failed.log 2>&1 & P=$!
sleep 3
ssh cp 'kubectl set image -n iot deploy/dashboard-api dashboard-api=goungbast251/iot-dashboard-api:no-such-tag
  kubectl annotate -n iot deploy/dashboard-api kubernetes.io/change-cause="3.9 실패 실습: 없는 태그 no-such-tag" --overwrite >/dev/null
  sleep 20; kubectl get pods -n iot -l app.kubernetes.io/name=dashboard-api
  time kubectl rollout status -n iot deploy/dashboard-api --timeout=3m'
```

**이렇게 보이면 성공** (마지막 줄까지 약 2분):

```txt
deployment.apps/dashboard-api image updated
NAME                             READY   STATUS             RESTARTS   AGE
dashboard-api-7db5fb5c48-f2cld   0/1     ErrImagePull       0          20s
dashboard-api-c4999c8bb-kht9b    1/1     Running            0          15m
Waiting for deployment "dashboard-api" rollout to finish: 1 old replicas are pending termination...
error: deployment "dashboard-api" exceeded its progress deadline

real	1m40.368s
```

| 보이는 것 | 뜻 |
| --- | --- |
| 새 Pod **`ErrImagePull`** (곧 `ImagePullBackOff`) | Docker Hub에 `no-such-tag`가 없다 (init container는 `:step2.4`라 통과했고, 본 컨테이너에서 막힘) |
| 옛 Pod **`1/1 Running`** 그대로 | maxUnavailable 0: 새것이 Ready가 아니면 옛것을 내리지 않는다 |
| **`exceeded its progress deadline`** | 120초(`progressDeadlineSeconds`) 동안 진행이 없었다. 기본 600초였다면 10분을 기다렸다 |

상태와 요청 결과:

```bash
ssh cp 'kubectl get deploy -n iot dashboard-api -o jsonpath="{range .status.conditions[*]}{.type}={.status} {.reason}{\"\n\"}{end}"'
wait $P; sed -n '/== probe-loop 결과/,$p' /tmp/probe-failed.log
```

**이렇게 보이면 성공**:

```txt
Available=True MinimumReplicasAvailable
Progressing=False ProgressDeadlineExceeded

== probe-loop 결과 (failed-rollout) ==
시간      13:55:39 ~ 13:58:09
/api/sensors  요청 424 · 실패 0
/             요청 424 · 실패 0
합계          요청 848 · 실패 0
```

- **`Available=True`** (옛 Pod가 일함) + **`Progressing=False ProgressDeadlineExceeded`** (새 것은 막힘). 실제 운영이라면 CI · 알림이 이 조건을 보고 사람을 부른다.
- **`실패 0`** = 롤아웃이 실패해도 서비스는 끊기지 않았다. Kubernetes가 자동으로 되돌리지는 **않는다** (멈춰 있을 뿐). 되돌리는 것은 사람이 한다.

### 8.2 되돌리기

```bash
ssh cp 'kubectl rollout history -n iot deploy/dashboard-api'
ssh cp 'kubectl rollout undo -n iot deploy/dashboard-api && sleep 5 && kubectl rollout status -n iot deploy/dashboard-api --timeout=2m'
ssh cp 'kubectl get pods -n iot -l app.kubernetes.io/name=dashboard-api; kubectl get deploy -n iot dashboard-api -o jsonpath="{.spec.template.spec.containers[0].image}{\"\n\"}"'
```

**이렇게 보이면 성공**:

```txt
deployment.apps/dashboard-api
REVISION  CHANGE-CAUSE
10        <none>
11        <none>
12        <none>
13        <none>
14        <none>
15        3.9 실패 실습: 없는 태그 no-such-tag

Warning: resource deployments/dashboard-api was previously managed with 'kubectl apply'. Rolling back will not update the kubectl.kubernetes.io/last-applied-configuration annotation, which may cause unexpected behavior on future 'kubectl apply' operations. Consider using 'kubectl apply' with your previous configuration file instead.
deployment.apps/dashboard-api rolled back
deployment "dashboard-api" successfully rolled out
NAME                             READY   STATUS        RESTARTS   AGE
dashboard-api-7db5fb5c48-f2cld   0/1     Terminating   0          6m19s
dashboard-api-c4999c8bb-kht9b    1/1     Running       0          21m
goungbast251/iot-dashboard-api:step2.4
```

- REVISION 번호는 내 화면과 다르다 (교체한 횟수만큼). **마지막 번호에만 change-cause** 가 붙어 있으면 된다.
- 11/20 실제 실행에서는 **14 · 15 둘 다** change-cause가 붙었다. 처음 명령이 `annotate`를 `set image`보다 **먼저** 해서, 그때 현재 ReplicaSet(멀쩡하던 14)에도 같은 표시가 복사됐기 때문이다. 그래서 8.1을 `set image` → `annotate` 순서로 고쳤다.
- **`Warning: ... previously managed with 'kubectl apply'`** = undo는 클러스터만 되돌리고 apply 기록(last-applied)은 그대로 둔다는 경고. 8.3에서 Git 파일로 다시 맞추는 이유다.
- 11/20 실제 실행에서는 undo 직후 `rollout status`가 **`exceeded its progress deadline`** 를 그대로 보여 줬다 (undo가 반영되기 전의 옛 상태를 읽음). 실제로는 되돌리기가 됐다 (마지막 두 줄). 그래서 `sleep 5`를 넣었다.
- `undo` = 바로 앞 revision(멀쩡하던 ReplicaSet)의 템플릿으로 되돌린다. 그 ReplicaSet의 Pod가 아직 살아 있으므로 **새 Pod 없이** 바로 끝나고, 막혀 있던 Pod만 지워진다. 남은 Pod 이름이 8.1의 옛 Pod(`...-kht9b`)와 같고, 막혀 있던 `...-f2cld`는 `Terminating`.

### 8.3 Git과 맞추기

`set image` · `undo`는 **클러스터만** 바꾼다. 기준은 Git의 `deploy/raw/apps/dashboard-api.yaml`이다. 둘이 같은지 확인하고, 실습 표시도 지운다.

```bash
ssh cp 'kubectl annotate -n iot deploy/dashboard-api kubernetes.io/change-cause- >/dev/null; kubectl diff -f k8s/raw/apps/dashboard-api.yaml; echo "diff 종료 코드 $?"'
ssh cp 'kubectl apply -f k8s/raw/apps/dashboard-api.yaml'
```

**이렇게 보이면 성공**:

```txt
diff 종료 코드 0
deployment.apps/dashboard-api unchanged
service/dashboard-api unchanged
```

- **`diff 종료 코드 0`** = 클러스터와 Git 파일이 같다. `1`이면 다른 곳이 화면에 나온다 → 아래 `apply`가 Git 쪽으로 맞춘다 (`configured`).
- 규칙: **급할 때는 `undo`로 먼저 살리고, 끝나면 Git을 기준으로 다시 `apply`** 한다. 원인을 고친 새 이미지 태그는 **Git 파일을 고쳐서** 올린다 (`set image`로 두면 다음 apply 때 되돌아간다). 3.12 · 3.13에서는 이것이 `helm rollback` · Git revert가 된다.

---

## 9. 결과를 보는 다른 방법 · 다음 단계로 넘기는 것

- 측정 기록: `cat ~/.iot-step3/probe-summary.txt` (이름표 · 요청 · 실패가 한 줄씩). 자세한 실패 시각은 `/tmp/probe-<이름표>.log`.
- Envoy 쪽에서 본 실패: `ssh cp 'kubectl logs -n envoy-gateway-system deploy/envoy-iot-gw -c envoy --since=10m | grep -c " 503 "'` (요청 기록 중 503 줄 수).
- 교체 이력: `ssh cp 'kubectl get rs -n iot'` (옛 ReplicaSet이 `0 0 0`으로 최대 5개 남는다, `revisionHistoryLimit`).

| 다음에서 | 이번 것 |
| --- | --- |
| 3.10 리소스 · 분산 · PDB | 같은 `probe-loop.sh`로 **drain 중 실패**를 잰다. replicas 2가 되어도 `maxUnavailable 0` · `maxSurge 1`이 숫자로 적혀 있어 그대로 |
| 3.12 Helm chart | 2.1의 값들이 values (`rollingUpdate`, `minReadySeconds`, `readiness`, `preStop`, `terminationGracePeriodSeconds`). 되돌리기는 `helm rollback` |
| 3.13 Kustomize | 되돌리기는 Git revert → 다시 `apply` (8.3의 규칙) |

---

## 10. 단계를 마칠 때: 요금 멈추기

3.5부터 단계가 끝날 때마다 실행한다 (3.6 10장과 같다). 7장의 simulator도 꺼졌는지 함께 본다:

```bash
cd ~/iot-cloud/iot-app
bash infra/step3/stop-step.sh
```

**이렇게 보이면 성공** (끝 부분):

```txt
iot-step3-instance-cp	stopped	-
iot-step3-instance-worker1	stopped	-
iot-step3-instance-worker2	stopped	-
EBS 볼륨          3개 · 90GB   (정지해도 과금. 지우는 것은 3.14)
Elastic IP        0개           (0이어야 함)
NAT Gateway       0개           (0이어야 함)
Load Balancer     0개           (0이어야 함, step3는 NodePort)
SQS 메시지        본 큐 0 · DLQ 0   (본 큐가 늘면 누군가 아직 보내는 중)
...
끝: 시간당 요금 없음. 남는 것은 EBS 90GB 저장 요금뿐이다.
```

- 개선한 설정(strategy · probe · preStop · grace)은 etcd에 있으므로 다음에 켜면 **그대로** 돌아온다.
- `DLQ 0`이어야 한다. 7장에서 worker가 강제로 죽은 일이 반복됐다면 여기에 쌓인다.

---

## 11. 문제 해결

| 증상 | 원인 | 해결 |
| --- | --- | --- |
| 3장 `시작 실패: ... → 000` | Gateway에 처음부터 못 붙음 | 3.8 7장 확인, `start-cluster.sh` 다시 (보안 그룹 IP) |
| 3장 `idle`인데 실패가 나옴 | 내 네트워크 · Wi-Fi가 흔들림, 앱 오류 | `/tmp`가 아닌 화면의 실패 코드 확인. `500`이면 `kubectl logs -n iot deploy/dashboard-api`. 다른 망에서 다시 |
| `measure` 가 `command not found` | 다른 터미널 · 새 터미널 | 3장의 `GW=` 줄과 `measure() {...}`를 다시 붙여 넣는다 |
| `measure` 결과가 비어 있음 | probe-loop가 시작 전 확인에서 멈춤 | `cat /tmp/probe-<이름표>.log` 의 `시작 실패` 줄 |
| 4 · 5장 실패가 계속 0 | Envoy가 목록을 빨리 받음 (정상일 수 있음) | 한 번 더 재고, 그래도 0이면 그대로 기록 |
| 5장 patch `the server rejected our request ... remove operation does not apply` | 이미 probe가 없음 (5장을 두 번 실행) | 그대로 넘어가도 된다 |
| 6장 `field "sleep" does not exist` | 클러스터가 preStop sleep을 모름 (1.36에서는 안 생김) | `ssh cp kubectl version`. 대신 `exec: {command: ["sleep","5"]}` (api · web 이미지는 alpine이라 `sleep`이 있다) |
| 6장 apply 뒤 `Pending` 새 Pod가 안 사라짐 | maxSurge 1개를 띄울 자원 부족 | `kubectl describe pod`의 Events(`Insufficient cpu/memory`). 3.10 전에는 requests가 없어서 드묾 |
| 6.2 `improved`인데 실패 1~2건 | 실패 시각이 **새 Pod 시작 쪽**이면 readiness · startup 설정, **옛 Pod 종료 쪽**이면 preStop 2초로 Envoy 반영이 모자람 | 5.1 ② 방법으로 옛 Pod 로그를 같이 받아 어느 쪽인지 본다. 종료 쪽이면 preStop을 3~5초로 늘려 다시 (grace 30초 안) |
| 7.2 `조회된 것이 없다` | `START`·`END` 변수가 비었음, simulator가 안 켜짐, 1시간 지남 | `echo $START $END`, `tail ~/.iot-step3/sim.log` |
| 7.2 `빠짐` 1 이상 | 그 시간에 simulator가 invalid 시나리오였음, 처리 실패 | `kubectl logs -n iot deploy/sensor-worker \| grep 처리 실패`, DLQ 개수. simulator는 normal로 |
| 7.2 `구간 2` | simulator를 중간에 다시 켰음 | 빠짐은 구간 안에서만 세므로 괜찮다 |
| 7.2 큐 `NotVisible` 1 이상 | 아직 처리 중 · 30초 기다림 부족 | 30초 뒤 다시 |
| 7.3 `종료` 줄이 없음 | grace 안에 못 끝나 SIGKILL | `kubectl get deploy -n iot sensor-worker -o jsonpath='{.spec.template.spec.terminationGracePeriodSeconds}'`가 30인지. 30초 넘게 걸린다면 `종료 신호` 뒤 로그로 무엇이 오래 걸리는지 보고 grace를 다시 정한다 |
| 8.1 새 Pod가 `ErrImagePull`에서 안 바뀜 | 정상 (곧 `ImagePullBackOff`) | 기다림 |
| 8.2 `rollout history`에 change-cause가 두 줄 | `annotate`를 `set image`보다 먼저 함 | 표시만의 문제. 8.1 순서(`set image` → `annotate`) |
| 8.2 undo 뒤 `exceeded its progress deadline` | undo 반영 전 상태를 읽음 | `sleep 5` 뒤 `rollout status` 다시. Pod · 이미지가 되돌아갔으면 된다 |
| 8.1 `rollout status`가 3분 넘게 안 끝남 | `progressDeadlineSeconds`가 600 그대로 | 6장 apply가 됐는지 3장의 표 명령으로 `DEADLINE 120` |
| 8.2 `undo` 뒤에도 이미지가 `no-such-tag` | undo를 두 번 함 (앞의 앞으로 감) | `kubectl apply -f k8s/raw/apps/dashboard-api.yaml` (Git 기준) |
| 8.3 `diff 종료 코드 1` | 클러스터가 Git과 다름 | 바로 아래 `apply`로 맞춘다 (`configured`) |

---

## 12. 결과 요약

### 완료 기준

| 확인 | 기준 | 어디서 |
| --- | --- | --- |
| 측정 도구 | `idle` 실패 0 | 3장 |
| 기준선 | ① 지금 그대로 · ② probe 없음의 실패 수 기록 | 4 · 5장 |
| 실측 | api 시작 약 3초, web 0.2초 안, SIGTERM 뒤 요청 없음 | 5.1 |
| 개선 설정 | `1 0 5 120`, grace 30, preStop `sleep 2`, api startupProbe 1초, readiness 1초 | 6.1 |
| **api · web 교체** | **`improved` · `improved-2` 실패 0** | 6.2 |
| **sensor-worker 교체** | **빠진 seq 0**, 큐 · DLQ 0, 옛 worker `종료 신호` → `종료` | 7장 |
| 롤아웃 실패 | `ProgressDeadlineExceeded` + 실패 0 → `undo` → `diff 종료 코드 0` | 8장 |
| 정리 | `stop-step.sh` 끝에 **`시간당 요금 없음`** | 10장 |

### 상태 (시작 → 끝)

| 항목 | 시작 (3.8 끝) | 끝 (3.9) |
| --- | --- | --- |
| 롤링 전략 | 기본 25% · 25%, minReady 0, deadline 600 | **maxUnavailable 0 · maxSurge 1**, minReady **5**, deadline **120**, history 5 |
| api · web | readiness 10초, preStop 없음, grace 30 | api **startupProbe 1초 · 30번**, readiness **1초**, **preStop sleep 2**, grace 30 |
| sensor-worker | grace 30 (기본) | grace **30** (적어 둠, 실측 확인) |
| 측정 도구 | 없음 | `infra/step3/check/probe-loop.sh` · `check-seq.py` |
| AWS | 변화 없음 | 변화 없음 |

### 실제 실행 결과 (실행 후 채움)

| 항목 | 결과 |
| --- | --- |
| 실행 날짜 | 2026-11-20 |
| `idle` 요청 · 실패 | 124 · 0 |
| 기준선 ① `base-now` 실패 · 교체 시간 | 0 · 15.2초 (`base-now-2` 0 · 14.5초) |
| (선택) `base-now-fast` 실패 (0.05초 간격) | 0 (요청 714) |
| 기준선 ② `base-noprobe` 실패 · 교체 시간 | `/api` 10 · `/` 0 · 3.8초 |
| 실측: api · web 시작 시간 / 마지막 요청 → 종료 신호 | api 약 3초 · web 0.2초 안 / api 0.09초 전 · web 0.21초 전 (11/20) |
| 개선 후 `improved` · `improved-2` 실패 · 교체 시간 | **0 · 11.5초 / 0 · 11.0초** |
| sensor-worker: 건수 · 빠진 seq · `종료 신호`→`종료` 걸린 시간 | 144건 · **0** · 0.5초 (큐 · DLQ 0) |
| 실패 롤아웃: `rollout status` 실패까지 시간 · 요청 실패 | 1분 40초 · **0** (요청 848) |

다음 단계: **3.10 리소스 · 분산 · PDB** (metrics-server → requests · limits → replicas 2 + topologySpread → PDB → 요청을 보내면서 drain, 실패 0건).
