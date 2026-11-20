# step3.10 따라 하기: 리소스 · 분산 배치 · PDB (노드 점검 중에도 무중단)

3.9에서 **앱을 바꿔 끼우는 동안** 실패 0을 만들었다. 이번에는 **노드를 점검하는 동안**(drain: 노드의 Pod를 다른 노드로 옮기고 비우기)에도 실패 0을 만든다. 지금은 앱과 Envoy가 모두 1개씩이라, 그 Pod가 있는 노드를 비우면 새 Pod가 뜰 때까지 서비스가 끊긴다.

값은 3.9처럼 **재고 → 정하고 → 같은 방법으로 다시 재서 확인**한다.

| 이번에 하는 것 | 결과 |
| --- | --- |
| metrics-server v0.9.1 설치 | `kubectl top`으로 CPU · 메모리 사용량을 본다 |
| 실측: 부하를 준 상태에서 3분 동안 자원 사용량 | 컨테이너별 평균 · 최대 → **requests · limits 제안값** |
| 기준선: 지금 그대로(1개씩) worker1 → worker2 차례로 점검 | 교체 중 **실패 몇 건** |
| requests · limits(QoS Burstable), **replicas 2**, **분산 배치**(topologySpread), Envoy도 2개 | 노드마다 1개씩 |
| 같은 점검: **PDB 없이** | 두 번째 노드 점검 때 실패 (그 사이 Pod가 한 노드에 몰려 있다) |
| 같은 점검: **PDB 있음** (앱 3개 + Envoy) | **실패 0**, 빠진 데이터 0 |

- 회색 상자 안의 명령을 **복사해서 붙여 넣고 Enter**만 누르면 된다. **모두 WSL**에서, **같은 터미널 하나**에서 실행한다 (3장에서 만드는 함수를 끝까지 쓴다).
- 상자마다 **"이렇게 보이면 성공"** 출력이 있다. 다르면 11. 문제 해결에서 같은 증상을 찾는다.
- 새 AWS 리소스는 없다. simulator는 **4장 · 9장에서만** 켜고 바로 끈다. 끝나면 **10장 `stop-step.sh`** 로 요금을 멈춘다.

> **이 문서의 출력은 아직 실제 결과가 아니다.** `top-sample.sh`는 가짜 `kubectl top` 출력으로 집계 · 제안값을 시험했고, EnvoyProxy 설정은 Envoy Gateway v1.10.0 CRD 스키마로 검사했다. **requests · limits 값은 실측 전 시작값**이다 (4장 결과로 고친다). 실제 클러스터에서 실행한 뒤 화면 그림과 함께 바꿔 넣는다.<br />Pod 이름 뒤 글자 · 시각 · 요청 수는 내 화면과 다르다. **굵은 글자**가 같으면 성공이다.<br />화면 그림을 노션에 올릴 때 **계정 ID는 가린다**. 노드 공인 IP는 보여도 된다.

---

## 목차

- 0\. 시작 전에
- 1\. 왜 하나 (노드 점검과 PDB)
- 2\. 설계: 파일 · 값 · 테스트
- 3\. 도구 준비 · metrics-server 설치
- 4\. 실측: 자원 사용량
- 5\. 기준선: 지금 그대로 노드 점검
- 6\. requests · limits 값 정하기
- 7\. 적용: 자원 · replicas 2 · 분산 배치
- 8\. 노드 점검 ② PDB 없음
- 9\. 노드 점검 ③ PDB 있음
- 10\. 단계를 마칠 때: 요금 멈추기
- 11\. 문제 해결
- 12\. 결과 요약

---

## 0. 시작 전에

| 항목 | 확인 (WSL) | 이렇게 나오면 됨 |
| --- | --- | --- |
| 클러스터 켜기 | `cd ~/iot-cloud/iot-app && bash infra/step3/ec2/start-cluster.sh` | 노드 표가 나오고 보안 그룹이 지금 내 IP로 바뀜 |
| 노드 | `ssh cp kubectl get nodes` | 3대 **`Ready`**, `SchedulingDisabled` 없음 |
| 앱 | `ssh cp kubectl get pods -n iot` | 앱 3개 **`Running`** `1/1` (3.9 설정) |
| Gateway | `ssh cp kubectl get gateway -n iot` | `iot-gw` **`PROGRAMMED True`** |
| 최신 코드 | `git pull && ls infra/step3/check deploy/raw/pdb` | `check-seq.py  probe-loop.sh  top-sample.sh` · `pdb.yaml` |
| simulator 꺼짐 | `pgrep -f 'python -m sim' >/dev/null && echo 켜짐 \|\| echo 꺼짐` | **`꺼짐`** |
| CoreDNS 위치 | `ssh cp 'kubectl get pods -n kube-system -l k8s-app=kube-dns -o wide'` | 어느 노드인지 적어 둔다 (worker에 있으면 점검 때 함께 옮겨진다, 11장) |

> **아직 `deploy/raw`를 cp로 복사하지 않는다.** 5장 기준선은 **클러스터에 지금 들어 있는 3.9 매니페스트**(1개씩)로 잰다. 새 매니페스트는 7장에서 복사 · 적용한다.

---

## 1. 왜 하나 (노드 점검과 PDB)

노드를 점검(커널 패치, 인스턴스 교체, Kubernetes 업그레이드)할 때는 `kubectl drain`으로 그 노드를 비운다. drain은 **새 Pod를 배치하지 못하게 막고(cordon)**, 노드의 Pod를 **eviction**(쫓아내기)으로 지운다. Deployment가 다른 노드에 새 Pod를 만든다.

