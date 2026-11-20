# step3.8 따라 하기: Gateway API로 외부 노출 (Envoy Gateway · NodePort 30080)

3.6 · 3.7은 화면을 **port-forward(SSH 터널)** 로만 열었다. 터미널을 하나 열어 두는 동안만 되고, 나 혼자만 쓸 수 있다. 이번 단계는 **Gateway API**로 클러스터에 정식 입구를 만든다. 컨트롤러는 **Envoy Gateway v1.10.0**(Helm 설치), 입구는 **NodePort 30080**이다.

| 이번에 하는 것 | 결과 |
| --- | --- |
| cp에 Helm v4 설치 | `helm version` → `v4.3.1` |
| Envoy Gateway v1.10.0 Helm 설치 | 컨트롤러 `envoy-gateway` `Running`, Gateway API CRD v1.6.1 |
| GatewayClass · EnvoyProxy · Gateway | Envoy Pod `envoy-iot-gw` + Service **NodePort 30080**, Gateway **`PROGRAMMED True`** |
| HTTPRoute | `/api` → dashboard-api:8000, `/` → web:8080 |
| **WSL에서 `http://<노드 공인 IP>:30080`** | **화면 · API가 port-forward 없이 열림** |
| 확인 실습: externalTrafficPolicy Local | Envoy Pod가 없는 노드로는 안 들어옴 → 되돌림 |

- 회색 상자 안의 명령을 **복사해서 붙여 넣고 Enter**만 누르면 된다. **모두 WSL**에서 실행한다.
- 상자마다 **"이렇게 보이면 성공"** 출력이 있다. 다르면 11. 문제 해결에서 같은 증상을 찾는다.
- 새 AWS 리소스는 없다 (Load Balancer를 만들지 않는다). 끝나면 **10장 `stop-step.sh`** 로 요금을 멈춘다.

> **이 문서의 출력은 아직 실제 결과가 아니다.** YAML 4개는 Envoy Gateway v1.10.0 소스의 CRD 스키마(Gateway API v1.6.1 포함)로 검사했고, NodePort 기본 동작(`externalTrafficPolicy` 기본값 `Local`, 포트 80 → 컨테이너 10080)은 같은 소스에서 확인했다. 실제 클러스터에서 실행한 뒤 화면 그림과 함께 바꿔 넣는다.<br />
> 노드 공인 IP · Pod 이름 뒤 글자 · 시각은 내 화면과 다르다. **굵은 글자**가 같으면 성공이다.<br />
> 화면 그림을 노션에 올릴 때 **노드 공인 IP · 계정 ID는 가린다** (공인 IP는 기동할 때마다 바뀌지만 그동안은 보안 그룹이 내 IP만 허용한다).

---

## 목차

- 0. 시작 전에
- 1. 왜 하나 (port-forward → Gateway)
- 2. 설계: 버전 · 파일 · 경로
- 3. cp에 Helm 설치
- 4. Envoy Gateway 설치
- 5. GatewayClass · EnvoyProxy · Gateway
- 6. HTTPRoute
- 7. 밖에서 접속
- 8. 확인 실습: externalTrafficPolicy Local
- 9. 결과를 보는 다른 방법 · 다음 단계로 넘기는 것
- 10. 단계를 마칠 때: 요금 멈추기
- 11. 문제 해결
- 12. 결과 요약

---

## 0. 시작 전에

| 항목 | 확인 (WSL) | 이렇게 나오면 됨 |
| --- | --- | --- |
| 클러스터 켜기 | `cd ~/iot-cloud/iot-app && bash infra/step3/ec2/start-cluster.sh` | 노드 표가 나오고 보안 그룹이 지금 내 IP로 바뀜 |
| 노드 | `ssh cp kubectl get nodes` | 3대 **`Ready`** |
| 앱 | `ssh cp kubectl get pods -n iot` | 앱 3개 **`Running`** `1/1` (끝난 verify Pod는 있어도 됨) |
| 최신 코드 | `git pull && ls deploy/raw/gateway` | `gateway.yaml  httproute.yaml` |
| simulator 꺼짐 | `pgrep -f 'python -m sim' >/dev/null && echo 켜짐 \|\| echo 꺼짐` | **`꺼짐`** (7장에서 잠깐만 켠다) |
| 보안 그룹 | `aws ec2 describe-security-groups --filters Name=group-name,Values=iot-step3-sg-node --query 'SecurityGroups[0].IpPermissions[?FromPort==\`30000\`].[FromPort,ToPort,IpRanges[0].CidrIp]' --output text` | `30000  32767  <내 IP>/32` (3.0에서 연 NodePort 범위) |

