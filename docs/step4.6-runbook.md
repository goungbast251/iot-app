# step4.6 가용 영역 분산

앱 Pod를 **가용 영역 2개(2a · 2b)에 1개씩** 나눠 두고, WSL에서 ALB로 요청을 계속 보내는 동안 **노드 하나를 지워도 요청 실패가 0**인지 확인한다. 4.4에서는 노드가 둘 다 2b에 생겼다. 그 상태로 2b에 문제가 생기면 앱 전체가 멈춘다. Pod가 내려가는 순간 ALB가 아직 그 Pod로 요청을 보내 502가 나지 않도록 preStop과 ALB 대상 그룹 값을 같이 조정한다.

| 이번에 하는 것 | 결과 |
| --- | --- |
| chart 수정 (iot-manifests) | `spread.zone: true` → 앱마다 2a · 2b에 1개씩. preStop **15초**, ALB 해제 대기 **20초** · 상태 확인 **5초마다 2번**. **EC2 렌더링은 그대로**. chart **0.5.1** |
| `deploy.sh` | Pod가 다시 뜨면서 Auto Mode가 **2a에 노드를 만든다** |
| `zone-check.sh` | 앱 3개 모두 **2a 1개 · 2b 1개**, ALB 대상이 **두 영역에 healthy**, 해제 대기 **20초** |
| `failover-test.sh` | 초당 약 10번 요청하는 동안 2a 노드를 지운다 → **요청 실패 0** |
| `verify-eks.sh` | **16개 중 16개 통과** |

- 회색 상자 안의 명령을 **복사해서 붙여 넣고 Enter**만 누르면 된다. 명령은 **모두 WSL**에서, **레포 맨 위(`~/iot-cloud/iot-app`)**에서 실행한다.
- 상자마다 **"이렇게 보이면 성공"** 출력이 있다. 다르면 8. 문제 해결에서 같은 증상을 찾는다.
- 요금은 4.5와 같다 (노드 2대 안팎). 노드를 지우는 동안 몇 분 1대가 더 있을 수 있다. **EC2 개발 클러스터는 정지 상태 그대로.**

> **각 장의 출력은 실행 전에 만든 예시다.** 11/24 실제 결과는 9장 "실제 실행 결과"에 있다 (요청 1,066번 중 실패 0).<br />
> 노드 이름 · IP · Pod 이름 · 시간 · 요청 수는 내 화면과 다르다. **굵은 글자**가 같으면 성공이다.<br />
> 화면 그림을 노션에 올릴 때 **계정 ID는 가린다** (2장 이미지 주소에 나온다).

---

## 목차

- 0장 시작 전에
- 1장 바꾸는 것
- 2장 배포 (`deploy.sh`)
- 3장 분산 확인 (`zone-check.sh`)
- 4장 노드 하나 빼기 (`failover-test.sh`)
- 5장 다시 확인과 다시 나누기
- 6장 verify 16/16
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
| 최신 코드 | `ls infra/step4/eks` | 4.5 파일과 **`failover-test.sh  zone-check.sh`** |
| 최신 chart | `grep -A1 '^spread:' ../iot-manifests/charts/iot-app/values-eks.yaml` | **`zone: true`** (커밋 `94440ba`) |
| 4.5 끝 상태 | `kubectl --context iot-eks get deploy -n iot` | 3개 모두 **`2/2`** |
| 지금 노드 영역 | `kubectl --context iot-eks get nodes -L topology.kubernetes.io/zone` | 4.4 뒤라면 **둘 다 `ap-northeast-2b`** (2장에서 바뀐다) |
| verify가 돌고 있지 않은지 | `kubectl --context iot-eks get pods -n iot -l app.kubernetes.io/name=verify` | **`Running` 없음** |
| EC2 개발 클러스터 | `aws ec2 describe-instances --filters Name=tag:Project,Values=step3 --query 'Reservations[].Instances[].State.Name' --output text` | **`stopped stopped stopped`** |

---

## 1. 바꾸는 것

