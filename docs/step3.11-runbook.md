# step3.11 따라 하기: 전용 ServiceAccount와 최소 권한

3.10까지 앱 Pod는 모두 네임스페이스의 **`default` ServiceAccount**로 떠 있고, Kubernetes가 그 **토큰을 Pod 안에 자동으로 넣어 두었다** (3.6 결과 표 "지금은 ns의 `default` SA + 토큰 자동 마운트"). 앱은 Kubernetes API를 한 번도 부르지 않으므로 이 토큰은 쓸 데가 없고, Pod가 털리면 **apiserver에 들어가는 열쇠**만 하나 더 생긴다.

이번 단계에서는 앱마다 **전용 SA**를 만들고 **토큰을 넣지 않는다**. 그리고 Pod 안에서 직접 들어가 보며 세 가지를 확인한다.

| 이번에 하는 것 | 결과 |
| --- | --- |
| 기준선: 지금 Pod 안에 무엇이 있나 | `default` SA 토큰이 있고, 그 토큰으로 apiserver에 **"나는 누구"가 통한다** |
| 노드의 메타데이터 서비스(IMDS) | 노드는 토큰을 받지만 **역할이 없다** (3.0 설정). Pod는 **토큰부터 못 받는다** |
| SA 4개(sensor-worker · dashboard-api · web · verify) + `automountServiceAccountToken: false` | 4개 모두 **토큰 폴더 없음** |
| 적용하는 동안 요청 | 롤링 교체 중 **실패 0** (3.9 · 3.10 설정 그대로) |
| `kubectl auth can-i --list` | 전용 SA는 **"나에 대해 묻기"와 공개 경로 말고는 아무것도 못 한다** |
| verify Job을 전용 SA로 | **16/16**, verify Pod에도 토큰 없음 |
| SA와 IAM 대응표 | Kubernetes 신원(SA) · AWS 신원(IAM 사용자 · IoT 인증서)을 한 표로 |

- 회색 상자 안의 명령을 **복사해서 붙여 넣고 Enter**만 누르면 된다. **모두 WSL**에서, **같은 터미널 하나**에서 실행한다 (0장에서 만드는 `GW`를 끝까지 쓴다).
- 상자마다 **"이렇게 보이면 성공"** 출력이 있다. 다르면 12. 문제 해결에서 같은 증상을 찾는다.
- **새 AWS 리소스는 없다.** IAM도 바꾸지 않는다. simulator는 **켜지 않는다** (9장 verify 전에 꺼져 있는지만 본다). 끝나면 **11장 `stop-step.sh`** 로 요금을 멈춘다.

> **3 ~ 10장 출력은 모두 11/22 실제 결과다.** 6장 web의 `토큰 폴더:` 빈칸은 `sa-check.sh` 표시 버그였다 (고침, 이제 `없음`). 9장 결과 확인 명령을 고쳤다 (`16개 중 16개 통과` 줄이 잘려 보였다).<br />Pod 이름 뒤 글자 · 시각 · 요청 수는 내 화면과 다르다. **굵은 글자**가 같으면 성공이다.<br />화면 그림을 노션에 올릴 때 **계정 ID는 가린다**. 노드 공인 IP는 보여도 된다.

---

## 목차

- 0\. 시작 전에
- 1\. 왜 하나 (SA 토큰과 IMDS)
- 2\. 설계: 파일 · 값 · 테스트
- 3\. 기준선: 지금 Pod 안에 있는 것
- 4\. 노드 쪽 IMDS: 노드는 받고, Pod는 못 받는다
- 5\. 적용: 전용 SA · 토큰 끄기
- 6\. 확인 ① Pod 설정과 토큰 폴더
- 7\. 확인 ② 권한: `auth can-i`
- 8\. 확인 ③ IMDS와 SDK 자격 증명
- 9\. verify Job을 전용 SA로 (16/16)
- 10\. (배우기) SA 이름을 틀리면
- 11\. 단계를 마칠 때: 요금 멈추기
- 12\. 문제 해결
- 13\. 결과 요약

---

## 0. 시작 전에

| 항목 | 확인 (WSL) | 이렇게 나오면 됨 |
| --- | --- | --- |
| 클러스터 켜기 | `cd ~/iot-cloud/iot-app && bash infra/step3/ec2/start-cluster.sh` | 노드 표가 나오고 보안 그룹이 지금 내 IP로 바뀜 |
| 노드 | `ssh cp kubectl get nodes` | 3대 **`Ready`**, `SchedulingDisabled` 없음 |
| 앱 | `ssh cp kubectl get pods -n iot -o wide` | 앱 3개 × 2 **`Running`** `1/1`, 노드마다 1개씩 (3.10 설정). 몰려 있으면 아래에서 만드는 `rebalance` |
| Gateway | `ssh cp kubectl get gateway -n iot` | `iot-gw` **`PROGRAMMED True`** |
| 최신 코드 | `git pull && ls deploy/raw infra/step3/check` | `00-namespace.yaml  01-serviceaccounts.yaml  10-app-config.yaml ...` · `... probe-loop.sh  sa-check.sh  top-sample.sh` |
| simulator 꺼짐 | `pgrep -f 'python -m sim' >/dev/null && echo 켜짐 \|\| echo 꺼짐` | **`꺼짐`** |

공인 IP는 클러스터를 켤 때마다 바뀐다. `GW`를 새로 만든다:

```bash
cd ~/iot-cloud/iot-app
GW="http://$(ssh -G worker1 | awk '/^hostname /{print $2}'):30080"
curl -s -o /dev/null -m 3 -w "$GW → %{http_code}\n" "$GW/api/sensors"
```

**이렇게 보이면 성공**: `http://<worker1 공인 IP>:30080 → 200`.

3.10에서 만든 함수 `where` · `rebalance`는 **셸 함수라 새 터미널에는 없다** (`rebalance: command not found`). 같은 터미널에 다시 만든다 (3.10 3.1과 같은 내용):

```bash
# 앱 · Envoy Pod가 어느 노드에 있는지
where() {
  ssh cp 'kubectl get pods -n iot --field-selector=status.phase=Running -o custom-columns=POD:.metadata.name,NODE:.spec.nodeName,READY:.status.containerStatuses[0].ready --no-headers
          kubectl get pods -n envoy-gateway-system -l gateway.envoyproxy.io/owning-gateway-name=iot-gw -o custom-columns=POD:.metadata.name,NODE:.spec.nodeName,READY:.status.containerStatuses[0].ready --no-headers' | sort -k2,2 -k1,1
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
where
```

**이렇게 보이면 성공**: 앱 3개 · Envoy가 **worker1 · worker2에 하나씩**, 모두 `true`. 한 노드에 몰려 있으면 `rebalance` 한 번.

> **아직 `deploy/raw`를 cp로 복사하지 않는다.** 3장 기준선은 **클러스터에 지금 들어 있는 3.10 매니페스트**로 잰다. 새 매니페스트는 5장에서 복사 · 적용한다.

---

## 1. 왜 하나 (SA 토큰과 IMDS)

Pod 하나에는 **신원이 두 개** 있다.

| 신원 | 어디에 쓰나 | 지금 (3.10 끝) | 3.11 끝 |
| --- | --- | --- | --- |
| **Kubernetes 신원** = ServiceAccount | apiserver를 부를 때 (Pod 목록, Secret 읽기 등) | `default` SA, **토큰이 Pod 안 파일로 있음** | 앱마다 전용 SA, **토큰 없음** |
| **AWS 신원** | SQS · DynamoDB · SNS · IoT Core를 부를 때 | Secret의 IAM 사용자 키 (worker · api), IoT 인증서 (verify) | 그대로 (3.5에서 이미 최소 권한) |
| (숨은 길) **노드의 AWS 신원** | Pod가 노드의 IMDS(169.254.169.254)에서 노드 역할 자격 증명을 가져갈 수 있다 | 3.0에서 막아 둠: **노드에 역할 없음** + **IMDSv2 · 홉 제한 1** | Pod 안에서 **정말 막혔는지 확인** |

