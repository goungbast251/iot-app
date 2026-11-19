# step3.6 따라 하기: 원시 매니페스트로 배포 (ns · ConfigMap · Secret · Deployment · Service · verify Job)

3.5에서 만든 실제 AWS 서비스에 붙도록 **앱 3개(sensor-worker · dashboard-api · web)를 클러스터에 올린다.** Helm · Kustomize 없이 YAML을 `kubectl apply`로 직접 넣는다 (3.12에서 chart로 바꾼다). 이미지는 step2.4에서 Docker Hub에 올린 것을 **그대로** 쓰고, verify만 새 태그(`iot-simulator:step3`)를 만든다.

| 이번에 하는 것 | 결과 |
| --- | --- |
| verify 이미지 빌드 · push (내가 직접) | `goungbast251/iot-simulator:step3` |
| ns `iot` · ConfigMap `iot-app-config` | 계정과 상관없는 공통 설정 |
| `create-secrets.sh` | Secret 3개 + ConfigMap `iot-aws` (값은 `~/.iot-step3/`에서, Git에 없음) |
| 앱 3개 Deployment + Service | init container 통과 → 3개 `Running` · `1/1` |
| WSL simulator **확인할 때만** 켜기 | port-forward로 화면 · API 확인, 센서 6개 online, 큐 0 근처 → **끝나면 끔** |
| **verify Job** | **`결과: 16개 중 16개 통과`**, 알림 이메일 |
| 확인 실습: Secret 키를 틀리게 | 새 Pod `Init:Error` → 옛 Pod가 계속 응답 → 되돌림 |

- 회색 상자 안의 명령을 **복사해서 붙여 넣고 Enter**만 누르면 된다. 이번 단계도 **모두 WSL**에서 실행한다. `kubectl`은 `ssh cp "kubectl ..."`로 부른다.
- 상자마다 **"이렇게 보이면 성공"** 출력이 있다. 다르면 11. 문제 해결에서 같은 증상을 찾는다.
- **비용**: 새로 만드는 AWS 리소스는 없다. simulator가 켜져 있는 동안 IoT Core · SQS · DynamoDB 요청 수만큼 과금된다 (5초마다 6건). 그래서 **simulator는 확인할 때만 켜고, 끝나면 바로 끈다.**

> **이 문서의 출력은 아직 실제 결과가 아니다.** YAML은 구문 · 이름 연결(selector · 볼륨 · probe 포트)을 검사했고, `create-secrets.sh`는 가짜 `ssh`로 만든 목록을, init container 두 개는 스크립트만 따로(DynamoDB 흉내 서버 · 가짜 resolv.conf) 돌려 확인했다. 실제 클러스터에서 실행한 뒤 화면 그림과 함께 바꿔 넣는다.<br />
> Pod 이름 뒤 글자(`-7c9d...`) · IP · 시각은 내 화면과 다르다. **굵은 글자**가 같으면 성공이다.<br />
> 화면 그림을 노션에 올릴 때 **계정 ID · 엔드포인트 · 이메일은 가린다** (`kubectl get secret -o yaml`은 찍지 않는다).

---

## 목차

- 0. 시작 전에
- 1. 왜 하나 (docker compose → Kubernetes)
- 2. 매니페스트 구조와 설계
- 3. verify 이미지 빌드 · push
- 4. 매니페스트를 cp로 복사 · ns · 공통 ConfigMap
- 5. Secret 3개 + ConfigMap iot-aws
- 6. 앱 3개 배포
- 7. simulator 켜고 화면 · API 확인 · 끄기
- 8. verify Job (16/16)
- 9. 확인 실습: Secret 키를 틀리게 → Init:Error
- 10. 끄고 켤 때 · 다음 단계로 넘기는 것
- 11. 문제 해결
- 12. 결과 요약

---

## 0. 시작 전에

| 항목 | 확인 (WSL) | 이렇게 나오면 됨 |
| --- | --- | --- |
| 클러스터 켜짐 | `bash infra/step3/ec2/start-cluster.sh` (꺼져 있으면) 후 `ssh cp kubectl get nodes` | 3노드 모두 **`Ready`** |
| 3.5 완료 | `ls ~/.iot-step3/certs ~/.iot-step3/keys ~/.iot-step3/aws.env ~/.iot-step3/sim.env` | 인증서 3개 + `certificate-arn.txt`, 키 파일 2개, env 2개 |
| 큐가 비어 있음 | `source ~/.iot-step3/aws.env; aws sqs get-queue-attributes --queue-url "$INGEST_QUEUE_URL" --attribute-names ApproximateNumberOfMessages --query Attributes --output text` | `0` |
| 최신 코드 | `cd ~/iot-cloud/iot-app && git pull && find deploy -type f \| sort` | 아래 7개 |
| Docker Hub 로그인 | `docker login` | `Login Succeeded` (3장에서 push) |
| step2.4 이미지 | Docker Hub에서 `goungbast251/iot-{sensor-worker,dashboard-api,web}:step2.4` | 3개 있음 |

```txt
deploy/kubectl/create-secrets.sh
deploy/raw/00-namespace.yaml
deploy/raw/10-app-config.yaml
deploy/raw/apps/dashboard-api.yaml
deploy/raw/apps/sensor-worker.yaml
deploy/raw/apps/web.yaml
deploy/raw/jobs/verify.yaml
```

> 로컬 docker compose(step2)가 켜져 있으면 끈다. 같은 Docker Hub 이미지를 쓰지만 **로컬은 moto, 이번에는 실제 AWS**라 섞이지는 않는다. 다만 `local/env.local.sh`를 읽은 터미널(`AWS_ENDPOINT_URL`이 있는 터미널)은 쓰지 않는다.

---

## 1. 왜 하나 (docker compose → Kubernetes)

