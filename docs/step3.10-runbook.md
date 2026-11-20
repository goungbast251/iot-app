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

> **3~10장 출력은 모두 11/20 실제 결과다.** 9장 `maint-pdb`에서 web 경로 4건 실패가 남아 9.4에서 원인을 확인한다. **requests · limits 값은 4장 실측으로 정했다** (6장).<br />Pod 이름 뒤 글자 · 시각 · 요청 수는 내 화면과 다르다. **굵은 글자**가 같으면 성공이다.<br />화면 그림을 노션에 올릴 때 **계정 ID는 가린다**. 노드 공인 IP는 보여도 된다.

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
- 9\. 노드 점검 ③ PDB 있음 (9.4 남은 실패 원인 확인)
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
| CoreDNS 위치 | `ssh cp 'kubectl get pods -n kube-system -l k8s-app=kube-dns -o wide'` | 어느 노드인지 적어 둔다 (worker에 있으면 점검 때 함께 옮겨진다, 11장). 11/20에는 **2개 모두 worker1** (4장 예약 합계와도 맞는다) |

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
| `infra/step3/node/envoy-gateway-values.yaml` | Envoy Gateway **컨트롤러** Helm 값: replicas 2, 분산 규칙, PDB minAvailable 1 (9.4에서 적용) |
| `infra/step3/check/envoy-why.py` | 9.4.5: probe-loop 실패 요청을 Envoy 접근 로그에서 찾아 어느 Pod로 갔고 그 Pod가 그때 어떤 상태였는지 출력 |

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

**Git에 들어 있는 값 = 4장 실측으로 정한 값**이다 (정한 과정은 6장):

| 컨테이너 | 실측 최대 CPU / 메모리 | CPU request | memory request = limit |
| --- | --- | --- | --- |
| dashboard-api (+ init `check-dynamodb`) | 28m / 65Mi | 50m | 112Mi |
| sensor-worker (+ init `check-dynamodb`) | 9m / 48Mi | 20m | 80Mi |
| web | 1m / 3Mi | 10m | 32Mi |
| web init `render-nginx-conf` | top에 안 잡힘 | 10m | 16Mi |
| envoy (Envoy Gateway 기본값 100m · 512Mi) | 7m / 19Mi | 20m | 128Mi |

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
# 공인 IP는 클러스터를 켤 때마다 바뀐다 → start-cluster.sh 뒤에는 이 줄을 꼭 다시 실행한다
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
  if ! kill -0 "$p" 2>/dev/null; then   # probe-loop가 시작하지 못했으면 drain하지 않는다 (GW 주소 확인)
    echo "probe-loop 시작 실패 → 점검하지 않음:"; cat "/tmp/probe-$1.log"; return 1
  fi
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

아무 출력이 없고 `GW` 주소만 나오면 성공 (함수만 만들었다). 내 화면은 `http://43.203.233.250:30080`.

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
Waiting for deployment "metrics-server" rollout to finish: 0 of 1 updated replicas are available...
deployment "metrics-server" successfully rolled out
NAME                     SERVICE                      AVAILABLE                      AGE
v1beta1.metrics.k8s.io   kube-system/metrics-server   False (FailedDiscoveryCheck)   25s
NAME      CPU(cores)   CPU(%)   MEMORY(bytes)   MEMORY(%)
cp        174m         8%       2083Mi          59%
worker1   101m         5%       1190Mi          34%
worker2   84m          4%       1131Mi          32%
POD                              NAME            CPU(cores)   MEMORY(bytes)
dashboard-api-c4999c8bb-kht9b    dashboard-api   10m          65Mi
sensor-worker-77b45f5f84-bwv6h   sensor-worker   1m           48Mi
web-7bd9d8b694-pgpnk             web             1m           2Mi
```

바로 뒤 `AVAILABLE`이 `False (FailedDiscoveryCheck)`여도 괜찮다. 1분쯤 뒤 다시 본다:

```bash
ssh cp 'kubectl get apiservice v1beta1.metrics.k8s.io'
```

**이렇게 보이면 성공**: **`True`** (`AGE` 96s).

| 보이는 것 | 뜻 |
| --- | --- |
| APIService **`AVAILABLE True`** | apiserver가 `metrics.k8s.io` 요청을 metrics-server로 넘긴다 (3.2의 front-proxy 인증서를 이때 쓴다) |
| 처음 `False (FailedDiscoveryCheck)` → 1분 뒤 `True` | rollout은 끝났어도 metrics-server가 첫 수집을 마치기 전에 apiserver가 확인했다. 30초 뒤 `top`이 이미 나왔으니 붙은 것이다 |
| cp 메모리 59% (2083Mi) | etcd · apiserver 등 컨트롤 플레인. 앱은 cp에 올리지 않는다 (taint) |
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

**이렇게 보이면 성공**:

```txt
top-sample: 15초마다 12번 (약 180초) → /home/python/.iot-step3/top-20261120-183618.txt
  12/12
ns                     앱               컨테이너           n    CPU 평균   최대   메모리 평균   최대  │ 제안 cpu req  mem req=limit
envoy-gateway-system   envoy-gateway    envoy-gateway     12      1m     2m      46Mi    46Mi  │     10m          80Mi
envoy-gateway-system   envoy-iot-gw     envoy             12      6m     7m      19Mi    19Mi  │     20m          32Mi
envoy-gateway-system   envoy-iot-gw     shutdown-manager  12      1m     1m      23Mi    23Mi  │     10m          48Mi
iot                    dashboard-api    dashboard-api     12     22m    28m      65Mi    65Mi  │     50m         112Mi
iot                    sensor-worker    sensor-worker     12      8m     9m      48Mi    48Mi  │     20m          80Mi
iot                    web              web               12      1m     1m       2Mi     3Mi  │     10m          32Mi
(n = 모은 횟수, 같은 앱의 Pod 여러 개는 합쳐서 셈. 제안값은 최대 × 1.5)
== probe-loop 결과 (top-load) ==
주소      http://43.203.233.250:30080
시간      18:36:18 ~ 18:39:38
/api/sensors  요청 667 · 실패 0
/             요청 667 · 실패 0
합계          요청 1334 · 실패 0
simulator 꺼짐
```

| 보이는 것 | 뜻 |
| --- | --- |
| dashboard-api CPU 평균 22m · 최대 28m | 앱 중 가장 바쁘다 (요청마다 DynamoDB를 읽는다). 메모리는 3분 내내 65Mi |
| sensor-worker 9m · 48Mi | SQS long poll + 묶음 저장. 부하가 있어도 작다 |
| web 1m · 3Mi | nginx가 정적 파일을 주고 `/api`를 넘길 뿐 → 최소값 |
| envoy 7m · 19Mi | 요청 1334건(초당 약 6.7건)을 넘기는 데 이만큼. 기본 예약 512Mi의 약 4% |
| shutdown-manager 23Mi | envoy보다 메모리를 더 쓴다. Envoy Gateway 기본 request(32Mi) 안이라 그대로 둔다 |
| 실패 0 | 재는 동안 서비스는 정상이었다 |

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
dashboard-api-c4999c8bb-kht9b    BestEffort   worker2
sensor-worker-77b45f5f84-bwv6h   BestEffort   worker2
web-7bd9d8b694-pgpnk             BestEffort   worker2
POD                              QOS         NODE
envoy-gateway-fcd656f6-gp47q     Burstable   worker2
envoy-iot-gw-7867d9544-7swj7     Burstable   worker1
== worker1
  --------           --------     ------
  cpu                560m (28%)   0 (0%)
  memory             684Mi (19%)  340Mi (9%)
== worker2
  --------           --------     ------
  cpu                450m (22%)   0 (0%)
  memory             456Mi (13%)  1Gi (29%)
```

| 보이는 것 | 뜻 |
| --- | --- |
| 앱 3개 **`BestEffort`**, **모두 worker2** | requests · limits가 하나도 없다. 노드 메모리가 모자라면 **가장 먼저** 쫓겨나고, 스케줄러는 이 Pod가 쓰는 자원을 0으로 본다. 게다가 한 노드에 몰려 있어 worker2를 비우면 앱이 한꺼번에 내려간다 |
| Envoy `Burstable` (worker1) | Envoy Gateway가 기본값 request(cpu 100m · memory 512Mi)를 넣었다. 실측 19Mi의 **약 27배**를 예약 중 |
| `Allocated resources` (왼쪽 requests 합, 오른쪽 limits 합) | 노드에 **예약된** 자원 (실제 사용량이 아님). 7장 뒤에 다시 본다 |
| worker1 cpu 560m · memory 684Mi, limits 340Mi | 합이 정확히 맞는 조합: calico-node 250m + **CoreDNS 2개**(100m · 70Mi, limit 170Mi씩) + envoy 100m · 512Mi + shutdown-manager 10m · 32Mi → **CoreDNS가 둘 다 worker1**에 있다 |
| worker2 cpu 450m · memory 456Mi, limits 1Gi | calico-node 250m + envoy-gateway 컨트롤러 100m · 256Mi (limit 1Gi) + metrics-server 100m · 200Mi |

---

## 5. 기준선: 지금 그대로 노드 점검

앱 · Envoy가 1개씩인 지금 상태로 worker1 → worker2를 차례로 점검한다. 시작 전 위치를 적어 둔다:

```bash
where
maint maint-base
```

**이렇게 보이면 성공** (위쪽 drain · `where` 출력은 생략, 끝부분만):

```txt
== uncordon worker2  18:43:41
node/worker2 uncordoned
[1]+  Exit 1                  bash infra/step3/check/probe-loop.sh -d 900 -l "$1" -u "$GW" > "/tmp/probe-$1.log" 2>&1
18:42:09.456  실패  /api/sensors  000
18:42:11.432  실패  /  000
18:42:14.958  실패  /api/sensors  000
18:42:16.931  실패  /  000
18:42:19.112  실패  /api/sensors  000
18:42:21.090  실패  /  000
18:42:23.272  실패  /api/sensors  000
18:43:00.981  실패  /  503
18:43:01.218  실패  /api/sensors  503
18:43:03.191  실패  /  000
18:43:05.371  실패  /api/sensors  000
18:43:07.345  실패  /  000
18:43:09.527  실패  /api/sensors  000
== probe-loop 결과 (maint-base) ==
주소      http://43.203.233.250:30080
시간      18:41:56 ~ 18:44:03
/api/sensors  요청 332 · 실패 7
/             요청 332 · 실패 6
합계          요청 664 · 실패 13
실패 구간   18:42:09.456 ~ 18:43:09.527
실패 코드  000 ×11  503 ×2
(000 = 연결 실패 · 2초 안에 응답 없음, 503 = Envoy가 보낼 곳이 없거나 연결이 끊김)
```

`[1]+ Exit 1`은 `probe-loop.sh`가 실패가 있어 1로 끝났다는 뜻이다 (오류 아님).

시작 위치는 4장 그대로: **앱 3개 worker2**, **Envoy worker1**, CoreDNS 2개 worker1.

| 시각 | 무슨 일 | 실패 |
| --- | --- | --- |
| 18:42:09 ~ 18:42:23 (worker1 drain) | worker1에는 앱이 없고 **Envoy만** 있었다. Envoy가 쫓겨나 새 Envoy가 worker2에서 Ready가 될 때까지 NodePort 뒤에 받을 곳이 없다 → 두 경로 모두 `000` | 7건, 약 16초 |
| 18:43:00 ~ 18:43:09 (worker2 drain) | 이제 앱 3개와 옮겨 온 Envoy가 **모두 worker2**. 앱이 먼저 쫓겨나 Envoy가 보낼 곳이 없고(`503` 2건), 이어 Envoy도 쫓겨났다(`000`) | 6건, 약 10초 |
| 점검 뒤 | 전부 worker1로 옮겨 갔다. uncordon해도 돌아오지 않는다 | |

