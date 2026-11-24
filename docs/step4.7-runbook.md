# step4.7 자동 확장

dashboard-api에 **HPA**(CPU 사용률 60%, 2 ~ 10개)를 붙이고, 클러스터 안에서 부하를 줘서 **Pod가 늘었다가 줄어드는지**, Pod가 노드에 다 안 들어가면 **Auto Mode가 노드를 늘렸다가 줄이는지** 확인한다. HPA가 CPU 사용량을 읽으려면 metrics-server가 필요한데 EKS Auto Mode에는 기본으로 없다 → EKS 추가 기능으로 넣는다.

| 이번에 하는 것 | 결과 |
| --- | --- |
| `setup-metrics.sh` | EKS 추가 기능 **metrics-server** ACTIVE, `kubectl top` 값이 나온다 |
| chart 수정 (iot-manifests) + `deploy.sh` | HPA `dashboard-api` (**CPU 60%, 2 ~ 10개**, 줄이기 120초). **EC2 렌더링은 그대로**. chart **0.6.0** |
| `deploy.sh --set ...cpu=500m` (시험 때만) | dashboard-api CPU 요청 50m → **500m** → Pod가 늘면 노드에 다 안 들어간다 |
| `hpa-test.sh` | 부하 8분: 복제 **2 → 10개 안팎**, 노드 **2 → 4대 안팎** → 부하 뒤 **2개 · 2대로 돌아온다** |
| `deploy.sh` (되돌리기) · `verify-eks.sh` | CPU 요청 **50m**, **16개 중 16개 통과** |

- 회색 상자 안의 명령을 **복사해서 붙여 넣고 Enter**만 누르면 된다. 명령은 **모두 WSL**에서, **레포 맨 위(`~/iot-cloud/iot-app`)**에서 실행한다.
- 상자마다 **"이렇게 보이면 성공"** 출력이 있다. 다르면 8. 문제 해결에서 같은 증상을 찾는다.
- 시험 중에 노드가 **20분 안팎 동안 1 ~ 2대 더** 생긴다 (c5a.large 시간당 약 \$0.09씩 → 몇 센트). **EC2 개발 클러스터는 정지 상태 그대로.**

> **각 장의 출력은 실행 전에 만든 예시다.** 11/24 실제 결과는 9장 "실제 실행 결과"에 있다 (Pod 2 → 10 → 2, 노드 2 → 4 → 2, 요청 392,157번 실패 0).<br />
> 복제 수 · 노드 수 · 시간 · 요청 수는 내 화면과 다르다 (부하 · 노드 크기에 따라). **굵은 글자**가 같으면 성공이다.<br />
> 화면 그림을 노션에 올릴 때 **계정 ID는 가린다** (3장 · 6장 이미지 주소).

---

## 목차

- 0장 시작 전에
- 1장 바꾸는 것
- 2장 metrics-server (`setup-metrics.sh`)
- 3장 HPA 배포 (`deploy.sh`)
- 4장 시험용으로 CPU 요청 올리기
- 5장 부하 시험 (`hpa-test.sh`)
- 6장 되돌리기 · verify
- 7장 step3과 비교 · 요금
- 8장 문제 해결
- 9장 결과 요약

---

## 0. 시작 전에

```bash
cd ~/iot-cloud/iot-app
git pull
git -C ../iot-manifests pull
ls infra/step4/eks
```

| 항목 | 확인 (WSL) | 이렇게 나오면 됨 |
| --- | --- | --- |
| 최신 코드 | `ls infra/step4/eks` | 4.6 파일과 **`hpa-test.sh  setup-metrics.sh`** |
| 최신 chart | `grep -A1 '^hpa:' ../iot-manifests/charts/iot-app/values-eks.yaml` | **`enabled: true`** (커밋 `e3b26db`) |
| 4.6 끝 상태 | `bash infra/step4/eks/zone-check.sh` | **`가용 영역 분산 확인 통과`** (노드 2a · 2b) |
| metrics-server | `kubectl --context iot-eks top nodes` | **`Metrics API not available`** (아직 없다. 2장에서 넣는다) |
| verify가 돌고 있지 않은지 | `kubectl --context iot-eks get pods -n iot -l app.kubernetes.io/name=verify` | **`Running` 없음** |
| EC2 개발 클러스터 | `aws ec2 describe-instances --filters Name=tag:Project,Values=step3 --query 'Reservations[].Instances[].State.Name' --output text` | **`stopped stopped stopped`** |