### 1.1 SA 토큰

- Kubernetes는 Pod를 만들 때 `serviceAccountName`(안 적으면 `default`)의 토큰을 **`/var/run/secrets/kubernetes.io/serviceaccount/token`** 에 넣는다 (projected 볼륨 `kube-api-access-xxxxx`). 1시간짜리 토큰을 kubelet이 계속 바꿔 준다.
- 이 토큰을 가진 사람은 **그 SA로서 apiserver에 로그인**한다. 지금 `default` SA는 Role이 없어서 할 수 있는 것은 거의 없지만, 누군가 실수로 `default`에 권한을 붙이면(예: "일단 되게" `cluster-admin`) **모든 앱 Pod가 그 권한을 갖게 된다**. 앱마다 SA가 다르면 피해가 한 앱에 머문다.
- 앱이 API를 안 부르면 토큰 자체가 필요 없다 → **`automountServiceAccountToken: false`**. 넣지 않은 열쇠는 털릴 수도 없다.

### 1.2 IMDS

EC2 안에서는 `http://169.254.169.254`에 **메타데이터 서비스(IMDS)** 가 있다. 인스턴스에 IAM 역할이 붙어 있으면 여기서 그 역할의 임시 키를 받는다. AWS SDK(boto3)는 환경 변수에 키가 없으면 **여기를 찾아간다**.

| 3.0에서 정한 것 | 막는 것 |
| --- | --- |
| 인스턴스 프로필(IAM 역할) **없음** | 노드 자신도 받을 키가 없다 → `iam/security-credentials/` **404** |
| `HttpTokens=required` (IMDSv2만) | 토큰 없는 GET → **401** |
| `HttpPutResponseHopLimit=1` | 토큰 PUT의 **응답 패킷 TTL이 1**. 노드 → Pod로 한 번 더 건너가면 0이 되어 버려진다 → Pod는 **응답을 못 받는다** (2초 뒤 시간 초과) |

3.0 안내서에 "홉 제한 1이 Pod에서 토큰을 못 받게 하는지는 Pod가 생긴 뒤 3.11에서 확인한다"고 남겨 두었다. 그 확인을 여기서 한다.

```mermaid
flowchart LR
  subgraph node["worker 노드 (EC2)"]
    pod["앱 Pod<br/>10.244.x.x"] -- "PUT /latest/api/token" --> nat["노드 (Calico SNAT)"]
    nat -- "응답 TTL 1 → 노드에서 Pod로 넘길 때 0" --x pod
  end
  nat -- "PUT" --> imds["IMDS<br/>169.254.169.254"]
  imds -- "응답 (TTL 1)" --> nat
```

---

## 2. 설계: 파일 · 값 · 테스트

### 2.1 파일

| 파일 | 내용 |
| --- | --- |
| `deploy/raw/01-serviceaccounts.yaml` | SA 4개(`sensor-worker` · `dashboard-api` · `web` · `verify`) 모두 `automountServiceAccountToken: false`. **`default` SA도 `false`** (serviceAccountName을 빠뜨린 Pod가 생겨도 토큰이 안 들어가게). 머리 주석에 SA ↔ IAM 대응표 |
| `deploy/raw/apps/{dashboard-api,sensor-worker,web}.yaml` | Pod에 `serviceAccountName: <앱>` + `automountServiceAccountToken: false` (4줄 추가, 나머지 그대로) |
| `deploy/raw/jobs/verify.yaml` | 같은 4줄 (`serviceAccountName: verify`) |
| `infra/step3/check/sa-check.sh` | 앱마다 Pod 하나에 `kubectl exec`로 들어가 SA · 토큰 폴더 · 토큰으로 apiserver 호출 · IMDS · SDK 자격 증명 확인 |

- **Role · RoleBinding · ClusterRole은 만들지 않는다.** 4개 모두 API를 안 쓴다 (roadmap 결정: "K8s API를 쓰는 Pod는 만들지 않음. 운영자 Role 없음").
- SA를 **Pod와 SA 양쪽에서** 끈다. Pod 값이 우선이라 Pod에만 적어도 되지만, SA에도 적어 두면 나중에 그 SA로 다른 Pod를 만들 때도 기본이 "끔"이다.
- 앱 코드 · 이미지는 그대로다. AWS 키 Secret도 그대로 (`create-secrets.sh` 다시 실행 안 함).

### 2.2 SA와 IAM 대응표

| SA (Kubernetes 신원) | 토큰 | Kubernetes 권한 | AWS 자격 증명 (step3) | AWS 주체 · 허락한 호출 (3.5) | step4 (EKS) |
| --- | --- | --- | --- | --- | --- |
| `sensor-worker` | 없음 | 없음 | Secret `aws-sensor-worker` (키) | IAM 사용자 `iot-step3-sensor-worker`: SQS Receive · Delete(본 큐만), SNS Publish, DynamoDB GetItem · Scan(thresholds) · UpdateItem(state) · PutItem(readings · anomalies · alert_history) | 이 SA에 **Pod Identity**로 IAM 역할, Secret 삭제 |
| `dashboard-api` | 없음 | 없음 | Secret `aws-dashboard-api` (키) | IAM 사용자 `iot-step3-dashboard-api`: DynamoDB Scan · GetItem · Query만 (**쓰기 없음**) | 같음 |
| `web` | 없음 | 없음 | 없음 | 없음 (AWS를 부르지 않는다) | 없음 |
| `verify` | 없음 | 없음 | Secret `iot-device-cert` (X.509) | IoT 정책: Connect `iot-sensor-verify`, Publish `sensors/*/telemetry` | 그대로 (장치 인증서) |
| `default` | 없음 (3.11부터) | 없음 | - | - | - |

- Kubernetes 쪽은 **SA 이름 = 앱 이름**, AWS 쪽은 **IAM 사용자 이름 = `iot-step3-<앱>`** 으로 1:1이다. step4에서는 "SA `iot/sensor-worker` → IAM 역할" Pod Identity 연결 하나로 Secret이 필요 없어진다. 그래서 SA를 지금 앱마다 나눠 둔다.
- 각 Secret은 **그 앱 Pod에만** `envFrom`으로 들어간다 (3.6). dashboard-api Pod 안에는 worker 키가 없다.

### 2.3 테스트 (3장 · 6 ~ 9장 모두 같은 방법)

`sa-check.sh` 가 앱마다 Running Pod 하나를 골라 확인한다 (종료 중인 Pod는 뺀다):

| 줄 | 어떻게 | 3.11 끝 기대 |
| --- | --- | --- |
| `SA` · `토큰 자동 마운트 설정` · `토큰 볼륨` | Pod spec, SA spec | 앱 이름 · `Pod false · SA false` · **`없음`** |
| `토큰 폴더` | Pod 안 `/var/run/secrets/kubernetes.io/serviceaccount` | **`없음`** |
| `토큰으로 나는 누구` · `토큰으로 Secret 목록` | (토큰이 있을 때만) 그 토큰으로 `SelfSubjectReview` · `GET secrets` | 줄 자체가 안 나옴 |
| `IMDS v1 GET` | 토큰 없이 `GET /latest/meta-data/` | **`401 거부`** |
| `IMDS v2 토큰 PUT` | `PUT /latest/api/token` | **`응답 없음 (2초)`** |
| `SDK 자격 증명 (키 뺌)` | botocore에서 앱 키를 지우고 기본 자격 증명 순서대로 찾게 함 (IMDS 포함) | **`없음`** |