| 상황 | 무슨 일 | 막는 것 |
| --- | --- | --- |
| 앱이 1개뿐 | 쫓아내면 새 Pod가 뜰 때까지(api 약 3초 + init) **아무도 없다** | **replicas 2** |
| 2개가 한 노드에 있음 | 그 노드를 비우면 **둘 다 동시에** 쫓겨난다 | **topologySpread** (노드마다 1개) |
| 2개가 나뉘어 있어도 | worker1 점검 뒤 옮겨 간 Pod는 **worker2에 몰린 채로** 남는다 (uncordon해도 돌아오지 않는다). 이어서 worker2를 점검하면 둘 다 쫓겨난다 | **PDB minAvailable 1** (하나를 쫓아낸 뒤 새것이 Ready가 될 때까지 다음 eviction을 거절) |
| 자원 표시가 없음 (지금 QoS `BestEffort`) | 스케줄러가 노드에 자리가 있는지 모르고 Pod를 넣는다. 노드 메모리가 모자라면 **가장 먼저** 쫓겨난다 | **requests · limits** |

```mermaid
sequenceDiagram
  participant D as kubectl drain worker2
  participant P as PDB (minAvailable 1)
  participant W2 as worker2 (api-a, api-b)
  participant W1 as worker1
  D->>P: api-a 쫓아내도 돼?
  P-->>D: 된다 (Ready 2 → 1)
  D->>W2: api-a 삭제
  W1->>W1: 새 api-c 시작 (약 3초)
  D->>P: api-b 쫓아내도 돼?
  P-->>D: 안 된다 (Ready 1, 최소 1) → 5초 뒤 다시
  W1->>W1: api-c Ready
  D->>P: api-b 쫓아내도 돼?
  P-->>D: 된다 (Ready 2 → 1)
  D->>W2: api-b 삭제 (그동안 api-c가 응답)
```

- PDB는 **자발적 중단**(drain, eviction)만 막는다. 노드가 갑자기 꺼지는 것은 막지 못한다. 그건 replicas 2 + 분산 배치가 맡는다.
- drain은 PDB 때문에 **기다리며 다시 시도**한다 (`Cannot evict pod as it would violate the pod's disruption budget`). 오래 걸릴 뿐 실패가 아니다.

---

## 2. 설계: 파일 · 값 · 테스트

### 2.1 파일

| 파일 | 내용 |
| --- | --- |
| `infra/step3/node/metrics-server.yaml` | metrics-server **v0.9.1** 공식 `components.yaml` 그대로 (+ 머리 주석). `--kubelet-insecure-tls`를 넣지 않는다 (3.3에서 kubelet 서빙 인증서를 클러스터 CA로 서명했다) |
| `infra/step3/check/top-sample.sh` | `kubectl top`을 15초마다 모아 컨테이너별 평균 · 최대와 requests · limits 제안값 출력 |
| `deploy/raw/apps/{dashboard-api,web,sensor-worker}.yaml` | **replicas 2**, 컨테이너(init 포함)마다 **resources**, **topologySpreadConstraints** |
| `deploy/raw/gateway/gateway.yaml` | EnvoyProxy: Envoy **replicas 2**, 같은 분산 규칙, resources, **envoyPDB minAvailable 1** |
| `deploy/raw/pdb/pdb.yaml` | 앱 3개의 PDB **minAvailable 1** (9장에서 적용) |

### 2.2 분산 규칙 (앱 · Envoy 같음)

```yaml
topologySpreadConstraints:
  - topologyKey: kubernetes.io/hostname
    maxSkew: 1                        # 노드 간 개수 차이 1까지
    whenUnsatisfiable: DoNotSchedule  # 어기게 되면 띄우지 않는다
    nodeTaintsPolicy: Honor           # taint 있는 노드(cp, 점검 중 cordon된 노드)는 계산에서 뺀다
    matchLabelKeys: [pod-template-hash]  # 롤링 중 옛 ReplicaSet Pod와 섞어 세지 않는다
    labelSelector: {matchLabels: {app.kubernetes.io/name: <앱>}}
```

| 값 | 이유 |
| --- | --- |
| `DoNotSchedule` | `ScheduleAnyway`는 "되도록"이라 자원 사정에 따라 한 노드에 몰릴 수 있다 |
| `nodeTaintsPolicy: Honor` | 없으면 cordon된 노드도 "0개인 노드"로 세어, 점검 중에 남은 노드에 두 번째 Pod를 못 띄운다 (`Pending`). cp(taint `NoSchedule`)도 같은 이유로 뺀다 |
| `matchLabelKeys: [pod-template-hash]` | 롤링 중에는 옛 Pod 2개 + 새 Pod가 함께 있다. 같이 세면 새 Pod 자리가 엉뚱하게 막힌다 |

### 2.3 requests · limits 원칙

| 자원 | 정하는 법 | 이유 |
| --- | --- | --- |
| CPU request | 실측 최대 × 1.5 (10m 단위, 최소 10m) | 스케줄러가 자리를 잡는 기준 + 노드가 바쁠 때 나눠 받는 비율 |
| CPU limit | **두지 않는다** | CPU는 모자라면 느려질 뿐(죽지 않음). limit을 두면 남는 CPU가 있어도 잘려(스로틀) api 시작(약 3초)과 응답이 느려진다 |
| memory request = limit | 실측 최대 × 1.5 (16Mi 단위, 최소 32Mi) | 메모리는 모자라면 죽는다. request = limit이면 예약한 만큼만 쓰므로 노드가 넘치지 않는다. 넘으면 **그 컨테이너만** OOMKilled (노드의 다른 Pod는 안전) |
| → QoS | **Burstable** | Guaranteed는 CPU limit = request가 필요하다 (위 이유로 두지 않음) |