step2의 `compose.yaml`이 하던 일을 Kubernetes 오브젝트로 옮긴다.

| docker compose (step2) | Kubernetes (3.6) | 바뀐 점 |
| --- | --- | --- |
| `environment:` | ConfigMap `iot-app-config` + `envFrom` | 계정 값 · 키는 따로 (2.4) |
| `env_file:` 키 | Secret `aws-<앱>` | 앱마다 다른 IAM 사용자 (3.5) |
| `depends_on: condition: service_healthy` | **init container** (DynamoDB 확인) | 테이블 · 키가 맞을 때만 앱 시작 |
| `healthcheck:` | readinessProbe · livenessProbe | 준비 안 되면 Service에서 빠짐 / 멈추면 재시작 |
| 서비스 이름 DNS (`dashboard-api`) | Service + CoreDNS | nginx는 전체 이름(FQDN) 필요 (2.3) |
| `user:` · `read_only:` · `cap_drop:` | `securityContext` | 같은 뜻 |
| `docker compose run verify` | Job (`kubectl create`) | 실행마다 새 이름 |
| moto · Mosquitto · rule_bridge | **실제 AWS** (3.5) | `AWS_ENDPOINT_URL` 없음 |

```mermaid
flowchart LR
  sim["WSL simulator<br/>iot-sensor-sim"] -- "MQTT 8883 mTLS" --> iot["IoT Core<br/>규칙"]
  iot --> sqs["SQS<br/>iot-ingest-queue"]
  subgraph k8s["클러스터 ns iot"]
    sw["sensor-worker<br/>:8081"]
    api["dashboard-api<br/>:8000"]
    web["web nginx<br/>:8080"]
    job["verify Job<br/>iot-sensor-verify"]
  end
  sqs --> sw
  sw --> ddb["DynamoDB 6"]
  sw --> sns["SNS → 이메일"]
  api --> ddb
  web -- "/api/" --> api
  job -- "MQTT 8883" --> iot
  job -- "HTTP" --> api
  pc["WSL 브라우저"] -- "ssh -L 8080 + port-forward" --> web
```

- 클러스터 안으로 들어오는 것은 **port-forward 하나**뿐이다. 밖에서 여는 입구(Gateway API)는 3.8.
- 앱 → AWS는 노드의 공인 IP로 나간다 (Calico `natOutgoing`). 노드에는 IAM 역할이 없으므로(3.0) **Secret의 키가 없으면 AWS를 못 쓴다.**

---

## 2. 매니페스트 구조와 설계

### 2.1 파일

| 파일 | 오브젝트 | 언제 넣나 |
| --- | --- | --- |
| `00-namespace.yaml` | Namespace `iot` | 맨 처음 |
| `10-app-config.yaml` | ConfigMap `iot-app-config` | ns 다음 |
| (`create-secrets.sh`) | Secret `aws-sensor-worker` · `aws-dashboard-api` · `iot-device-cert`, ConfigMap `iot-aws` | 앱 전에 |
| `apps/sensor-worker.yaml` | Deployment + Service :8081 | Secret 다음 |
| `apps/dashboard-api.yaml` | Deployment + Service :8000 | 〃 |
| `apps/web.yaml` | ConfigMap `web-nginx-template` + Deployment + Service :8080 | 〃 |
| `jobs/verify.yaml` | Job `verify-xxxxx` | 필요할 때 `kubectl create` |

### 2.2 설정이 어디서 오나

| 값 | 어디에 | Git에? | 쓰는 곳 |
| --- | --- | --- | --- |
| 리전 · 테이블 접두어 · 큐 이름 · `WORKER_HTTP_PORT=8081` | ConfigMap `iot-app-config` | O | 앱 3개 중 두 개 (`envFrom`) |
| `ALERT_TOPIC_ARN` · `SIM_MQTT_HOST` | ConfigMap **`iot-aws`** | **X** (계정 ID · 엔드포인트) | sensor-worker · verify |
| 앱별 액세스 키 | Secret `aws-sensor-worker` · `aws-dashboard-api` | X | 각 앱 (`envFrom`) |
| 장치 인증서 3개 | Secret `iot-device-cert` | X | verify (`/certs` 마운트) |

> **로드맵과 다른 점 하나.** 로드맵은 chart 밖 오브젝트를 PVC · Secret 3개로 적었지만, SNS 토픽 ARN과 IoT 엔드포인트는 **계정 ID · 계정 고유 값이 들어가므로** ConfigMap `iot-aws`로 따로 빼서 스크립트가 만든다. 3.12 chart도 이 ConfigMap은 이름만 참조한다.

- `AWS_ENDPOINT_URL`은 **어디에도 넣지 않는다.** step1 ~ 2.4와의 유일한 차이다. 넣지 않으면 boto3가 리전으로 실제 AWS 주소를 찾는다.
- `WORKER_HTTP_PORT`는 코드 기본값이 8080이다. 빼먹으면 worker는 8080에서 열리고 probe(8081)는 계속 실패 → 재시작 반복.

### 2.3 시작 전 확인 init container

| Pod | init container | 하는 일 | 실패하면 |
| --- | --- | --- | --- |
| sensor-worker | `check-dynamodb` | 자기 키로 `iot_thresholds`의 `temp` 항목 GetItem | `Init:Error` → 앱 컨테이너를 띄우지 않음 |
| dashboard-api | `check-dynamodb` | 〃 (dashboard-api 키) | 〃 |
| web | `render-nginx-conf` | Pod의 `/etc/resolv.conf` nameserver를 nginx 설정에 넣음 | 〃 |