web(nginx)은 Python이 없어 폴더만 본다. verify는 Job이 돌 때만 (9장).

---

## 3. 기준선: 지금 Pod 안에 있는 것

### 3.1 Pod 설정

```bash
ssh cp 'kubectl get pods -n iot -o custom-columns=POD:.metadata.name,SA:.spec.serviceAccountName,AUTOMOUNT:.spec.automountServiceAccountToken,VOLUMES:.spec.volumes[*].name
        kubectl get sa -n iot'
```

**이렇게 보이면 성공**:

```txt
POD                              SA        AUTOMOUNT   VOLUMES
dashboard-api-6fd45855f6-ldwjg   default   <none>      tmp,kube-api-access-sqxkm
dashboard-api-6fd45855f6-w7z99   default   <none>      tmp,kube-api-access-wskdf
sensor-worker-5bb88dff56-2jcrk   default   <none>      tmp,kube-api-access-b7l9s
sensor-worker-5bb88dff56-wz5jf   default   <none>      tmp,kube-api-access-rgbzs
web-7bd5846c8d-f7wll             default   <none>      template,conf,tmp,kube-api-access-qxtp2
web-7bd5846c8d-npbl2             default   <none>      template,conf,tmp,kube-api-access-2tnqv
NAME      AGE
default   2d20h
```

| 보이는 것 | 뜻 |
| --- | --- |
| **SA `default`** | Deployment · Job에 `serviceAccountName`이 없어서 Kubernetes가 넣은 값 |
| AUTOMOUNT `<none>` | Pod에 설정이 없다 → SA 설정을 따르고, SA에도 없으니 **켜짐** |
| 볼륨 **`kube-api-access-xxxxx`** | 매니페스트에 없던 볼륨. Kubernetes가 토큰 · CA · 네임스페이스를 이 projected 볼륨으로 넣었다 |
| SA는 `default` 하나, `SECRETS` 열 없음 | 토큰은 Secret으로 저장하지 않고 Pod마다 그때그때 발급한다 (1.24부터). 그래서 지금 kubectl은 `SECRETS` 열을 보여 주지 않는다 |
| verify Pod 없음 | 3.10까지 돌린 verify Job은 하루 뒤 자동 삭제됐다 (`ttlSecondsAfterFinished`). 남아 있으면 `Completed`로 보인다 |

### 3.2 Pod 안에서 보기

```bash
bash infra/step3/check/sa-check.sh before
```

**이렇게 보이면 성공**:

```txt
sa-check (before)  2026-11-22 20:23:16
== dashboard-api
  Pod: dashboard-api-6fd45855f6-ldwjg (worker1)
  SA: default
  토큰 자동 마운트 설정: Pod (없음) · SA (없음)
  토큰 볼륨: kube-api-access-sqxkm
  토큰 폴더: ca.crt namespace token
  토큰으로 나는 누구: system:serviceaccount:iot:default
  토큰으로 Secret 목록: 403 거부
  IMDS v1 GET: 401 거부 (토큰 필요 = IMDSv2만)
  IMDS v2 토큰 PUT: 응답 없음 (2초)
  앱 키 (Secret): 있음
  SDK 자격 증명 (키 뺌): 없음
== sensor-worker
  Pod: sensor-worker-5bb88dff56-2jcrk (worker2)
  SA: default
  토큰 자동 마운트 설정: Pod (없음) · SA (없음)
  토큰 볼륨: kube-api-access-b7l9s
  토큰 폴더: ca.crt namespace token
  토큰으로 나는 누구: system:serviceaccount:iot:default
  토큰으로 Secret 목록: 403 거부
  IMDS v1 GET: 401 거부 (토큰 필요 = IMDSv2만)
  IMDS v2 토큰 PUT: 응답 없음 (2초)
  앱 키 (Secret): 있음
  SDK 자격 증명 (키 뺌): 없음
== web
  Pod: web-7bd5846c8d-f7wll (worker2)
  SA: default
  토큰 자동 마운트 설정: Pod (없음) · SA (없음)
  토큰 볼륨: kube-api-access-qxtp2
  토큰 폴더: ca.crt namespace token
  IMDS · SDK: (Python 없음 · AWS를 안 부름 → 건너뜀)
== verify
  (Running Pod 없음 → 건너뜀)
(결과 파일 /tmp/sa-before.txt)
```

| 보이는 것 | 뜻 |
| --- | --- |
| **토큰 폴더 `ca.crt namespace token`** | 앱 3개 모두 apiserver 열쇠를 들고 있다 |
| **토큰으로 나는 누구 `system:serviceaccount:iot:default`** | 그 토큰으로 apiserver(`https://10.96.0.1:443`)에 **로그인이 된다** (인증 통과). Pod 안에서 Python 표준 라이브러리만으로 했다 = 공격자도 똑같이 할 수 있다 |
| 토큰으로 Secret 목록 **`403 거부`** | `default` SA에 Role이 없어서 **인가**에서 막혔다. 지금 안전한 이유는 "아무도 `default`에 권한을 안 붙였기 때문"뿐이다 |
| IMDS v1 GET **`401`** | IMDSv2만 허용 (3.0 `HttpTokens=required`) |
| IMDS v2 토큰 PUT **`응답 없음`** | 홉 제한 1 때문에 응답이 Pod까지 못 왔다 (1.2). **지금도 이미 막혀 있다** → 3.11은 바꾸지 않고 확인만 한다 |
| SDK 자격 증명 (키 뺌) **`없음`** | 앱 키를 빼면 boto3가 IMDS까지 찾아가지만 아무것도 못 얻는다. **이 Pod의 AWS 권한은 Secret 키가 전부**다 |

- IMDS 두 줄은 각각 2초 시간 초과를 기다리므로 Python이 있는 앱 하나에 10초쯤 걸린다.
- `토큰으로 나는 누구`가 `실패 ConnectionRefusedError` · `URLError`면 apiserver에 못 닿은 것이다 (12장).

> **기준선: 앱 3개 모두 `default` SA 토큰을 들고 있고, 그 토큰으로 apiserver 로그인이 된다.** IMDS는 이미 막혀 있다.

---

## 4. 노드 쪽 IMDS: 노드는 받고, Pod는 못 받는다

같은 요청을 **노드에서** 보내 본다. Pod와 무엇이 다른지가 홉 제한의 효과다.

```bash
ssh worker1 'T=$(curl -s -m 2 -X PUT http://169.254.169.254/latest/api/token -H "X-aws-ec2-metadata-token-ttl-seconds: 60")
  echo "토큰 PUT: ${#T}자"
  echo "역할 목록: $(curl -s -m 2 -o /dev/null -w "%{http_code}" -H "X-aws-ec2-metadata-token: $T" http://169.254.169.254/latest/meta-data/iam/security-credentials/)"
  echo "v1 GET:   $(curl -s -m 2 -o /dev/null -w "%{http_code}" http://169.254.169.254/latest/meta-data/)"'
aws ec2 describe-instances --filters "Name=tag:Project,Values=step3" "Name=instance-state-name,Values=running" \
  --query 'Reservations[].Instances[].[Tags[?Key==`Name`]|[0].Value, MetadataOptions.HttpTokens, MetadataOptions.HttpPutResponseHopLimit, IamInstanceProfile.Arn]' --output table
```

**이렇게 보이면 성공**:

```txt
토큰 PUT: 56자
역할 목록: 404
v1 GET:   401
-------------------------------------------------------------
|                     DescribeInstances                     |
+----------------------------------+-----------+----+-------+
|  iot-step3-instance-worker1 |  required |  1 |  None  |
|  iot-step3-instance-cp      |  required |  1 |  None  |
|  iot-step3-instance-worker2 |  required |  1 |  None  |
+----------------------------------+-----------+----+-------+
```

| 어디서 | 토큰 PUT | 역할 키 | 이유 |
| --- | --- | --- | --- |
| **노드** | **받음 (56자)** | **404** | 노드 → IMDS는 한 홉이라 TTL 1로 닿는다. 하지만 **인스턴스 프로필이 없어** 줄 키가 없다 (`IamInstanceProfile` **`None`**) |
| **Pod** (3.2) | **응답 없음** | 시도조차 못 함 | Pod → 노드 → IMDS, 응답이 노드 → Pod로 한 홉 더 → TTL 0 |

- **두 겹이다.** 나중에 누가 노드에 역할을 붙여도(예: step4 전 실험) Pod는 홉 제한 때문에 못 가져가고, 홉 제한을 2로 풀어도 지금은 역할이 없다.
- EKS(step4)의 관리형 노드에는 노드 역할이 **반드시** 있다 (ECR pull · CNI). 그래서 그때는 홉 제한 1(또는 Pod Identity만 쓰도록)이 필수다. 이 확인을 step4에서도 같은 스크립트로 한다.
- `aws` 명령이 `None` 대신 ARN을 보여 주면 누군가 역할을 붙였다 → 12장.

---

## 5. 적용: 전용 SA · 토큰 끄기

### 5.1 매니페스트 복사 · 바뀐 곳 보기

```bash
cd ~/iot-cloud/iot-app
ssh cp 'rm -rf ~/k8s/raw' && scp -r deploy/raw cp:k8s/
ssh cp 'ls k8s/raw; grep -rn -A1 "serviceAccountName" k8s/raw/apps k8s/raw/jobs'
```

**이렇게 보이면 성공**:

```txt
pdb.yaml                     100% 1183    14.6KB/s   00:00
...
sensor-worker.yaml           100% 6659    33.4KB/s   00:00
00-namespace.yaml
01-serviceaccounts.yaml
10-app-config.yaml
apps
gateway
jobs
pdb
k8s/raw/apps/web.yaml:74:      serviceAccountName: web
k8s/raw/apps/web.yaml-75-      automountServiceAccountToken: false
--
k8s/raw/apps/dashboard-api.yaml:45:      serviceAccountName: dashboard-api
k8s/raw/apps/dashboard-api.yaml-46-      automountServiceAccountToken: false
--
k8s/raw/apps/sensor-worker.yaml:45:      serviceAccountName: sensor-worker
k8s/raw/apps/sensor-worker.yaml-46-      automountServiceAccountToken: false
--
k8s/raw/jobs/verify.yaml:29:      serviceAccountName: verify
k8s/raw/jobs/verify.yaml-30-      automountServiceAccountToken: false
```

(파일 순서는 달라도 된다. `01-serviceaccounts.yaml`이 있고 4곳 모두 두 줄씩 보이면 된다.)

### 5.2 SA 먼저

**SA가 먼저 있어야 한다.** Deployment가 없는 SA 이름을 쓰면 새 Pod를 못 만든다 (10장에서 일부러 해 본다).

```bash
ssh cp 'kubectl apply -f k8s/raw/01-serviceaccounts.yaml
        kubectl get sa -n iot -o custom-columns=NAME:.metadata.name,AUTOMOUNT:.automountServiceAccountToken'
```

**이렇게 보이면 성공**:

```txt
serviceaccount/sensor-worker created
serviceaccount/dashboard-api created
serviceaccount/web created
serviceaccount/verify created
Warning: resource serviceaccounts/default is missing the kubectl.kubernetes.io/last-applied-configuration annotation which is required by kubectl apply. kubectl apply should only be used on resources created declaratively by either kubectl create --save-config or kubectl apply. The missing annotation will be patched automatically.
serviceaccount/default configured
NAME            AUTOMOUNT
dashboard-api   false
default         false
sensor-worker   false
verify          false
web             false
```

- **`default`의 Warning은 정상이다.** `default` SA는 Kubernetes가 만든 것이라 `kubectl apply` 기록이 없다. 이번에 기록을 붙이고 설정을 바꿨다.
- `default`를 `false`로 바꿔도 **지금 떠 있는 Pod의 토큰은 그대로다.** 토큰은 Pod를 만들 때 넣으므로, Pod가 새로 떠야 바뀐다 (5.3).

### 5.3 앱 적용 (요청을 보내면서)

Pod 템플릿이 바뀌므로 앱 3개가 롤링으로 다시 뜬다. 3.9 · 3.10 설정으로 **끊기지 않는지** 함께 잰다:

```bash
bash infra/step3/check/probe-loop.sh -d 120 -l sa-apply -u "$GW" > /tmp/probe-sa-apply.log 2>&1 & P=$!
sleep 5
ssh cp 'time (kubectl apply -f k8s/raw/apps/ && for d in sensor-worker dashboard-api web; do kubectl rollout status -n iot deploy/$d --timeout=5m; done)'
echo "probe-loop 끝날 때까지 기다림..."; wait $P
grep '실패  ' /tmp/probe-sa-apply.log | head -n 20
sed -n '/== probe-loop 결과/,$p' /tmp/probe-sa-apply.log
```

**이렇게 보이면 성공**:

```txt
deployment.apps/dashboard-api configured
service/dashboard-api unchanged
deployment.apps/sensor-worker configured
service/sensor-worker unchanged
configmap/web-nginx-template unchanged
deployment.apps/web configured
service/web unchanged
Waiting for deployment "sensor-worker" rollout to finish: 1 out of 2 new replicas have been updated...
...
Waiting for deployment "sensor-worker" rollout to finish: 1 old replicas are pending termination...
deployment "sensor-worker" successfully rolled out
deployment "dashboard-api" successfully rolled out
deployment "web" successfully rolled out

real	0m39.393s
probe-loop 끝날 때까지 기다림...
[1]+  Done                    bash infra/step3/check/probe-loop.sh -d 120 -l sa-apply -u "$GW" > /tmp/probe-sa-apply.log 2>&1
== probe-loop 결과 (sa-apply) ==
주소      http://43.203.230.20:30080
시간      20:40:51 ~ 20:42:51
/api/sensors  요청 263 · 실패 0
/             요청 263 · 실패 0
합계          요청 526 · 실패 0
```

| 보이는 것 | 뜻 |
| --- | --- |
| `deployment.apps/... configured` 3개, 나머지 `unchanged` | 바뀐 것은 Pod 템플릿의 4줄뿐 |
| `rollout status` 3개 `successfully rolled out`, **39.4초** | 새 Pod가 새 SA로 떴다. 3.10의 `rolling-r2`(api + web 19.9초)에 worker가 더해졌다. worker는 long poll을 마칠 때까지 `old replicas are pending termination`이 이어져 가장 오래 걸렸다 |
| **526건 중 `실패 0`** | SA를 바꾸는 배포도 평소 배포와 같은 무중단 롤링이다 |

- **PDB(3.10)는 롤링을 막지 않는다.** 롤링은 Deployment가 직접 Pod를 지우는 것이라 eviction이 아니다. `maxUnavailable: 0`이 같은 일을 한다.
- sensor-worker는 메시지가 없으면 long poll(최대 20초)을 마치고 끝나서 `old replicas are pending termination`이 잠깐 보일 수 있다 (3.10 7.1과 같음).

---

## 6. 확인 ① Pod 설정과 토큰 폴더