> 시작할 때마다 `start-cluster.sh`를 쓴다. 공인 IP가 바뀌고, 보안 그룹의 허용 IP도 지금 내 IP로 다시 맞춘다.

---

## 1. 왜 하나 (port-forward → Gateway)

| | port-forward (3.6 · 3.7) | Gateway (3.8) |
| --- | --- | --- |
| 경로 | WSL → SSH 터널 → cp의 kubectl → Pod 하나 | WSL → **노드 공인 IP:30080** → Envoy → Service → Pod |
| 유지 | 터미널을 열어 둔 동안만 | 클러스터가 켜져 있는 동안 항상 |
| 대상 | Pod 하나에 고정 (그 Pod가 바뀌면 끊김) | Service로 → 여러 Pod에 나눔 (3.9 · 3.10에서 중요) |
| 경로 나누기 | 없음 (web nginx가 `/api`를 넘김) | **HTTPRoute**가 `/api` · `/`를 나눔 |

```mermaid
flowchart LR
  pc["WSL 브라우저 · curl<br/>(내 IP만 허용)"] -- "노드 공인 IP:30080" --> svc["Service envoy-iot-gw<br/>NodePort 30080 → 10080"]
  subgraph k8s["클러스터"]
    svc --> envoy["Envoy Pod<br/>envoy-iot-gw"]
    envoy -- "/api/*" --> api["Service dashboard-api:8000"]
    envoy -- "/ (나머지)" --> web["Service web:8080"]
    ctrl["envoy-gateway<br/>(컨트롤러)"] -. "Gateway · HTTPRoute를 읽어<br/>Envoy 설정을 내려보냄" .-> envoy
  end
```

| Gateway API 오브젝트 | 누가 만드나 | 뜻 |
| --- | --- | --- |
| **GatewayClass** `eg` | 클러스터 관리자 | "이 종류의 입구는 Envoy Gateway 컨트롤러가 처리한다" |
| **Gateway** `iot-gw` | 클러스터 관리자 | 입구 하나: HTTP 80 리스너. 만들면 컨트롤러가 **Envoy Deployment · Service를 새로 만든다** |
| **EnvoyProxy** `iot-proxy` (Envoy Gateway 전용) | 클러스터 관리자 | 그 Envoy Pod · Service의 모양 (NodePort 번호, 이름, replicas) |
| **HTTPRoute** `iot` | 앱 담당 | 어떤 경로를 어느 Service로 보낼지 |

> Ingress와의 차이: 입구(Gateway)와 경로(HTTPRoute)가 **다른 오브젝트**라 관리자와 앱 담당이 나눠 맡을 수 있다. 경로 나누기 · 가중치 · 헤더 조건이 표준 필드다 (Ingress는 컨트롤러마다 주석으로).

---

## 2. 설계: 버전 · 파일 · 경로

### 2.1 버전 (11/20 확인)

| 구성 | 버전 | 비고 |
| --- | --- | --- |
| Envoy Gateway | **v1.10.0** (2026-11-05) | 지원 종료 2027-05-05. Kubernetes 1.36 지원 (로드맵 11/18 결정) |
| Gateway API CRD | **v1.6.1** (Envoy Gateway 차트에 들어 있음) | 기본 설치는 **experimental 채널** CRD |
| Helm | **v4.3.1** | 3.13 예정이던 cp Helm 설치를 이번 단계로 당긴다 (Envoy Gateway를 Helm으로 깔기 때문) |

### 2.2 파일

| 파일 | 오브젝트 | 어떻게 넣나 |
| --- | --- | --- |
| (Helm) `oci://docker.io/envoyproxy/gateway-helm` | ns `envoy-gateway-system`, 컨트롤러 Deployment, CRD | `helm install eg ... --version v1.10.0` (4장) |
| `deploy/raw/gateway/gateway.yaml` | GatewayClass `eg` · EnvoyProxy `iot-proxy` · Gateway `iot-gw` | `kubectl apply` (5장) |
| `deploy/raw/gateway/httproute.yaml` | HTTPRoute `iot` | `kubectl apply` (6장) |

### 2.3 EnvoyProxy 설정