---

## 1. 바꾸는 것

```txt
 부하 Job load-dashboard (Pod 4 × 동시 8)                     metrics-server (EKS 추가 기능, kube-system)
   └ http://dashboard-api.iot.svc:8000/api/thresholds          │ kubelet에서 Pod CPU 사용량을 15초마다
            │                                                  ▼
            ▼                                       HPA dashboard-api: 평균 CPU 사용률 > 60% 이면 늘린다
   dashboard-api Pod 2개 ──────────────────────────▶   (사용률 = 사용량 / requests.cpu, 2 ~ 10개)
            │ 늘어난 Pod가 노드에 다 안 들어가면 Pending
            ▼
   Auto Mode(Karpenter)가 노드를 만든다 ── 부하가 끝나면: HPA가 120초 뒤 줄인다 → 빈 노드는 Auto Mode가 지운다
```

| 정한 값 | 이유 |
| --- | --- |
| **HPA(CPU)** 로 **dashboard-api** | 사용자 요청을 받는 API. CPU 사용률은 가장 기본적인 HPA 기준이다. (설계 문서의 KEDA · SQS 큐 기준 sensor-worker 확장은 이번 범위에서 HPA로 바꿨다) |
| metrics-server = **EKS 추가 기능** | step3.10은 `components.yaml`을 직접 넣었다. EKS는 추가 기능으로 넣으면 버전 · 갱신을 EKS가 관리하고 `--delete` 한 줄로 지운다 |
| 목표 **60%**, **2 ~ 10개** | 최소 2개는 3.10 · 4.6 그대로 (PDB · 영역마다 1개). 60%면 늘어나기 전에 여유가 남는다 |
| 줄이기 안정화 **120초** (기본 300초) | 부하가 끝난 뒤 2분 동안 계속 낮아야 줄인다 (잠깐 낮아졌다고 바로 줄이지 않는다). 시험 시간을 줄이려고 기본보다 짧게 |
| Deployment에 `replicas` 를 **적지 않는다** | 적어 두면 `helm upgrade` 할 때마다 2로 되돌려 HPA와 싸운다. 처음 배포할 때 한 번 1개로 떨어졌다가 HPA가 바로 2개로 올린다 (3장) |
| 부하는 **클러스터 안 Job → Service** | WSL 한 대로는 CPU를 목표까지 올리기 어렵다. ALB · 허용 IP와 관계없이 반복할 수 있다. 이미지는 dashboard-api 이미지의 python을 쓴다 (새 이미지 없음) |
| 시험 때만 CPU 요청 **500m** | 실제 값 50m면 10개가 돼도 500m라 지금 노드 2대에 다 들어간다 → 노드는 늘지 않는다. 500m면 노드 한 대(2 vCPU)에 3개 안팎이라 노드가 늘어난다. 끝나면 6장에서 50m로 되돌린다 |

---

## 2. metrics-server (`setup-metrics.sh`)

```bash
bash infra/step4/eks/setup-metrics.sh
```

**이렇게 보이면 성공** — 추가 기능 **`만듦`** · **`ACTIVE`**, APIService **`Available True`**, `top nodes` · `top pods` 에 **CPU · 메모리 값**이 나온다:

```txt
== 1/3 EKS 추가 기능 metrics-server
만듦      metrics-server v0.8.0-eksbuild.1 (Kubernetes 1.36 기본 버전) → ACTIVE 기다림 (1 ~ 3분)
  metrics-server v0.8.0-eksbuild.1 ACTIVE
DEPLOY           READY   WANT
metrics-server   2       2

== 2/3 APIService v1beta1.metrics.k8s.io
Available True

== 3/3 kubectl top (첫 값은 1 ~ 2분 뒤)
NAME                  CPU(cores)   CPU(%)   MEMORY(bytes)   MEMORY(%)
i-013299ef4a8ecf209   61m          3%       1012Mi          28%
i-010556080d28731d3   58m          3%       1103Mi          31%

NAME                             CPU(cores)   MEMORY(bytes)
dashboard-api-6c9d8f7b5-9bfkm    3m           61Mi
...

다음: bash infra/step4/eks/hpa-test.sh   (HPA: kubectl --context iot-eks get hpa -n iot)
```