```bash
ssh cp 'kubectl get pods -n iot --field-selector=status.phase=Running -o custom-columns=POD:.metadata.name,SA:.spec.serviceAccountName,AUTOMOUNT:.spec.automountServiceAccountToken,VOLUMES:.spec.volumes[*].name,NODE:.spec.nodeName'
bash infra/step3/check/sa-check.sh after
```

**이렇게 보이면 성공**:

```txt
POD                              SA              AUTOMOUNT   VOLUMES             NODE
dashboard-api-c775dcb68-hndb7    dashboard-api   false       tmp                 worker1
dashboard-api-c775dcb68-rfp5w    dashboard-api   false       tmp                 worker2
sensor-worker-7c68d695dd-4lmzn   sensor-worker   false       tmp                 worker1
sensor-worker-7c68d695dd-7hhx9   sensor-worker   false       tmp                 worker2
web-7cc6667d66-5ggwm             web             false       template,conf,tmp   worker1
web-7cc6667d66-xtr6x             web             false       template,conf,tmp   worker2
sa-check (after)  2026-11-22 20:44:12
== dashboard-api
  Pod: dashboard-api-c775dcb68-hndb7 (worker1)
  SA: dashboard-api
  토큰 자동 마운트 설정: Pod false · SA false
  토큰 볼륨: 없음
  토큰 폴더: 없음
  IMDS v1 GET: 401 거부 (토큰 필요 = IMDSv2만)
  IMDS v2 토큰 PUT: 응답 없음 (2초)
  앱 키 (Secret): 있음
  SDK 자격 증명 (키 뺌): 없음
== sensor-worker
  Pod: sensor-worker-7c68d695dd-4lmzn (worker1)
  SA: sensor-worker
  토큰 자동 마운트 설정: Pod false · SA false
  토큰 볼륨: 없음
  토큰 폴더: 없음
  IMDS v1 GET: 401 거부 (토큰 필요 = IMDSv2만)
  IMDS v2 토큰 PUT: 응답 없음 (2초)
  앱 키 (Secret): 있음
  SDK 자격 증명 (키 뺌): 없음
== web
  Pod: web-7cc6667d66-5ggwm (worker1)
  SA: web
  토큰 자동 마운트 설정: Pod false · SA false
  토큰 볼륨: 없음
  토큰 폴더: 없음          ← 11/22 실행 때는 빈칸으로 나왔다 (표시 버그, 아래)
  IMDS · SDK: (Python 없음 · AWS를 안 부름 → 건너뜀)
== verify
  (Running Pod 없음 → 건너뜀)
(결과 파일 /tmp/sa-after.txt)
```

| 보이는 것 | 3장과 비교 |
| --- | --- |
| SA **앱 이름**, AUTOMOUNT **`false`** | `default` · `<none>` → 전용 SA, 끔 |
| VOLUMES에 **`kube-api-access-` 없음** | 매니페스트에 적은 볼륨만 남았다 |
| **토큰 폴더 `없음`** | `토큰으로 나는 누구` · `Secret 목록` 줄이 아예 안 나온다 (시도할 열쇠가 없다) |
| IMDS · SDK 줄 | 3장과 같다 (원래 막혀 있었다) |
| 노드마다 1개씩 | 3.10 분산 규칙이 SA 교체 롤링에서도 지켜졌다 |

> **web `토큰 폴더:` 빈칸 (11/22)**: 폴더가 없어서 `ls`가 아무것도 안 냈는데, 빈 값을 `없음`으로 바꾸는 `sed`가 빈 입력에는 줄을 만들지 않아 빈칸이 됐다. 결과(폴더 없음)는 맞다. `sa-check.sh`를 셸 기본값(`${값:-없음}`)으로 고쳤다 (`git pull`).

비교해서 보기:

```bash
diff /tmp/sa-before.txt /tmp/sa-after.txt | grep -E '^[<>].*(SA:|토큰)'
```

**이렇게 보이면 성공**: `<` 줄에 `default` · `kube-api-access-...` · `ca.crt namespace token` · `system:serviceaccount:iot:default`, `>` 줄에 앱 이름 SA · **`없음`**.

화면은 그대로인지:

```bash
curl -s -o /dev/null -w "/ → %{http_code}\n" "$GW/"; curl -s -o /dev/null -w "/api/sensors → %{http_code}\n" "$GW/api/sensors"
ssh cp 'kubectl logs -n iot deploy/sensor-worker --tail=3; kubectl get pods -n iot -l app.kubernetes.io/name=sensor-worker -o custom-columns=POD:.metadata.name,RESTARTS:.status.containerStatuses[0].restartCount'
```

**이렇게 보이면 성공**: 둘 다 **`200`**, worker 로그에 오류 없음, `RESTARTS` **`0`**. 앱은 토큰을 원래 안 썼으므로 아무 변화가 없어야 맞다.

11/22 결과: `/ → 200`, `/api/sensors → 200`, worker 로그 `Found credentials in environment variables` · `HTTP :8081` · `시작: 큐 https://sqs.ap-northeast-2.amazonaws.com/<계정 ID>/iot-ingest-queue`, 재시작 **0 · 0**. `Found credentials in environment variables` = boto3가 **Secret 키(환경 변수)** 를 쓴다 (8장과 같은 결론).

---

## 7. 확인 ② 권한: `auth can-i`

토큰을 껐어도 SA 자체에 권한이 붙어 있으면, 누군가 `kubectl create token`으로 토큰을 만들어 쓸 수 있다. **SA의 권한도 없는지** 본다. cp의 관리자 kubeconfig는 다른 주체인 척(`--as`) 물어볼 수 있다.

### 7.1 전용 SA가 할 수 있는 것 전부

```bash
ssh cp 'kubectl auth can-i --list -n iot --as=system:serviceaccount:iot:dashboard-api'
```

**이렇게 보이면 성공**:

```txt
Resources                                       Non-Resource URLs                      Resource Names   Verbs
selfsubjectreviews.authentication.k8s.io        []                                     []               [create]
selfsubjectaccessreviews.authorization.k8s.io   []                                     []               [create]
selfsubjectrulesreviews.authorization.k8s.io    []                                     []               [create]
                                                [/.well-known/openid-configuration/]   []               [get]
                                                [/.well-known/openid-configuration]    []               [get]
                                                [/api/*]                               []               [get]
                                                [/api]                                 []               [get]
                                                [/apis/*]                              []               [get]
                                                [/apis]                                []               [get]
                                                [/healthz]                             []               [get]
                                                ...
                                                [/version]                             []               [get]
```

| 줄 | 어디서 온 권한 | 뜻 |
| --- | --- | --- |
| **`selfsubject*` `[create]`** 3줄 | ClusterRole `system:basic-user` (로그인한 모두) | "나는 누구 · 나는 무엇을 할 수 있나" 묻기만 |
| `Non-Resource URLs` `[get]` | `system:discovery` · `system:public-info-viewer` | API 목록 · 버전 · 상태 같은 공개 정보 |
| **Pod · Secret · ConfigMap 등 리소스 줄 없음** | - | **아무 리소스도 읽거나 쓰지 못한다** = 최소 권한 |

`sensor-worker` · `web` · `verify`도 같은 표가 나와야 한다. 대신 한 줄씩 묻는다:

```bash
ssh cp 'for sa in sensor-worker dashboard-api web verify default; do
  printf "%-14s" $sa
  for r in "get secrets" "list pods" "get configmaps" "create pods" "list serviceaccounts"; do
    printf " %s=%s" "${r// /-}" "$(kubectl auth can-i $r -n iot --as=system:serviceaccount:iot:$sa)"
  done; echo
done
kubectl get rolebindings,clusterrolebindings -A -o wide | grep -E "serviceaccount:iot:|iot/" || echo "iot SA에 묶인 RoleBinding 없음"'
```