| 설정 | 값 | 이유 |
| --- | --- | --- |
| `envoyService.type` | **`NodePort`** | step3는 AWS Load Balancer를 쓰지 않는다 (MetalLB도 AWS에선 안 됨). step4 EKS에서 NLB/ALB |
| `envoyService.patch` | 포트 80에 **`nodePort: 30080`** | 그냥 두면 30000-32767 중 아무 번호. 고정해야 주소가 안 바뀐다 (3.9 `probe-loop.sh`도 이 번호) |
| `envoyService.externalTrafficPolicy` | **`Cluster`** | 기본값 `Local`은 **Envoy Pod가 있는 노드**로 들어온 요청만 받는다. `Cluster`는 아무 노드 IP:30080이나 된다 (8장에서 비교) |
| `envoyService.name` · `envoyDeployment.name` | **`envoy-iot-gw`** | 기본은 해시가 붙은 긴 이름. 고정해서 명령에 그대로 쓴다 |
| `envoyDeployment.replicas` | `1` | 3.10에서 2 |

- Envoy는 비루트로 실행되므로 1024 미만 포트를 못 연다. 그래서 리스너 **80**은 컨테이너 안에서 **10080**(+10000)으로 열린다 → Service `80:30080/TCP`, targetPort `10080`.
- Envoy Pod · Service는 Gateway가 있는 ns `iot`가 아니라 **`envoy-gateway-system`** 에 생긴다 (Envoy Gateway 기본 동작).

### 2.4 경로 (HTTPRoute)

| 요청 | 가는 곳 | 비고 |
| --- | --- | --- |
| `/api/...` | Service **`dashboard-api:8000`** | 더 긴 접두어가 먼저 맞는다 (적는 순서 상관없음) |
| `/` 나머지 | Service **`web:8080`** | 화면 파일. 화면이 부르는 `/api/...`도 Envoy가 바로 dashboard-api로 보낸다 |
| `/healthz` · `/metrics` | **web** (dashboard-api로 안 감) | 내부용 주소가 밖으로 나가지 않는다 (8장 끝) |

---

## 3. cp에 Helm 설치

cp에 `helm`이 없다. 공식 배포 파일을 받아 **체크섬을 확인한 뒤** 설치한다.

```bash
ssh cp 'set -e; V=v4.3.1; cd /tmp
  curl -fsSLO https://get.helm.sh/helm-$V-linux-amd64.tar.gz
  curl -fsSLO https://get.helm.sh/helm-$V-linux-amd64.tar.gz.sha256sum
  sha256sum -c helm-$V-linux-amd64.tar.gz.sha256sum
  tar xzf helm-$V-linux-amd64.tar.gz linux-amd64/helm
  sudo install -m 0755 linux-amd64/helm /usr/local/bin/helm
  rm -rf linux-amd64 helm-$V-linux-amd64.tar.gz*
  helm version --short'
```

**이렇게 보이면 성공**:

```txt
helm-v4.3.1-linux-amd64.tar.gz: OK
v4.3.1+g........
```

- **`: OK`** = 내려받은 파일이 공식 체크섬과 같다. `FAILED`면 설치하지 않고 멈춘다 (`set -e`).
- Helm은 cp의 `~/.kube/config`(3.2)로 클러스터에 붙는다. 3.12 · 3.13도 이 Helm을 쓴다.

---

## 4. Envoy Gateway 설치

```bash
ssh cp 'helm install eg oci://docker.io/envoyproxy/gateway-helm --version v1.10.0 -n envoy-gateway-system --create-namespace'
ssh cp 'kubectl wait --timeout=5m -n envoy-gateway-system deployment/envoy-gateway --for=condition=Available'
ssh cp 'helm list -n envoy-gateway-system; kubectl get pods -n envoy-gateway-system -o wide'
ssh cp 'kubectl get crd -o name | grep -c "gateway.networking.k8s.io$"; kubectl get crd gateways.gateway.networking.k8s.io -o jsonpath="{.metadata.annotations.gateway\.networking\.k8s\.io/bundle-version} {.metadata.annotations.gateway\.networking\.k8s\.io/channel}{\"\n\"}"'
```

**이렇게 보이면 성공**:

```txt
Pulled: docker.io/envoyproxy/gateway-helm:v1.10.0
Digest: sha256:................................................................
NAME: eg
...
NAMESPACE: envoy-gateway-system
STATUS: deployed
REVISION: 1
...
deployment.apps/envoy-gateway condition met
NAME   NAMESPACE              REVISION   UPDATED   STATUS     CHART                 APP VERSION
eg     envoy-gateway-system   1          ...       deployed   gateway-helm-v1.10.0  v1.10.0
NAME                              READY   STATUS      RESTARTS   AGE   IP            NODE
eg-gateway-helm-certgen-xxxxx     0/1     Completed   0          14s   10.244.x.x    worker2
envoy-gateway-xxxxxxxxx-xxxxx     1/1     Running     0          3s    10.244.x.x    worker2
10
v1.6.1 experimental
```

| 보이는 것 | 뜻 |
| --- | --- |
| **`STATUS: deployed`**, `gateway-helm-v1.10.0` | Helm release `eg`. 이후 버전 올리기 · 지우기는 `helm upgrade` · `helm uninstall`로 |
| `eg-gateway-helm-certgen-...` **`Completed`** | 설치 때 한 번 도는 Job. 컨트롤러 ↔ Envoy 사이 TLS 인증서를 만들고 끝난다 |
| **`envoy-gateway` `1/1 Running`** | 컨트롤러만 떴다. 아직 Envoy(데이터 경로) Pod는 없다 (Gateway를 만들 때 생긴다) |
| CRD **10개**, **`v1.6.1 experimental`** | 차트가 Gateway API CRD를 함께 깔았다 (Gateway · HTTPRoute · GRPCRoute · TCPRoute ...). 실험용 `x-k8s.io` 3개와 Envoy Gateway 전용 `gateway.envoyproxy.io`는 따로 센다 |

> 차트는 `docker.io`에서 받는다 (Docker Hub). 내려받기 제한(`toomanyrequests`)에 걸리면 잠시 뒤 다시.

---

## 5. GatewayClass · EnvoyProxy · Gateway

매니페스트를 cp로 다시 복사한다 (3.6 4장과 같은 방법, `gateway/` 폴더가 새로 들어간다):

```bash
cd ~/iot-cloud/iot-app
ssh cp 'rm -rf ~/k8s/raw' && scp -r deploy/raw cp:k8s/
ssh cp 'kubectl apply -f k8s/raw/gateway/gateway.yaml'
ssh cp 'kubectl wait -n iot gateway/iot-gw --for=condition=Programmed --timeout=120s'
ssh cp 'kubectl get gatewayclass; kubectl get gateway -n iot; kubectl get deploy,pods,svc -n envoy-gateway-system -o wide'
```

**이렇게 보이면 성공**:

```txt
gatewayclass.gateway.networking.k8s.io/eg created
envoyproxy.gateway.envoyproxy.io/iot-proxy created
gateway.gateway.networking.k8s.io/iot-gw created
gateway.gateway.networking.k8s.io/iot-gw condition met
NAME   CONTROLLER                                      ACCEPTED   AGE
eg     gateway.envoyproxy.io/gatewayclass-controller   True       20s
NAME     CLASS   ADDRESS                                  PROGRAMMED   AGE
iot-gw   eg      192.168.56.10   True         20s
NAME                            READY   UP-TO-DATE   AVAILABLE
deployment.apps/envoy-gateway   1/1     1            1
deployment.apps/envoy-iot-gw    1/1     1            1
NAME                                  READY   STATUS    RESTARTS   AGE   IP           NODE
pod/envoy-gateway-xxxxxxxxxx-xxxxx    1/1     Running   0          3m    10.244.x.x   worker1
pod/envoy-iot-gw-xxxxxxxxxx-xxxxx     2/2     Running   0          20s   10.244.x.x   worker2
NAME                       TYPE        CLUSTER-IP     EXTERNAL-IP   PORT(S)                 AGE
service/envoy-gateway      ClusterIP   10.x.x.x       <none>        18000/TCP,...           3m
service/envoy-iot-gw       NodePort    10.x.x.x       <none>        80:30080/TCP            20s
```

| 보이는 것 | 뜻 |
| --- | --- |
| GatewayClass **`ACCEPTED True`** | Envoy Gateway 컨트롤러가 `eg`를 맡았다 |
| Gateway **`PROGRAMMED True`** | Envoy가 리스너 설정을 받았다. ADDRESS는 노드 사설 IP (NodePort라서. 실제로는 `192.168.56.10` 하나) |
| **`deployment.apps/envoy-iot-gw`**, Pod **`2/2`** | Gateway 하나에 Envoy Deployment 하나. 컨테이너 2개 = `envoy` + `shutdown-manager`(종료 때 연결을 정리) |
| **`80:30080/TCP`** | EnvoyProxy patch대로 NodePort가 **30080**으로 고정됐다 |