- **실패 수보다 끊긴 시간**을 본다. `000`은 2초를 기다리다 실패한 것이라 그동안 다음 요청을 보내지 못했다. 13건이지만 끊긴 시간은 합쳐서 약 26초다.
- 13건 중 11건이 `000` = **입구(Envoy)가 없던 시간**이 앱이 없던 시간보다 길다. Envoy가 1개면 앱을 몇 개로 늘려도 이 시간은 그대로다 → 7장에서 Envoy도 2개로 늘린다.
- 첫 drain에서는 앱이 하나도 쫓겨나지 않았는데도 서비스가 끊겼다. 앱만이 아니라 **요청이 지나가는 모든 것**(Envoy)이 점검 대상이다.
- CoreDNS도 worker1에서 옮겨졌지만 DNS 때문으로 보이는 `500`은 없었다 (그 시간은 Envoy가 없어 어차피 `000`).

> **기준선: 요청 664건 중 13건 실패** (`000` ×11, `503` ×2), **두 drain 모두에서 끊김** (약 16초 + 10초). 8 · 9장을 이 숫자와 비교한다.

---

## 6. requests · limits 값 정하기

4장 실측의 제안값(최대 × 1.5, 2.3 원칙)으로 정했다. **Git에 이미 들어 있다** (`git pull`만 하면 된다).

| 컨테이너 | 실측 최대 CPU / 메모리 | 제안 | **정한 값** (CPU req / mem req = limit) | 이유 |
| --- | --- | --- | --- | --- |
| dashboard-api | 28m / 65Mi | 50m / 112Mi | **50m / 112Mi** | 제안 그대로. 메모리 여유 약 1.7배 |
| init `check-dynamodb` (api) | top에 안 잡힘 | - | **50m / 112Mi** | 같은 이미지(Python + boto3)의 본 컨테이너 값 |
| sensor-worker | 9m / 48Mi | 20m / 80Mi | **20m / 80Mi** | 제안 그대로 |
| init `check-dynamodb` (worker) | top에 안 잡힘 | - | **20m / 80Mi** | 같은 이미지의 본 컨테이너 값 (본 컨테이너 48Mi에 boto3가 이미 들어 있다) |
| web | 1m / 3Mi | 10m / 32Mi | **10m / 32Mi** | 최소값 |
| init `render-nginx-conf` | top에 안 잡힘 | - | **10m / 16Mi** | sh · awk · sed를 한 번 돌릴 뿐 |
| envoy | 7m / 19Mi | 20m / 32Mi | **20m / 128Mi** | 메모리는 연결 수 · 라우트 설정이 늘면 커진다. 제안 대신 128Mi (기본 512Mi의 1/4) |
| shutdown-manager | 1m / 23Mi | 10m / 48Mi | 손대지 않음 (Envoy Gateway 기본 10m · 32Mi) | 실측이 기본 request 안이다 |

- 실측보다 작은 값은 하나도 없다. 처음 넣어 둔 시작값(api 160Mi, worker 30m · 160Mi, envoy 50m · 256Mi)보다는 모두 작거나 같다.
- replicas 2로 노드마다 한 벌씩 놓여도 노드 하나에 예약되는 메모리는 api 112 + worker 80 + web 32 + envoy 128 + shutdown-manager 32 = **384Mi**다. 지금 Envoy 하나가 예약한 544Mi(512 + 32)보다 작다.
- 4장에서 보이지 않는 것: **시작할 때의 순간 CPU**(15초 평균에 묻힘)와 **init container**(몇 초 만에 끝나 top에 안 잡힘). CPU는 limit이 없으니 순간적으로 더 써도 잘리지 않는다.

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
Waiting for deployment "sensor-worker" rollout to finish: 1 out of 2 new replicas have been updated...
Waiting for deployment "sensor-worker" rollout to finish: 1 old replicas are pending termination...
deployment "sensor-worker" successfully rolled out
deployment "dashboard-api" successfully rolled out
deployment "web" successfully rolled out
deployment "envoy-iot-gw" successfully rolled out
web-ffb97d9d9-tb6lk              worker1   true
web-ffb97d9d9-2krnw              worker2   true
dashboard-api-859d9cf6f8-wjx9x   worker1   true
envoy-iot-gw-655764c76-npqw8   worker1   true
sensor-worker-57cb767c5d-t87dv   worker1   true
sensor-worker-77b45f5f84-tf7jw   worker1   true
dashboard-api-859d9cf6f8-fj6bq   worker2   true
envoy-iot-gw-655764c76-mwmbx   worker2   true
sensor-worker-57cb767c5d-lgb8p   worker2   true
```

- **앱 3개 · Envoy 모두 worker1에 1개, worker2에 1개** = 분산 규칙대로. cp에는 하나도 없다 (`nodeTaintsPolicy: Honor`로 계산에서 빠짐 + taint).
- 옛 sensor-worker(`77b45f5f84-...`) 하나가 더 보여도 괜찮다. **종료 중인 Pod도 phase가 `Running`**이라 `where`에 잡힌다. rollout status는 종료 중인 Pod를 세지 않아 먼저 끝난다. simulator가 꺼져 있으면 worker는 메시지 없는 SQS long poll(최대 20초)을 끝까지 기다린 뒤 종료하므로 몇십 초 남아 있을 수 있다. 7.2에서 `BestEffort` 줄이 없으면 사라진 것이다.
- 몰려 있으면 `rebalance` 한 번 (11장).

### 7.2 확인: QoS · 예약 · PDB

```bash
ssh cp 'kubectl get pods -n iot --field-selector=status.phase=Running -o custom-columns=POD:.metadata.name,QOS:.status.qosClass --no-headers | sort -u -k2
        kubectl get pods -n envoy-gateway-system -l gateway.envoyproxy.io/owning-gateway-name=iot-gw -o jsonpath="{range .items[*]}{.metadata.name} {.status.qosClass} {.spec.containers[0].resources}{\"\n\"}{end}"
        for n in worker1 worker2; do echo "== $n"; kubectl describe node $n | sed -n "/Allocated resources/,/Events/p" | sed -n "4,6p"; done
        kubectl get pdb -A'
```

**이렇게 보이면 성공**:

```txt
web-ffb97d9d9-2krnw              Burstable
dashboard-api-859d9cf6f8-fj6bq   Burstable
envoy-iot-gw-655764c76-mwmbx Burstable {"limits":{"memory":"128Mi"},"requests":{"cpu":"20m","memory":"128Mi"}}
envoy-iot-gw-655764c76-npqw8 Burstable {"limits":{"memory":"128Mi"},"requests":{"cpu":"20m","memory":"128Mi"}}
== worker1
  --------           --------     ------
  cpu                660m (33%)   0 (0%)
  memory             910Mi (26%)  1546Mi (44%)
== worker2
  --------           --------     ------
  cpu                360m (18%)   0 (0%)
  memory             384Mi (11%)  352Mi (10%)