- DynamoDB 확인은 **앱과 같은 이미지**로 한다 (boto3가 이미 있음 → 새 이미지가 필요 없다).
- readiness는 `/healthz` 그대로 두고 DynamoDB를 넣지 않는다 (11/18 결정). AWS가 잠깐 느릴 때 Pod 전체가 Service에서 빠지는 것을 막는다. 잘못된 키 · 테이블은 **시작할 때 한 번** 잡는다.
- web: step2 이미지의 `nginx.conf`는 Docker DNS(`127.0.0.11`)와 짧은 이름을 쓴다. 이미지는 바꾸지 않고(11/18 결정) init container가 만든 설정을 `/etc/nginx/conf.d`(emptyDir)에 넣어 덮는다. nginx `resolver`는 `search` 목록을 쓰지 않으므로 `dashboard-api.iot.svc.cluster.local`처럼 끝까지 적는다.

### 2.4 보안 설정 (모든 컨테이너)

| 설정 | 값 | 이유 |
| --- | --- | --- |
| `runAsNonRoot` | `true` | 이미지의 숫자 USER(10001 · 101)로만 실행. root 이미지면 거부 |
| `readOnlyRootFilesystem` | `true` + `/tmp` emptyDir | 이미지 안 파일을 못 바꿈 |
| `allowPrivilegeEscalation` | `false` | setuid로 권한 상승 금지 |
| `capabilities.drop` | `ALL` | 8080 · 8000 · 8081 모두 1024 이상 → 필요 없음 |
| `seccompProfile` | `RuntimeDefault` | containerd 기본 시스템 호출 필터 |
| verify `fsGroup` | `10001` + Secret `defaultMode: 0440` | UID 10001이 개인 키를 읽을 수 있게 (그룹 읽기만) |

> verify는 `iot-simulator:step2`(root)가 아니라 **`:step3`**을 쓴다. 2.1부터 Dockerfile에 `USER 10001`이 들어갔지만 Docker Hub의 옛 태그는 그 전 것이라 `runAsNonRoot`에 걸린다 (3장).

---

## 3. verify 이미지 빌드 · push

**이 장은 내가 직접 한다** (Docker Hub push). 앱 3개는 step2.4 이미지를 그대로 쓴다.

```bash
cd ~/iot-cloud/iot-app
docker build -f simulator/Dockerfile -t goungbast251/iot-simulator:step3 .
docker run --rm goungbast251/iot-simulator:step3 id
docker push goungbast251/iot-simulator:step3
```

**이렇게 보이면 성공**:

```txt
uid=10001(app) gid=10001(app) groups=10001(app)
...
step3: digest: sha256:................................................................ size: ....
```

- **`uid=10001`** = `runAsNonRoot`를 통과한다.
- 빌드 재료에서 `infra/` · `deploy/`는 빠진다 (`.dockerignore`, 11/18). 이 문서 때문에 이미지가 바뀌지 않는다.

---

## 4. 매니페스트를 cp로 복사 · ns · 공통 ConfigMap

`kubectl`은 cp에 있으므로 YAML을 cp의 `~/k8s/raw`로 복사한다 (3.4의 `calico.yaml`과 같은 자리).

```bash
cd ~/iot-cloud/iot-app
ssh cp 'rm -rf ~/k8s/raw && mkdir -p ~/k8s'
scp -r deploy/raw cp:k8s/
ssh cp 'find ~/k8s/raw -type f | sort'
ssh cp 'kubectl apply -f k8s/raw/00-namespace.yaml -f k8s/raw/10-app-config.yaml'
ssh cp 'kubectl get ns iot; kubectl get configmap -n iot'
```

**이렇게 보이면 성공**:

```txt
/home/rocky/k8s/raw/00-namespace.yaml
/home/rocky/k8s/raw/10-app-config.yaml
/home/rocky/k8s/raw/apps/dashboard-api.yaml
/home/rocky/k8s/raw/apps/sensor-worker.yaml
/home/rocky/k8s/raw/apps/web.yaml
/home/rocky/k8s/raw/jobs/verify.yaml
namespace/iot created
configmap/iot-app-config created
NAME     STATUS   AGE
iot      Active   2s
NAME               DATA   AGE
iot-app-config     6      2s
kube-root-ca.crt   1      2s
```

- `rm -rf ~/k8s/raw` 후 복사 = 레포에서 지운 파일이 cp에 남지 않게 한다. **`~/k8s/raw`만** 지운다 (`calico.yaml`은 그대로).
- `kube-root-ca.crt`는 Kubernetes가 모든 ns에 자동으로 넣는 것이다.

> 매니페스트를 고치면 **WSL에서 고치고 4장의 복사를 다시** 한다. cp에서 직접 고치지 않는다 (Git과 달라진다).

---

## 5. Secret 3개 + ConfigMap iot-aws

`~/.iot-step3/`의 값을 읽어 **cp로 바로 보낸다.** WSL에도 cp에도 YAML 파일이 남지 않는다.

```bash
cd ~/iot-cloud/iot-app
bash deploy/kubectl/create-secrets.sh
```

**이렇게 보이면 성공**:

```txt
secret/aws-sensor-worker serverside-applied
secret/aws-dashboard-api serverside-applied
secret/iot-device-cert serverside-applied
configmap/iot-aws serverside-applied

== 확인 (값은 보이지 않고 키 이름 · 크기만)
NAME                       TYPE     DATA   AGE
secret/aws-dashboard-api   Opaque   2      1s
secret/aws-sensor-worker   Opaque   2      1s
secret/iot-device-cert     Opaque   3      1s

NAME                DATA   AGE
configmap/iot-aws   2      1s
```

| 오브젝트 | 키 | 출처 |
| --- | --- | --- |
| `aws-sensor-worker` | `AWS_ACCESS_KEY_ID` · `AWS_SECRET_ACCESS_KEY` | `keys/aws-sensor-worker.env` |
| `aws-dashboard-api` | 〃 | `keys/aws-dashboard-api.env` |
| `iot-device-cert` | `AmazonRootCA1.pem` · `device.pem.crt` · `private.pem.key` | `certs/` |
| `iot-aws` | `ALERT_TOPIC_ARN` · `SIM_MQTT_HOST` | `aws.env`의 `ALERT_TOPIC_ARN` · `IOT_ENDPOINT` |