Service가 설정대로인지:

```bash
ssh cp 'kubectl get svc -n envoy-gateway-system envoy-iot-gw -o jsonpath="{.spec.externalTrafficPolicy} {.spec.ports[0].port}->{.spec.ports[0].targetPort} nodePort={.spec.ports[0].nodePort}{\"\n\"}"'
```

**이렇게 보이면 성공**: **`Cluster 80->10080 nodePort=30080`**

> 아직 경로가 없어서 `curl <노드 IP>:30080`은 페이지를 주지 못한다 (Envoy는 받았지만 보낼 곳이 없음, 보통 `404`). 6장에서 경로를 붙인다.

---

## 6. HTTPRoute

```bash
ssh cp 'kubectl apply -f k8s/raw/gateway/httproute.yaml'
sleep 5
ssh cp 'kubectl get httproute -n iot'
ssh cp 'kubectl get httproute -n iot iot -o jsonpath="{range .status.parents[0].conditions[*]}{.type}={.status} {end}{\"\n\"}"'
```

**이렇게 보이면 성공**:

```txt
httproute.gateway.networking.k8s.io/iot created
NAME   HOSTNAMES   AGE
iot                5s
Accepted=True ResolvedRefs=True
```

- **`Accepted=True`** = Gateway `iot-gw`의 `http` 리스너가 이 경로를 받아들였다 (`allowedRoutes: Same` → 같은 ns `iot`).
- **`ResolvedRefs=True`** = 뒤에 적은 Service `dashboard-api:8000` · `web:8080`이 실제로 있다. 이름 · 포트가 틀리면 `False`(`BackendNotFound`).
- `HOSTNAMES`가 비어 있음 = 호스트 이름과 상관없이 받는다 (도메인이 없으므로 IP로 접속).

---

## 7. 밖에서 접속

WSL에서 노드 공인 IP를 `ssh_config`에서 읽는다 (`start-cluster.sh`가 기동할 때마다 다시 쓴다):

```bash
for n in cp worker1 worker2; do printf '%-8s %s\n' $n "$(ssh -G $n | awk '/^hostname /{print $2}')"; done
GW="http://$(ssh -G worker1 | awk '/^hostname /{print $2}'):30080"; echo "$GW"
curl -s -o /dev/null -w '/          %{http_code} %{content_type}\n' "$GW/"
curl -s -o /dev/null -w '/api/...   %{http_code} %{content_type}\n' "$GW/api/thresholds"
curl -s "$GW/api/sensors" | python3 -c 'import json,sys; s=json.load(sys.stdin)["summary"]; print("total", s["total"], "online", s["online"], "offline", s["offline"])'
```

**이렇게 보이면 성공**:

```txt
cp       3.x.x.x
worker1  13.x.x.x
worker2  43.x.x.x
http://13.x.x.x:30080
/          200 text/html
/api/...   200 application/json
total 6 online 0 offline 6
```

- **`/` → `text/html`** (web), **`/api/...` → `application/json`** (dashboard-api) = HTTPRoute가 경로를 나눴다.
- **port-forward 없이** 노드 공인 IP로 들어왔다. 보안 그룹은 30000-32767을 **내 IP에만** 열었으므로 다른 사람은 못 들어온다.
- simulator가 꺼져 있어 센서는 `offline 6`이 정상이다.

**아무 노드로나 들어오는지** (externalTrafficPolicy `Cluster`):

```bash
for n in cp worker1 worker2; do ip=$(ssh -G $n | awk '/^hostname /{print $2}'); printf '%-8s ' $n; curl -s -o /dev/null -m 5 -w '%{http_code}\n' "http://$ip:30080/api/thresholds"; done
```

**이렇게 보이면 성공**: 세 줄 모두 **`200`** (Envoy Pod가 없는 노드 · cp로 들어와도 kube-proxy가 Envoy Pod로 넘긴다).

### 7.1 simulator를 잠깐 켜고 화면 보기