NAMESPACE              NAME                        MIN AVAILABLE   MAX UNAVAILABLE   ALLOWED DISRUPTIONS   AGE
envoy-gateway-system   envoy-iot-iot-gw-cdec0639   1               N/A               1                     2m32s
kube-system            calico-kube-controllers     N/A             1                 1                     21h
```

| 보이는 것 | 뜻 |
| --- | --- |
| 앱 **`Burstable`**, `BestEffort` 줄 없음 | requests가 생겼고 CPU limit은 없다 (2.3). 7.1에 보이던 옛 sensor-worker도 끝났다. 두 줄로 나오는 건 `sort -u`가 앞 공백까지 비교해서다 (QoS는 둘 다 같다) |
| Envoy 2개 모두 cpu 20m · memory **128Mi** | 기본값(100m · 512Mi)에서 줄었다 (6장) |
| worker2 cpu **360m** · memory **384Mi**, limits 352Mi | calico-node 250m + 앱 한 벌(api 50 + worker 20 + web 10 + envoy 20 + shutdown-manager 10 = 110m). 메모리 112 + 80 + 32 + 128 + 32 = **384Mi, 6장에서 계산한 값 그대로**. limits는 limit이 없는 shutdown-manager를 뺀 352Mi |
| worker1 cpu 660m · memory 910Mi, limits 1546Mi | 앱 한 벌 + 5장 점검 때 worker2에서 옮겨 온 **envoy-gateway 컨트롤러**(100m · 256Mi, limit 1Gi) · **metrics-server**(100m · 200Mi) + **CoreDNS 1개**(100m · 70Mi, limit 170Mi). 합이 정확히 맞는다. 시스템 Pod가 worker1에 몰렸지만 33% · 26%라 여유가 크다 |
| memory limits 합계 44% · 10% | 모든 컨테이너가 limit까지 써도 노드 메모리를 넘지 않는다 |
| Envoy PDB **`envoy-iot-iot-gw-cdec0639`** `ALLOWED DISRUPTIONS 1` | `gateway.yaml`을 apply하자 Envoy Gateway가 **바로** 만들었다 (이름은 Envoy Gateway가 정한다) → 8.1에서 잠깐 뺀다 |
| `calico-kube-controllers` PDB (kube-system, 21h) | 3.4 Calico 설치 때 들어온 것. `MAX UNAVAILABLE 1`이라 drain을 막지 않는다. 이번 단계와 상관없다 |

> CoreDNS는 5장 점검 때 옮겨져 이제 worker1에 1개다. 다른 하나는 cp에 갔을 가능성이 크다 (0장의 CoreDNS 명령으로 확인). 8 · 9장 점검 때 worker1의 CoreDNS도 함께 옮겨진다.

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

**이렇게 보이면 성공**:

```txt
real	0m19.892s
user	0m0.282s
sys	0m0.048s
probe-loop 끝날 때까지 기다림...
[1]+  Done                    bash infra/step3/check/probe-loop.sh -d 90 -l "$1" -u "$GW" > "/tmp/probe-$1.log" 2>&1
== probe-loop 결과 (rolling-r2) ==
주소      http://43.203.233.250:30080
시간      19:09:07 ~ 19:10:37
/api/sensors  요청 291 · 실패 0
/             요청 291 · 실패 0
합계          요청 582 · 실패 0
web-685b675944-jr9jh             worker1   true
web-685b675944-xlw5v             worker2   true
dashboard-api-59dd55d696-mg5c7   worker1   true
envoy-iot-gw-655764c76-npqw8   worker1   true
sensor-worker-57cb767c5d-t87dv   worker1   true
dashboard-api-59dd55d696-n9rqw   worker2   true
envoy-iot-gw-655764c76-mwmbx   worker2   true
sensor-worker-57cb767c5d-lgb8p   worker2   true
```

| 보이는 것 | 뜻 |
| --- | --- |
| **`실패 0`** (582건) | replicas 2가 되어도 3.9의 무중단 롤링이 그대로 지켜진다 |
| `real` **19.9초** | 3.9(1개씩)의 11.0 ~ 11.5초보다 길다. Pod 2개를 maxSurge 1로 하나씩 바꾸기 때문 (약 2배) |
| 끝나고 다시 노드마다 1개씩 | 롤링 중에도 분산 규칙이 지켜졌다 (`matchLabelKeys: [pod-template-hash]`로 새 Pod끼리 센다) |

---

## 8. 노드 점검 ② PDB 없음

### 8.1 Envoy PDB 잠깐 빼기

`gateway.yaml`의 `envoyPDB`를 **클러스터에서만** 지운다 (Git 파일은 그대로. 9장 apply로 돌아온다):

```bash
ssh cp "kubectl patch envoyproxy -n iot iot-proxy --type json -p '[{\"op\":\"remove\",\"path\":\"/spec/provider/kubernetes/envoyPDB\"}]'"
sleep 10; ssh cp 'kubectl get pdb -A'
```

**이렇게 보이면 성공**:

```txt
envoyproxy.gateway.envoyproxy.io/iot-proxy patched
NAMESPACE     NAME                      MIN AVAILABLE   MAX UNAVAILABLE   ALLOWED DISRUPTIONS   AGE
kube-system   calico-kube-controllers   N/A             1                 1                     21h
```

PDB가 **`calico-kube-controllers` 한 줄만** 남았다 = Envoy Gateway가 `envoy-iot-iot-gw-...` PDB를 지웠다.

### 8.2 점검

```bash
where
maint maint-nopdb
```

**이렇게 보이면 성공** (첫 drain은 0, 두 번째 drain에서 실패):

```txt
web-685b675944-jr9jh             worker1   true
web-685b675944-xlw5v             worker2   true
dashboard-api-59dd55d696-mg5c7   worker1   true
envoy-iot-gw-655764c76-npqw8   worker1   true
sensor-worker-57cb767c5d-t87dv   worker1   true
dashboard-api-59dd55d696-n9rqw   worker2   true
envoy-iot-gw-655764c76-mwmbx   worker2   true
sensor-worker-57cb767c5d-lgb8p   worker2   true
[1] 24748
== drain worker1  19:11:59
node/worker1 cordoned
evicting pod local-path-storage/local-path-provisioner-54745b98cf-s997l
evicting pod envoy-gateway-system/envoy-iot-gw-655764c76-npqw8
evicting pod envoy-gateway-system/envoy-gateway-fcd656f6-nwbn7
evicting pod iot/web-685b675944-jr9jh
evicting pod iot/dashboard-api-59dd55d696-mg5c7
evicting pod iot/sensor-worker-57cb767c5d-t87dv
evicting pod kube-system/coredns-589f44dc88-5fk8m
evicting pod kube-system/metrics-server-64cf6c55d8-g5mqk
...
node/worker1 drained
real	0m14.188s
web-685b675944-xbhrh             worker2   true
web-685b675944-xlw5v             worker2   true
dashboard-api-59dd55d696-j4crg   worker2   true
dashboard-api-59dd55d696-n9rqw   worker2   true
envoy-iot-gw-655764c76-gwb2b   worker2   false
envoy-iot-gw-655764c76-mwmbx   worker2   true
sensor-worker-57cb767c5d-lgb8p   worker2   true
sensor-worker-57cb767c5d-rn77p   worker2   false
== uncordon worker1  19:12:36
node/worker1 uncordoned
== drain worker2  19:12:57
node/worker2 cordoned
evicting pod local-path-storage/local-path-provisioner-54745b98cf-8qtgg
evicting pod envoy-gateway-system/envoy-iot-gw-655764c76-mwmbx
evicting pod envoy-gateway-system/envoy-gateway-fcd656f6-dbjj9
evicting pod envoy-gateway-system/envoy-iot-gw-655764c76-gwb2b
evicting pod iot/sensor-worker-57cb767c5d-rn77p
evicting pod iot/dashboard-api-59dd55d696-j4crg
evicting pod iot/dashboard-api-59dd55d696-n9rqw
evicting pod iot/sensor-worker-57cb767c5d-lgb8p
evicting pod iot/web-685b675944-xlw5v
evicting pod iot/web-685b675944-xbhrh
evicting pod kube-system/coredns-589f44dc88-j22l6
evicting pod kube-system/metrics-server-64cf6c55d8-6b77f
...
node/worker2 drained
real	0m15.184s
web-685b675944-jnwkf             worker1   true
web-685b675944-vt2fv             worker1   true
dashboard-api-59dd55d696-qmspl   worker1   false
dashboard-api-59dd55d696-rg725   worker1   false
envoy-iot-gw-655764c76-w4fvb   worker1   false
envoy-iot-gw-655764c76-zg4mq   worker1   false
sensor-worker-57cb767c5d-nhnnh   worker1   false
sensor-worker-57cb767c5d-wtjg8   worker1   false
== uncordon worker2  19:13:34
node/worker2 uncordoned
[1]+  Exit 1                  bash infra/step3/check/probe-loop.sh -d 900 -l "$1" -u "$GW" > "/tmp/probe-$1.log" 2>&1
19:12:59.805  실패  /  503
19:13:00.044  실패  /api/sensors  503
19:13:00.076  실패  /  503
19:13:00.324  실패  /api/sensors  503
19:13:00.356  실패  /  503
19:13:00.616  실패  /api/sensors  503
19:13:02.586  실패  /  000
19:13:04.764  실패  /api/sensors  000
19:13:06.733  실패  /  000
19:13:10.454  실패  /api/sensors  000
19:13:12.436  실패  /  000
19:13:14.628  실패  /api/sensors  000
19:13:16.611  실패  /  000
19:13:18.765  실패  /api/sensors  000
== probe-loop 결과 (maint-nopdb) ==
주소      http://43.203.233.250:30080
시간      19:11:54 ~ 19:13:56
/api/sensors  요청 341 · 실패 7
/             요청 341 · 실패 7
합계          요청 682 · 실패 14
실패 구간   19:12:59.805 ~ 19:13:18.765
실패 코드  000 ×8  503 ×6
```

| 시각 | 무슨 일 | 실패 |
| --- | --- | --- |
| 19:11:59 worker1 drain (14.2초) | 앱 3개 · Envoy가 1개씩 쫓겨났다. 함께 envoy-gateway 컨트롤러 · metrics-server · CoreDNS 1개 · local-path-provisioner도 옮겨졌다. **worker2에 남은 하나가 받았다** | **0건** (기준선 7건) |
| drain 직후 `where` | 모두 worker2. 새 Envoy(`gwb2b`)와 새 worker(`rn77p`)는 아직 `false` → 남아 있던 하나만으로 버텼다 | |
| 19:12:36 uncordon worker1 | 그래도 worker1로 돌아오지 않는다. **둘씩 모두 worker2**에 몰린 채다 | |
| 19:12:57 worker2 drain (15.2초) | 둘씩 **한꺼번에** 쫓겨났다. 앱이 먼저 사라져 아직 남은 Envoy가 `503`(6건, 1초 안), 이어 Envoy 2개도 사라져 `000`(8건) | **14건**, 19:12:59.8 ~ 19:13:18.8 (약 21초) |
| drain 직후 `where` | 모두 worker1, web 말고는 아직 `false` | |

- replicas 2 + 분산 배치만으로 **첫 drain의 실패는 사라졌다** (7건 → 0건). 하지만 첫 drain 뒤 한 노드에 몰린 채로 남아 **두 번째 drain에서 끊겼다** → PDB가 필요한 이유 (1장 표 셋째 줄).
- 두 번째 drain은 기준선(6건 · 약 10초)보다 오히려 길다(14건 · 약 21초). 앱 6개 · Envoy 2개 · envoy-gateway 컨트롤러가 한꺼번에 worker1에서 다시 뜬다. 새 Envoy는 컨트롤러에서 설정(xDS)을 받아야 Ready가 되는데 컨트롤러도 같은 drain에서 쫓겨나 다시 뜨는 중이었다 → 입구가 빈 시간이 길어졌을 가능성이 크다.
- `503`이 먼저, `000`이 나중: 앱은 모두 사라졌는데 Envoy가 아직 남아 있던 1초 동안은 "보낼 곳 없음"(`503`), Envoy까지 사라진 뒤에는 연결 자체가 안 된다(`000`).

> **PDB 없음: 682건 중 14건 실패, 모두 두 번째 drain** (`503` ×6, `000` ×8, 약 21초). 첫 drain은 0건.

### 8.3 다시 나누기

```bash
rebalance
```

**이렇게 보이면 성공**:

```txt
Waiting for deployment "dashboard-api" rollout to finish: 1 out of 2 new replicas have been updated...
Waiting for deployment "dashboard-api" rollout to finish: 1 old replicas are pending termination...
deployment "dashboard-api" successfully rolled out
deployment "web" successfully rolled out
Waiting for deployment "sensor-worker" rollout to finish: 1 old replicas are pending termination...
deployment "sensor-worker" successfully rolled out
pod "envoy-iot-gw-655764c76-w4fvb" deleted from envoy-gateway-system namespace
deployment "envoy-iot-gw" successfully rolled out
web-77d6558ff4-mlj5r             worker1   true
web-77d6558ff4-ztpkq             worker2   true
dashboard-api-ff9946bc8-rb7d2    worker1   true
dashboard-api-ff9946bc8-8grb8    worker2   true
envoy-iot-gw-655764c76-zg4mq   worker1   true
sensor-worker-77d86b4554-hjk8w   worker1   true
envoy-iot-gw-655764c76-k6tvb   worker2   true
sensor-worker-77d86b4554-wt6vm   worker2   true
```

| 보이는 것 | 뜻 |
| --- | --- |
| 앱 3개 rollout restart | 롤링으로 다시 만들면서 분산 규칙대로 노드마다 1개씩 놓인다 (7.3처럼 무중단) |
| `pod "envoy-iot-gw-...-w4fvb" deleted` | Envoy 2개가 모두 worker1에 있어 하나를 지웠다. Deployment가 새로 만든 `k6tvb`는 분산 규칙에 따라 worker2로 갔다 |
| 끝에 **노드마다 1개씩**, 모두 `true` | 9장을 시작할 준비가 됐다 |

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
NAMESPACE              NAME                        MIN AVAILABLE   MAX UNAVAILABLE   ALLOWED DISRUPTIONS   AGE
envoy-gateway-system   envoy-iot-iot-gw-cdec0639   1               N/A               1                     11s
iot                    dashboard-api               1               N/A               1                     12s
iot                    sensor-worker               1               N/A               1                     12s
iot                    web                         1               N/A               1                     12s
kube-system            calico-kube-controllers     N/A             1                 1                     21h
```

- **`ALLOWED DISRUPTIONS 1`** = 지금 Ready 2개 중 1개까지는 쫓아내도 된다. 하나를 쫓아내면 새것이 Ready가 될 때까지 **0**이 된다.
- Envoy PDB 이름은 Envoy Gateway가 정한다 (7.2에서 본 `envoy-iot-iot-gw-cdec0639`). `calico-kube-controllers`는 Calico 것이라 그대로 둔다.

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

**11/20 실제 결과** (길어서 줄임):

```txt
== drain worker1  19:24:11
node/worker1 cordoned
evicting pod local-path-storage/local-path-provisioner-54745b98cf-m75hk
evicting pod envoy-gateway-system/envoy-gateway-fcd656f6-59gqx
evicting pod envoy-gateway-system/envoy-iot-gw-655764c76-zg4mq
evicting pod iot/dashboard-api-ff9946bc8-rb7d2
evicting pod iot/sensor-worker-77d86b4554-hjk8w
evicting pod iot/web-77d6558ff4-mlj5r
evicting pod kube-system/coredns-589f44dc88-z5hcz
evicting pod kube-system/metrics-server-64cf6c55d8-p2sxp
...
node/worker1 drained
real	0m13.199s
...
== drain worker2  19:25:0x
...
error when evicting pods/"envoy-iot-gw-655764c76-k6tvb" -n "envoy-gateway-system" (will retry after 5s): Cannot evict pod as it would violate the pod's disruption budget.
error when evicting pods/"dashboard-api-ff9946bc8-b2sqw" -n "iot" (will retry after 5s): Cannot evict pod as it would violate the pod's disruption budget.
error when evicting pods/"sensor-worker-77d86b4554-wt6vm" -n "iot" (will retry after 5s): Cannot evict pod as it would violate the pod's disruption budget.
error when evicting pods/"web-77d6558ff4-xpnp5" -n "iot" (will retry after 5s): Cannot evict pod as it would violate the pod's disruption budget.
pod/envoy-gateway-fcd656f6-72pmc evicted
pod/web-77d6558ff4-ztpkq evicted
pod/dashboard-api-ff9946bc8-8grb8 evicted
...
pod/web-77d6558ff4-xpnp5 evicted
pod/dashboard-api-ff9946bc8-b2sqw evicted
pod/sensor-worker-77d86b4554-wt6vm evicted
pod/envoy-iot-gw-655764c76-k6tvb evicted
node/worker2 drained
real	0m28.681s
...
19:24:15.786  실패  /  000
19:24:18.007  실패  /  000
19:25:16.557  실패  /  503
19:25:18.759  실패  /  000
== probe-loop 결과 (maint-pdb) ==
주소      http://43.203.233.250:30080
시간      19:24:06 ~ 19:26:20
/api/sensors  요청 420 · 실패 0
/             요청 420 · 실패 4
합계          요청 840 · 실패 4
실패 구간   19:24:15.786 ~ 19:25:18.759
실패 코드  000 ×3  503 ×1
simulator 끔 19:26:42
구간 19:23:43 ~ 19:26:42 (179초)  테이블 iot_sensor_readings
...
합계 204건 · 빠진 seq 0
iot-ingest-queue   0	0
iot-ingest-dlq     0	0
```