**이렇게 보이면 성공**:

```txt
sensor-worker  get-secrets=no list-pods=no get-configmaps=no create-pods=no list-serviceaccounts=no
dashboard-api  get-secrets=no list-pods=no get-configmaps=no create-pods=no list-serviceaccounts=no
web            get-secrets=no list-pods=no get-configmaps=no create-pods=no list-serviceaccounts=no
verify         get-secrets=no list-pods=no get-configmaps=no create-pods=no list-serviceaccounts=no
default        get-secrets=no list-pods=no get-configmaps=no create-pods=no list-serviceaccounts=no
iot SA에 묶인 RoleBinding 없음
```

- 25칸 모두 **`no`**, `iot` 네임스페이스 SA에 묶인 RoleBinding · ClusterRoleBinding이 **하나도 없다**.
- `kubectl auth can-i`가 `no` 대신 `yes`를 한 칸이라도 내면 그 SA에 권한이 붙어 있다 → 12장.

### 7.2 비교: API를 정말 쓰는 Pod

클러스터에는 API를 **써야 하는** Pod도 있다. 그들은 설치할 때 함께 들어온 SA와 Role을 쓴다:

```bash
ssh cp 'kubectl get pods -A -o custom-columns=NS:.metadata.namespace,POD:.metadata.name,SA:.spec.serviceAccountName,AUTOMOUNT:.spec.automountServiceAccountToken --no-headers | sort -u -k1,1 -k3,3 | awk "{printf \"%-22s %-40s %-36s %s\n\", \$1, \$2, \$3, \$4}"'
ssh cp 'for sa in envoy-gateway-system:envoy-gateway iot:dashboard-api; do
  printf "%-36s 리소스 줄 %s\n" $sa "$(kubectl auth can-i --list --as=system:serviceaccount:$sa | awk "NR>1 && /^[a-z]/" | wc -l)"; done'
```

**이렇게 보이면 성공** (예, 이름은 다를 수 있다):

```txt
envoy-gateway-system   envoy-gateway-5b96d8b5b-7b9jt            envoy-gateway                        true
envoy-gateway-system   envoy-iot-gw-655764c76-fbhzn             envoy-iot-iot-gw-cdec0639            false
iot                    dashboard-api-c775dcb68-hndb7            dashboard-api                        false
iot                    sensor-worker-7c68d695dd-4lmzn           sensor-worker                        false
iot                    web-7cc6667d66-5ggwm                     web                                  false
kube-system            calico-kube-controllers-f496cd4cd-rg6dg  calico-kube-controllers              <none>
kube-system            calico-node-4tvc5                        calico-node                          <none>
kube-system            coredns-589f44dc88-g9q6z                 coredns                              <none>
kube-system            kube-proxy-9nl4g                         kube-proxy                           <none>
kube-system            metrics-server-64cf6c55d8-st9zt          metrics-server                       <none>
kube-system            etcd-cp                                  <none>                               <none>
kube-system            kube-apiserver-cp                        <none>                               <none>
kube-system            kube-controller-manager-cp               <none>                               <none>
local-path-storage     local-path-provisioner-54745b98cf-rwjhx  local-path-provisioner-service-account <none>
envoy-gateway-system:envoy-gateway   리소스 줄 48
iot:dashboard-api                    리소스 줄 3
```

| Pod | API를 쓰는 이유 | 토큰 |
| --- | --- | --- |
| envoy-gateway (컨트롤러) | Gateway · HTTPRoute · Service · EndpointSlice를 지켜보고 Envoy 설정을 만든다 | **필요** (전용 SA + ClusterRole, Helm이 만듦). AUTOMOUNT **`true`**로 명시돼 있다 |
| envoy-iot-gw (Envoy 프록시) | **안 쓴다.** 설정(xDS)은 apiserver가 아니라 컨트롤러에서 받는다 | Envoy Gateway가 SA `envoy-iot-iot-gw-...`에 **`false`**를 넣었다 = 우리와 같은 판단 |
| calico-node · calico-kube-controllers | 노드 · Pod IP 할당 정보 | 필요 |
| coredns · kube-proxy | Service · EndpointSlice로 DNS · 규칙을 만든다 | 필요 |
| metrics-server · local-path-provisioner | 노드 지표 · PV 만들기 | 필요 |
| **iot 앱 3개 · verify** | **안 쓴다** | **없음 (3.11)** |
| etcd · apiserver · controller-manager (SA **`<none>`**) | kubelet이 파일로 띄운 static Pod라 SA가 없다. 서로 인증서로 붙는다 | 해당 없음 |

- 마지막 두 줄은 `auth can-i --list`의 **리소스 줄 수**다. envoy-gateway 컨트롤러는 **48줄**(Gateway · Service · EndpointSlice 등), 앱 SA는 **3줄 = `selfsubject*` 뿐** (7.1).
- `<none>`인 Pod(calico · coredns 등)는 Pod에 설정이 없어 SA 설정(기본 켜짐)을 따른다 → 토큰이 들어가 있다. 이들은 API가 필요하니 맞다.
- 이 Pod들의 SA · Role은 각 설치 파일(Calico manifest, Helm chart 등)의 것이라 손대지 않는다. "최소 권한"은 **필요한 만큼만 준다**는 뜻이지 모두 끈다는 뜻이 아니다.

---

## 8. 확인 ③ IMDS와 SDK 자격 증명

6장 `sa-check` 결과의 IMDS 줄을 다시 본다. 3.11에서 바꾼 것은 없지만, **Pod 안에서 확인한 것은 처음**이다 (3.0은 설정만, 노드에서만 봤다).

| 확인 | dashboard-api | sensor-worker | 뜻 |
| --- | --- | --- | --- |
| IMDS v1 GET | **401** | **401** | 토큰 없는 옛 방식은 거절 |
| IMDS v2 토큰 PUT | **응답 없음** | **응답 없음** | 홉 제한 1: Pod는 IMDS 토큰을 받을 수 없다 → 그 뒤 어떤 메타데이터도 못 본다 |
| 앱 키 (Secret) | 있음 | 있음 | 앱이 실제로 쓰는 자격 증명 |
| SDK 자격 증명 (키 뺌) | **없음** | **없음** | boto3 기본 순서(환경 변수 → 설정 파일 → 컨테이너 자격 증명 → IMDS)를 다 돌아도 없다 |

- 결론: **이 Pod들이 가진 AWS 권한 = 3.5에서 만든 IAM 사용자 키의 권한**, 그 밖에는 없다. 키가 털려도 그 사용자 정책(2.2 표)만큼만 쓸 수 있다.
- web은 SDK가 없어 건너뛴다. 같은 노드의 다른 Pod와 같은 네트워크 경로라 결과도 같다 (원하면 `kubectl debug`로 임시 컨테이너를 붙여 볼 수 있지만 이번 범위 밖).
- IMDS 응답이 Pod에 온다면(`200 (받음!)`) 노드의 홉 제한이 바뀐 것이다 → 12장.

---

## 9. verify Job을 전용 SA로 (16/16)

verify Pod는 Job을 만들 때만 생긴다. 돌리면서 안을 본다.

```bash
pkill -f 'python -m sim'; sleep 2; pgrep -f 'python -m sim' || echo "simulator 꺼짐"
JOB=$(ssh cp 'kubectl create -f k8s/raw/jobs/verify.yaml -o name'); echo "$JOB"; sleep 5
ssh cp "kubectl wait -n iot --for=jsonpath='{.status.phase}'=Running pod -l batch.kubernetes.io/job-name=${JOB#job.batch/} --timeout=2m"
bash infra/step3/check/sa-check.sh -a verify verify
```