```bash
cd ~/iot-cloud/iot-app/simulator && source ../.venv/bin/activate && set -a && source ~/.iot-step3/sim.env && set +a
nohup python -m sim --publisher mqtt --no-console > ~/.iot-step3/sim.log 2>&1 &
deactivate; cd ~/iot-cloud/iot-app
sleep 30; curl -s "$GW/api/sensors" | python3 -c 'import json,sys; s=json.load(sys.stdin)["summary"]; print("total", s["total"], "online", s["online"])'
echo "$GW"
```

**이렇게 보이면 성공**: **`total 6 online 6`**. 출력된 주소(`http://<worker1 공인 IP>:30080`)를 **Windows 브라우저**에 붙여 넣으면 대시보드에 "센서 6개 모두 정상입니다".

> 화면 그림: 브라우저 주소창(IP는 가린다)과 대시보드.

확인이 끝나면 **바로 끈다** (3.6 7.2와 같다):

```bash
pkill -f 'python -m sim'; sleep 2; pgrep -f 'python -m sim' || echo "simulator 꺼짐"
```

---

## 8. 확인 실습: externalTrafficPolicy Local

기본값 `Local`이었다면 어떻게 되는지 본다. EnvoyProxy의 한 줄만 바꾸면 Envoy Gateway가 Service를 다시 맞춘다.

```bash
ssh cp "kubectl patch envoyproxy -n iot iot-proxy --type merge -p '{\"spec\":{\"provider\":{\"kubernetes\":{\"envoyService\":{\"externalTrafficPolicy\":\"Local\"}}}}}'"
sleep 10
ssh cp 'kubectl get svc -n envoy-gateway-system envoy-iot-gw -o jsonpath="{.spec.externalTrafficPolicy}{\"\n\"}"; kubectl get pods -n envoy-gateway-system -l app.kubernetes.io/name=envoy -o wide'
for n in cp worker1 worker2; do ip=$(ssh -G $n | awk '/^hostname /{print $2}'); printf '%-8s ' $n; curl -s -o /dev/null -m 5 -w '%{http_code}\n' "http://$ip:30080/api/thresholds"; done
```

**이렇게 보이면 성공** (Envoy Pod가 worker2에 있다면):

```txt
envoyproxy.gateway.envoyproxy.io/iot-proxy patched
Local
NAME                            READY   STATUS    RESTARTS   AGE   IP           NODE
envoy-iot-gw-xxxxxxxxxx-xxxxx   2/2     Running   0          10m   10.244.x.x   worker2
cp       000
worker1  000
worker2  200
```

| | `Local` | `Cluster` (우리 설정) |
| --- | --- | --- |
| Envoy Pod가 **있는** 노드로 들어온 요청 | 받음 | 받음 |
| Envoy Pod가 **없는** 노드로 들어온 요청 | **버림** (`000` = 5초 안에 응답 없음) | 다른 노드의 Envoy로 넘김 (한 번 더 건넘) |
| Envoy가 보는 요청 보낸 IP | **내 공인 IP 그대로** | 넘겨준 노드의 IP로 바뀜 (SNAT) |

- 클라우드 Load Balancer는 Pod가 있는 노드만 골라 보내므로 `Local`이 기본값이다 (불필요한 한 번 더 건넘을 없애고 원래 IP를 지킨다). NodePort에 직접 붙는 이번 구성은 **어느 노드 IP로 접속할지 모르므로 `Cluster`** 를 골랐다.
- 3.9 · 3.10에서 Envoy Pod가 다른 노드로 옮겨 가도 주소(`<아무 노드>:30080`)가 그대로인 것도 `Cluster` 덕분이다.

되돌린다 (Git의 파일을 다시 적용):

```bash
ssh cp 'kubectl apply -f k8s/raw/gateway/gateway.yaml'
sleep 10
ssh cp 'kubectl get svc -n envoy-gateway-system envoy-iot-gw -o jsonpath="{.spec.externalTrafficPolicy}{\"\n\"}"'
for n in cp worker1 worker2; do ip=$(ssh -G $n | awk '/^hostname /{print $2}'); printf '%-8s ' $n; curl -s -o /dev/null -m 5 -w '%{http_code}\n' "http://$ip:30080/api/thresholds"; done
```

**이렇게 보이면 성공**:

```txt
gatewayclass.gateway.networking.k8s.io/eg unchanged
envoyproxy.gateway.envoyproxy.io/iot-proxy configured
gateway.gateway.networking.k8s.io/iot-gw unchanged
Cluster
cp       200
worker1  200
worker2  200
```