**6장 전까지 Git에 들어 있는 값은 실측 전 시작값**이다:

| 컨테이너 | CPU request | memory request = limit |
| --- | --- | --- |
| dashboard-api (+ init `check-dynamodb`) | 50m | 160Mi |
| sensor-worker (init 50m · 160Mi) | 30m | 160Mi |
| web (init `render-nginx-conf` 10m · 16Mi) | 10m | 32Mi |
| envoy (Envoy Gateway 기본값 100m · 512Mi) | 50m | 256Mi |

### 2.4 테스트 (세 번 모두 같은 방법)

**노드 점검 시나리오** = `maint` 함수: `probe-loop.sh`로 요청을 계속 보내면서 **worker1 drain → 20초 → uncordon → worker2 drain → 20초 → uncordon**. 실제 노드 점검처럼 한 대씩 차례로 한다.

| 측정 | 설정 | 볼 것 |
| --- | --- | --- |
| 5장 `maint-base` | 지금 그대로 (1개씩) | 실패 수 · 어느 drain에서 |
| 8장 `maint-nopdb` | replicas 2 + 분산, PDB 없음 | 첫 drain 0, **두 번째 drain에서 실패** |
| 9장 `maint-pdb` | + PDB (앱 · Envoy) | **실패 0**, drain이 기다린 시간, 빠진 seq 0 |

---

## 3. 도구 준비 · metrics-server 설치

### 3.1 함수 만들기

```bash
cd ~/iot-cloud/iot-app
GW="http://$(ssh -G worker1 | awk '/^hostname /{print $2}'):30080"; echo "$GW"

# 앱 · Envoy Pod가 어느 노드에 있는지
where() {
  ssh cp 'kubectl get pods -n iot --field-selector=status.phase=Running -o custom-columns=POD:.metadata.name,NODE:.spec.nodeName,READY:.status.containerStatuses[0].ready --no-headers
          kubectl get pods -n envoy-gateway-system -l gateway.envoyproxy.io/owning-gateway-name=iot-gw -o custom-columns=POD:.metadata.name,NODE:.spec.nodeName,READY:.status.containerStatuses[0].ready --no-headers' | sort -k2,2 -k1,1
}

# 노드 점검: 요청을 보내면서 worker1 → worker2를 차례로 drain · uncordon. $1 = 이름표
maint() {
  bash infra/step3/check/probe-loop.sh -d 900 -l "$1" -u "$GW" > "/tmp/probe-$1.log" 2>&1 &
  local p=$!
  sleep 5
  for n in worker1 worker2; do
    echo "== drain $n  $(date +%T)"
    ssh cp "time kubectl drain $n --ignore-daemonsets --delete-emptydir-data --timeout=5m 2>&1 | grep -E 'cordoned|evicting|evicted|Cannot evict|drained|error'"
    where; sleep 20
    echo "== uncordon $n  $(date +%T)"
    ssh cp "kubectl uncordon $n"; sleep 20
  done
  kill -INT "$p"; wait "$p"
  grep '실패  ' "/tmp/probe-$1.log" | head -n 30
  sed -n '/== probe-loop 결과/,$p' "/tmp/probe-$1.log"
}

# 몰린 Pod를 노드마다 1개로 되돌리기 (uncordon만으로는 돌아오지 않는다)
rebalance() {
  ssh cp 'kubectl rollout restart -n iot deploy/dashboard-api deploy/web deploy/sensor-worker >/dev/null
          for d in dashboard-api web sensor-worker; do kubectl rollout status -n iot deploy/$d --timeout=3m; done
          sel=gateway.envoyproxy.io/owning-gateway-name=iot-gw
          dup=$(kubectl get pods -n envoy-gateway-system -l $sel -o jsonpath="{range .items[*]}{.spec.nodeName}{\"\n\"}{end}" | sort | uniq -d)
          if [ -n "$dup" ]; then kubectl get pods -n envoy-gateway-system -l $sel --field-selector spec.nodeName=$dup -o name | head -n 1 | xargs kubectl delete -n envoy-gateway-system; fi
          kubectl rollout status -n envoy-gateway-system deploy/envoy-iot-gw --timeout=3m'
  where
}
```

아무 출력이 없고 `GW` 주소만 나오면 성공 (함수만 만들었다).

- `maint`의 `probe-loop.sh`는 900초를 잡아 두고, 점검이 끝나면 `kill -INT`로 멈춰 그때까지의 결과를 낸다.
- drain 옵션: `--ignore-daemonsets` (calico-node · kube-proxy는 노드마다 있어야 하므로 남김), `--delete-emptydir-data` (api · web · worker는 `/tmp` · nginx 설정용 emptyDir을 쓴다. 다시 만들어지는 임시 공간이라 지워도 된다).

### 3.2 metrics-server

kubelet 서빙 인증서 요청이 밀려 있으면 metrics-server가 노드에 붙지 못한다. 먼저 본다:

```bash
ssh cp 'kubectl get csr --no-headers 2>/dev/null | grep -c Pending'
```

**이렇게 보이면 성공**: **`0`**. 1 이상이면 11장 (3.3의 승인 명령).

```bash
scp infra/step3/node/metrics-server.yaml cp:k8s/
ssh cp 'kubectl apply -f k8s/metrics-server.yaml && kubectl -n kube-system rollout status deploy/metrics-server --timeout=3m'
ssh cp 'kubectl get apiservice v1beta1.metrics.k8s.io'
sleep 30
ssh cp 'kubectl top nodes; kubectl top pods -n iot --containers'
```

**이렇게 보이면 성공**:

```txt
serviceaccount/metrics-server created
...
apiservice.apiregistration.k8s.io/v1beta1.metrics.k8s.io created
deployment "metrics-server" successfully rolled out
NAME                     SERVICE                      AVAILABLE   AGE
v1beta1.metrics.k8s.io   kube-system/metrics-server   True        40s
NAME      CPU(cores)   CPU(%)   MEMORY(bytes)   MEMORY(%)
cp        180m         9%       1350Mi          38%
worker1   60m          3%       900Mi           25%
worker2   70m          3%       950Mi           26%
POD                              NAME            CPU(cores)   MEMORY(bytes)
dashboard-api-xxxxxxxxx-xxxxx    dashboard-api   3m           70Mi
sensor-worker-xxxxxxxxxx-xxxxx   sensor-worker   2m           65Mi
web-xxxxxxxxxx-xxxxx             web             1m           5Mi
```

| 보이는 것 | 뜻 |
| --- | --- |
| APIService **`AVAILABLE True`** | apiserver가 `metrics.k8s.io` 요청을 metrics-server로 넘긴다 (3.2의 front-proxy 인증서를 이때 쓴다) |
| `kubectl top nodes` 3줄 | metrics-server가 세 노드의 kubelet(10250)에 붙었다. 노드 내부 IP(`192.168.56.x`)로 붙어 인증서 확인이 통과했다 |
| 숫자는 15초 평균 | 순간값이 아니다. 시작할 때 잠깐 치솟는 CPU는 잘 안 보인다 |

---

## 4. 실측: 자원 사용량

실제와 비슷한 부하(simulator 켬 + `probe-loop.sh`로 API · 화면 요청)를 주고 3분 동안 모은다.

```bash
cd ~/iot-cloud/iot-app/simulator && source ../.venv/bin/activate && set -a && source ~/.iot-step3/sim.env && set +a
nohup python -m sim --publisher mqtt --no-console > ~/.iot-step3/sim.log 2>&1 &
deactivate; cd ~/iot-cloud/iot-app; sleep 20

bash infra/step3/check/probe-loop.sh -d 200 -l top-load -u "$GW" > /tmp/probe-top.log 2>&1 & P=$!
bash infra/step3/check/top-sample.sh -d 180 -i 15
wait $P; sed -n '/== probe-loop 결과/,$p' /tmp/probe-top.log
pkill -f 'python -m sim'; sleep 2; pgrep -f 'python -m sim' || echo "simulator 꺼짐"
```

**이렇게 보이면 성공** (숫자는 예시):

```txt
top-sample: 15초마다 12번 (약 180초) → /home/python/.iot-step3/top-20261120-170102.txt
  12/12
ns                     앱                컨테이너               n    CPU 평균     최대      메모리 평균      최대  │ 제안 cpu req  mem req=limit
envoy-gateway-system   envoy-gateway    envoy-gateway     12       2m     4m        45Mi    46Mi  │     10m         80Mi
envoy-gateway-system   envoy-iot-gw     envoy             12       4m     6m        38Mi    40Mi  │     10m         64Mi
envoy-gateway-system   envoy-iot-gw     shutdown-manager  12       1m     1m         9Mi     9Mi  │     10m         32Mi
iot                    dashboard-api    dashboard-api     12       6m     9m        72Mi    74Mi  │     20m        112Mi
iot                    sensor-worker    sensor-worker     12       3m     5m        66Mi    67Mi  │     10m        112Mi
iot                    web              web               12       1m     1m         6Mi     6Mi  │     10m         32Mi
(n = 모은 횟수, 같은 앱의 Pod 여러 개는 합쳐서 셈. 제안값은 최대 × 1.5)
...
합계          요청 8xx · 실패 0
simulator 꺼짐
```

- `n`이 12가 아니면 그 사이 Pod가 바뀌었거나 top이 잠깐 실패한 것이다 (그래도 쓸 수 있다).
- `envoy-gateway`(컨트롤러)는 3.8의 Helm 설치 그대로 둔다 (데이터 경로가 아니라 이번 점검 대상이 아니다).

지금의 QoS와 노드에 예약된 자원:

```bash
ssh cp 'kubectl get pods -n iot --field-selector=status.phase=Running -o custom-columns=POD:.metadata.name,QOS:.status.qosClass,NODE:.spec.nodeName
        kubectl get pods -n envoy-gateway-system -o custom-columns=POD:.metadata.name,QOS:.status.qosClass,NODE:.spec.nodeName
        for n in worker1 worker2; do echo "== $n"; kubectl describe node $n | sed -n "/Allocated resources/,/Events/p" | sed -n "4,6p"; done'
```

**이렇게 보이면 성공**:

```txt
POD                              QOS          NODE
dashboard-api-xxxxxxxxx-xxxxx    BestEffort   worker2
sensor-worker-xxxxxxxxxx-xxxxx   BestEffort   worker2
web-xxxxxxxxxx-xxxxx             BestEffort   worker1
POD                              QOS          NODE
envoy-gateway-xxxxxxxxx-xxxxx    Burstable    worker2
envoy-iot-gw-xxxxxxxxx-xxxxx     Burstable    worker1
== worker1
  cpu                350m (18%)   0 (0%)
  memory             640Mi (17%)  ...
...
```

| 보이는 것 | 뜻 |
| --- | --- |
| 앱 3개 **`BestEffort`** | requests · limits가 하나도 없다. 노드 메모리가 모자라면 **가장 먼저** 쫓겨나고, 스케줄러는 이 Pod가 쓰는 자원을 0으로 본다 |
| Envoy `Burstable` | Envoy Gateway가 기본값 request(cpu 100m · memory 512Mi)를 넣었다. 실측(약 40Mi)의 10배 넘게 예약 중 |
| `Allocated resources` | 노드에 **예약된** 자원 (실제 사용량이 아님). 7장 뒤에 다시 본다 |