| 보이는 것 | 뜻 |
| --- | --- |
| 버전 `v0.x.x-eksbuild.N` | 이 클러스터 버전의 **기본 버전**을 골랐다 (`describe-addon-versions`). 숫자는 다를 수 있다 |
| `READY 2` | 추가 기능은 metrics-server를 2개로 띄운다 (step3.10은 1개) |
| `top` 값 | dashboard-api는 평소 **몇 m** (요청 50m의 10% 안팎) → HPA는 2개 그대로 |

콘솔: EKS > `iot-eks` > 추가 기능 > **metrics-server · 활성** (그림을 남긴다).

---

## 3. HPA 배포 (`deploy.sh`)

```bash
bash infra/step4/eks/deploy.sh
kubectl --context iot-eks get hpa -n iot
```

**이렇게 보이면 성공** — 차트 **`iot-app-0.6.0`** · **`deployed`**, dashboard-api **READY 2**, HPA **`cpu: 6%/60%`** 처럼 **값이 보이고** (`<unknown>` 이 아님) **MINPODS 2 · MAXPODS 10 · REPLICAS 2**:

```txt
REVISION  UPDATED                   STATUS    CHART          APP VERSION  DESCRIPTION
5         Tue Nov 24 20:00:00 2026  deployed  iot-app-0.6.0  eeb9afa      iot-manifests@e3b26db (eks)

NAME            REFERENCE                  TARGETS       MINPODS   MAXPODS   REPLICAS   AGE
dashboard-api   Deployment/dashboard-api   cpu: 6%/60%   2         10        2          1m
```

| 보이는 것 | 뜻 |
| --- | --- |
| `cpu: 6%/60%` | 평균 사용률 6% (사용량 3m / 요청 50m), 목표 60%. 처음 1분은 `<unknown>` 일 수 있다 |
| `REPLICAS 2` | 배포 순간 Deployment에서 `replicas` 가 빠져 잠깐 1개가 될 수 있다 → HPA가 최소 2개로 바로 올린다 (PDB minAvailable 1이라 요청은 계속 받는다) |

---

## 4. 시험용으로 CPU 요청 올리기

노드까지 늘어나는 것을 보려고, **시험하는 동안만** dashboard-api CPU 요청을 500m로 올린다 (6장에서 되돌린다).

```bash
bash infra/step4/eks/deploy.sh --set apps.dashboardApi.resources.requests.cpu=500m
kubectl --context iot-eks get deploy -n iot dashboard-api -o jsonpath='{.spec.template.spec.containers[0].resources.requests.cpu}{"\n"}'
```

**이렇게 보이면 성공** — **`deployed`**, 마지막 줄 **`500m`**. dashboard-api Pod 2개가 새로 뜬다 (HPA 목표 사용률은 이제 Pod당 **300m**).

> 노드 2대(각 2 vCPU)에 지금 Pod는 작아서 500m짜리 2개는 그대로 들어간다. 늘어날 때 3번째 · 4번째부터 자리가 모자란다.

---

## 5. 부하 시험 (`hpa-test.sh`)

부하 8분 → 줄어들 때까지. 15 ~ 25분 걸린다. 그동안 다른 창에서 `kubectl --context iot-eks get hpa,pods -n iot -w` 로 봐도 된다.

```bash
bash infra/step4/eks/hpa-test.sh
```

**이렇게 보이면 성공** — 부하 중에 **CPU가 60%를 넘고** 복제 수가 **늘어난다**, **Pending** 이 생긴 뒤 **노드가 늘어 Ready가 따라간다**, 부하가 끝난 뒤 **복제 2개 · 노드 2대로 돌아온다**, 부하 요청 **실패 0** (또는 몇 개), 마지막 줄 **`자동 확장 확인 통과`**:

```txt
== 1/5 준비
NAME            REFERENCE                  TARGETS       MINPODS   MAXPODS   REPLICAS   AGE
dashboard-api   Deployment/dashboard-api   cpu: 1%/60%   2         10        2          10m
CPU 요청  500m (사용률 = 사용량 / 500m) · 복제 2 ~ 10 · 노드 2대
  i-013299ef4a8ecf209    ap-northeast-2a  c5a.large
  i-010556080d28731d3    ap-northeast-2b  c5a.large

== 2/5 부하 Job load-dashboard (Pod 4개 × 동시 8개, 480초, http://dashboard-api.iot.svc:8000/api/thresholds)
만듦      job/load-dashboard
Running   부하 Pod 4개 ( 0m08s)

== 3/5 부하 중 (15초마다)
   0m08s  CPU    1% / 60%  복제  2 →  2  Ready  2  Pending 0  노드 2
   0m38s  CPU  152% / 60%  복제  2 →  6  Ready  2  Pending 0  노드 2
   0m53s  CPU  148% / 60%  복제  6 →  6  Ready  3  Pending 3  노드 2
   1m38s  CPU  120% / 60%  복제  6 → 10  Ready  5  Pending 5  노드 4
   2m23s  CPU   71% / 60%  복제 10 → 10  Ready 10  Pending 0  노드 4
   ...
   8m15s  CPU   68% / 60%  복제 10 → 10  Ready 10  Pending 0  노드 4
부하 끝    8m15s

== 4/5 줄어들기 (복제 2개 · 노드 2대가 될 때까지, 최대 20분)
   8m45s  CPU    1% / 60%  복제 10 → 10  Ready 10  Pending 0  노드 4
  10m45s  CPU    1% / 60%  복제  2 →  2  Ready  2  Pending 0  노드 4
  12m15s  CPU    1% / 60%  복제  2 →  2  Ready  2  Pending 0  노드 3
  13m15s  CPU    1% / 60%  복제  2 →  2  Ready  2  Pending 0  노드 2

== 5/5 요약
  CPU 요청 · 복제 범위: 500m · 2 ~ 10
  처음 늘어난 시각 (Pod):  0m38s
  최대 복제 수: 10
  처음 늘어난 시각 (노드):  1m38s
  최대 노드 수: 4
  부하 끝:  8m15s
  복제 2개로 돌아옴: 10m45s
  노드 2대로 돌아옴: 13m15s
  부하 요청 (Pod 4개 합): 요청 312410 · 성공 312410 · 실패 0

자동 확장 확인 통과
```

| 보이는 것 | 뜻 |
| --- | --- |
| `CPU 152% / 60%` · `2 → 6` | 평균 사용률이 목표의 2배 넘게 → HPA가 한 번에 늘린다 (원하는 수 = 지금 수 × 사용률 / 목표). 최대 10 |
| `Pending 3` · 노드 2 | 늘어난 Pod가 노드에 자리가 없어 기다린다 → Auto Mode가 이것을 보고 노드를 만든다 (1 ~ 2분) |
| `노드 4` · `Ready 10` | 새 노드에 Pod가 떴다. 영역 분산(4.6)도 지켜서 2a · 2b에 고르게 |
| `CPU 71%` 안팎에서 그대로 | 10개(최대)로도 목표보다 조금 높다 = 부하가 꽤 세다. 더 늘리려면 최대를 올린다 |
| 부하 끝 → **2분 뒤** `복제 2` | 줄이기 안정화 120초 |
| 그 뒤 `노드 3 → 2` | 빈 노드 · 적게 쓰는 노드를 Auto Mode가 **통합**(consolidation)해서 지운다 (몇 분) |
| 부하 요청 실패 | 0이면 좋다. 몇 개는 Pod가 늘고 주는 순간일 수 있다 (4.6에서 preStop을 넣어 거의 없다) |

콘솔 (그림을 남긴다): EKS > `iot-eks` > 컴퓨팅 > 노드 — 부하 중 **노드 수가 늘었다**, 끝난 뒤 **처음 수**.

---

## 6. 되돌리기 · verify

```bash
bash infra/step4/eks/deploy.sh
kubectl --context iot-eks get deploy -n iot dashboard-api -o jsonpath='{.spec.template.spec.containers[0].resources.requests.cpu}{"\n"}'
kubectl --context iot-eks get hpa -n iot
bash infra/step4/eks/verify-eks.sh
```

**이렇게 보이면 성공** — CPU 요청 **`50m`**, HPA **REPLICAS 2**, verify **`결과: 16개 중 16개 통과`** · **`Complete`**.