- **`iot-proxy configured`** = 8장 patch로 바뀐 EnvoyProxy만 Git 값으로 돌아왔다. 세 줄 모두 **`200`**.

내부용 주소가 밖으로 안 나가는지:

```bash
curl -s "$GW/healthz" | head -c 60; echo
ssh cp 'kubectl exec -n iot deploy/web -- wget -qO- http://dashboard-api:8000/healthz'; echo
```

**이렇게 보이면 성공**:

```txt
<!doctype html>
<html lang="ko">
  <head>
    <meta charset=
Defaulted container "web" out of: web, render-nginx-conf (init)
{"status":"ok"}
```

밖에서 `/healthz`는 **web의 화면 HTML**(`<!doctype html>...`)이 온다 = dashboard-api로 가지 않는다. 클러스터 안에서는 dashboard-api `/healthz`가 그대로 응답한다 (probe는 안에서만 쓴다). `Defaulted container "web"` 줄은 init container가 있어서 kubectl이 알려 주는 안내다.

---

## 9. 결과를 보는 다른 방법 · 다음 단계로 넘기는 것

- **port-forward는 더 이상 필요 없다.** 3.6의 SSH 터널(7.1)은 Gateway가 고장 났을 때 원인을 나눠 볼 때만 쓴다 (port-forward로는 되고 Gateway로 안 되면 Gateway · HTTPRoute 문제).
- 노드 공인 IP는 기동할 때마다 바뀐다. 새로 켠 뒤에는 7장 첫 두 줄로 `GW`를 다시 만든다.
- Envoy가 받은 요청 기록: `ssh cp 'kubectl logs -n envoy-gateway-system deploy/envoy-iot-gw -c envoy --tail=5'` (요청마다 한 줄: 시각 · 경로 · 응답 코드 · 보낸 곳).

| 다음에서 | 이번 것 |
| --- | --- |
| 3.9 무중단 롤링 | `infra/step3/check/probe-loop.sh`가 **`$GW/api/sensors` · `$GW/`** 를 0.2초마다 부른다 |
| 3.10 분산 · PDB | EnvoyProxy `replicas: 2`, Envoy도 drain 대상 (주소는 `Cluster`라 그대로) |
| 3.12 Helm chart | HTTPRoute는 chart 안(앱 설정), GatewayClass · EnvoyProxy · Gateway는 **분리**(values로 켜고 끔) |
| 3.13 eks overlay | NodePort 대신 AWS Load Balancer Controller (step4) |
| 3.14 정리 | `helm uninstall eg -n envoy-gateway-system` (CRD는 남으므로 따로 지움) |

---

## 10. 단계를 마칠 때: 요금 멈추기

3.5부터 단계가 끝날 때마다 실행한다 (3.6 10장과 같다):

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

- **`Load Balancer 0개`** = 이번 단계도 AWS Load Balancer를 만들지 않았다 (NodePort).
- Envoy Gateway · Gateway · HTTPRoute는 etcd에 있으므로 다음에 켜면 **그대로** 돌아온다 (다시 `helm install` · `apply` 하지 않는다). Envoy Pod는 새로 뜨며 컨트롤러에게서 설정을 다시 받는다.

---

## 11. 문제 해결