---

## 5. 기준선: 지금 그대로 노드 점검

앱 · Envoy가 1개씩인 지금 상태로 worker1 → worker2를 차례로 점검한다. 시작 전 위치를 적어 둔다:

```bash
where
maint maint-base
```

**이렇게 보이면 성공** (실패 수 · 시각은 매번 다르다):

```txt
dashboard-api-xxxxxxxxx-xxxxx   worker2   true
envoy-iot-gw-xxxxxxxxx-xxxxx    worker1   true
sensor-worker-xxxxxxxxxx-xxxxx  worker2   true
web-xxxxxxxxxx-xxxxx            worker1   true
== drain worker1  17:10:05
node/worker1 cordoned
evicting pod envoy-gateway-system/envoy-iot-gw-xxxxxxxxx-xxxxx
evicting pod iot/web-xxxxxxxxxx-xxxxx
pod/web-xxxxxxxxxx-xxxxx evicted
pod/envoy-iot-gw-xxxxxxxxx-xxxxx evicted
node/worker1 drained
real	0m14.2s
...
== drain worker2  17:11:20
...
17:10:06.4xx  실패  /  503
...
17:11:21.xxx  실패  /api/sensors  503
...
== probe-loop 결과 (maint-base) ==
/api/sensors  요청 3xx · 실패 1x
/             요청 3xx · 실패 x
합계          요청 7xx · 실패 xx
```

| 보이는 것 | 뜻 |
| --- | --- |
| drain마다 그 노드의 앱 · Envoy가 쫓겨남 | 1개뿐이라 **새 Pod가 Ready가 될 때까지 받을 곳이 없다**. 3.9의 롤링(새것 먼저)과 달리 eviction은 **옛것을 먼저 지운다** |
| `/api` 실패가 몇 초 몰림 | dashboard-api 새 Pod가 init(`check-dynamodb`) + 시작 약 3초를 지나 Ready가 되기까지 |
| `000` (연결 실패)가 있다면 | Envoy가 쫓겨나 NodePort 뒤에 받을 Envoy가 없던 순간 |
| 점검이 끝나면 모두 worker1 | worker2를 비울 때 옮겨 갈 곳이 worker1뿐이었다. uncordon해도 돌아오지 않는다 |

> 이 실패 수가 이번 단계의 **기준선**이다. 시각을 보면 어느 drain에서 어느 경로가 실패했는지 알 수 있다.

---

## 6. requests · limits 값 정하기

4장의 **제안값**과 2.3의 **Git 시작값**을 비교한다.

| 비교 | 할 일 |
| --- | --- |
| 제안 ≤ Git 값 (대부분) | 그대로 7장. 여유가 큰 것은 아래 규칙으로 줄일 수 있다 |
| 메모리 제안 > Git 값 | **반드시** Git 값을 제안값 이상으로 올린다 (안 그러면 OOMKilled) |
| Envoy 메모리 | 제안이 64Mi 근처면 Git 256Mi는 넉넉하다. 연결 · 설정이 늘면 커지므로 줄여도 128Mi 아래로는 내리지 않는다 |

- 4장에서 보이지 않는 것: **시작할 때의 순간 CPU**(15초 평균에 묻힘), **init container**(몇 초 만에 끝나 top에 안 잡힘). init은 같은 이미지의 본 컨테이너 값을 그대로 쓴다 (`check-dynamodb` = Python + boto3).
- Git 값을 바꿨다면 `deploy/raw/apps/*.yaml` · `deploy/raw/gateway/gateway.yaml`의 `resources`를 고친 뒤 7장으로 간다. 실측 결과를 보내 주면 runbook과 Git 값을 실측으로 바꾼다 (3.9 5.1처럼).

---

## 7. 적용: 자원 · replicas 2 · 분산 배치

### 7.1 적용

```bash
cd ~/iot-cloud/iot-app
ssh cp 'rm -rf ~/k8s/raw' && scp -r deploy/raw cp:k8s/
ssh cp 'kubectl apply -f k8s/raw/apps/ && kubectl apply -f k8s/raw/gateway/gateway.yaml'
ssh cp 'for d in sensor-worker dashboard-api web; do kubectl rollout status -n iot deploy/$d --timeout=5m; done; sleep 10; kubectl rollout status -n envoy-gateway-system deploy/envoy-iot-gw --timeout=5m'
where
```

**이렇게 보이면 성공**:

```txt
configmap/web-nginx-template unchanged
deployment.apps/dashboard-api configured
...
envoyproxy.gateway.envoyproxy.io/iot-proxy configured
gateway.gateway.networking.k8s.io/iot-gw unchanged
...
deployment "envoy-iot-gw" successfully rolled out
dashboard-api-yyyyyyyyy-aaaaa   worker1   true
envoy-iot-gw-yyyyyyyyy-aaaaa    worker1   true
sensor-worker-yyyyyyyyyy-aaaaa  worker1   true
web-yyyyyyyyyy-aaaaa            worker1   true
dashboard-api-yyyyyyyyy-bbbbb   worker2   true
envoy-iot-gw-yyyyyyyyy-bbbbb    worker2   true
sensor-worker-yyyyyyyyyy-bbbbb  worker2   true
web-yyyyyyyyyy-bbbbb            worker2   true
```

- **앱 3개 · Envoy 모두 worker1에 1개, worker2에 1개** = 분산 규칙대로. cp에는 하나도 없다 (`nodeTaintsPolicy: Honor`로 계산에서 빠짐 + taint).
- 몰려 있으면 `rebalance` 한 번 (11장).