- `kubectl apply --server-side`로 넣는다. 보통 `apply`는 넣은 내용 전체를 `last-applied-configuration` 주석에 남기는데 **Secret 값이 주석에 평문 base64로 한 번 더 남는다.** server-side는 그 주석을 만들지 않는다.
- 여러 번 실행해도 된다 (같은 값이면 그대로). 9장 실습 뒤 **되돌릴 때도 이 스크립트**를 쓴다 (`--force-conflicts`가 `kubectl patch`로 바꾼 값을 다시 가져온다).
- Secret은 **etcd에 base64로만** 저장된다 (암호화 아님). 이 클러스터는 etcd 암호화를 켜지 않았다 → cp 디스크 · etcd 백업을 키처럼 다룬다. (EKS는 KMS로 암호화, step4)

확인 (값은 보지 않는다):

```bash
ssh cp "kubectl get secret aws-sensor-worker -n iot -o jsonpath='{.data}' | python3 -c 'import json,sys; print({k: len(v) for k,v in json.load(sys.stdin).items()})'"
ssh cp "kubectl get configmap iot-aws -n iot -o jsonpath='{.data.SIM_MQTT_HOST}{\"\n\"}'"
```

**이렇게 보이면 성공**: `{'AWS_ACCESS_KEY_ID': 28, 'AWS_SECRET_ACCESS_KEY': 56}`, **`xxxxxxxxxxxxxx-ats.iot.ap-northeast-2.amazonaws.com`**.

---

## 6. 앱 3개 배포

```bash
ssh cp 'kubectl apply -f k8s/raw/apps/'
ssh cp 'kubectl get pods -n iot -w'
```

`Running` · `1/1`이 3줄 나오면 **Ctrl+C**.

**이렇게 보이면 성공** (순서 · 시간은 다를 수 있다):

```txt
configmap/web-nginx-template created
deployment.apps/dashboard-api created
service/dashboard-api created
deployment.apps/sensor-worker created
service/sensor-worker created
deployment.apps/web created
service/web created
NAME                             READY   STATUS            RESTARTS   AGE
dashboard-api-6b8d...-.....      0/1     Init:0/1          0          1s
sensor-worker-7c9d...-.....      0/1     Init:0/1          0          1s
web-5f4c...-.....                0/1     Init:0/1          0          1s
web-5f4c...-.....                0/1     PodInitializing   0          3s
dashboard-api-6b8d...-.....      0/1     PodInitializing   0          4s
sensor-worker-7c9d...-.....      0/1     PodInitializing   0          4s
web-5f4c...-.....                1/1     Running           0          5s
dashboard-api-6b8d...-.....      1/1     Running           0          12s
sensor-worker-7c9d...-.....      1/1     Running           0          12s
```

- **`Init:0/1` → `PodInitializing` → `Running`** = init container가 성공하고 앱이 시작됐다.
- 처음에는 이미지를 내려받느라 `Init:0/1`이 30초 ~ 1분 걸릴 수 있다 (노드마다 한 번).

init container 기록과 배치를 본다:

```bash
ssh cp 'for a in sensor-worker dashboard-api; do kubectl logs -n iot deploy/$a -c check-dynamodb; done; kubectl logs -n iot deploy/web -c render-nginx-conf'
ssh cp 'kubectl get pods -n iot -o wide; kubectl get svc,endpoints -n iot'
```

**이렇게 보이면 성공**:

```txt
DynamoDB OK: iot_thresholds temp crit_high=33
DynamoDB OK: iot_thresholds temp crit_high=33
resolver 10.96.0.10
    resolver 10.96.0.10 valid=10s;
    set $api http://dashboard-api.iot.svc.cluster.local:8000;
NAME                         READY   STATUS    RESTARTS   AGE   IP             NODE
dashboard-api-...            1/1     Running   0          1m    10.244.x.x     worker1
sensor-worker-...            1/1     Running   0          1m    10.244.x.x     worker2
web-...                      1/1     Running   0          1m    10.244.x.x     worker1
NAME                    TYPE        CLUSTER-IP      PORT(S)
service/dashboard-api   ClusterIP   10.96.x.x       8000/TCP
service/sensor-worker   ClusterIP   10.96.x.x       8081/TCP
service/web             ClusterIP   10.96.x.x       8080/TCP
NAME                      ENDPOINTS
endpoints/dashboard-api   10.244.x.x:8000
endpoints/sensor-worker   10.244.x.x:8081
endpoints/web             10.244.x.x:8080
```

- **`DynamoDB OK`** 두 줄 = 각 앱의 **자기 키**로 실제 DynamoDB를 읽었다 (3.5 seed의 `temp` 임계치).
- **`resolver 10.96.0.10`** = 클러스터 DNS(kube-dns Service) 주소가 nginx 설정에 들어갔다.
- **NODE가 `worker1` · `worker2`** = cp의 taint(3.3) 때문에 앱이 cp에 오지 않는다. 어느 worker에 갈지는 다를 수 있다 (분산은 3.10).
- Endpoints에 IP가 있음 = readiness 통과 → Service가 트래픽을 보낸다.

---

## 7. simulator 켜고 화면 · API 확인 · 끄기

이제 큐를 받는 worker가 있으므로 simulator를 켜서 전 경로를 확인한다. **계속 켜 두지 않는다** — 확인이 끝나면 7.2에서 끈다 (켜 둔 만큼 요청 요금이 나가고, 8장 verify와 섞이면 안 된다).