| 보이는 것 | 뜻 | 판정 |
| --- | --- | --- |
| **`Cannot evict pod ... disruption budget`** (Envoy · api · worker · web 모두) | 두 번째 Pod는 대체 Pod가 worker1에서 Ready가 될 때까지 기다렸다 (5초마다 다시 시도) | PDB 정상 |
| worker2 drain `real` **28.7초** (PDB 없음 15.2초) | 기다린 만큼 길어졌다 | 정상 |
| `/api/sensors` **실패 0** (420건) | api는 두 drain 내내 끊기지 않았다 | 정상 |
| `/` **실패 4** (420건) | 두 drain 모두에서 **web 경로만** 2건씩 실패 (`000` 3, `503` 1) | **완료 기준(실패 0) 미달** → 9.4 |
| 빠진 seq **0** (204건), 큐 · DLQ **0** | sensor-worker 2개가 옮겨지는 동안 데이터가 빠지지 않았다 | 정상 |

| 비교 | 실패 | 끊긴 시간 |
| --- | --- | --- |
| 5장 기준선 (1개씩) | 13건 (두 drain 모두) | 약 26초 |
| 8장 PDB 없음 | 14건 (두 번째 drain) | 약 21초 |
| **9장 PDB 있음** | **4건, `/`만** | 요청 사이사이 한 건씩 (연속 끊김 없음) |

### 9.3 다시 나누기 · 정리

```bash
rebalance
cat ~/.iot-step3/probe-summary.txt | grep -E 'maint|rolling-r2|top-load'
```

**이렇게 보이면 성공** (`where`와 요약 부분):

```txt
pod "envoy-iot-gw-655764c76-2k7mq" deleted from envoy-gateway-system namespace
deployment "envoy-iot-gw" successfully rolled out
web-6c5db66ccc-xlpg4             worker1   true
web-6c5db66ccc-mpzw8             worker2   true
dashboard-api-5689ff8c-q6ssg     worker1   true
dashboard-api-5689ff8c-lgmfh     worker2   true
envoy-iot-gw-655764c76-9f4v2   worker1   true
sensor-worker-6c548d6b5f-6vd94   worker1   true
sensor-worker-77d86b4554-pv2xb   worker1   true
envoy-iot-gw-655764c76-zkhlb   worker2   true
sensor-worker-6c548d6b5f-jzjhv   worker2   true
2026-11-20 18:39:38 top-load  요청 1334  실패 0
2026-11-20 18:44:03 maint-base  요청 664  실패 13
2026-11-20 19:10:37 rolling-r2  요청 582  실패 0
2026-11-20 19:13:56 maint-nopdb  요청 682  실패 14
2026-11-20 19:26:20 maint-pdb  요청 840  실패 4
```

- 노드마다 1개씩이다. `sensor-worker-77d86b4554-pv2xb`는 종료 중인 옛 Pod다 (7.1과 같은 이유).

### 9.4 남은 4건 원인 확인: 컨트롤러 2개로 다시 재기

9.2에서 `/`(web)만 4건 실패했다. 원인을 **추측으로 끝내지 않고 재서 확인**한다.

**무엇이 의심스러운가**

- 실패는 **`/`(web)만**이고 `/api`(dashboard-api)는 0건이다. Envoy가 없어서였다면 두 경로가 함께 실패한다(5 · 8장). 실패 사이에 `/api` 요청은 성공했으므로 **Envoy는 살아 있었고, Envoy가 web으로 보낸 요청 중 일부가 실패**했다.
- 두 drain 모두 **envoy-gateway 컨트롤러(1개, PDB 없음)가 같은 drain에서 쫓겨났다** (`envoy-gateway-...-59gqx`, `-72pmc`). Envoy는 어느 Pod로 보낼지(엔드포인트 목록)를 이 컨트롤러에게서 받는다.
- **가설**: 컨트롤러가 다시 뜨는 동안에는 지워진 web Pod가 Envoy 목록에서 빠지지 않는다. 그쪽으로 간 요청이 응답 없이 멈추거나(`000`) 거절됐다(`503`).
- 근거: 컨트롤러가 살아 있던 롤링(3.9 · 7.3 `rolling-r2`)에서는 web도 실패 0이었다.
- 아직 설명 못 하는 것: 같은 조건에서 api는 왜 0건인가 (4건 모두 web일 확률은 우연으로도 약 6%).

**어떻게 확인하나**

| 순서 | 할 일 | 가설이 맞다면 |
| --- | --- | --- |
| 9.4.1 재현 | 지금 그대로(컨트롤러 1개) 한 번 더 점검하면서 **컨트롤러가 Ready인지 1초마다 기록** | 실패 시각이 **컨트롤러 Ready 0개인 구간 안**에 있다 |
| 9.4.2 고치기 | 컨트롤러 **2개 · 노드마다 1개 · PDB minAvailable 1** (Helm 값) | drain 중에도 컨트롤러가 항상 1개 이상 Ready |
| 9.4.3 다시 재기 | 같은 점검을 **두 번** (실패가 드물어서 한 번 0건은 우연일 수 있다) | 두 번 모두 **실패 0**, 컨트롤러 Ready 0개 구간 없음 |

- 새 AWS 리소스는 없다. 바뀌는 것은 클러스터 안의 Envoy Gateway 컨트롤러 Deployment · PDB뿐이다 (Helm release `eg`).
- simulator는 켜지 않는다 (데이터 누락은 9.2에서 이미 0으로 확인했고, 이번에 보는 것은 web 경로다).

#### 9.4.0 클러스터 켜기 · 함수 다시 만들기

10장에서 클러스터를 껐다면 다시 켠다. 새 터미널이면 **3.1의 함수 상자를 다시 붙여 넣는다** (`GW` · `where` · `maint` · `rebalance`).

```bash
cd ~/iot-cloud/iot-app && git pull && bash infra/step3/ec2/start-cluster.sh
# 공인 IP가 바뀌었으니 GW를 새로 만든다 (새 터미널이면 3.1 상자 전체를 다시 붙여 넣는다)
GW="http://$(ssh -G worker1 | awk '/^hostname /{print $2}'):30080"
curl -s -o /dev/null -m 3 -w "$GW → %{http_code}\n" "$GW/api/sensors"
ssh cp 'kubectl get nodes; kubectl get pdb -A'
rebalance
```

**이렇게 보이면 성공**: `http://<새 worker1 IP>:30080 → 200`, 노드 3대 `Ready`, PDB 5줄(9.1과 같음), `where` 결과가 **노드마다 1개씩**.

> **공인 IP는 클러스터를 켤 때마다 바뀐다.** 이전 터미널의 `GW`(예: `43.203.233.250`)를 그대로 쓰면 `probe-loop`가 시작하지 못하고(`시작 실패 ... → 000`), 요청을 하나도 안 보낸 채 점검만 돈다. 그러면 `(실패 없음)`이 나와도 아무것도 잰 것이 아니다. 3.1의 `maint`는 이제 이 경우 점검을 시작하지 않고 멈춘다.

이어서 컨트롤러 감시 함수 두 개를 만든다:

```bash
# 1초마다 컨트롤러 Pod의 Ready를 기록 (cp에서 돈다). $1 = 이름표
ctlwatch() {
  ssh cp 'while :; do echo "$(TZ=Asia/Seoul date +%T.%3N) $(kubectl get pods -n envoy-gateway-system -l control-plane=envoy-gateway -o jsonpath="{range .items[*]}{.metadata.name}={.status.containerStatuses[0].ready} {end}")"; sleep 1; done' > "/tmp/ctl-$1.log" 2>&1 &
  CTLW=$!
}
# 기록을 멈추고, 컨트롤러 Ready가 0개였던 시각과 실패 시각을 나란히 보여 준다
ctlreport() {
  kill "$CTLW" 2>/dev/null; wait "$CTLW" 2>/dev/null
  echo "== 컨트롤러 Ready 0개였던 시각 ($1)"
  grep -v '=true' "/tmp/ctl-$1.log" | awk '{print $1}' | tr '\n' ' '; echo
  echo "== 실패 시각 ($1)"
  if ! grep -q '== probe-loop 결과' "/tmp/probe-$1.log"; then   # 요청을 하나도 못 보냈으면 "실패 없음"이 아니다
    echo "측정 안 됨: probe-loop 결과가 없다 →"; head -3 "/tmp/probe-$1.log"; return 1
  fi
  grep '실패  ' "/tmp/probe-$1.log" || echo "(실패 없음)"
}
```

아무 출력이 없으면 성공 (함수만 만들었다).

- `ctlwatch`는 cp의 시계로, `probe-loop`는 WSL의 시계로 시각을 적는다. 둘 다 NTP로 맞춰져 있어 1초 안쪽으로 같다. cp의 시간대는 UTC라서 `TZ=Asia/Seoul`로 한국 시각에 맞춘다 (빼면 9시간 차이 난다).
- `control-plane=envoy-gateway`는 컨트롤러 Pod 라벨이다. 9.4.2 첫 명령에서 확인한다.

#### 9.4.1 재현: 컨트롤러 1개 그대로 점검하며 기록

> **11/20 첫 시도(`pdb-repro`)는 측정이 안 됐다.** `maint` 끝에 `-bash: kill: (29644) - No such process`가 나오고 `probe-loop 결과`가 없었다 = `probe-loop`가 시작하지 못했다. 클러스터를 다시 켜 공인 IP가 바뀌었는데 `GW`가 옛 주소였을 가능성이 크다. 컨트롤러 기록은 남았다: Ready 0개였던 시각은 **19:50:38 ~ 19:50:41**(worker1 drain), **19:51:35 ~ 19:51:38**(worker2 drain), 각각 **약 3 ~ 4초**. (그때는 `TZ`가 없어 UTC `10:50:38`로 찍혔다.) 아래는 `GW`를 다시 만든 뒤 이름표 `pdb-repro2`로 다시 잰다.

**다시 하는 순서** (같은 터미널에서 차례로):

| 순서 | 할 일 | 이렇게 보이면 성공 |
| --- | --- | --- |
| 0 | (클러스터가 꺼져 있을 때만) `cd ~/iot-cloud/iot-app && git pull && bash infra/step3/ec2/start-cluster.sh` | 노드 표, 보안 그룹이 지금 내 IP로 바뀜 |
| 1 | **3.1 상자 전체**를 다시 붙여 넣는다 (`GW`를 새 IP로, `maint`에 시작 실패 검사) | 새 worker1 IP의 `http://...:30080` 한 줄 (`43.203.233.250`이 아니어야 함) |
| 2 | **9.4.0의 `ctlwatch` · `ctlreport` 상자**를 다시 붙여 넣는다 (한국 시각, 측정 안 됨 검사) | 출력 없음 |
| 3 | `curl -s -o /dev/null -m 3 -w "$GW → %{http_code}\n" "$GW/api/sensors"` | 끝에 **`→ 200`** (아니면 멈추고 결과를 보낸다) |
| 4 | `rebalance` (지난번 점검으로 모두 worker1에 몰려 있다) | 앱 3개 · Envoy가 노드마다 1개씩, 모두 `true` |
| 5 | 아래 상자 (약 2분 30초) | `== probe-loop 결과 (pdb-repro2) ==` · `컨트롤러 Ready 0개였던 시각` · `실패 시각`이 **모두** 나온다 |
| 6 | `rebalance` | 노드마다 1개씩 |

- 5에서 `probe-loop 시작 실패`나 `측정 안 됨`이 나오면 1부터 다시 한다.

```bash
ctlwatch pdb-repro2
maint pdb-repro2
ctlreport pdb-repro2
```

**이렇게 보이면 성공** (가설이 맞는 경우, 시각 · 건수는 다르다):

```txt
...
== probe-loop 결과 (pdb-repro2) ==
...
/api/sensors  요청 4xx · 실패 0
/             요청 4xx · 실패 x
...
== 컨트롤러 Ready 0개였던 시각 (pdb-repro2)
20:05:12.104 20:05:13.381 20:05:14.655 ... 20:06:21.020 20:06:22.311 ...
== 실패 시각 (pdb-repro2)
20:05:15.786  실패  /  000
...
```