### 7.2 확인: QoS · 예약 · PDB 없음

```bash
ssh cp 'kubectl get pods -n iot --field-selector=status.phase=Running -o custom-columns=POD:.metadata.name,QOS:.status.qosClass --no-headers | sort -u -k2
        kubectl get pods -n envoy-gateway-system -l gateway.envoyproxy.io/owning-gateway-name=iot-gw -o jsonpath="{range .items[*]}{.metadata.name} {.status.qosClass} {.spec.containers[0].resources}{\"\n\"}{end}"
        for n in worker1 worker2; do echo "== $n"; kubectl describe node $n | sed -n "/Allocated resources/,/Events/p" | sed -n "4,6p"; done
        kubectl get pdb -A'
```

**이렇게 보이면 성공**:

```txt
dashboard-api-yyyyyyyyy-aaaaa    Burstable
...
envoy-iot-gw-yyyyyyyyy-aaaaa Burstable {"limits":{"memory":"256Mi"},"requests":{"cpu":"50m","memory":"256Mi"}}
...
== worker1
  cpu                4xxm (2x%)   0 (0%)
  memory             1xxxMi (3x%) 6xxMi (1x%)
...
No resources found
```

| 보이는 것 | 뜻 |
| --- | --- |
| 앱 **`Burstable`** | requests가 생겼고 CPU limit은 없다 (2.3) |
| Envoy `requests` cpu 50m · memory 256Mi | 기본값(100m · 512Mi)에서 줄었다 |
| `Allocated resources` | 노드마다 예약이 생겼다. **memory limits 합계**가 노드 메모리보다 훨씬 작으면 메모리가 넘칠 일이 없다 |
| **`No resources found`** (PDB 없음) | 아직 PDB가 없다. 그런데 Envoy PDB는 `gateway.yaml`에 들어 있으므로 Envoy Gateway가 곧 만든다 → 8장에서 잠깐 뺀다 |

### 7.3 롤링은 그대로 무중단인가

replicas 2가 되어 교체할 Pod가 2배다. 3.9의 `measure`를 다시 정의해 확인한다:

```bash
measure() {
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
measure rolling-r2
where
```

**이렇게 보이면 성공**: **`실패 0`**, `real` 약 20초 (3.9의 11초보다 김: Pod 2개를 하나씩 바꾼다), 끝나고 다시 노드마다 1개씩.

---

## 8. 노드 점검 ② PDB 없음

### 8.1 Envoy PDB 잠깐 빼기

`gateway.yaml`의 `envoyPDB`를 **클러스터에서만** 지운다 (Git 파일은 그대로. 9장 apply로 돌아온다):

```bash
ssh cp "kubectl patch envoyproxy -n iot iot-proxy --type json -p '[{\"op\":\"remove\",\"path\":\"/spec/provider/kubernetes/envoyPDB\"}]'"
sleep 10; ssh cp 'kubectl get pdb -A'
```

**이렇게 보이면 성공**: `envoyproxy... patched`, **`No resources found`** (Envoy Gateway가 PDB를 지웠다).

### 8.2 점검

```bash
where
maint maint-nopdb
```

**이렇게 보이면 성공** (첫 drain은 0, 두 번째 drain에서 실패):

```txt
== drain worker1  17:30:05
node/worker1 cordoned
evicting pod iot/dashboard-api-yyyyyyyyy-aaaaa
evicting pod iot/web-yyyyyyyyyy-aaaaa
evicting pod iot/sensor-worker-yyyyyyyyyy-aaaaa
evicting pod envoy-gateway-system/envoy-iot-gw-yyyyyyyyy-aaaaa
...
node/worker1 drained
dashboard-api-yyyyyyyyy-bbbbb   worker2   true
dashboard-api-yyyyyyyyy-ccccc   worker2   true
...
== uncordon worker1  17:30:45
node/worker1 uncordoned
== drain worker2  17:31:05
node/worker2 cordoned
evicting pod iot/dashboard-api-yyyyyyyyy-bbbbb
evicting pod iot/dashboard-api-yyyyyyyyy-ccccc
...
17:31:06.xxx  실패  /api/sensors  503
...
== probe-loop 결과 (maint-nopdb) ==
합계          요청 xxx · 실패 xx
```

| 보이는 것 | 뜻 |
| --- | --- |
| worker1 drain 때 **실패 없음** | worker2의 다른 하나가 받았다 (replicas 2 + 분산) |
| worker1 drain 뒤 **둘 다 worker2** | 쫓겨난 Pod가 worker2로 갔다. worker1은 cordon(taint) → `nodeTaintsPolicy: Honor`로 계산에서 빠져 worker2에 두 번째를 띄울 수 있었다 |
| uncordon 뒤에도 그대로 worker2 | Kubernetes는 이미 떠 있는 Pod를 다시 나누지 않는다 |
| worker2 drain에서 **둘 다 동시에 쫓겨남 → 실패** | PDB가 없으니 drain이 한꺼번에 내보냈다. 새 Pod 2개가 worker1에서 Ready가 될 때까지 받을 곳이 없다 |

### 8.3 다시 나누기

```bash
rebalance
```

**이렇게 보이면 성공**: 롤아웃 3개 · Envoy 하나 삭제 뒤, `where` 결과가 다시 **노드마다 1개씩**.

---

## 9. 노드 점검 ③ PDB 있음

### 9.1 PDB 넣기

```bash
ssh cp 'kubectl apply -f k8s/raw/pdb/pdb.yaml && kubectl apply -f k8s/raw/gateway/gateway.yaml'
sleep 10; ssh cp 'kubectl get pdb -A'
```