```bash
cd ~/iot-cloud/iot-app/simulator
source ../.venv/bin/activate
set -a; source ~/.iot-step3/sim.env; set +a
nohup python -m sim --publisher mqtt --no-console > ~/.iot-step3/sim.log 2>&1 &
deactivate; cd ~/iot-cloud/iot-app
sleep 15; tail -3 ~/.iot-step3/sim.log
```

**이렇게 보이면 성공**:

```txt
... INFO sim.publishers.mqtt: MQTT 연결됨: xxxxxxxxxxxxxx-ats.iot.ap-northeast-2.amazonaws.com:8883 (TLS=True)
... INFO sim.simulator: 시작: 센서 6개, 주기 5.0초, seq 시작값 17........
```

- 터미널을 닫아도 계속 돈다 (`nohup ... &`). **잊지 말고 7.2에서 끈다** (`pkill -f 'python -m sim'`).
- 로그는 레포 밖 `~/.iot-step3/sim.log`에 쌓인다.

worker가 받고 있는지:

```bash
ssh cp 'kubectl logs -n iot deploy/sensor-worker --tail=5'
source ~/.iot-step3/aws.env
aws sqs get-queue-attributes --queue-url "$INGEST_QUEUE_URL" --attribute-names ApproximateNumberOfMessages ApproximateNumberOfMessagesNotVisible --query Attributes --output text
```

**이렇게 보이면 성공**:

```txt
Defaulted container "sensor-worker" out of: sensor-worker, check-dynamodb (init)
... INFO botocore.credentials: Found credentials in environment variables.
... INFO sensor_worker: HTTP :8081 (/healthz, /metrics)
... INFO sensor_worker: 시작: 큐 https://sqs.ap-northeast-2.amazonaws.com/<계정 ID>/iot-ingest-queue
... INFO app.thresholds: 임계치 3개 로드: humidity, power, temp
0	0
```

- worker는 **메시지마다 로그를 남기지 않는다.** 시작 줄(큐 주소)과 임계치 로드 줄만 보이면 정상이고, 받고 있는지는 **큐 숫자**(`0	0` ~ 한 자리 수, 받는 즉시 지운다)와 7.1의 센서 `online`으로 본다.
- **`Found credentials in environment variables`** = Secret `aws-sensor-worker`의 키가 `envFrom`으로 들어갔다.
- `Defaulted container ...` = Pod에 컨테이너가 둘(init 포함)이라 앱 컨테이너를 골랐다는 안내 (정상).

### 7.1 port-forward로 화면 열기

**터미널을 하나 더** 열어 둔다 (열어 둔 동안만 연결된다):

```bash
ssh -L 8080:localhost:8080 cp 'kubectl port-forward -n iot svc/web 8080:8080'
```

**이렇게 보이면 성공**: `Forwarding from 127.0.0.1:8080 -> 8080` (그대로 둔다).

- 두 단계다: WSL `localhost:8080` → (SSH 터널) → cp `localhost:8080` → (port-forward) → web Pod 8080.
- 보안 그룹에 새 포트를 열지 않는다. 밖에서 여는 입구는 3.8 Gateway.

원래 터미널에서:

```bash
curl -s localhost:8080/api/sensors | python3 -c 'import json,sys; d=json.load(sys.stdin); s=d["summary"]; print("total", s["total"], "online", s["online"], "pipeline_down", s["pipeline_down"]); [print(x["sensor_id"], x["connection"]) for x in d["sensors"]]'
curl -s -o /dev/null -w '%{http_code}\n' localhost:8080/
```

**이렇게 보이면 성공**:

```txt
total 6 online 6 pipeline_down False
humidity-r01-01 online
humidity-r02-01 online
power-r01-01 online
power-r02-01 online
temp-r01-01 online
temp-r02-01 online
200
```

- **`online 6`** · **`pipeline_down False`** = simulator → IoT Core → SQS → **worker(클러스터)** → DynamoDB → **dashboard-api(클러스터)** → **web nginx** 전 경로가 이어졌다.
- 응답 모양은 step2와 같다 (`summary` + `sensors`). 처음 1 ~ 2분은 일부가 `stale` · `offline`일 수 있다 (켜기 전 마지막 값 기준).

브라우저에서 **`http://localhost:8080`** 을 연다 (Windows 브라우저도 WSL의 localhost로 붙는다). step2와 같은 대시보드에 센서 6개가 보이면 성공.

> 화면 그림: 대시보드 · `kubectl get pods -o wide` · `curl` 결과를 찍는다.

### 7.2 확인이 끝나면 simulator 끄기

```bash
pkill -f 'python -m sim'; sleep 2; pgrep -f 'python -m sim' || echo "simulator 꺼짐"
source ~/.iot-step3/aws.env; sleep 30
aws sqs get-queue-attributes --queue-url "$INGEST_QUEUE_URL" --attribute-names ApproximateNumberOfMessages ApproximateNumberOfMessagesNotVisible --query Attributes --output text
```

**이렇게 보이면 성공**: `simulator 꺼짐`, 큐 **`0	0`** (남은 메시지를 worker가 다 처리했다).

- 이제 대시보드의 센서는 1 ~ 2분 뒤 `stale` → `offline`이 된다 (정상, 보내는 쪽이 없으므로). port-forward 터미널은 9장에서 쓰므로 열어 둔다.
- 이후 단계도 같다: **데이터가 흘러야 하는 확인을 할 때만 켜고, 끝나면 이 상자로 끈다.**

---

## 8. verify Job (16/16)

verify는 **같은 센서 6개**에 값을 보내므로 **simulator가 꺼져 있어야 한다** (7.2에서 껐다). 섞이면 실패하므로 한 번 더 확인한다.

```bash
pkill -f 'python -m sim'; sleep 2; pgrep -f 'python -m sim' || echo "simulator 꺼짐"
ssh cp 'kubectl create -f k8s/raw/jobs/verify.yaml'
```