```txt
                 ALB (공용 서브넷 2a · 2b, 영역을 넘나들며 나눠 보낸다)
                  │ 대상 그룹: Pod IP (상태 확인 5초마다, 해제 대기 20초)
        ┌─────────┴─────────┐
   2a 노드                 2b 노드
   dashboard-api           dashboard-api        ← 앱마다 영역 하나에 1개 (zone DoNotSchedule)
   web                     web                     노드 하나에 1개 규칙(3.10)도 그대로
   sensor-worker           sensor-worker
                           verify Job ── EBS verify-results (2b에 고정, 4.2)

 2a 노드를 지우면: 2a Pod 끝남 표시 → ALB가 대상에서 뺀다 → preStop 15초 동안 하던 요청을 마친다 → 종료
                   그 사이 요청은 2b Pod가 받는다 (PDB: 앱마다 1개는 남긴다) → 새 노드에 새 Pod → ALB healthy 10초
```

| 정한 값 | 이유 |
| --- | --- |
| 영역 분산 **반드시** (`DoNotSchedule`) | 앱마다 2a · 2b에 1개씩. 노드가 한쪽에만 있으면 Auto Mode가 다른 영역에 노드를 만든다. `ScheduleAnyway`(되도록)는 한쪽에 몰려도 띄워서 영역 장애에 약하다 |
| **`minDomains: 2`** (영역 2개로 센다) | 스케줄러는 **지금 노드가 있는 영역만** 센다. 노드가 2b에만 있으면 영역이 하나라 Pod를 모두 2b에 놓아도 규칙을 지킨 것이 된다 (11/24 0.5.0 첫 배포가 그랬다). `minDomains: 2` 면 두 번째 Pod를 2b에 못 놓아 `Pending` → Auto Mode가 2a에 노드를 만든다 |
| `spread.zone` 값으로 (EKS만 `true`) | EC2 개발 클러스터 3대는 영역 하나다. EC2 렌더링은 4.6 전과 **한 줄도 다르지 않다** |
| preStop **2초 → 15초** (dashboard-api · web) | Pod가 끝남 표시를 받아도 ALB가 대상에서 빼기까지 몇 초 ~ 10초 걸린다. 그동안 앱이 꺼져 있으면 502가 난다. EC2 Envoy는 같은 클러스터 안이라 2초면 됐다. sensor-worker는 요청을 받지 않아 그대로 |
| ALB 해제 대기 **300초 → 20초** | ALB가 대상을 뺀 뒤 하던 요청을 마치기를 기다리는 시간. 기본 300초면 노드 교체 · 배포가 5분씩 늘어진다. preStop(15초)보다 조금 길게 |
| 상태 확인 **15초 · 5번 → 5초 · 2번** (시간 초과 3초) | 새 Pod가 healthy가 되는 데 기본 75초 → **10초**. 그동안 남은 Pod 1개만 받는 시간이 줄어든다 |
| 시험 = **노드 1대 지우기** (NodeClaim, 2a) | 계획한 "노드 하나가 빠져도 실패 0". 4.4와 같은 방식. 2a를 지우는 것은 verify의 EBS(2b)를 건드리지 않기 위해서다 |
| 요청은 **WSL → ALB** | 사용자와 같은 길(인터넷 → ALB → Pod). 경로 2개(`/` = web, `/api/thresholds` = dashboard-api)를 0.2초 간격으로 = 초당 약 10번 |
| 실패 = **200이 아닌 응답 + 5초 시간 초과** | 502 · 503 · 504와 연결 실패를 모두 센다 |

---

## 2. 배포 (`deploy.sh`)

```bash
bash infra/step4/eks/deploy.sh
```

**이렇게 보이면 성공** — **`STATUS: deployed`**, 차트 **`iot-app-0.5.1`**, 3개 모두 **READY 2**, 노드에 **`ap-northeast-2a`가 생겼다**:

```txt
== 4/5 helm upgrade --install iot (3 ~ 10분: 노드가 생기고 Pod가 Ready가 될 때까지)
Release "iot" has been upgraded. Happy Helming!
STATUS: deployed
REVISION: 4
deployed  (3m10s)

== 5/5 결과
NAME            READY   WANT   IMAGE
dashboard-api   2       2      111122223333.dkr.ecr.ap-northeast-2.amazonaws.com/iot-dashboard-api:eeb9afa
sensor-worker   2       2      ...
web             2       2      ...
...
  i-093a87bcc53ca7a76    Ready   c5a.large    ap-northeast-2b   general-purpose
  i-0c1d2e3f4a5b6c7d8    Ready   c5a.large    ap-northeast-2a   general-purpose

REVISION  UPDATED                   STATUS    CHART          APP VERSION  DESCRIPTION
4         Tue Nov 24 19:10:00 2026  deployed  iot-app-0.5.1  eeb9afa      iot-manifests@94440ba (eks)
```

| 보이는 것 | 뜻 |
| --- | --- |
| `deployed` 가 3 ~ 10분 | Pod 템플릿(분산 규칙 · preStop)이 바뀌어 **Pod 6개가 모두 새로 뜬다**. 2a에 둘 곳이 없어 Auto Mode가 **2a 노드를 만들고**(1 ~ 2분) 거기에 띄운다 |
| 노드 수 | 잠깐 3대가 될 수 있다. 2b 노드 하나가 비면 Auto Mode가 몇 분 뒤 지운다 (통합, consolidation) |
| 이미지 그대로 | 4.6은 앱을 바꾸지 않는다 (chart만) |

> 배포하는 동안에도 Pod는 하나씩 바뀌어 ALB 응답은 계속된다 (PDB · 롤링 업데이트). 실패 0 측정은 4장에서 한다.

---

## 3. 분산 확인 (`zone-check.sh`)

```bash
bash infra/step4/eks/zone-check.sh
```

**이렇게 보이면 성공** — 노드 **2a 1대 · 2b 1대**, 앱 3개 모두 **`됨` (2a 1개 · 2b 1개)**, ALB 대상 그룹 2개 모두 **두 영역에 `healthy`**, **해제 대기 20초 · 상태 확인 5초마다 2번**, **`가용 영역 분산 확인 통과`**:

```txt
== 1/3 노드
  i-0c1d2e3f4a5b6c7d8    ap-northeast-2a  c5a.large  Ready True  앱 Pod 3
  i-093a87bcc53ca7a76    ap-northeast-2b  c5a.large  Ready True  앱 Pod 3

== 2/3 앱 Pod (앱마다 ap-northeast-2a ap-northeast-2b 에 1개씩)
  됨   dashboard-api  2a 1개 x7k2p · 2b 1개 m4n8q
  됨   sensor-worker  2a 1개 b2c3d · 2b 1개 e5f6g
  됨   web            2a 1개 h7j8k · 2b 1개 p9q1r

== 3/3 ALB 대상 그룹 (대상 = Pod IP, 영역별)
  dashboard-api  해제 대기 20초 · 상태 확인 5초마다 2번
      ap-northeast-2a  10.0.141.23     healthy
      ap-northeast-2b  10.0.207.82     healthy
  web  해제 대기 20초 · 상태 확인 5초마다 2번
      ap-northeast-2a  10.0.141.25     healthy
      ap-northeast-2b  10.0.207.80     healthy

가용 영역 분산 확인 통과
```

| 보이는 것 | 뜻 |
| --- | --- |
| `됨 ... 2a 1개 · 2b 1개` | 분산 규칙대로 나뉘었다. 끝의 5글자는 Pod 이름 끝 |
| 대상이 두 영역에 `healthy` | ALB가 두 영역의 Pod에 모두 보낸다. 한쪽이 빠져도 다른 쪽이 받는다 |
| `해제 대기 20초 · 5초마다 2번` | chart 0.5.1의 TargetGroupConfiguration이 ALB에 반영됐다 |