| 보이는 것 | 뜻 |
| --- | --- |
| 컨트롤러 Ready 0개인 시각이 **drain마다 한 덩어리** | 컨트롤러가 1개뿐이라 그 노드를 비우면 새 컨트롤러가 뜰 때까지 아무도 없다 |
| **실패 시각이 그 덩어리 안** | 가설을 뒷받침한다 → 9.4.2 |
| 실패가 **덩어리 밖**에도 있다 | 컨트롤러와 상관없는 원인이 있다. 결과를 보내 준다 (9.4.2로 가지 않는다) |
| `측정 안 됨: probe-loop 결과가 없다` (또는 `maint`가 `probe-loop 시작 실패`로 멈춤) | **측정이 안 됐다.** `probe-loop`가 처음부터 시작하지 못했다 (대개 옛 `GW`). `head -3 /tmp/probe-<이름표>.log`로 `시작 실패` 확인 → 9.4.0의 `GW` 줄부터 다시 |
| 실패 0건 | 실패가 드물어 이번에는 안 났을 수 있다. 한 번 더 `maint`를 돌리거나 그대로 9.4.2로 간다 (9.4.3에서 두 번 잰다) |

```bash
rebalance
```

**11/20 실제 결과 (`pdb-repro2`)**:

```txt
== probe-loop 결과 (pdb-repro2) ==
주소      http://54.180.134.58:30080
시간      20:07:16 ~ 20:09:39
/api/sensors  요청 386 · 실패 5
/             요청 386 · 실패 7
합계          요청 772 · 실패 12
실패 구간   20:07:26.403 ~ 20:08:34.579
실패 코드  000 ×11  503 ×1
== 컨트롤러 Ready 0개였던 시각 (pdb-repro2)
20:07:25.656 20:07:26.769 20:07:27.851 20:08:21.808 20:08:22.974 20:08:24.064 20:08:25.138
== 실패 시각 (pdb-repro2)
20:07:26.403  실패  /api/sensors  503
20:07:28.367  실패  /  000
20:07:30.541  실패  /api/sensors  000
20:07:32.779  실패  /  000
20:07:35.220  실패  /api/sensors  000
20:07:37.728  실패  /  000
20:07:40.474  실패  /api/sensors  000
20:08:24.360  실패  /  000
20:08:26.533  실패  /api/sensors  000
20:08:30.087  실패  /  000
20:08:32.301  실패  /  000
20:08:34.579  실패  /  000
```

| drain | 컨트롤러 Ready 0개 | 실패 | 시작 · 끝 |
| --- | --- | --- | --- |
| worker1 | 20:07:25.7 ~ 20:07:27.9 (약 3초) | 7건, `/api` · `/` 둘 다 | **0.7초 뒤 시작**, 컨트롤러가 돌아온 뒤에도 약 13초 더 (~20:07:42) |
| worker2 | 20:08:21.8 ~ 20:08:25.1 (약 4초) | 5건, 둘 다 | **2.6초 뒤 시작**, 돌아온 뒤에도 약 10초 더 (~20:08:36) |

- **두 drain 모두 실패가 컨트롤러가 사라진 바로 그 순간에 시작했다.** 실패가 컨트롤러 공백과 상관없이 아무 때나 났다면 이렇게 두 번 다 맞물리기 어렵다 → 컨트롤러가 쫓겨나는 것과 관련 있다는 쪽을 뒷받침한다.
- 이번에는 9.2(web만 4건, 띄엄띄엄)보다 **훨씬 크게** 끊겼다: 두 경로 모두, 10여 초 연속 `000`. 같은 조건에서 결과가 크게 다르다 = 한 번 재서 판단하면 안 되는 현상이다.
- 컨트롤러 Pod가 Ready가 된 뒤에도 10여 초 더 실패했다. Ready는 "프로세스가 떴다"일 뿐이다. 새 컨트롤러가 클러스터 상태를 다시 읽고, Envoy가 다시 붙어 설정을 새로 받기까지 시간이 더 걸렸을 가능성이 크다 (**추정**, Envoy · 컨트롤러 로그로는 아직 확인하지 않았다).
- 반대 사례도 있다: 8.2 첫 drain에서도 컨트롤러가 쫓겨났지만 실패 0이었다. 그래서 "컨트롤러가 쫓겨나면 **항상** 끊긴다"가 아니라 "**끊길 수 있다**"이다.
- 판정: 실패가 컨트롤러 공백에서 **시작**하므로 9.4.2로 간다. 컨트롤러가 2개면 Envoy는 이미 떠 있는 다른 컨트롤러로 붙으므로, 9.4.3 두 번 모두 0건이면 원인이 확인된다.

#### 9.4.2 고치기: 컨트롤러 2개 · 노드마다 1개 · PDB

먼저 지금 상태와 값이 들어갈 자리를 확인한다:

```bash
scp infra/step3/node/envoy-gateway-values.yaml cp:k8s/
ssh cp 'kubectl get deploy envoy-gateway -n envoy-gateway-system -o jsonpath="{.spec.replicas} {.spec.selector.matchLabels}{\"\n\"}"
        helm get values eg -n envoy-gateway-system
        helm template eg oci://docker.io/envoyproxy/gateway-helm --version v1.10.0 -n envoy-gateway-system -f k8s/envoy-gateway-values.yaml 2>/dev/null \
          | grep -E "^kind: (Deployment|PodDisruptionBudget)|^  replicas:|minAvailable:|topologyKey:|nodeTaintsPolicy:|control-plane: envoy-gateway"'
```

**이렇게 보이면 성공**:

```txt
1 {"app.kubernetes.io/instance":"eg","app.kubernetes.io/name":"gateway-helm","control-plane":"envoy-gateway"}
USER-SUPPLIED VALUES:
null
kind: PodDisruptionBudget
  minAvailable: 1
...
kind: Deployment
  replicas: 2
...
      - topologyKey: kubernetes.io/hostname
        nodeTaintsPolicy: Honor
            control-plane: envoy-gateway
```

| 보이는 것 | 뜻 |
| --- | --- |
| `1 {... "control-plane":"envoy-gateway"}` | 지금 1개. selector에 `control-plane: envoy-gateway`가 있어야 분산 규칙 라벨이 맞는다 (없으면 멈추고 결과를 보내 준다) |
| `helm get values` → `USER-SUPPLIED VALUES: null` | 3.8에서 값 없이 설치했다 (이번 값이 처음) |
| `helm template` 결과에 **PDB `minAvailable: 1`**, Deployment **`replicas: 2`**, 분산 규칙 | 값 이름이 차트와 맞다. 아무것도 안 나오면 키 이름이 틀린 것이다 (멈춘다) |

적용한다. 바꾸는 동안 요청이 끊기지 않는지도 함께 본다:

```bash
bash infra/step3/check/probe-loop.sh -d 60 -l eg-upgrade -u "$GW" > /tmp/probe-eg-upgrade.log 2>&1 & P=$!
sleep 5
ssh cp 'helm upgrade eg oci://docker.io/envoyproxy/gateway-helm --version v1.10.0 -n envoy-gateway-system -f k8s/envoy-gateway-values.yaml
        kubectl rollout status deploy/envoy-gateway -n envoy-gateway-system --timeout=3m
        kubectl get pods -n envoy-gateway-system -l control-plane=envoy-gateway -o wide
        kubectl get pdb -n envoy-gateway-system'
wait $P; sed -n '/== probe-loop 결과/,$p' /tmp/probe-eg-upgrade.log
```

**이렇게 보이면 성공**:

```txt
Pulled: docker.io/envoyproxy/gateway-helm:v1.10.0
Release "eg" has been upgraded. Happy Helming!
NAME: eg
...
REVISION: 2
deployment "envoy-gateway" successfully rolled out
NAME                             READY   STATUS    RESTARTS   AGE   IP            NODE
envoy-gateway-xxxxxxxxx-aaaaa    1/1     Running   0          30s   10.244.x.x    worker1
envoy-gateway-xxxxxxxxx-bbbbb    1/1     Running   0          60s   10.244.x.x    worker2
NAME                       MIN AVAILABLE   MAX UNAVAILABLE   ALLOWED DISRUPTIONS   AGE
envoy-gateway              1               N/A               1                     60s
envoy-iot-iot-gw-cdec0639  1               N/A               1                     ...
== probe-loop 결과 (eg-upgrade) ==
...
합계          요청 xxx · 실패 0
```

| 보이는 것 | 뜻 |
| --- | --- |
| `REVISION: 2` | Helm release `eg`가 값과 함께 다시 배포됐다 (CRD · 다른 설정은 그대로) |
| 컨트롤러 **2개 `1/1`, worker1 · worker2에 하나씩** | 분산 규칙대로. 한 노드를 비워도 다른 하나가 남는다 |
| PDB **`envoy-gateway` `MIN AVAILABLE 1` · `ALLOWED 1`** | drain이 컨트롤러 2개를 한꺼번에 쫓아내지 못한다 (PDB 이름은 차트가 정한다) |
| `eg-upgrade` **실패 0** | 컨트롤러를 바꾸는 동안에도 Envoy는 이미 받은 설정으로 계속 일한다 |

- 컨트롤러 자원은 차트 기본값 그대로다 (request 100m · 256Mi, limit 1Gi). 2개가 되어 노드마다 256Mi씩 예약된다. 실측(4장 46Mi)에 맞춰 줄이는 것은 이번 확인과 섞지 않는다.
- 여러 컨트롤러는 리더 선출로 상태 쓰기만 하나가 맡고, Envoy에게 설정을 주는 xDS 서버는 각자 돈다. 그래서 하나가 쫓겨나도 Envoy는 남은 쪽에서 설정을 받는다. **이것을 9.4.3에서 결과로 확인한다.**

**11/20 실제 결과**:

| 확인 | 결과 | 판정 |
| --- | --- | --- |
| selector · 이전 값 · `helm template` | `control-plane: envoy-gateway` 있음, `USER-SUPPLIED VALUES: null`, PDB `minAvailable: 1` · `replicas: 2` · `nodeTaintsPolicy: Honor` · `topologyKey` 모두 나옴 | 정상 |
| `helm upgrade` · rollout | `successfully rolled out`, PDB `envoy-gateway` `MIN AVAILABLE 1` · `ALLOWED 1` | 정상 |
| `eg-upgrade` | 398건 중 **실패 0** (20:15:20 ~ 20:16:20) | 정상 |
| 컨트롤러 위치 | 새 2개(`-7wlk2`, `-pp4qw`)가 **둘 다 worker2** | **분산 안 됨** |

```txt
NAME                             READY   STATUS        AGE     IP               NODE
envoy-gateway-5465c7cc8d-7wlk2   1/1     Running       3s      10.244.189.125   worker2
envoy-gateway-5465c7cc8d-pp4qw   1/1     Running       4s      10.244.189.124   worker2
envoy-gateway-fcd656f6-64ghw     1/1     Terminating   7m16s   10.244.235.166   worker1
envoy-gateway-fcd656f6-hhjkd     1/1     Terminating   4s      10.244.189.121   worker2
```

- **왜 둘 다 worker2인가**: 분산 규칙이 `control-plane: envoy-gateway` 라벨만으로 셌다. 롤링 중에는 worker1에 **옛 Pod**(`fcd656f6-64ghw`)가 아직 있어, 스케줄러가 "worker1에는 이미 1개"로 보고 새 Pod를 둘 다 worker2에 놓았다. 옛 Pod가 사라진 뒤에도 Kubernetes는 다시 나누지 않는다. 앱 · Envoy에 `matchLabelKeys: [pod-template-hash]`를 넣은 이유(2.2)와 같은데, 컨트롤러 값에 빠뜨렸다.
- 그래도 PDB가 있어 9.4.3에서 컨트롤러 Ready 0개 구간은 생기지 않았다 (worker2 drain 때 하나씩만 쫓겨났다).
- **고침**: `envoy-gateway-values.yaml`에 `matchLabelKeys: [pod-template-hash]`를 넣었다. 다시 적용하면 Pod 모양이 바뀌어 한 번 더 롤링되고, 이번에는 새 Pod끼리만 세어 노드마다 1개씩 놓인다:

```bash
cd ~/iot-cloud/iot-app && git pull
grep -c matchLabelKeys infra/step3/node/envoy-gateway-values.yaml                 # ① WSL 파일
scp infra/step3/node/envoy-gateway-values.yaml cp:k8s/
ssh cp 'grep -c matchLabelKeys k8s/envoy-gateway-values.yaml                      # ② cp로 간 파일
        helm upgrade eg oci://docker.io/envoyproxy/gateway-helm --version v1.10.0 -n envoy-gateway-system -f k8s/envoy-gateway-values.yaml 2>&1 | grep -E "REVISION|STATUS|Error"
        helm get values eg -n envoy-gateway-system | grep -c matchLabelKeys        # ③ Helm에 들어간 값
        kubectl rollout status deploy/envoy-gateway -n envoy-gateway-system --timeout=3m
        sleep 5; kubectl get pods -n envoy-gateway-system -l control-plane=envoy-gateway -o wide'
```

**이렇게 보이면 성공**:

```txt
1
1
STATUS: deployed
REVISION: 3
1
deployment "envoy-gateway" successfully rolled out
NAME                             READY   STATUS    ...   NODE
envoy-gateway-yyyyyyyyyy-aaaaa   1/1     Running   ...   worker1
envoy-gateway-yyyyyyyyyy-bbbbb   1/1     Running   ...   worker2
```

| 어디서 멈췄나 | 뜻 |
| --- | --- |
| ① `0` | WSL 파일이 옛것이다. `git pull` 출력에 오류가 없었는지, `git log --oneline -1 -- infra/step3/node/envoy-gateway-values.yaml`이 `a62c795`인지 |
| ② `0` | `scp`가 안 됐다 (경로 · 연결) |
| `Error: UPGRADE FAILED ...` | Helm이 거절했다. 그 줄을 보낸다 |
| ③ `0` | upgrade가 실행되지 않았다 |
| Pod 이름 가운데(`5465c7cc8d`)가 그대로 | Pod 모양이 안 바뀌어 다시 뜨지 않았다 = 값이 적용되지 않았다 |

- 처음 고침 상자는 `helm upgrade` 출력을 `>/dev/null`로 버려서, 적용이 안 됐어도 알 수 없었다. 위 상자는 단계마다 숫자를 찍는다.

**11/20 실제 결과**:

| 회차 | 결과 | 판정 |
| --- | --- | --- |
| 첫 고침 상자 (`>/dev/null` 판) 뒤 확인 | `helm get values`에 `matchLabelKeys` **0**, 컨트롤러 2개 모두 **worker1** · 이름 가운데 `5465c7cc8d` 그대로 (`pdb-ha3` drain 때 옮겨진 Pod) | **적용 안 됨**. 출력을 버려서 어느 단계에서 안 됐는지는 남지 않았다 |
| 단계별 확인 상자 | ① `1` · ② `1` · `STATUS: deployed` · `REVISION: 3` · ③ `1` · `successfully rolled out` | **적용됨** |

```txt
1
envoy-gateway-values.yaml
1
STATUS: deployed
REVISION: 3
1
Waiting for deployment "envoy-gateway" rollout to finish: 1 out of 2 new replicas have been updated...
Waiting for deployment "envoy-gateway" rollout to finish: 1 old replicas are pending termination...
deployment "envoy-gateway" successfully rolled out
NAME                            READY   STATUS    RESTARTS   AGE   IP               NODE
envoy-gateway-5b96d8b5b-lrt2c   1/1     Running   0          7s    10.244.235.163   worker1
envoy-gateway-5b96d8b5b-z5xnd   1/1     Running   0          9s    10.244.189.99    worker2
```

- Pod 이름 가운데가 `5465c7cc8d` → **`5b96d8b5b`**로 바뀌었다 = 값이 들어가 Pod 모양이 바뀌었고 다시 떴다.
- 이번에는 새 Pod끼리만 세어(`matchLabelKeys`) **worker1 · worker2에 하나씩** 놓였다. 9.4.3 · `pdb-ha3`는 이 분산이 없던 상태(둘이 한 노드)에서 잰 것이다 (PDB 덕분에 공백은 없었다).
- 이후 9.4.5.3은 이 상태에서 `pdb-ha4`부터 잰다.

#### 9.4.3 다시 재기: 두 번

```bash
rebalance
ctlwatch pdb-ha1; maint pdb-ha1; ctlreport pdb-ha1
rebalance
ctlwatch pdb-ha2; maint pdb-ha2; ctlreport pdb-ha2
rebalance
grep -E 'pdb-' ~/.iot-step3/probe-summary.txt
```

**이렇게 보이면 성공** (가설이 맞는 경우):

```txt
...
== probe-loop 결과 (pdb-ha1) ==
...
/api/sensors  요청 4xx · 실패 0
/             요청 4xx · 실패 0
합계          요청 8xx · 실패 0
== 컨트롤러 Ready 0개였던 시각 (pdb-ha1)

== 실패 시각 (pdb-ha1)
(실패 없음)
...
2026-11-2x xx:xx:xx pdb-repro2  요청 8xx  실패 x
2026-11-2x xx:xx:xx pdb-ha1  요청 8xx  실패 0
2026-11-2x xx:xx:xx pdb-ha2  요청 8xx  실패 0
```

| 보이는 것 | 뜻 |
| --- | --- |
| drain 출력에 `Cannot evict pod "envoy-gateway-..."` | 컨트롤러도 PDB 때문에 하나씩만 쫓겨났다 |
| **컨트롤러 Ready 0개였던 시각: 빈 줄** | 점검 내내 컨트롤러가 1개 이상 살아 있었다 |
| **두 번 모두 실패 0** | 9.2의 web 실패는 컨트롤러가 비던 시간 때문이었다 → **원인 확인, 3.10 완료 기준 충족** |

**11/20 실제 결과** (컨트롤러 2개가 모두 worker2에 있던 상태에서 시작):

```txt
== probe-loop 결과 (pdb-ha1) ==
주소      http://54.180.134.58:30080
시간      20:23:14 ~ 20:25:32
/api/sensors  요청 453 · 실패 0
/             요청 453 · 실패 0
합계          요청 906 · 실패 0
== 컨트롤러 Ready 0개였던 시각 (pdb-ha1)

== 실패 시각 (pdb-ha1)
(실패 없음)
...
== probe-loop 결과 (pdb-ha2) ==
주소      http://54.180.134.58:30080
시간      20:26:26 ~ 20:28:46
/api/sensors  요청 456 · 실패 0
/             요청 456 · 실패 2
합계          요청 912 · 실패 2
실패 구간   20:27:41.420 ~ 20:27:43.639
실패 코드  000 ×2
== 컨트롤러 Ready 0개였던 시각 (pdb-ha2)

== 실패 시각 (pdb-ha2)
20:27:41.420  실패  /  000
20:27:43.639  실패  /  000
...
2026-11-20 20:09:39 pdb-repro2  요청 772  실패 12
2026-11-20 20:25:32 pdb-ha1  요청 906  실패 0
2026-11-20 20:28:46 pdb-ha2  요청 912  실패 2
```

| 측정 | 컨트롤러 | 컨트롤러 Ready 0개 | 실패 |
| --- | --- | --- | --- |
| 9.2 `maint-pdb` | 1개 | (기록 안 함) | 4건, **`/`만**, 띄엄띄엄 |
| 9.4.1 `pdb-repro2` | 1개 | 약 3초 · 4초 | **12건, 두 경로 모두, 10여 초 연속** |
| 9.4.3 `pdb-ha1` | 2개 + PDB | **없음** | **0건** |
| 9.4.3 `pdb-ha2` | 2개 + PDB | **없음** | **2건, `/`만**, 2초 간격 연속 (20:27:41 ~ 43) |

#### 9.4.4 판정

| 결과 | 판단 | 다음 |
| --- | --- | --- |
| 9.4.1 실패가 컨트롤러 0개 구간 안 + 9.4.3 두 번 모두 0건 | **가설 맞음** | 컨트롤러 2개 · PDB를 그대로 두고 10장으로 |
| 9.4.3에서도 web 실패가 남음 | 컨트롤러와 상관없는 원인 | 실패 시각과 drain 출력을 보내 준다. web 종료 과정(preStop · nginx)을 따로 본다 |
| 9.4.3에서 컨트롤러 Ready 0개 구간이 생김 | PDB · 분산이 컨트롤러에 안 걸림 | `kubectl get pdb -n envoy-gateway-system`, 컨트롤러 Pod 위치 확인 |

**11/20 판정**: 실패가 **두 종류**였다.

| 종류 | 모습 | 원인 | 상태 |
| --- | --- | --- | --- |
| ① 입구 전체가 끊김 | 두 경로 모두 10여 초 연속 `000` (9.4.1 12건) | **컨트롤러가 0개가 되는 순간** 시작. 컨트롤러 2개 + PDB로 공백을 없애자 두 번 모두 사라졌다 | **확인 · 해결** |
| ② web만 드물게 | `/`만 1 ~ 2번 연달아 `000` (9.2 4건, `pdb-ha2` 2건) | 컨트롤러가 계속 살아 있어도 났다 → **컨트롤러와 상관없다** | **남음** |

- ①은 원인이 확인됐다: 공백이 있으면(9.4.1) 실패가 공백 시작 직후에 시작했고, 공백을 없애면(9.4.3) 그 모습의 실패가 두 번 모두 없었다.
- ②는 9.2에서 이미 보였던 모습(`/`만, `/api`는 0건)과 같다. 9.2의 4건 중 적어도 일부는 ①이 아니라 ②였을 수 있다.
- ②는 web(nginx) 쪽만 해당한다. api(uvicorn)는 모든 측정에서 이런 실패가 0건이었다. 같은 preStop 2초인데 web만 나므로, **web Pod가 내려갈 때 nginx가 연결을 정리하는 방식**을 다음에 본다 (판정표 둘째 줄).
- **3.10 완료 기준(실패 0)은 아직 충족하지 못했다**: `pdb-ha2` 912건 중 2건.

끝나면 **10장 `stop-step.sh`**로 요금을 멈춘다.


### 9.4.5 남은 web 실패 원인 찾기: Envoy 접근 로그

9.4.4의 ② (`/`만 드물게 `000`)가 **어디서** 멈췄는지 찾는다. Envoy는 요청마다 접근 로그 한 줄(응답 코드, 실패 이유, 걸린 시간, **보낸 Pod 주소 `upstream_host`**)을 남긴다. 실패한 요청의 그 줄을 찾으면 Envoy가 어느 web Pod로 보냈고, 그 Pod가 그때 어떤 상태였는지 알 수 있다.

| 무엇을 | 어떻게 |
| --- | --- |
| 실패한 요청을 정확히 찾기 | `probe-loop.sh`가 요청마다 User-Agent를 `probe-loop/<이름표>/<번호>`로 보내고, 실패 줄 끝에 `#번호`를 찍는다 |
| Envoy 로그 모으기 | Envoy Pod는 점검 중 쫓겨나 로그가 같이 사라진다 → `evwatch`가 cp에서 Envoy Pod마다 `kubectl logs -f`를 붙여 파일로 남긴다 (새로 뜬 Envoy에도 1초 안에 붙는다) |
| Pod 상태 기록 | 같은 `evwatch`가 web · api Pod 변화(`kubectl get -w`: IP · Running · Terminating)를 한국 시각과 함께 남긴다 |
| 맞춰 보기 | `infra/step3/check/envoy-why.py <이름표>`: 실패 요청 → 접근 로그 줄 → `upstream_host` IP → 그 시각의 Pod 이름 · 상태 |

- `pdb-ha2`의 2건은 이 로그를 모으기 전이라 분석할 수 없다. 같은 점검을 로그를 모으며 다시 돌린다.
- 실패가 드물다(912건 중 0 ~ 2건). 한 번에 안 나면 이름표를 바꿔 **최대 3번**까지 돌린다. 실패가 안 나도 "1초 넘게 걸린 요청"이 단서가 될 수 있다.
- simulator는 켜지 않는다. 새 AWS 리소스 없음.