| 보이는 것 | 뜻 |
| --- | --- |
| `50m` | `--set` 없이 다시 배포하면 values 파일 값으로 돌아온다 (`deploy.sh` 는 `--reset-values`) |
| verify 16/16 | HPA가 붙은 dashboard-api로도 전체 경로가 그대로 동작한다. verify가 보내는 정도의 요청으로는 늘지 않는다 |

> 원하면 50m 상태로 `hpa-test.sh` 를 한 번 더 돌려 본다 (실제 운영 값): 복제는 금방 10개까지 늘지만 **노드는 늘지 않는다** (10 × 50m = 500m라 노드 2대에 다 들어간다).

---

## 7. step3과 비교 · 요금

| 항목 | EC2 (step3) | EKS (4.7) |
| --- | --- | --- |
| metrics-server | `components.yaml` 직접 (3.10, 1개) | **EKS 추가 기능** (2개, EKS가 갱신) |
| Pod 자동 확장 | 없음 (replicas 2 고정) | **HPA** dashboard-api CPU 60%, 2 ~ 10개 |
| 노드 자동 확장 | 없음 (EC2 3대 고정, 사람이 `kubeadm join`) | **Auto Mode**: Pending Pod를 보고 노드를 만들고, 비면 지운다 |
| 확장 시험 | `top` 실측으로 requests만 정함 (3.10) | 부하 Job으로 늘기 · 줄기 시간 측정 |

| 자원 | 요금 (서울, 대략) | 4.7 끝 상태 |
| --- | --- | --- |
| metrics-server | 추가 기능 요금 없음 (Pod 2개가 노드 안에서 돈다) | 계속 |
| 시험 중 늘어난 노드 | c5a.large 시간당 약 \$0.09 × 2대 × 15분 안팎 | **없음** (2대로 돌아옴) |
| 나머지 | 4.6과 같음 | 그대로 |
| **합계** | **4.6과 같다 (시간당 약 \$0.45)**, 시험 몇 센트 | 4.9에서 청구서로 확인 |

```bash
bash infra/step4/eks/status.sh
```

**이렇게 보이면 성공** — 노드 **2대**, EBS **1개**, NAT **2개**, 로드밸런서 **1개** (4.6과 같다).

---

## 8. 문제 해결

| 증상 | 원인 | 해결 |
| --- | --- | --- |
| 2장 `Kubernetes 1.36 에 맞는 metrics-server 추가 기능이 없다` | 이 버전용 추가 기능이 아직 없다 | `aws eks describe-addon-versions --addon-name metrics-server --query 'addons[0].addonVersions[].compatibilities[].clusterVersion'` 로 지원 버전 확인. 없으면 step3.10의 `infra/step3/node/metrics-server.yaml` 을 `kubectl --context iot-eks apply -f` |
| 2장 `APIService가 Available이 아니다` (`FailedDiscoveryCheck`) | metrics-server Pod가 아직 안 떴다 · 노드 kubelet에 못 붙는다 | `kubectl --context iot-eks get pods -n kube-system -l app.kubernetes.io/name=metrics-server`, `kubectl --context iot-eks logs -n kube-system deploy/metrics-server` |
| 3장 HPA `cpu: <unknown>/60%` 가 몇 분째 | metrics-server가 없다 · dashboard-api에 CPU 요청이 없다 | 2장, `kubectl --context iot-eks describe hpa -n iot dashboard-api` 의 Events |
| 3장 `REPLICAS` 가 1에서 안 올라감 | HPA가 없다 (chart 0.6.0 전) | 0장 최신 chart, `kubectl --context iot-eks get hpa -n iot` |
| 5장 CPU가 60%를 안 넘는다 | 부하가 약하다 | `LOAD_PODS=8 LOAD_THREADS=16 bash infra/step4/eks/hpa-test.sh` |
| 5장 부하 Pod `Pending` 오래 | 노드 자리 부족 | Auto Mode가 노드를 만든다 (몇 분). 계속이면 `kubectl --context iot-eks get nodeclaims` |
| 5장 dashboard-api `Pending` 이 계속 · 노드가 안 늘어남 | Auto Mode가 노드를 못 만든다 (한도 · 서브넷 IP) | `kubectl --context iot-eks get events -n iot --sort-by=.lastTimestamp \| tail -n 20`, `kubectl --context iot-eks describe nodeclaim <이름>` |
| 5장 `노드 2대로 돌아옴: 20분 안에 안 돌아왔다` | 남은 Pod가 여러 노드에 흩어져 통합이 늦다 | 몇 분 더 두고 `kubectl --context iot-eks get nodes`. 계속 3대 이상이면 7장 요금에서 시간당 노드 1대 몫이 더 나간다 → `kubectl --context iot-eks get pods -A -o wide` 로 무엇이 남았는지 |
| 5장 부하 요청 실패 많음 | dashboard-api가 바빠 5초를 넘겼다 · DynamoDB 제한 | 부하를 줄인다 (`LOAD_THREADS=4`). `kubectl --context iot-eks logs -n iot -l iot.step4/test=load` |
| 6장 CPU 요청이 그대로 `500m` | `--set` 을 붙여 다시 배포했다 | `bash infra/step4/eks/deploy.sh` (인자 없이) |