콘솔 (그림을 남긴다):

| 화면 | 볼 것 |
| --- | --- |
| EC2 > 대상 그룹 > `k8s-iot-...` > 대상 | 대상 2개, 가용 영역 **2a · 2b**, 상태 **Healthy** |
| 같은 대상 그룹 > 속성 | 등록 취소 지연 **20초** |
| 같은 대상 그룹 > 상태 검사 | 간격 **5초**, 정상 임계값 **2**, 제한 시간 **3초** |
| EKS > `iot-eks` > 컴퓨팅 > 노드 | 노드 2대, 영역이 **다르다** |

---

## 4. 노드 하나 빼기 (`failover-test.sh`)

요청을 계속 보내는 동안 2a 노드를 지운다. 30초 평소 상태 → 지우기 → 노드가 없어지고 Pod가 모두 Ready → 60초 더. 5 ~ 10분 걸린다.

```bash
bash infra/step4/eks/failover-test.sh
```

**이렇게 보이면 성공** — 지울 노드는 **2a**, 그 노드에 **앱 Pod 3개**, 지우는 동안 **`실패 0`** 그대로, **`옛 노드 없어짐`** · **`Ready Pod 6/6`**, 결과에서 두 경로 모두 **실패 0**, 마지막 줄 **`요청 실패 0`**:

```txt
== 1/4 준비 (지울 노드: ap-northeast-2a)
ALB       http://k8s-iot-iotgw-53a56e6d48-1262713597.ap-northeast-2.elb.amazonaws.com (/ /api/thresholds 200)
지울 노드 i-0c1d2e3f4a5b6c7d8 (NodeClaim general-purpose-x8k2m, ap-northeast-2a)
  이 노드의 Pod  dashboard-api-6c9d8f7b5-x7k2p
  이 노드의 Pod  sensor-worker-7f6e5d4c3-b2c3d
  이 노드의 Pod  web-5b4a3c2d1-h7j8k

== 2/4 요청 보내기 시작 (/ /api/thresholds, 경로마다 0.2초 간격) · 30초 동안 평소 상태
평소      요청 236번 · 실패 0

== 3/4 노드 지우기 → 노드가 없어지고 Pod가 모두 Ready가 될 때까지 (+ 60초)
지움 요청 general-purpose-x8k2m
  0m10s   노드 2대 · 옛 노드 남음 · Ready Pod 3/6 · 실패 0
  0m30s   노드 3대 · 옛 노드 남음 · Ready Pod 3/6 · 실패 0
  0m50s   노드 3대 · 옛 노드 남음 · Ready Pod 6/6 · 실패 0
  1m00s   노드 2대 · 옛 노드 없어짐 · Ready Pod 6/6 · 실패 0
끝        1m00s (옛 노드 없어짐, Pod 모두 Ready) → 60초 더

== 4/4 결과 (기록 /home/<나>/.iot-step4/failover-20261124T191500.log)
  /                요청   1210 · 200  1210 · 실패   0 · 걸린 시간 중간 0.012초 · 최대 0.310초
  /api/thresholds  요청   1195 · 200  1195 · 실패   0 · 걸린 시간 중간 0.021초 · 최대 0.420초

요청 실패 0
```

| 보이는 것 | 뜻 |
| --- | --- |
| `Ready Pod 3/6` | 2a의 Pod 3개가 내려갔다. 남은 2b Pod가 **앱마다 1개씩** 요청을 모두 받는다 (PDB `minAvailable: 1`) |
| `노드 3대` | 2a에 Pod를 다시 둘 곳이 없어 Auto Mode가 **새 노드**를 만들었다 (영역 분산 규칙). 옛 노드는 비운 뒤 지운다 |
| `실패 0` 이 끝까지 | Pod가 내려갈 때(preStop · 해제 대기)도, 새 Pod가 들어올 때(상태 확인 10초)도 ALB가 **살아 있는 Pod에만** 보냈다 |
| `최대 0.4초` 안팎 | 한쪽 영역만 받는 동안 조금 느려질 수 있다. 5초를 넘으면 시간 초과로 실패에 센다 |