#### 9.4.5.0 준비

```bash
cd ~/iot-cloud/iot-app && git pull          # probe-loop.sh(User-Agent 번호) · envoy-why.py
bash -n infra/step3/check/probe-loop.sh && grep -c 'probe-loop/\$LABEL/\$n' infra/step3/check/probe-loop.sh
```

**이렇게 보이면 성공**: `1` (새 `probe-loop.sh`다).

컨트롤러 위치를 확인한다:

```bash
ssh cp 'helm get values eg -n envoy-gateway-system | grep -c matchLabelKeys; kubectl get pods -n envoy-gateway-system -l control-plane=envoy-gateway -o wide'
```

**이렇게 보이면 성공**: `1`, 컨트롤러 2개가 **worker1 · worker2에 하나씩**. `0`이거나 둘 다 한 노드면 **9.4.2의 "고침" 상자**(`git pull` 뒤 `scp` + `helm upgrade`)를 먼저 실행한다. 클러스터를 껐다 켰다면 9.4.0부터 (GW · 함수).

#### 9.4.5.1 접근 로그가 남는지 확인

```bash
curl -s -o /dev/null -A probe-check -w "%{http_code}\n" "$GW/"
sleep 2
ssh cp 'kubectl logs -n envoy-gateway-system -l gateway.envoyproxy.io/owning-gateway-name=iot-gw -c envoy --tail=300 --prefix | grep probe-check'
```

**이렇게 보이면 성공** (한 줄, 길어서 줄임):

```txt
200
[pod/envoy-iot-gw-xxxxxxxxx-xxxxx/envoy] {":authority":"...","start_time":"2026-11-20T11:40:01.123Z","method":"GET","x-envoy-origin-path":"/","response_code":200,"response_flags":"-",...,"duration":2,...,"user-agent":"probe-check",...,"upstream_host":"10.244.x.x:8080",...}
```

| 보이는 것 | 뜻 |
| --- | --- |
| JSON 한 줄, `"user-agent":"probe-check"` · `"upstream_host":"10.244.x.x:8080"` | Envoy Gateway 기본 접근 로그가 켜져 있고 필요한 칸이 다 있다 |
| 아무 줄도 없음 | 접근 로그가 꺼져 있거나 형식이 다르다 → **멈추고 결과를 보낸다** (EnvoyProxy에 로그 설정을 넣어야 한다) |
| 줄은 있는데 `user-agent`가 없음 | 그래도 된다. `envoy-why.py`가 시각 · 경로로 찾는다 |

#### 9.4.5.2 로그 수집 함수

```bash
# cp에서 Envoy Pod마다 로그를 따라 붙이고, web · api Pod 변화를 기록한다. $1 = 이름표
evwatch() {
  ssh cp 'rm -rf /tmp/ev; mkdir -p /tmp/ev; echo $$ > /tmp/ev/loop.pid
    kubectl get pods -n iot -l "app.kubernetes.io/name in (web,dashboard-api)" -o wide -w --no-headers 2>&1 \
      | while IFS= read -r l; do echo "$(TZ=Asia/Seoul date +%T.%3N) $l"; done > /tmp/ev/pods.log &
    while :; do
      for n in $(kubectl get pods -n envoy-gateway-system -l gateway.envoyproxy.io/owning-gateway-name=iot-gw --field-selector=status.phase=Running -o jsonpath="{.items[*].metadata.name}"); do
        [ -e /tmp/ev/$n.log ] || kubectl logs -f -n envoy-gateway-system $n -c envoy > /tmp/ev/$n.log 2>&1 &
      done
      sleep 1
    done' > "/tmp/evwatch-$1.out" 2>&1 &
  EVW=$!
  sleep 3; ssh cp 'ls /tmp/ev'
}
# 수집을 멈추고 cp의 로그를 WSL /tmp/ev-<이름표>/ 로 가져온다
evstop() {
  ssh cp 'kill $(cat /tmp/ev/loop.pid) 2>/dev/null; pkill -f "[k]ubectl logs -f -n envoy-gateway-system"; pkill -f "[k]ubectl get pods -n iot -l"; sleep 1; tar czf - -C /tmp ev' > "/tmp/ev-$1.tgz"
  kill "$EVW" 2>/dev/null; wait "$EVW" 2>/dev/null
  rm -rf "/tmp/ev-$1"; mkdir -p "/tmp/ev-$1"; tar xzf "/tmp/ev-$1.tgz" -C "/tmp/ev-$1" --strip-components=1
  echo "== 모은 로그 ($1)"; wc -l "/tmp/ev-$1"/*.log
}
```

아무 출력이 없으면 성공 (함수만 만들었다).

- `pkill`의 `[k]ubectl`은 일부러 쓴 것이다. 그냥 `kubectl`로 쓰면 이 명령을 실행하는 셸 자신도 이름이 맞아 함께 죽는다.
- cp의 `/tmp/ev`는 다음 `evwatch`가 지우고 새로 만든다.

#### 9.4.5.3 로그를 모으며 점검

```bash
rebalance
evwatch pdb-ha3; ctlwatch pdb-ha3; maint pdb-ha3; ctlreport pdb-ha3; evstop pdb-ha3
python3 infra/step3/check/envoy-why.py pdb-ha3
```

실패가 0건이면 `rebalance` 뒤 이름표를 `pdb-ha4`, `pdb-ha5`로 바꿔 같은 줄을 다시 돌린다 (최대 3번).

**이렇게 보이면 성공** (`evwatch` 직후 · `evstop` · `envoy-why`):

```txt
envoy-iot-gw-xxxxxxxxx-aaaaa.log
envoy-iot-gw-xxxxxxxxx-bbbbb.log
loop.pid
pods.log
...
== 모은 로그 (pdb-ha3)
   9xx /tmp/ev-pdb-ha3/envoy-iot-gw-xxxxxxxxx-aaaaa.log
   ...
    4x /tmp/ev-pdb-ha3/pods.log
== envoy-why (pdb-ha3) : 실패 x건 · 접근 로그 1xxx줄 (Envoy 5개: ...) · Pod 변화 1xx줄
로그에서 찾은 이번 요청 9xx / 보낸 요청 9xx (100.0%)

20:4x:xx.xxx  실패  /  000  #12xx
  Envoy envoy-iot-gw-...  시작 20:4x:xx.xxx  응답 0  flags DC  2001ms
  details downstream_remote_disconnect  종료 -  upstream 실패 이유 -
  → upstream 10.244.x.x:8080  = web-xxxxxxxxx-xxxxx  (Terminating 된 지 0.9초)

== 1초 넘게 걸린 요청 x건
  ...
```

- **`로그에서 찾은 이번 요청`이 100%에 가까워야** 실패 0건을 믿을 수 있다 (실패가 빠진 로그 속에 있었을 수 있으므로). 낮으면 `cat /tmp/evwatch-<이름표>.out`.
- 접근 로그 줄 수는 요청 수보다 많다. 점검 전부터 떠 있던 Envoy는 `kubectl logs -f`가 **이전 기록부터** 보여 주기 때문이다 (이름표가 달라 섞이지 않는다).
- Envoy는 **5개**가 정상이다: 처음 2개 + worker1 drain 때 1개 + worker2 drain 때 2개(PDB로 하나씩).
- `evstop` 뒤 `[1]+  Exit 255  ssh cp 'rm -rf /tmp/ev; ...` 줄은 정상이다. `evstop`이 cp의 수집 루프를 끝내서 그 ssh가 끊긴 것이다.

**11/20 실제 결과 (`pdb-ha3`)**:

```txt
== probe-loop 결과 (pdb-ha3) ==
주소      http://54.180.134.58:30080
시간      20:43:47 ~ 20:46:17
/api/sensors  요청 484 · 실패 0
/             요청 484 · 실패 0
합계          요청 968 · 실패 0
== 컨트롤러 Ready 0개였던 시각 (pdb-ha3)

== 실패 시각 (pdb-ha3)
(실패 없음)
[1]+  Exit 255                ssh cp 'rm -rf /tmp/ev; ...
== 모은 로그 (pdb-ha3)
   245 /tmp/ev-pdb-ha3/envoy-iot-gw-655764c76-c9jgg.log
   161 /tmp/ev-pdb-ha3/envoy-iot-gw-655764c76-lr9qr.log
   158 /tmp/ev-pdb-ha3/envoy-iot-gw-655764c76-mfhwx.log
   342 /tmp/ev-pdb-ha3/envoy-iot-gw-655764c76-mhd6n.log
   268 /tmp/ev-pdb-ha3/envoy-iot-gw-655764c76-w7dhw.log
   109 /tmp/ev-pdb-ha3/pods.log
  1283 total
== envoy-why (pdb-ha3) : 실패 0건 · 접근 로그 1162줄 (Envoy 5개: ...) · Pod 변화 109줄
(실패 없음)
```

- **실패 0건**, 컨트롤러 공백 없음, 1초 넘게 걸린 요청도 없음. 수집은 정상이었다 (Envoy 5개 모두 붙음, Pod 변화 109줄).
- 9.4.5.1 확인 줄에서 접근 로그가 JSON으로 남는 것을 확인했다 (`envoy-iot-gw-655764c76-mhd6n`).
- 이번 회차 직전의 `helm get values`에는 `matchLabelKeys`가 없었다 → 9.4.2의 "고침"(컨트롤러 분산 다시 적용)은 아직 안 된 상태로 잰 것이다. 컨트롤러는 PDB 덕분에 이번에도 공백이 없었다.
- web만 드문 실패는 지금까지 `/` 요청 기준 **약 1,350건 중 2건**(`pdb-ha1` 453 · `pdb-ha2` 456 · `pdb-ha3` 484)이다. 원인을 보려면 실패가 나는 회차가 필요하다 → `pdb-ha4`, `pdb-ha5`.
- `envoy-why.py`에 **로그에서 찾은 이번 요청 / 보낸 요청** 줄을 추가했다 (`git pull`). 100%에 가까워야 "실패 0"이나 "로그에 없음"을 믿을 수 있다. 이미 모은 `pdb-ha3`도 다시 돌려 확인할 수 있다: `python3 infra/step3/check/envoy-why.py pdb-ha3`.

**다음 회차: `pdb-ha4`** (컨트롤러가 노드마다 1개가 된 뒤, 9.4.2 고침 결과)

```bash
cd ~/iot-cloud/iot-app && git pull        # envoy-why.py 수집률 줄
rebalance
evwatch pdb-ha4; ctlwatch pdb-ha4; maint pdb-ha4; ctlreport pdb-ha4; evstop pdb-ha4
python3 infra/step3/check/envoy-why.py pdb-ha4
```

**이렇게 보이면 성공**: `rebalance` 뒤 앱 3개 · Envoy가 노드마다 1개씩, 끝에 `== probe-loop 결과 (pdb-ha4) ==` · `컨트롤러 Ready 0개였던 시각` · `로그에서 찾은 이번 요청 ... (100% 가까이)` · `envoy-why` 결과가 모두 나온다.

- 실패가 있으면: `envoy-why` 결과 화면을 노션에 넣고 9.4.5.4로 판정한다.
- 실패가 0건이면: 아래 상자로 **한 번 더** 잰다. web만 나는 실패는 드물어서(`/` 약 1,350건 중 2건) 한 번 0건이 나왔다고 "고쳐졌다"고 할 수 없고, 분석할 실패 기록도 없기 때문이다. 이름표를 바꾸는 이유는 결과 파일(`/tmp/probe-…`, `/tmp/ev-…`)과 요약 줄이 앞 회차와 섞이거나 덮이지 않게 하려는 것이다.

```bash
rebalance
evwatch pdb-ha5; ctlwatch pdb-ha5; maint pdb-ha5; ctlreport pdb-ha5; evstop pdb-ha5
python3 infra/step3/check/envoy-why.py pdb-ha5
```

- `pdb-ha5`가 **마지막**이다 (`pdb-ha3` · `ha4` · `ha5` 세 번). 그래도 0건이면 더 돌리지 않고, 세 번의 결과를 모아 9.4.5.4에서 판정한다.