> **되돌리기** (4.7 것만): values-eks.yaml의 `hpa` 를 지우고 `deploy.sh` → replicas 2 고정. `bash infra/step4/eks/setup-metrics.sh --delete` → metrics-server 제거. EC2는 바뀐 것이 없다.

---

## 9. 결과 요약

| 확인 | 결과 | 장 |
| --- | --- | --- |
| metrics-server | EKS 추가 기능 ACTIVE, `kubectl top` 값 | 2장 |
| HPA | dashboard-api CPU 60%, 2 ~ 10개, 평소 2개 | 3장 |
| Pod 자동 확장 | 부하 중 2 → **최대 N개**, 부하 뒤 **2개** | 5장 |
| 노드 자동 확장 | 부하 중 2 → **최대 N대**, 부하 뒤 **2대** | 5장 |
| 되돌리기 · verify | CPU 요청 50m, **16개 중 16개 통과** | 6장 |

### 상태 (시작 → 끝)

| 항목 | 시작 (4.6 끝) | 끝 (4.7) |
| --- | --- | --- |
| metrics-server | 없음 | **EKS 추가 기능** |
| dashboard-api 복제 수 | 2 고정 | **HPA 2 ~ 10** (평소 2) |
| 노드 | 2대 (2a · 2b) | 2대 (시험 중에만 늘었다) |
| release chart | 0.5.1 | **0.6.0** |
| DynamoDB · EBS · 비밀 · 엔드포인트 | 4.6 끝 | **그대로** |

### 실제 실행 결과 (11/24)

| 항목 | 결과 |
| --- | --- |
| 실행 날짜 | 2026-11-24 (KST 19 ~ 20시 30분) |
| 2장 metrics-server 버전 · Pod 수 | `v0.9.1-eksbuild.2` (1.36 기본 버전) ACTIVE, Pod 2개. `top`: 노드 30 ~ 35m, dashboard-api 4m |
| 3장 HPA 평소 사용률 | `cpu: 7%/60%`, 복제 2 (REVISION 5 · 6, chart 0.6.0) |
| 5장 Pod: 처음 늘어난 시각 · 최대 복제 수 · 2개로 돌아온 시각 | **0분 53초** · **10개** (CPU 80% 안팎에서 최대) · **11분 14초** (부하 끝 8분 30초 + 2분 44초) |
| 5장 노드: 처음 늘어난 시각 · 최대 노드 수 · 2대로 돌아온 시각 | **1분 12초** · **4대** · **13분 22초** (12분 18초 3대) |
| 5장 부하 요청 수 · 실패 수 | **392,157번 · 실패 0** → 자동 확장 확인 통과 |
| 6장 verify 결과 | CPU 요청 `50m` 으로 되돌림, **16개 중 16개 통과** (`verify-rdggn`, 2b 노드, `verify-20261124T113322Z.log`). 배포 직후 HPA는 `<unknown>` (새 Pod CPU 값이 모이기 전) |
| 7장 시간당 자원 (`status.sh`) | 노드 2대 · EBS 1개 · NAT 2개 · 로드밸런서 1개 · 탄력적 IP 2개 → 4.6과 같다 |

다음 단계: **4.8 도메인 · HTTPS** — ACM 인증서와 HTTPS 리스너를 붙이고 가비아 DNS에 `iot.doloop.cloud`를 연결해 **HTTPS로 16/16**을 통과한다.