**이렇게 보이면 성공**: `simulator 꺼짐`, **`job.batch/verify-xxxxx created`** (이름 뒤 5글자는 매번 다르다).

- `apply`가 아니라 **`create`** = `generateName`이라 실행할 때마다 새 Job이 생긴다 (끝난 Job은 하루 뒤 자동 삭제, `ttlSecondsAfterFinished`).

로그를 따라간다 (약 4분, 직전 알림이 5분 안이면 최대 5분 더):

```bash
ssh cp 'kubectl wait -n iot --for=condition=Ready pod -l app.kubernetes.io/name=verify --timeout=120s; kubectl logs -n iot -f -l app.kubernetes.io/name=verify --tail=-1'
```

**이렇게 보이면 성공**:

```txt
시나리오 검증 시작 (API http://dashboard-api:8000). 약 4분 걸립니다 (5분 안에 다시 돌리면 더 걸림). 시뮬레이터는 꺼 둔 상태여야 합니다.
센서 6개에 정상 값을 보내며 15초 준비합니다...
[PASS] TC-01 ...
       ...
...
[PASS] TC-16 ...
       ...

결과: 16개 중 16개 통과
```

```bash
ssh cp 'kubectl get jobs,pods -n iot -l app.kubernetes.io/name=verify'
```

**이렇게 보이면 성공**: Job `COMPLETIONS 1/1`, Pod **`Completed`** (실패면 `0/1` · `Error`, 종료 코드 1 실패 · 2 연결 실패).

- verify는 **MQTT(IoT Core, client ID `iot-sensor-verify`)로 넣고 HTTP(dashboard-api Service)로 확인**한다. step2와 같은 시나리오가 실제 AWS 위에서 통과했다.
- **TC-07 ~ 11은 실제 SNS 알림을 보낸다** → 메일함에 알림이 여러 통 온다 (정상). 메일 제목 · 시각을 화면 그림으로 남긴다 (이메일 주소는 가린다).

verify가 끝나도 **simulator는 켜지 않는다** (꺼 둔 채로 9장으로).

---

## 9. 확인 실습: Secret 키를 틀리게 → Init:Error

**잘못된 키가 들어가면 어디서 막히는지**, 그리고 **그동안 서비스가 끊기지 않는지** 본다. dashboard-api로 한다 (worker는 그대로 둠).

### 9.1 키를 틀리게 바꾸고 새 Pod 만들기

```bash
ssh cp "kubectl -n iot patch secret aws-dashboard-api -p '{\"stringData\":{\"AWS_SECRET_ACCESS_KEY\":\"wrong\"}}'"
ssh cp 'kubectl -n iot rollout restart deploy/dashboard-api'
sleep 40
ssh cp 'kubectl get pods -n iot -l app.kubernetes.io/name=dashboard-api'
```

**이렇게 보이면 성공**:

```txt
secret/aws-dashboard-api patched
deployment.apps/dashboard-api restarted
NAME                             READY   STATUS                  RESTARTS      AGE
dashboard-api-6b8d...-aaaaa      1/1     Running                 0             20m
dashboard-api-5d7f...-bbbbb      0/1     Init:CrashLoopBackOff   2 (15s ago)   40s
```

- 새 Pod(`bbbbb`)는 **`Init:Error` ↔ `Init:CrashLoopBackOff`** 를 오간다. 앱 컨테이너는 **시작조차 하지 않는다.**
- 옛 Pod(`aaaaa`)는 **`Running`** 그대로다. 롤링 교체는 새 Pod가 Ready가 돼야 옛 Pod를 지운다 (replicas 1에서 기본값 `maxUnavailable 25%` → 0, `maxSurge 25%` → 1). 이미 떠 있는 Pod는 **시작할 때 읽은 키**를 계속 쓴다.

왜 실패했는지:

```bash
ssh cp 'kubectl logs -n iot $(kubectl get pod -n iot -l app.kubernetes.io/name=dashboard-api --field-selector=status.phase=Pending -o name) -c check-dynamodb | grep -i exception'
ssh cp 'kubectl -n iot rollout status deploy/dashboard-api --timeout=10s'
curl -s -o /dev/null -w '%{http_code}\n' localhost:8080/api/sensors
```

**이렇게 보이면 성공**:

```txt
botocore.exceptions.ClientError: An error occurred (InvalidSignatureException) when calling the GetItem operation: The request signature we calculated does not match the signature you provided. ...
Waiting for deployment "dashboard-api" rollout to finish: 1 old replicas are pending termination...
error: timed out waiting for the condition
200
```

- init 로그는 긴 traceback이라 `grep -i exception`으로 오류 줄만 본다 (`tail`로 끝 줄을 보면 의미 없는 줄이 나올 수 있다).
- **`InvalidSignatureException`** = 키 ID는 맞고 비밀 키가 틀렸다 (키 ID까지 틀리면 `UnrecognizedClientException`).
- 롤아웃은 **끝나지 않고 멈춰 있다**. 그동안 **`200`** = 옛 Pod가 계속 응답한다 (7.1 port-forward가 열려 있어야 한다).
- init container가 없었다면: 앱이 뜨고 `/healthz`는 통과하는데 **API 호출마다 500** → 옛 Pod가 지워지고 서비스가 깨진다. 이것이 init container를 둔 이유다.

> 화면 그림: `Init:CrashLoopBackOff` Pod 목록, init 로그의 `InvalidSignatureException`, 그동안의 `200`.

### 9.2 되돌리기