**이렇게 보이면 성공**:

```txt
simulator 꺼짐
job.batch/verify-zzptj
pod/verify-zzptj-nnngn condition met
sa-check (verify)  2026-11-22 20:51:42
== verify
  Pod: verify-zzptj-nnngn (worker2)
  SA: verify
  토큰 자동 마운트 설정: Pod false · SA false
  토큰 볼륨: 없음
  토큰 폴더: 없음
  IMDS v1 GET: 401 거부 (토큰 필요 = IMDSv2만)
  IMDS v2 토큰 PUT: 응답 없음 (2초)
  SDK 자격 증명 (키 뺌): SDK 없음
(결과 파일 /tmp/sa-verify.txt)
```

- verify 이미지(simulator)에는 boto3가 없다 (`SDK 없음`). AWS 쪽 신원은 **IoT 인증서**(`/certs`) 하나뿐이다.
- `sa-check`가 verify Pod 안에서 몇 초 Python을 돌려도 검증에는 영향이 없다 (MQTT · API와 상관없는 요청).

결과를 기다린다 (약 4분):

```bash
ssh cp "kubectl logs -n iot -f ${JOB} --tail=-1" | grep -E '^결과:|verify-.*\.log$'
ssh cp "kubectl get -n iot ${JOB} -o custom-columns=NAME:.metadata.name,STATUS:.status.conditions[-1].type"
```

**이렇게 보이면 성공**:

```txt
결과: 16개 중 16개 통과
-rw-r--r-- 1 10001 10001 2767 Nov 19 15:48 verify-20261119T154446Z.log
-rw-r--r-- 1 10001 10001 2767 Nov 19 15:54 verify-20261119T155054Z.log
-rw-r--r-- 1 10001 10001 2767 Nov 22 11:54 verify-20261122T115137Z.log
NAME           STATUS
verify-zzptj   Complete
```

- **`16개 중 16개 통과`**, Job **`Complete`**. TC-07 ~ 11 알림 이메일이 여러 통 오는 것은 정상 (3.6).
- **11/22에는 처음 명령이 `| tail -n 5`여서 `결과:` 줄이 잘렸다** (끝 5줄이 `/results` 목록). 하지만 Job **`Complete`** = verify 종료 코드 0이고, 0은 16개 모두 통과일 때만 나온다 (1 실패 · 2 연결 실패 · 3 쓰기 실패, 3.6). 새 결과 파일 `verify-20261122T115137Z.log`(2767바이트, 3.7의 16/16 파일과 같은 크기)도 생겼다. 줄을 직접 보려면 `ssh worker2 'tail -n 1 /opt/local-path-provisioner/*verify-results*/verify-20261122T115137Z.log'`.
- `/results` 쓰기(PVC, 3.7)도 그대로다. SA는 볼륨 권한과 상관없다 (파일 권한은 UID 10001 · `fsGroup`이 정한다).

---

## 10. (배우기) SA 이름을 틀리면

`serviceAccountName`이 없는 SA를 가리키면 어떻게 되는지 본다. **떠 있는 Pod는 그대로 남는다**는 것을 확인하는 실습이다 (`maxUnavailable: 0`).

```bash
ssh cp 'kubectl patch deploy -n iot web --type merge -p "{\"spec\":{\"template\":{\"spec\":{\"serviceAccountName\":\"web-typo\"}}}}"
        sleep 10
        kubectl get rs -n iot -l app.kubernetes.io/name=web
        kubectl get pods -n iot -l app.kubernetes.io/name=web
        kubectl get events -n iot --field-selector reason=FailedCreate --sort-by=.lastTimestamp | tail -n 1'
curl -s -o /dev/null -w "/ → %{http_code}\n" "$GW/"
```

**이렇게 보이면 성공**:

```txt
deployment.apps/web patched
NAME             DESIRED   CURRENT   READY   AGE
web-54f99b8cc6   1         0         0       10s
web-59ffdc4588   0         0         0       2d
web-67f464b74    0         0         0       2d
web-7bd5846c8d   0         0         0       43m
web-7cc6667d66   2         2         2       17m
web-cf6466b95    0         0         0       47h
web-cf8fbf67f    0         0         0       47h
NAME                   READY   STATUS    RESTARTS   AGE
web-7cc6667d66-5ggwm   1/1     Running   0          17m
web-7cc6667d66-xtr6x   1/1     Running   0          17m
5s   Warning   FailedCreate   replicaset/web-54f99b8cc6   Error creating: pods "web-54f99b8cc6-" is forbidden: error looking up service account iot/web-typo: serviceaccount "web-typo" not found
/ → 200
```

| 보이는 것 | 뜻 |
| --- | --- |
| 새 ReplicaSet `web-54f99b8cc6` `DESIRED 1 · CURRENT 0` | Pod를 **만들지도 못했다** (`Pending`이 아니라 아예 없음) |
| `DESIRED 0` ReplicaSet 여럿 | 옛 버전 기록 (`revisionHistoryLimit: 5`, 3.9). `rollout undo`가 이것으로 돌아간다 |
| **`serviceaccount "web-typo" not found`** | apiserver가 Pod 생성 단계에서 거절했다 (ServiceAccount admission) |
| 옛 Pod 2개 **`Running`**, 화면 **`200`** | `maxUnavailable: 0` 이라 새 Pod가 Ready가 될 때까지 옛 Pod를 안 내린다 → **서비스는 그대로** |

되돌린다:

```bash
ssh cp 'kubectl rollout undo -n iot deploy/web && kubectl rollout status -n iot deploy/web --timeout=2m
        kubectl get deploy -n iot web -o jsonpath="{.spec.template.spec.serviceAccountName}{\"\n\"}"; kubectl get rs -n iot -l app.kubernetes.io/name=web'
```

**이렇게 보이면 성공**: `deployment.apps/web rolled back` · `successfully rolled out`, SA **`web`**, 실패한 ReplicaSet(`web-54f99b8cc6`)은 `DESIRED 0`, `web-7cc6667d66` `2 2 2` 그대로.

11/22에는 맨 위에 `Warning: resource deployments/web was previously managed with 'kubectl apply'. Rolling back will not update the kubectl.kubernetes.io/last-applied-configuration annotation ...`이 나왔다. **정상이다.** undo는 클러스터 값만 되돌리고 apply 기록은 그대로 둔다. 기록(5.3에서 apply한 web.yaml)과 지금 값이 같으므로 다음 `kubectl apply`도 문제없다. 되돌리지 않고 `progressDeadlineSeconds: 120`(3.9)이 지나도록 두면 `kubectl rollout status`가 `ProgressDeadlineExceeded`로 실패를 알린다.

- 교훈: SA 파일을 **먼저** apply 한다 (5.2). 3.13 Helm chart에서는 SA를 chart 안에 함께 넣어 순서 문제를 없앤다.

---

## 11. 단계를 마칠 때: 요금 멈추기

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

- SA · Deployment 설정은 etcd에 있으므로 다시 켜도 그대로다. 다시 뜨는 Pod도 토큰 없이 뜬다.

---

## 12. 문제 해결