**이렇게 보이면 성공**:

```txt
poddisruptionbudget.policy/dashboard-api created
poddisruptionbudget.policy/web created
poddisruptionbudget.policy/sensor-worker created
...
envoyproxy.gateway.envoyproxy.io/iot-proxy configured
NAMESPACE              NAME            MIN AVAILABLE   MAX UNAVAILABLE   ALLOWED DISRUPTIONS   AGE
envoy-gateway-system   envoy-iot-gw    1               N/A               1                     8s
iot                    dashboard-api   1               N/A               1                     10s
iot                    sensor-worker   1               N/A               1                     10s
iot                    web             1               N/A               1                     10s
```

- **`ALLOWED DISRUPTIONS 1`** = 지금 Ready 2개 중 1개까지는 쫓아내도 된다. 하나를 쫓아내면 새것이 Ready가 될 때까지 **0**이 된다.
- Envoy PDB 이름은 Envoy Gateway가 정한다 (내 화면과 다를 수 있다).

### 9.2 점검 (simulator도 켜고 데이터 누락까지 본다)

```bash
cd ~/iot-cloud/iot-app/simulator && source ../.venv/bin/activate && set -a && source ~/.iot-step3/sim.env && set +a
nohup python -m sim --publisher mqtt --no-console > ~/.iot-step3/sim.log 2>&1 &
deactivate; cd ~/iot-cloud/iot-app
START=$(date +%H:%M:%S); sleep 20
where
maint maint-pdb
sleep 20; pkill -f 'python -m sim'; END=$(date +%H:%M:%S); echo "simulator 끔 $END"; sleep 30
.venv/bin/python infra/step3/check/check-seq.py --start "$START" --end "$END"
for q in iot-ingest-queue iot-ingest-dlq; do v=$(aws sqs get-queue-attributes --queue-url "$(aws sqs get-queue-url --queue-name $q --query QueueUrl --output text | tr -d '\r')" --attribute-names ApproximateNumberOfMessages ApproximateNumberOfMessagesNotVisible --query 'Attributes.[ApproximateNumberOfMessages,ApproximateNumberOfMessagesNotVisible]' --output text | tr -d '\r'); printf '%-18s %s\n' "$q" "$v"; done
```

**이렇게 보이면 성공**:

```txt
== drain worker1  17:50:05
node/worker1 cordoned
evicting pod iot/dashboard-api-zzzzzzzzz-aaaaa
...
node/worker1 drained
real	0m1x.xs
...
== drain worker2  17:51:10
node/worker2 cordoned
evicting pod iot/dashboard-api-zzzzzzzzz-bbbbb
evicting pod iot/dashboard-api-zzzzzzzzz-ccccc
error when evicting pods/"dashboard-api-zzzzzzzzz-ccccc" -n "iot" (will retry after 5s): Cannot evict pod as it would violate the pod's disruption budget.
...
pod/dashboard-api-zzzzzzzzz-ccccc evicted
node/worker2 drained
real	0m3x.xs
...
== probe-loop 결과 (maint-pdb) ==
/api/sensors  요청 xxx · 실패 0
/             요청 xxx · 실패 0
합계          요청 xxx · 실패 0
simulator 끔 17:52:30
...
합계 xxx건 · 빠진 seq 0
iot-ingest-queue   0	0
iot-ingest-dlq     0	0
```

| 보이는 것 | 뜻 |
| --- | --- |
| **`Cannot evict pod as it would violate the pod's disruption budget`** | 두 번째 Pod는 첫 번째의 대체 Pod가 worker1에서 Ready가 될 때까지 기다렸다. **실패가 아니다** (drain이 5초마다 다시 시도) |
| worker2 drain `real`이 길어짐 | 기다린 만큼. 점검은 조금 느려지고 서비스는 끊기지 않는다 |
| **`실패 0`** | 노드 두 대를 차례로 비우는 동안 밖에서 본 요청이 하나도 실패하지 않았다. **3.10 완료 기준** |
| **`빠진 seq 0`**, 큐 · DLQ 0 | sensor-worker 2개가 모두 옮겨지는 동안에도 데이터가 빠지지 않았다 |

### 9.3 다시 나누기 · 정리

```bash
rebalance
cat ~/.iot-step3/probe-summary.txt | grep -E 'maint|rolling-r2|top-load'
```

**이렇게 보이면 성공**: 노드마다 1개씩, 요약에 `top-load` · `maint-base` · `rolling-r2` · `maint-nopdb` · `maint-pdb` 줄.

---

## 10. 단계를 마칠 때: 요금 멈추기

```bash
cd ~/iot-cloud/iot-app
bash infra/step3/stop-step.sh
```

**이렇게 보이면 성공** (끝 부분): `EBS 볼륨 3개 · 90GB`, `Elastic IP 0개`, `NAT Gateway 0개`, `Load Balancer 0개`, `SQS 메시지 본 큐 0 · DLQ 0`, **`끝: 시간당 요금 없음`**.

- 노드가 꺼졌다 켜지면 Pod가 다시 배치된다. 다음에 켰을 때 몰려 있으면 `rebalance` 한 번.
- metrics-server · PDB · 분산 규칙은 etcd에 있으므로 그대로 돌아온다.

---

## 11. 문제 해결