```bash
bash deploy/kubectl/create-secrets.sh
ssh cp 'kubectl -n iot rollout restart deploy/dashboard-api && kubectl -n iot rollout status deploy/dashboard-api --timeout=120s'
sleep 30
ssh cp 'kubectl get pods -n iot -l app.kubernetes.io/name=dashboard-api'
ssh cp 'kubectl logs -n iot $(kubectl get pod -n iot -l app.kubernetes.io/name=dashboard-api --sort-by=.metadata.creationTimestamp -o name | tail -1) -c check-dynamodb'
```

**이렇게 보이면 성공**:

```txt
...
deployment "dashboard-api" successfully rolled out
NAME                             READY   STATUS    RESTARTS   AGE
dashboard-api-4c2a...-ccccc      1/1     Running   0          15s
DynamoDB OK: iot_thresholds temp crit_high=33
```

- `create-secrets.sh`가 `~/.iot-step3/keys/`의 원래 값으로 덮는다 (`--force-conflicts`: `kubectl patch`가 바꾼 필드를 다시 가져옴).
- 다시 `rollout restart` = 멈춰 있던 롤아웃을 새로 시작한다. 실패하던 Pod · 옛 Pod는 모두 정리되고 **새 Pod 하나**만 남는다.
- `rollout status`가 끝난 직후에는 옛 Pod가 몇 초 `Terminating`으로 남는다. 그래서 30초 기다린 뒤 본다. 이때 `kubectl logs deploy/dashboard-api`로 보면 **옛 Pod를 고를 수 있어**(`Found 2 pods, using pod/...`) **가장 최근 Pod**를 이름으로 골라 init 로그를 본다.
- **Pod 1개 `Running`, `DynamoDB OK`** 이면 끝. `curl -s -o /dev/null -w '%{http_code}\n' localhost:8080/api/sensors` 가 `200`이면 API도 정상 (simulator가 꺼져 있어 센서는 `offline`, 정상).

---

## 10. 끄고 켤 때 · 다음 단계로 넘기는 것

**단계를 마칠 때 (요금 멈추기)**: 3.5부터는 단계가 끝날 때마다 이 한 줄을 실행한다.

```bash
cd ~/iot-cloud/iot-app
bash infra/step3/stop-step.sh
```

**이렇게 보이면 성공** (끝 부분):

```txt
== 4/4 남은 요금 점검 (리전 ap-northeast-2)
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
다음 단계 시작: bash infra/step3/ec2/start-cluster.sh
```

| 스크립트가 하는 일 | 이유 |
| --- | --- |
| 1 WSL simulator · port-forward 끄기 | simulator가 돌면 IoT Core 연결 · 메시지 · SQS · DynamoDB 요청이 계속 과금된다 |
| 2 verify Job이 돌고 있으면 멈춤 | 중간에 끄면 결과가 남지 않는다 (끝난 뒤 다시 실행) |
| 3 EC2 정지 (`stop-cluster.sh`, worker → cp) | **가장 큰 요금** (t3.medium 3대 · 공인 IPv4 3개는 켜져 있는 시간만큼) |
| 4 남은 요금 점검 | 인스턴스 모두 `stopped`, Elastic IP · NAT · LB 0개, 큐에 쌓이는 메시지 없음 |

- **지우지는 않는다.** SQS · SNS · DynamoDB(온디맨드) · IoT Core · Logs는 **쓴 만큼만** 과금되므로 보내는 쪽만 끄면 0에 가깝고, 다음 단계에서 그대로 이어 쓴다. 정지한 동안 남는 요금은 **EBS 90GB 저장**뿐이다. 모두 지우는 것은 3.14.
- 다음 단계를 시작할 때는 `bash infra/step3/ec2/start-cluster.sh` (노드 Ready 확인 후 진행). simulator는 켜지 않는다.

**켤 때**: `start-cluster.sh` → `ssh cp kubectl get pods -n iot` 에서 3개 `Running` 확인. simulator는 **확인할 일이 있을 때만** 7장 첫 상자로 켜고, 끝나면 7.2로 끈다.

- Deployment · Service · Secret · ConfigMap은 etcd에 있으므로 **노드를 껐다 켜도 그대로** 돌아온다. 다시 `apply`하지 않는다. Pod는 새로 만들어지며 init container를 다시 지난다.
- 켠 직후 노드가 `Ready`가 되기 전에는 Pod가 `Pending` · `Unknown`일 수 있다. 1 ~ 2분 기다린다.

3.7 이후로 넘기는 것:

| 다음에서 | 이번 것 |
| --- | --- |
| 3.7 스토리지 | `jobs/verify.yaml`에 PVC `verify-results` 마운트 · 결과 파일 저장 추가 |
| 3.8 Gateway | Service `web:8080` · `dashboard-api:8000` (port-forward 대신) |
| 3.9 롤링 | Deployment의 `strategy` · probe 간격 · preStop (지금은 기본값) |
| 3.10 리소스 | `resources` (지금은 없음 → QoS `BestEffort`), replicas 2 |
| 3.11 SA | 지금은 ns의 `default` SA + 토큰 자동 마운트 |
| 3.12 chart | `deploy/raw/apps/` 를 지우고 chart로. Secret 3개 · `iot-aws`는 **chart 밖에 그대로** |

---

## 11. 문제 해결