> 4.4 6장(노드 교체)에서는 요청을 세지 않았다. 4.6은 같은 교체를 **사용자 쪽에서 보고 실패 0을 숫자로** 남긴다.<br />
> 기록 파일은 한 줄에 `시각 경로 코드 걸린 시간`. 실패가 있으면 4/4에 "지운 뒤 몇 초" 에 났는지 10줄까지 나온다.

---

## 5. 다시 확인과 다시 나누기

```bash
bash infra/step4/eks/zone-check.sh
```

**이렇게 보이면 성공** — 다시 **`가용 영역 분산 확인 통과`** (새 노드가 **2a**에 생겼다).

| 보이는 것 | 뜻 · 할 일 |
| --- | --- |
| 통과 | 새 노드가 2a에 생겨 Pod가 다시 2a · 2b로 나뉘었다 |
| `안 됨 ... 2a 0개 · 2b 2개` | 지우는 동안 2a에 노드가 없어서 Pod가 2b에 함께 뜰 수 있다 (분산 규칙은 **Pod를 놓을 때만** 본다. 이미 뜬 Pod를 옮기지 않는다). 아래로 다시 나눈다 |

다시 나누기 (`안 됨`일 때만):

```bash
kubectl --context iot-eks rollout restart deploy -n iot dashboard-api sensor-worker web
kubectl --context iot-eks rollout status deploy -n iot dashboard-api --timeout=10m
bash infra/step4/eks/zone-check.sh
```

→ Pod가 하나씩 새로 뜨면서 규칙대로 2a에 놓인다 (2a에 노드가 없으면 Auto Mode가 만든다). **`가용 영역 분산 확인 통과`** 가 나오면 된다.

---

## 6. verify 16/16

```bash
bash infra/step4/eks/verify-eks.sh
```

**이렇게 보이면 성공** — **`인증서 3개 받음`**, **`결과: 16개 중 16개 통과`** · **`Complete`**, 노드가 **2b** (EBS `verify-results`가 2b에 있다):

```txt
== 3/4 결과 (노드 · EBS 준비 1 ~ 3분 + 검증 10분 안팎)
  인증서 3개 받음 (Secrets Manager iot/verify-device-cert)
결과 파일: /results/verify-20261124T192300Z.log (노드 i-093a87bcc53ca7a76, uid 10001)
결과: 16개 중 16개 통과
NAME           STATUS
verify-q2w3e   Complete
```

| 보이는 것 | 뜻 |
| --- | --- |
| verify 노드가 2b | verify Pod는 EBS가 있는 영역에만 뜬다. 앱은 두 영역에 나뉘었지만 결과 파일 디스크는 영역 하나에 묶여 있다 (4.2에서 정한 대로) |

---

## 7. step3과 비교 · 요금

| 항목 | EC2 (step3) | EKS (4.4까지) | EKS (4.6) |
| --- | --- | --- | --- |
| 노드가 있는 곳 | 영역 하나 (3대) | Auto Mode가 고른 곳 (4.4: 둘 다 2b) | **2a · 2b에 1대씩** |
| 앱 Pod 분산 | 노드마다 1개 | 노드마다 1개 | 노드마다 1개 + **영역마다 1개** |
| 입구 | Envoy (노드 안) | ALB (영역 2개) | ALB, 대상 **두 영역** |
| Pod가 내려갈 때 | preStop 2초 | preStop 2초 | **preStop 15초 · 해제 대기 20초** |
| 노드 하나가 빠질 때 요청 | 재지 않음 | 재지 않음 (4.4는 데이터만) | **실패 0** (4장) |