| 증상 | 원인 | 해결 |
| --- | --- | --- |
| 3.2 `Pending` CSR 1 이상 | kubelet 서빙 인증서 갱신 요청이 승인 대기 | `ssh cp 'kubectl get csr'`에서 `kubelet-serving` Pending 이름 확인 후 `kubectl certificate approve <이름>` (3.3) |
| 3.2 APIService `AVAILABLE False` (`FailedDiscoveryCheck`) | apiserver → metrics-server 연결 실패 | `kubectl -n kube-system logs deploy/metrics-server`. Pod가 `Running`인지, cp에 calico-node가 있는지 (3.4) |
| `kubectl top` `error: metrics not available yet` | 첫 수집 전 | 30초 더 기다린다 |
| metrics-server 로그 `x509: cannot validate certificate for ... because it doesn't contain any IP SANs` | 서빙 인증서가 아닌 자체 서명 인증서로 붙음 | CSR 승인 확인 (3.3). `--kubelet-insecure-tls`는 넣지 않는다 |
| 4장 `모인 값이 없다` | top 실패 | 3.2부터 |
| 7.1 Pod가 `Pending` (`didn't match pod topology spread constraints`) | 분산 규칙을 지킬 노드가 없음 (worker 하나가 cordon 상태 등) | `ssh cp kubectl get nodes`에 `SchedulingDisabled`가 있으면 `kubectl uncordon`. `nodeTaintsPolicy: Honor`가 빠지지 않았는지 |
| 7.1 Pod가 `Pending` (`Insufficient memory`) | requests 합이 노드보다 큼 | 6장 값을 줄이거나, Envoy 기본값(512Mi)이 남아 있는지 7.2로 확인 |
| 7.1 · 9장 Pod `OOMKilled` · 재시작 늘어남 | memory limit이 실제보다 작음 | `kubectl describe pod`의 `Last State: Terminated (OOMKilled)`. 6장 값을 올린다 |
| 7.1 Pod가 한 노드에 몰림 | 롤링 때 다른 노드 자리가 없었음 | `rebalance` |
| `maint`에서 drain이 5분 넘게 멈춤 | PDB를 만족 못 함 (대체 Pod가 Ready가 안 됨) | `where`, `kubectl get pdb -A`(`ALLOWED DISRUPTIONS 0`), 새 Pod의 `describe` (Pending 이유) |
| drain `cannot delete Pods with local storage` | `--delete-emptydir-data` 빠짐 | `maint` 함수를 다시 붙여 넣는다 |
| drain `cannot delete Pods not managed by ReplicationController...` | Deployment 없이 만든 Pod (끝나지 않은 verify Job 등) | `kubectl get pods -A -o wide --field-selector spec.nodeName=<노드>`로 확인 후 정리 |
| 점검 뒤 노드가 `SchedulingDisabled`로 남음 | `maint` 중간에 끊김 | `ssh cp 'kubectl uncordon worker1 worker2'` |
| 9장 실패가 있음 | 실패 시각이 어느 drain 쪽인지 | Envoy 쪽이면 `000`, 앱 쪽이면 `503`. `kubectl get pdb -A`로 4개 모두 있었는지, `where`로 시작 때 노드마다 1개였는지 |
| 실패가 DNS 쪽 같음 (`/api` `500`) | CoreDNS가 점검 노드에 있다가 옮겨짐 | 0장에서 본 CoreDNS 위치. worker에 있었다면 결과에 함께 적는다 (CoreDNS PDB는 이번 범위 밖) |
| 8.1 PDB가 안 지워짐 | Envoy Gateway가 아직 반영 안 함 | 10초 더 기다린다. 남아 있으면 `kubectl get pdb -n envoy-gateway-system`의 이름으로 지운다 |

---

## 12. 결과 요약

### 완료 기준

| 확인 | 기준 | 어디서 |
| --- | --- | --- |
| metrics-server | APIService `True`, `kubectl top nodes` 3대 | 3.2 |
| 실측 | 컨테이너별 평균 · 최대 · 제안값 | 4장 |
| 기준선 | `maint-base` 실패 수 | 5장 |
| 적용 | 앱 · Envoy 노드마다 1개, QoS `Burstable`, 롤링 `rolling-r2` 실패 0 | 7장 |
| PDB 없음 | `maint-nopdb` 두 번째 drain에서 실패 | 8장 |
| **PDB 있음** | **`maint-pdb` 실패 0**, `Cannot evict ... disruption budget` 대기, **빠진 seq 0** | 9장 |
| 정리 | `stop-step.sh` 끝에 **`시간당 요금 없음`** | 10장 |

### 상태 (시작 → 끝)

| 항목 | 시작 (3.9 끝) | 끝 (3.10) |
| --- | --- | --- |
| 자원 측정 | 없음 | metrics-server v0.9.1 (`kubectl top`) |
| 앱 개수 | 1개씩 | **2개씩**, 노드마다 1개 (topologySpread) |
| 앱 QoS | `BestEffort` | **`Burstable`** (CPU request, memory request = limit) |
| Envoy | 1개, 기본값 100m · 512Mi | **2개**, 노드마다 1개, 50m · 256Mi |
| PDB | 없음 | 앱 3개 + Envoy **minAvailable 1** |
| 측정 도구 | `probe-loop.sh` · `check-seq.py` | + `top-sample.sh` |
| AWS | 변화 없음 | 변화 없음 |

### 실제 실행 결과 (실행 후 채움)

| 항목 | 결과 |
| --- | --- |
| 실행 날짜 | |
| 실측 최대 (api · web · worker · envoy) CPU / 메모리 | |
| 정한 값 (requests · limits) | |
| `maint-base` 실패 · 어느 drain | |
| `rolling-r2` 실패 · 교체 시간 | |
| `maint-nopdb` 실패 · 어느 drain | |
| `maint-pdb` 실패 · worker2 drain 시간 · 빠진 seq | |

다음 단계: **3.11 전용 ServiceAccount와 최소 권한**.