| 증상 | 원인 | 해결 |
| --- | --- | --- |
| `ErrImagePull` · `ImagePullBackOff` | 태그 오타 · push 안 함 (verify `:step3`) | `kubectl describe pod`의 Events. Docker Hub에 태그가 있는지 확인, 3장 push |
| `CreateContainerConfigError` | Secret · ConfigMap이 없음 (`secret "aws-sensor-worker" not found`) | 5장 `create-secrets.sh`를 먼저. 이후 Pod는 저절로 다시 시도 |
| `Error: container has runAsNonRoot and image will run as root` | root 이미지 (`iot-simulator:step2` 등) | `:step3` 사용 (3장 `id`가 10001인지) |
| `Init:Error`, `ResourceNotFoundException` | 테이블이 없음 · 리전 다름 | 3.5 5.2 테이블 확인, ConfigMap `AWS_REGION` |
| `Init:Error`, `AssertionError: ... temp 항목이 없다` | 임계치 seed 안 됨 | `python infra/step3/aws/seed-thresholds.py` (3.5) |
| `Init:Error`, `UnrecognizedClientException` · `InvalidSignatureException` | 키가 틀림 · 지운 키 | `~/.iot-step3/keys/` 확인 후 `create-secrets.sh` + `rollout restart` (9.2) |
| `Init:Error`, `AccessDeniedException` | IAM 정책 범위 밖 | 3.5 8장. 테이블 접두어 `TABLE_PREFIX=iot_` |
| `Init:Error`, `Could not connect to the endpoint URL` · 시간 초과 | Pod에서 밖으로 못 나감 | `kubectl run -n iot t --rm -it --image=busybox --restart=Never -- nslookup dynamodb.ap-northeast-2.amazonaws.com`. 실패면 3.4 DNS · `natOutgoing` 확인 |
| sensor-worker `Running`인데 `0/1`, RESTARTS 늘어남 | probe 포트 8081인데 앱은 8080 | ConfigMap `WORKER_HTTP_PORT: "8081"` 확인 → `rollout restart` |
| web `CrashLoopBackOff`, `read-only file system` | nginx가 `/tmp` 밖에 쓰려 함 | `kubectl logs deploy/web`에서 경로 확인. 임시로 web만 `readOnlyRootFilesystem: false`로 띄워 원인을 기록하고, 그 경로에 emptyDir 추가 |
| `/api/...` 가 `502` · `504` | nginx가 dashboard-api를 못 찾음 | `kubectl logs deploy/web -c render-nginx-conf`의 resolver, `kubectl get endpoints dashboard-api`에 IP가 있는지 |
| `/api/...` 가 `500` | dashboard-api 안 오류 | `kubectl logs deploy/dashboard-api` |
| 센서 0개 · `offline` | simulator 꺼짐 · worker가 못 받음 | `tail ~/.iot-step3/sim.log`, worker 로그, 큐 숫자가 늘기만 하면 worker 문제 |
| 큐가 줄지 않고 DLQ가 늘어남 | worker가 받은 뒤 처리 실패 (3번 → DLQ) | worker 로그의 오류 (SNS `AuthorizationError`면 `ALERT_TOPIC_ARN` · IAM) |
| verify `MQTT 연결 실패` | 인증서 · 엔드포인트 · client ID | `kubectl get configmap iot-aws -o jsonpath='{.data.SIM_MQTT_HOST}'`, 3.5 5.3 인증서 `ACTIVE` |
| verify `PermissionError: ... private.pem.key` | 키 파일을 못 읽음 | Job에 `fsGroup: 10001` · `defaultMode: 0440` 그대로인지 |
| verify가 TC 몇 개만 실패 | simulator가 켜져 있음 | `pgrep -f 'python -m sim'` 이 비어야 한다. 끄고 다시 `create` |
| port-forward `bind: address already in use` | WSL · cp의 8080을 다른 것이 씀 | `ssh -L 18080:localhost:18080 cp 'kubectl port-forward -n iot svc/web 18080:8080'` 후 `localhost:18080` |
| `rollout status`가 끝나지 않음 | 새 Pod가 Ready가 안 됨 | 9장과 같은 상황. `kubectl get pods`, init 로그 |

---

## 12. 결과 요약

### 완료 기준

| 확인 | 기준 | 어디서 |
| --- | --- | --- |
| verify 이미지 | `iot-simulator:step3` push, `uid=10001` | 3장 |
| 설정 | ns `iot`, ConfigMap `iot-app-config` · `iot-aws`, Secret 3개 (Git에 값 없음) | 4 · 5장 |
| 배포 | 앱 3개 `Running` `1/1`, init 로그 `DynamoDB OK` ×2 · `resolver`, Endpoints 3개 | 6장 |
| **데이터 경로** | **WSL simulator → IoT Core → SQS → worker → DynamoDB → api → web, 센서 6개 `online`** | 7장 |
| **verify** | **`결과: 16개 중 16개 통과`, 알림 이메일 수신** | 8장 |
| 확인 실습 | 틀린 키 → 새 Pod `Init:Error`, 옛 Pod로 `200` 유지, 되돌린 뒤 `Running` | 9장 |
| 정리 | `stop-step.sh` 끝에 **`시간당 요금 없음`** (simulator 꺼짐, EC2 3대 `stopped`) | 10장 |

### 상태 (시작 → 끝)

| 항목 | 시작 (3.5 끝) | 끝 (3.6) |
| --- | --- | --- |
| 클러스터 오브젝트 | kube-system · calico만 | + ns `iot`: Deployment 3 · Service 3 · ConfigMap 3 · Secret 3 (+ 끝난 verify Job) |
| 앱 | 로컬 docker compose (moto) | **클러스터에서 실제 AWS 사용** |
| simulator | 30초 시험만 | **확인할 때만 켜고 끝나면 끔** (클러스터를 끄기 전에도 꺼져 있는지 확인) |
| 이미지 | `iot-*:step2.4` | + `iot-simulator:step3` |
| 밖에서 접속 | 없음 | port-forward (SSH 터널)만 |

### 실제 실행 결과 (실행 후 채움)

| 항목 | 결과 |
| --- | --- |
| 실행 날짜 | |
| 첫 배포 → 3개 Running 까지 걸린 시간 | |
| Pod 배치 (노드) | |
| verify 결과 · 걸린 시간 · 받은 알림 메일 수 | |
| 9장 init 오류 메시지 · 그동안 `curl` 응답 | |

다음 단계: **3.7 스토리지** (local-path, PVC `verify-results`, verify 결과 파일 저장).