| 증상 | 원인 | 해결 |
| --- | --- | --- |
| 3장 `sha256sum: ... FAILED` | 내려받기가 깨짐 | 다시 실행 (`set -e`라 설치는 안 됨) |
| 3장 `curl: (6) Could not resolve host` | cp에서 밖으로 못 나감 | `ssh cp 'curl -sI https://get.helm.sh \| head -1'`, 3.0 라우팅 테이블 · 보안 그룹 아웃바운드 |
| 4장 `failed to perform "FetchReference"` · `toomanyrequests` | Docker Hub 차트 받기 실패 · 제한 | 잠시 뒤 다시 |
| 4장 `INSTALLATION FAILED: cannot re-use a name that is still in use` | 이미 설치함 | `helm list -n envoy-gateway-system` 확인. 다시 깔려면 `helm uninstall eg -n envoy-gateway-system` 후 |
| 5장 GatewayClass `ACCEPTED Unknown` | 컨트롤러가 안 떴음 · `controllerName` 오타 | `kubectl get pods -n envoy-gateway-system`, `kubectl logs -n envoy-gateway-system deploy/envoy-gateway` |
| 5장 Gateway `PROGRAMMED False`, `envoy-iot-gw` Pod `Pending` · `ImagePullBackOff` | Envoy 이미지 받기 실패 · 자원 부족 | `kubectl describe pod -n envoy-gateway-system -l app.kubernetes.io/name=envoy` 의 Events |
| 5장 `80:3xxxx/TCP` (30080 아님) | patch가 안 먹음 | `kubectl get envoyproxy -n iot iot-proxy -o yaml`의 `patch` · Gateway의 `infrastructure.parametersRef` 이름 |
| 5장 `provided port is already allocated` | 30080을 다른 Service가 씀 | `kubectl get svc -A \| grep 30080` |
| 6장 `ResolvedRefs=False` (`BackendNotFound`) | Service 이름 · 포트 틀림, ns 다름 | `kubectl get svc -n iot`, HTTPRoute `backendRefs` |
| 6장 `Accepted=False` (`NotAllowedByListeners`) | HTTPRoute가 다른 ns | HTTPRoute를 ns `iot`에 (`allowedRoutes: Same`) |
| 7장 `000` (모든 노드) | 보안 그룹이 지금 내 IP가 아님 | `start-cluster.sh` 다시 (내 IP로 갱신), 0장 보안 그룹 확인. 회사 · 학교망이 30080을 막을 수도 |
| 7장 `/api/...` 가 `text/html` | `/api` 규칙이 안 맞음 | `kubectl get httproute -n iot iot -o yaml`의 `PathPrefix /api` |
| 7장 `503` · `no healthy upstream` | 뒤 Pod가 Ready가 아님 | `kubectl get pods,endpointslices -n iot` |
| 7장 `/api/sensors` `500` | dashboard-api 오류 (Gateway 문제 아님) | `kubectl logs -n iot deploy/dashboard-api` |
| 8장 뒤에도 `000` | 되돌리기 전 · 되돌리기 반영 전 | `kubectl get svc ... externalTrafficPolicy`가 `Cluster`인지, 10초 더 기다림 |

---

## 12. 결과 요약

### 완료 기준

| 확인 | 기준 | 어디서 |
| --- | --- | --- |
| Helm | cp에 `v4.3.1`, 체크섬 `OK` | 3장 |
| Envoy Gateway | release `eg` `deployed` (v1.10.0), 컨트롤러 `Running`, CRD `v1.6.1` | 4장 |
| 입구 | GatewayClass `ACCEPTED True`, Gateway **`PROGRAMMED True`**, Service **`80:30080`** · `Cluster` | 5장 |
| 경로 | HTTPRoute `Accepted=True` · `ResolvedRefs=True` | 6장 |
| **밖에서 접속** | **`<노드 공인 IP>:30080` → `/` html · `/api` json, 세 노드 모두 200, 브라우저 대시보드** | 7장 |
| 확인 실습 | `Local`에서 Envoy 없는 노드 `000` → 되돌린 뒤 모두 200 | 8장 |
| 정리 | `stop-step.sh` 끝에 **`시간당 요금 없음`**, Load Balancer 0개 | 10장 |

### 상태 (시작 → 끝)

| 항목 | 시작 (3.7 끝) | 끝 (3.8) |
| --- | --- | --- |
| cp 도구 | kubectl | + **Helm v4.3.1** |
| 클러스터 추가 구성 | Calico · local-path | + **Envoy Gateway v1.10.0** (ns `envoy-gateway-system`), Gateway API CRD v1.6.1 |
| 입구 | port-forward (SSH 터널, 터미널 열린 동안만) | **Gateway `iot-gw` · NodePort 30080** (항상, 내 IP만) |
| 경로 | web nginx가 `/api` 프록시 | **HTTPRoute**: `/api` → dashboard-api, `/` → web |
| AWS | 변화 없음 | 변화 없음 (Load Balancer 없음) |

### 실제 실행 결과 (실행 후 채움)

| 항목 | 결과 |
| --- | --- |
| 실행 날짜 | |
| 컨트롤러 · Envoy Pod가 놓인 노드 | |
| `helm install` → Gateway `PROGRAMMED`까지 걸린 시간 | |
| 7장 세 노드 응답 · 브라우저 접속 | |
| 8장 `Local`일 때 노드별 응답 | |

다음 단계: **3.9 무중단 롤링 업데이트** (기준선 측정 `probe-loop.sh` → maxUnavailable 0 · maxSurge 1 · readiness · preStop → 교체 중 실패 0건).