| 자원 | 요금 | 4.6 끝 상태 |
| --- | --- | --- |
| 노드 | c5a.large 2대 (시간당 약 \$0.09씩) | 2대 (영역만 바뀜). 지우는 동안 몇 분 3대 |
| 영역 사이 데이터 | GB당 \$0.01 (영역을 넘는 Pod · ALB 요청) | 시험 요청 수천 번 = 거의 0 |
| 나머지 (EBS · NAT 2 · ALB · 비밀) | 4.5와 같음 | 그대로 |
| **합계** | **4.5와 같다 (시간당 약 \$0.45)** | 4.9에서 청구서로 확인 |

```bash
bash infra/step4/eks/status.sh
```

**이렇게 보이면 성공** — 노드 **2대**, EBS **1개**, NAT **2개**, 로드밸런서 **1개** (4.5와 같다).

---

## 8. 문제 해결

| 증상 | 원인 | 해결 |
| --- | --- | --- |
| 2장 `deployed` 가 10분 넘게 안 나옴 · Pod `Pending` (`didn't match pod topology spread constraints`) | 2a 노드가 아직 안 생겼다 | 몇 분 기다린다. 계속이면 `kubectl --context iot-eks get nodeclaims`, `kubectl --context iot-eks get events -n iot --sort-by=.lastTimestamp \| tail -n 20` |
| 2장 노드가 **둘 다 2b**, Pod도 모두 2b (3장 `안 됨 ... 2a 0개`) | chart 0.5.0 (`minDomains` 없음). 노드가 한 영역에만 있으면 그 영역 하나로 센다 | `git -C ../iot-manifests pull` (0.5.1) → `deploy.sh` 다시 |
| 2장 `TargetGroupConfiguration` 오류 (`healthCheckTimeout`) | 상태 확인 시간 초과가 간격보다 길다 | chart 값 확인 (시간 초과 3 < 간격 5) |
| 3장 `해제 대기가 20초가 아니다` | chart 0.5.1이 배포되지 않았다 · 반영이 늦다 | 2장 차트 `iot-app-0.5.1` 확인, 1 ~ 2분 뒤 다시 |
| 3장 `안 됨 ... 2a 0개` | 노드가 아직 2b에만 있다 · 옛 Pod가 남았다 | 5장 "다시 나누기" |
| 3장 `안 됨 2a 에 healthy 대상이 없다` | 새 Pod가 상태 확인을 통과하는 중 | 10 ~ 20초 뒤 다시 |
| 4장 1/4 `WSL → ALB / 가 000 이다` · `403` | 내 공인 IP가 바뀌어 ALB 허용 IP 밖 | `deploy.sh` 다시 (허용 IP를 지금 IP로) |
| 4장 1/4 `ap-northeast-2a 에 노드가 없다` | 분산이 안 됐다 | 3장부터 |
| 4장 결과 `502` 몇 번 (지운 뒤 0 ~ 20초) | Pod가 꺼진 뒤에도 ALB가 보냈다 (preStop이 짧거나 반영 전) | `kubectl --context iot-eks get deploy -n iot web -o jsonpath='{..preStop}'` 가 15초인지. 맞으면 preStop을 20초로 늘려 다시 |
| 4장 결과 `503` 몇 번 | 그 순간 한 대상 그룹에 healthy 대상이 **0개** (두 Pod가 같은 노드 · 같은 영역에 있었다) | 3장 통과 뒤 다시. PDB 확인: `kubectl --context iot-eks get pdb -n iot` |
| 4장 결과 `시간 초과/연결 실패` 몇 번 | WSL 쪽 네트워크 흔들림 · ALB 노드 교체 | 실패 시각이 노드를 지운 시점과 관계없으면 다시 재 본다 |
| 4장 `20분 안에 끝나지 않았다` | 새 노드가 안 생긴다 · Pod가 못 옮긴다 | 4.4 10장의 6장 줄들 (NodeClaim · events) |
| 6장 verify `Pending` (`volume node affinity conflict`) | 2b에 노드가 없다 (2b 노드를 지웠다) | Auto Mode가 2b에 노드를 만든다 (몇 분). 4장은 2a를 지운다 (기본) |