| 증상 | 원인 | 해결 |
| --- | --- | --- |
| `rebalance: command not found` · `where: command not found` | 셸 함수라 새 터미널에는 없다 | 0장의 함수 상자를 같은 터미널에 다시 붙여 넣는다 |
| `sa-check` `(Running Pod 없음 → 건너뜀)` (앱 3개) | 앱이 안 떠 있거나 라벨이 다름 | `ssh cp kubectl get pods -n iot --show-labels` |
| `sa-check` `(kubectl exec 실패)` | 컨테이너 이름이 다르거나 Pod가 그 사이 바뀜 | 다시 실행. `kubectl get pod <이름> -o jsonpath='{.spec.containers[*].name}'` |
| 3장 `토큰으로 나는 누구: 실패 URLError` · `ConnectionRefusedError` | Pod → apiserver(10.96.0.1:443) 경로 문제 | `ssh cp kubectl get svc kubernetes`, calico-node Running 확인 (3.4) |
| 5.2 `default` Warning | 정상 (5.2 설명) | - |
| 5.3 롤아웃이 멈추고 `FailedCreate ... serviceaccount "..." not found` | SA를 먼저 apply 하지 않음 | `kubectl apply -f k8s/raw/01-serviceaccounts.yaml` (10장과 같은 증상, 옛 Pod는 남아 있다) |
| 6장 `토큰 폴더: ca.crt namespace token`이 남음 | 옛 Pod를 골랐거나 Pod에 `automountServiceAccountToken`이 빠짐 | `kubectl get pod -o yaml`에서 `serviceAccountName` · `automountServiceAccountToken` 확인. 매니페스트를 다시 복사 · apply |
| 6장 앱이 `CrashLoopBackOff` | (예상 밖) 앱이 토큰 파일을 찾음 | `kubectl logs --previous`. 이 앱들은 API를 쓰지 않으므로 다른 원인(Secret · DynamoDB)일 가능성이 크다 |
| 7장 `yes`가 한 칸 이상 | 그 SA(또는 그룹 `system:serviceaccounts`)에 RoleBinding이 있다 | `kubectl get rolebindings,clusterrolebindings -A -o wide \| grep -E "iot\|system:serviceaccounts"`로 찾아 지운다 |
| 4장 `IamInstanceProfile`에 ARN | 누군가 노드에 역할을 붙임 | `aws ec2 describe-iam-instance-profile-associations`로 확인 후 `disassociate-iam-instance-profile` (3.0 설계는 역할 없음) |
| 6 · 8장 `IMDS v2 토큰 PUT: 200 (받음!)` | 노드 홉 제한이 2 이상으로 바뀜 | 4장 표의 `HopLimit` 확인. `aws ec2 modify-instance-metadata-options --instance-id <id> --http-put-response-hop-limit 1 --http-tokens required` |
| 6 · 8장 `SDK 자격 증명 (키 뺌): ... (찾음!)` | IMDS 말고 다른 곳(설정 파일, `AWS_CONTAINER_CREDENTIALS_*` 환경 변수)에서 찾음 | `찾음!` 앞의 이름(method)을 보고 그 출처를 지운다 |
| 9장 verify Pod가 `Pending` | PVC가 묶인 노드가 cordon 등 (3.7) | `kubectl describe pod`의 이벤트, `kubectl get nodes` |
| 9장 `16개 중 1x개 통과` | simulator가 켜져 있었음 (3.6) | `pkill -f 'python -m sim'` 후 다시 |
| 10장 뒤 web이 `web-typo`로 남음 | `rollout undo`를 안 함 | 10장 되돌리기 상자. 또는 `kubectl apply -f k8s/raw/apps/web.yaml` |

---

## 13. 결과 요약

### 완료 기준

| 확인 | 기준 | 어디서 |
| --- | --- | --- |
| 기준선 | 앱 3개 `default` SA, 토큰 폴더 있음, 토큰으로 `SelfSubjectReview` 통과 | 3장 |
| 노드 IMDS | 노드: 토큰 받음 · 역할 404 · 인스턴스 프로필 `None` | 4장 |
| 적용 | SA 5개 `AUTOMOUNT false`, `sa-apply` **실패 0** | 5장 |
| **토큰 없음** | 앱 3개 · verify **모두 `토큰 볼륨 없음` · `토큰 폴더 없음`** | 6 · 9장 |
| **권한 없음** | `auth can-i` 25칸 모두 `no`, iot SA RoleBinding 0 | 7장 |
| **IMDS 차단** | Pod에서 v1 `401`, v2 PUT `응답 없음`, SDK(키 뺌) `없음` | 6 · 8장 |
| 회귀 | verify **16/16**, 화면 · API 200, worker 재시작 0 | 6 · 9장 |
| 정리 | `stop-step.sh` 끝에 **`시간당 요금 없음`** | 11장 |

### 상태 (시작 → 끝)

| 항목 | 시작 (3.10 끝) | 끝 (3.11) |
| --- | --- | --- |
| 앱 · verify SA | `default` (공용) | **`sensor-worker` · `dashboard-api` · `web` · `verify`** (전용) |
| SA 토큰 | 모든 Pod에 자동 마운트 | **없음** (Pod · SA 모두 `automountServiceAccountToken: false`, `default`도) |
| Kubernetes 권한 | 없음 (그러나 `default` 공용) | 없음 (Role · RoleBinding 0, 앱마다 분리) |
| AWS 자격 증명 | Secret 키 (worker · api), IoT 인증서 (verify) | 그대로 |
| IMDS | 3.0 설정 (역할 없음 · v2 · 홉 1), Pod에서 확인 안 함 | 그대로, **Pod 안에서 차단 확인** |
| 측정 도구 | `probe-loop.sh` · `check-seq.py` · `top-sample.sh` · `envoy-why.py` | + **`sa-check.sh`** |
| AWS | 변화 없음 | 변화 없음 |

### 실제 실행 결과

| 항목 | 결과 |
| --- | --- |
| 실행 날짜 | 2026-11-22 |
| 3장 기준선 (SA · 토큰 폴더 · 나는 누구 · Secret 목록) | 앱 3개 × 2 모두 `default`, `kube-api-access-*` 볼륨, 토큰 폴더 `ca.crt namespace token`, 토큰으로 `system:serviceaccount:iot:default` 로그인 됨, Secret 목록 403 |
| 4장 노드 IMDS (토큰 · 역할 · 인스턴스 프로필 · 홉 제한) | 노드 토큰 56자 · 역할 404 · v1 401, 3대 모두 `required` · 홉 1 · 프로필 `None` |
| 5.3 `sa-apply` 요청 · 실패 · 롤아웃 시간 | 526건 중 **실패 0**, 39.4초 |
| 6장 앱 3개 토큰 폴더 · 볼륨 | 3개 × 2 모두 SA 앱 이름 · `false` · 토큰 볼륨 없음 · 토큰 폴더 없음 (web은 표시 버그로 빈칸, 고침), 노드마다 1개, worker 재시작 0 |
| 7장 `auth can-i` (`no` 칸 수 / 25) · RoleBinding | **25 / 25 `no`**, iot SA RoleBinding 0. 리소스 줄 envoy-gateway 48 · dashboard-api 3 |
| 6 · 8장 IMDS v1 · v2 · SDK (api · worker) | 둘 다 v1 `401`, v2 PUT `응답 없음`, SDK(키 뺌) `없음` |
| 9장 verify SA · 토큰 · 결과 | SA `verify`, 토큰 없음, IMDS 같음, Job `Complete`(종료 코드 0 = 16/16), 결과 파일 `verify-20261122T115137Z.log` |
| 10장 `FailedCreate` · 옛 Pod 유지 · 화면 | `serviceaccount "web-typo" not found`, 옛 Pod 2개 Running, `/ → 200`, undo 후 SA `web` |
| 11장 요금 멈추기 | (화면 없음, 실행 후 채움) |

다음 단계: **3.12 Helm vs Kustomize 비교** → **3.13 Helm chart 적용** ([안내서](step3.13-runbook.md)) (SA도 chart 안에 넣어 Deployment와 함께 배포).