**11/20 실제 결과 (`pdb-ha4` · `pdb-ha5`, 컨트롤러 노드마다 1개)**:

```txt
== probe-loop 결과 (pdb-ha4) ==
주소      http://54.180.134.58:30080
시간      21:01:21 ~ 21:03:36
/api/sensors  요청 438 · 실패 0
/             요청 438 · 실패 0
합계          요청 876 · 실패 0
== 컨트롤러 Ready 0개였던 시각 (pdb-ha4)

== 실패 시각 (pdb-ha4)
(실패 없음)
== 모은 로그 (pdb-ha4)
   206 /tmp/ev-pdb-ha4/envoy-iot-gw-655764c76-2lzlq.log
   323 /tmp/ev-pdb-ha4/envoy-iot-gw-655764c76-7n2fk.log
   129 /tmp/ev-pdb-ha4/envoy-iot-gw-655764c76-9stch.log
   222 /tmp/ev-pdb-ha4/envoy-iot-gw-655764c76-lr9qr.log
   145 /tmp/ev-pdb-ha4/envoy-iot-gw-655764c76-m5f2g.log
   110 /tmp/ev-pdb-ha4/pods.log
== envoy-why (pdb-ha4) : 실패 0건 · 접근 로그 1018줄 (Envoy 5개: ...) · Pod 변화 110줄
로그에서 찾은 이번 요청 827 / 보낸 요청 876 (94.4%)  ←빠진 요청이 있다: ...
(실패 없음)
...
== probe-loop 결과 (pdb-ha5) ==
주소      http://54.180.134.58:30080
시간      21:06:50 ~ 21:09:06
/api/sensors  요청 441 · 실패 0
/             요청 441 · 실패 0
합계          요청 882 · 실패 0
== 컨트롤러 Ready 0개였던 시각 (pdb-ha5)

== 실패 시각 (pdb-ha5)
(실패 없음)
== envoy-why (pdb-ha5) : 실패 0건 · 접근 로그 1010줄 (Envoy 5개: ...) · Pod 변화 113줄
로그에서 찾은 이번 요청 858 / 보낸 요청 882 (97.3%)  ←빠진 요청이 있다: ...
(실패 없음)
```

- 두 회차 모두 **실패 0**, 컨트롤러 공백 없음, Envoy 5개 모두 수집, 1초 넘게 걸린 요청 없음.
- 수집률이 94.4% · 97.3%로 100%가 아니다. 점검 중 새로 뜬 Envoy에 `evwatch`가 붙기 전(최대 1초 + `kubectl logs` 시작 시간)에 처리된 요청이 빠진 것으로 보인다. **실패 수는 `probe-loop`가 직접 센 것이라 수집률과 상관없이 0이다.** 수집률은 "실패가 났을 때 그 요청의 로그를 찾을 수 있는가"에만 영향이 있다.

**컨트롤러 2개 이후 전체 (9.4.3 · 9.4.5)**:

| 측정 | 컨트롤러 배치 | 요청 | 실패 | 컨트롤러 Ready 0개 |
| --- | --- | --- | --- | --- |
| `pdb-ha1` | 2개, 한 노드 | 906 | 0 | 없음 |
| `pdb-ha2` | 2개, 한 노드 | 912 | **2 (`/`만)** | 없음 |
| `pdb-ha3` | 2개, 한 노드 · 로그 수집 | 968 | 0 | 없음 |
| `pdb-ha4` | **노드마다 1개** · 로그 수집 | 876 | **0** | 없음 |
| `pdb-ha5` | **노드마다 1개** · 로그 수집 | 882 | **0** | 없음 |
| 합계 | | **4,544** | **2** (`/` 2,272건 중 2) | |


#### 9.4.5.4 판정

| `envoy-why` 결과 | 뜻 | 다음에 볼 곳 |
| --- | --- | --- |
| `upstream` = 옛 web Pod, **`Terminating 된 지 N초`** | Envoy가 내려가는 중인 web Pod로 보냈고, 그 Pod가 응답하지 않았다 | nginx 종료 과정: preStop 2초가 모자란지, nginx가 keepalive 연결을 어떻게 닫는지 |
| `upstream` = 옛 web Pod, `Running` (곧 Terminating) | 쫓겨나기 직전·직후 경계에서 받은 요청이 멈췄다 | 위와 같음 |
| `upstream` = **새** web Pod (`Running`), 오래 걸림 | 막 Ready가 된 Pod의 첫 요청이 느렸다 | web readiness · nginx 시작 |
| `upstream` = `-`, flags `UH` · `UF` · `NR` | Envoy가 보낼 web Pod를 못 찾았다 | Envoy 엔드포인트 반영 |
| **Envoy 로그에 없음** | 요청이 Envoy까지 못 갔다 (NodePort가 내려가는 Envoy로 보냈을 수 있다) | Envoy 종료 과정 |

- `flags`(response_flags) 뜻: `DC` = 클라이언트(probe-loop, 2초 제한)가 먼저 끊음, `UC` = upstream 연결이 끊김, `UF` = upstream 연결 실패, `UH` = 보낼 upstream 없음, `NR` = 맞는 경로 없음.
- 결과를 보내 주면, 판정에 맞는 수정을 만들고 같은 점검을 두 번 다시 잰다 (9.4.3과 같은 방식).

**11/20 판정**:

- **web만 드문 실패(②)는 로그를 모은 세 번(`pdb-ha3` · `ha4` · `ha5`, 2,726건)에서 한 번도 다시 나지 않았다.** 그래서 위 표의 어느 경우인지 **판정하지 못했다.** `pdb-ha2`의 2건은 로그를 모으기 전이라 원인을 알 수 없고, 이번 측정으로는 **원인 미확정**으로 남긴다.
- 최종 설정(앱 · Envoy · 컨트롤러 모두 2개, 노드마다 1개, PDB)으로 잰 **`pdb-ha4` · `pdb-ha5` 두 번 연속 실패 0**이다. 9.4.3에서 정한 기준("두 번 모두 실패 0")을 이 설정에서 충족했다 → **3.10 완료 기준 충족으로 본다.**
- 단, "web 실패가 0이 됐다"가 아니라 "**최종 설정으로 두 번 재서 0이었고, 그 전의 드문 실패(4,544건 중 2건)는 재현되지 않아 원인을 모른다**"가 정확한 기록이다. 다시 나면 같은 도구(`evwatch` · `envoy-why.py`)로 바로 원인을 볼 수 있다.

---

## 10. 단계를 마칠 때: 요금 멈추기

```bash
cd ~/iot-cloud/iot-app
bash infra/step3/stop-step.sh
```

**이렇게 보이면 성공** (끝 부분):

```txt
== 3/4 EC2 정지 (worker → cp)
stopped: worker1 · worker2
stopped: cp

== 4/4 남은 요금 점검 (리전 ap-northeast-2)
EBS 볼륨         3개 · 90GB   (정지해도 과금. 지우는 것은 3.14)
Elastic IP       0개           (0이어야 함)
NAT Gateway      0개           (0이어야 함)
Load Balancer    0개           (0이어야 함, step3는 NodePort)
SQS 메시지       본 큐 0 · DLQ 0
끝: 시간당 요금 없음. 남는 것은 EBS 90GB 저장 요금뿐이다.
```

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
| 9.4.2 `helm template` 결과가 비어 있음 | 차트를 못 받았거나 값 이름이 차트와 다름 | `2>/dev/null`을 빼고 다시 실행해 오류를 본다. `helm show values oci://docker.io/envoyproxy/gateway-helm --version v1.10.0 \| grep -n -A3 -E 'replicas\|podDisruptionBudget'` |
| 9.4.2 컨트롤러 하나가 `Pending` (`didn't match pod topology spread constraints`) | 분산 라벨이 selector와 다름 | 9.4.2 첫 명령의 selector 라벨로 `envoy-gateway-values.yaml`의 `matchLabels`를 고친다 |
| 9.4 `ctlwatch` 기록이 비어 있음 | ssh가 바로 끊김 | `cat /tmp/ctl-<이름표>.log`로 오류 확인. 함수를 다시 붙여 넣는다 |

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
| **컨트롤러 2개** | 최종 설정으로 **두 번 연속 실패 0** (`pdb-ha4` · `ha5`) | 9.4 |
| 정리 | `stop-step.sh` 끝에 **`시간당 요금 없음`** | 10장 |

### 상태 (시작 → 끝)

| 항목 | 시작 (3.9 끝) | 끝 (3.10) |
| --- | --- | --- |
| 자원 측정 | 없음 | metrics-server v0.9.1 (`kubectl top`) |
| 앱 개수 | 1개씩 | **2개씩**, 노드마다 1개 (topologySpread) |
| 앱 QoS | `BestEffort` | **`Burstable`** (CPU request, memory request = limit) |
| Envoy | 1개, 기본값 100m · 512Mi | **2개**, 노드마다 1개, 20m · 128Mi |
| Envoy Gateway 컨트롤러 | 1개, PDB 없음 | **2개**, 노드마다 1개, **PDB minAvailable 1** (Helm 값 `envoy-gateway-values.yaml`) |
| PDB | 없음 | 앱 3개 + Envoy **minAvailable 1** |
| 측정 도구 | `probe-loop.sh` · `check-seq.py` | + `top-sample.sh` |
| AWS | 변화 없음 | 변화 없음 |

### 실제 실행 결과 (실행 후 채움)

| 항목 | 결과 |
| --- | --- |
| 실행 날짜 | 2026-11-20 |
| 실측 최대 (api · web · worker · envoy) CPU / 메모리 | 28m / 65Mi · 1m / 3Mi · 9m / 48Mi · 7m / 19Mi |
| 정한 값 (requests · limits) | api 50m / 112Mi · web 10m / 32Mi · worker 20m / 80Mi · envoy 20m / 128Mi |
| `maint-base` 실패 · 어느 drain | 664건 중 13건 (`000` ×11, `503` ×2). worker1 drain(Envoy만) 7건 약 16초, worker2 drain(앱 3개 + Envoy) 6건 약 10초 |
| `rolling-r2` 실패 · 교체 시간 | 582건 중 0건, 19.9초 (3.9의 1개씩은 11.0 ~ 11.5초) |
| `maint-nopdb` 실패 · 어느 drain | 682건 중 14건, 모두 worker2 drain (`503` ×6 → `000` ×8, 약 21초). worker1 drain은 0건 |
| `maint-pdb` 실패 · worker2 drain 시간 · 빠진 seq | 840건 중 **4건, 모두 `/`(web)** (`000` ×3, `503` ×1, 두 drain에서 2건씩). `/api` 0건. worker2 drain 28.7초 (PDB 대기). 빠진 seq 0 (204건), 큐 · DLQ 0. **완료 기준 미달 → 9.4** |
| 9.4.1 `pdb-repro2` (컨트롤러 1개) 실패 · 컨트롤러 Ready 0개 구간 | 772건 중 12건 (`/api` 5 · `/` 7, `000` ×11 · `503` ×1). 컨트롤러 공백 약 3초 · 4초, 실패는 두 drain 모두 **공백 시작 직후 시작**해 10여 초 이어짐 |
| 9.4.2 `eg-upgrade` 실패 · 컨트롤러 위치 | 398건 중 0건. 컨트롤러 2개 · PDB 생성, 단 처음엔 **둘 다 worker2** (`matchLabelKeys` 빠짐) → 값 고쳐 `REVISION: 3`, **worker1 · worker2에 하나씩** |
| 9.4.3 `pdb-ha1` · `pdb-ha2` (컨트롤러 2개) 실패 | 906건 중 **0건** · 912건 중 **2건 (`/`만, `000`)**. 컨트롤러 Ready 0개 구간 두 번 모두 없음 → 입구 전체 끊김은 해결, web만 드문 실패는 남음 |
| 9.4.5 `pdb-ha3` · `ha4` · `ha5` (로그 수집) | 968 · 876 · 882건 모두 **실패 0** (ha4 · ha5는 컨트롤러 노드마다 1개). web 드문 실패는 재현 안 됨 → 원인 미확정 |

다음 단계: **3.11 전용 ServiceAccount와 최소 권한**.