> **되돌리기**: values-eks.yaml의 `spread.zone` · `preStopSeconds` · `gateway.alb.targetGroup` 을 지우고 `deploy.sh` → 4.5 상태 (분산 규칙만 노드 기준). EC2는 바뀐 것이 없다.

---

## 9. 결과 요약

| 확인 | 결과 | 장 |
| --- | --- | --- |
| chart | 영역 분산(반드시) · preStop 15초 · 해제 대기 20초 · 상태 확인 5초 × 2. EC2 렌더링 **그대로** | 1장 |
| 분산 | 노드 **2a · 2b**, 앱 3개 모두 **영역마다 1개**, ALB 대상 **두 영역 healthy** | 2 · 3장 |
| 노드 하나 빼기 | 2a 노드를 지우는 동안 요청 **실패 0** | 4장 |
| 다시 분산 | 새 노드 **2a**, 분산 확인 **통과** | 5장 |
| verify | **16개 중 16개 통과** | 6장 |

### 상태 (시작 → 끝)

| 항목 | 시작 (4.5 끝) | 끝 (4.6) |
| --- | --- | --- |
| 노드 | 2대 (둘 다 2b) | **2대 (2a · 2b)** |
| 앱 Pod 분산 | 노드마다 1개 | 노드마다 1개 + **영역마다 1개** |
| preStop · ALB 대상 그룹 | 2초 · 해제 대기 300초 · 15초 × 5 | **15초 · 20초 · 5초 × 2** |
| release chart | 0.3.1 (4.5는 release를 바꾸지 않았다) | **0.5.1** (REVISION +1) |
| DynamoDB · EBS · 비밀 | 4.5 끝 | **그대로** (EBS는 2b) |

### 실제 실행 결과 (11/24)

| 항목 | 결과 |
| --- | --- |
| 실행 날짜 | 2026-11-24 (KST 18 ~ 19시) |
| 2장 배포 시간 · 새 노드 영역 | 0.5.0 첫 배포(18:13)는 1분 10초, **노드 · Pod 모두 2b** (minDomains 없음) → 0.5.1(18:20) 1분 25초, **2a 노드 `i-0fa43e93e3cb78f99` 생김**. 잠깐 노드 3대(2a 1 · 2b 2) |
| 3장 앱별 영역 · 대상 그룹 값 | 앱 3개 모두 **2a 1개 · 2b 1개**, 대상 그룹 2개 모두 두 영역 healthy, 해제 대기 20초 · 5초마다 2번 → 통과 |
| 4장 지운 노드 · 끝날 때까지 시간 · 요청 수 · 실패 수 · 최대 응답 시간 | 2a `i-0fa43e93e3cb78f99`(NodeClaim `general-purpose-6vmkv`, Pod 3개), 13초 Ready 3/6 · 26초 노드 4대 · **50초** 6/6 · 옛 노드 없어짐. 평소 224번 실패 0. 전체 `/` 536 · `/api/thresholds` 530 = **1,066번 실패 0**, 중간 0.031 · 0.040초, 최대 1.052 · 1.040초 |
| 5장 다시 확인 (다시 나누기 했는지) | 새 노드 **2a** `i-013299ef4a8ecf209`, 2b `i-010556080d28731d3` → 바로 **통과** (다시 나누기 안 함). 2b 노드 `i-093a…`는 Auto Mode가 정리 |
| 6장 verify 결과 · 노드 | **16개 중 16개 통과** (`verify-44ft4`), 노드 `i-010556080d28731d3`(2b), 결과 파일 `verify-20261124T093040Z.log`, EBS `vol-0b7699bb0e6d49d14` 그대로 |
| 7장 시간당 자원 (`status.sh`) | 노드 2대 · EBS 1개 · NAT 2개 · 로드밸런서 1개 · 탄력적 IP 2개 → 4.5와 같다 (시간당 약 \$0.45) |

다음 단계: **4.7 자동 확장** — HPA로 부하에 따라 Pod를 늘리고, Auto Mode가 노드를 늘렸다 줄이는지 확인한다.
