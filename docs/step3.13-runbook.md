# step3.13 따라 하기: Helm chart 적용 (원시 매니페스트 → Helm, 중단 없이)

3.12에서 **Helm만 쓰기로** 정했다. 이번 단계에서는 3.6 ~ 3.11에서 `kubectl apply`로 올린 앱 묶음을 **Helm chart `iot-app` 하나**로 바꾼다. 바꾸는 동안에도 3.9부터 지켜 온 **요청 실패 0**을 지킨다.

| 이번에 하는 것 | 결과 |
| --- | --- |
| chart `deploy/charts/iot-app` (values.yaml = step3 EC2, values-eks.yaml = step4) | 원시 매니페스트 19개를 템플릿 9개 + 값 파일로 |
| 확인 ① `helm lint` · 렌더링 · 원시와 비교 | **다른 값 0** (chart가 일부러 더한 `checksum/config` 3개 말고) |
| 확인 ② 지금 클러스터와 비교 (`kubectl diff`) | Deployment 3개의 **`checksum/config` 한 줄씩만** 다르다 |
| 확인 ③ step4 값으로 렌더링 | Secret 참조 **0**, 이미지 ECR, Gateway 없음 |
| 그냥 `helm install` → 거절 | `invalid ownership metadata` (이미 있는 리소스는 함부로 가져가지 않는다) |
| **`helm install --take-ownership`** (요청을 보내면서) | 지우지 않고 넘겨받음, **실패 0** |
| `helm upgrade` → `helm history` → **`helm rollback`** | ConfigMap · replicas · Pod가 **한 번에** 되돌아감, 실패 0 |
| verify Job을 chart 값으로 | **16/16** |

- 회색 상자 안의 명령을 **복사해서 붙여 넣고 Enter**만 누르면 된다. **모두 WSL**에서, **같은 터미널 하나**에서 실행한다 (0장에서 만드는 `GW` · 함수를 끝까지 쓴다).
- 상자마다 **"이렇게 보이면 성공"** 출력이 있다. 다르면 12. 문제 해결에서 같은 증상을 찾는다. **6장(넘겨받기) 앞 확인에서 다르면 6장을 하지 않는다.**
- **새 AWS 리소스는 없다.** helm은 cp에 이미 있다 (3.8, v4.3.1). simulator는 **켜지 않는다**. 끝나면 **11장 `stop-step.sh`** 로 요금을 멈춘다.

> **이 안내서의 출력은 실행 전 예상이다** (11/22 작성). chart는 작업 환경에서 `helm lint` · `helm template` · kubeconform · 원시와 비교(다른 값 0)까지 확인했다. 클러스터에 넣는 부분(5장 ~ 9장)은 실행한 뒤 실제 결과로 바꾸고 13장 표를 채운다.<br />Pod 이름 뒤 글자 · 시각 · 요청 수는 내 화면과 다르다. **굵은 글자**가 같으면 성공이다.<br />화면 그림을 노션에 올릴 때 **계정 ID는 가린다**.

---

## 목차

- 0\. 시작 전에
- 1\. 왜 하나 (원시 매니페스트 → Helm release)
- 2\. 설계: chart 구조 · 값 · chart 밖
- 3\. 확인 ① chart 렌더링 · 원시와 비교
- 4\. 확인 ② 지금 클러스터와 비교 · step4 값
- 5\. 확인 ③ 넘겨받기 전 연습 (dry-run)
- 6\. 넘겨받기: `helm install --take-ownership`
- 7\. `helm upgrade`: 값 바꾸기
- 8\. `helm rollback`: 묶음으로 되돌리기
- 9\. verify Job을 chart 값으로 (16/16)
- 10\. 이제부터 배포하는 법 (원시 매니페스트와의 관계)
- 11\. 단계를 마칠 때: 요금 멈추기
- 12\. 문제 해결
- 13\. 결과 요약

---

## 0. 시작 전에

| 항목 | 확인 (WSL) | 이렇게 나오면 됨 |
| --- | --- | --- |
| 클러스터 켜기 | `cd ~/iot-cloud/iot-app && bash infra/step3/ec2/start-cluster.sh` | 노드 표가 나오고 보안 그룹이 지금 내 IP로 바뀜 |
| 노드 | `ssh cp kubectl get nodes` | 3대 **`Ready`** |
| 앱 | `ssh cp kubectl get pods -n iot -o wide` | 앱 3개 × 2 **`Running`**, 노드마다 1개씩 (3.11 상태) |
| helm | `ssh cp helm version --short; ssh cp helm list -A` | **`v4.3.1`**, release는 **`eg`(envoy-gateway-system) 하나뿐** (`iot` 없음) |
| 최신 코드 | `git pull && ls deploy/charts/iot-app deploy/charts/iot-app/templates` | `Chart.yaml  templates  values-eks.yaml  values.yaml` · 템플릿 10개 (`_helpers.tpl` 포함) |
| simulator 꺼짐 | `pgrep -f 'python -m sim' >/dev/null && echo 켜짐 \|\| echo 꺼짐` | **`꺼짐`** |

`GW`와 3.10 함수를 만든다 (새 터미널이면 꼭):

```bash
cd ~/iot-cloud/iot-app
GW="http://$(ssh -G worker1 | awk '/^hostname /{print $2}'):30080"
curl -s -o /dev/null -m 3 -w "$GW → %{http_code}\n" "$GW/api/sensors"

where() {
  ssh cp 'kubectl get pods -n iot --field-selector=status.phase=Running -o custom-columns=POD:.metadata.name,NODE:.spec.nodeName,READY:.status.containerStatuses[0].ready --no-headers
          kubectl get pods -n envoy-gateway-system -l gateway.envoyproxy.io/owning-gateway-name=iot-gw -o custom-columns=POD:.metadata.name,NODE:.spec.nodeName,READY:.status.containerStatuses[0].ready --no-headers' | sort -k2,2 -k1,1
}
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

**이렇게 보이면 성공**: `http://<worker1 공인 IP>:30080 → 200`, 앱 3개 · Envoy가 **worker1 · worker2에 하나씩**. 몰려 있으면 `rebalance`.

> **3.11의 `rebalance`(`rollout restart`)는 6장 이후에도 써도 된다.** Pod 템플릿에 `restartedAt` 주석 하나를 더할 뿐이고, Helm이 관리하는 값과 겹치지 않는다.

---

## 1. 왜 하나 (원시 매니페스트 → Helm release)

| 지금 (3.11 끝) | 3.13 끝 |
| --- | --- |
| `scp deploy/raw cp:k8s/` → `kubectl apply -f` 파일마다 | `helm upgrade iot k8s/charts/iot-app -n iot` 한 줄 |
| 무엇이 배포됐는지 클러스터가 모른다 | **release `iot`**: `helm history`에 언제 · 몇 번째 · 어떤 값 |
| `rollout undo` = Deployment 하나만 되돌림 (3.11 10장) | **`helm rollback`** = ConfigMap · SA · PDB · Service · Deployment를 한 번에 |
| 이미지 태그가 5곳, 라벨 · 보안 설정이 파일마다 | `values.yaml` 한 곳, 공통 블록은 helper |
| 설정(ConfigMap)을 바꿔도 Pod는 그대로 | **`checksum/config`** 주석 → 설정이 바뀌면 롤링 재시작 |
| step4(EKS)용은 따로 고쳐야 함 | **`values-eks.yaml`** 로 같은 chart |

이미 떠 있는 리소스를 **지우지 않고** Helm으로 넘긴다. 처음 계획(11/18)은 "원시를 지우고 `helm install`, 중단 시간 기록"이었지만, Helm의 **`--take-ownership`** 으로 중단 없이 넘길 수 있다 (3.12).

```mermaid
flowchart LR
  A["Deployment · Service · ConfigMap · SA · PDB · Gateway<br/>(kubectl apply로 만듦, 주인 없음)"] -- "helm install --take-ownership" --> B["같은 리소스<br/>+ 라벨 managed-by=Helm<br/>+ 주석 meta.helm.sh/release-name=iot"]
  B --> C["release iot REVISION 1<br/>(Secret sh.helm.release.v1.iot.v1)"]
```

---

## 2. 설계: chart 구조 · 값 · chart 밖

### 2.1 파일

```txt
deploy/charts/iot-app/
├── Chart.yaml              이름 iot-app, version 0.1.0, appVersion step2.4
├── values.yaml             step3 (EC2): Docker Hub, Secret 키, Gateway 켬
├── values-eks.yaml         step4 (EKS): ECR 자리, Secret 키 끔(Pod Identity), Gateway 끔  ← 렌더링 검증만
└── templates/
    ├── _helpers.tpl        공통 블록: 라벨 · 이미지 주소 · 롤링(3.9) · 분산(3.10) · SA/보안(3.11) · Secret 참조 · DynamoDB 확인 init
    ├── config.yaml         ConfigMap iot-app-config (3.6)
    ├── serviceaccounts.yaml SA 4개 (3.11)
    ├── dashboard-api.yaml  Deployment + Service
    ├── sensor-worker.yaml  Deployment + Service
    ├── web.yaml            Deployment + Service
    ├── web-nginx-template.yaml  ConfigMap (3.6)
    ├── pdb.yaml            PDB 3개 (3.10)
    ├── gateway.yaml        EnvoyProxy · Gateway · HTTPRoute (3.8 · 3.10)
    └── verify-job.yaml     verify Job (release에는 안 들어감, 9장)
infra/step3/check/chart-vs-raw.py   렌더링 결과 ↔ deploy/raw/ 값 비교
```

### 2.2 chart 안 · 밖

| | 무엇 | 이유 |
| --- | --- | --- |
| **chart 안** (release `iot`) | Deployment 3 · Service 3 · ConfigMap 2 · SA 4 · PDB 3 · EnvoyProxy · Gateway · HTTPRoute = **18개** | 앱과 함께 바뀌고 함께 되돌아가야 하는 것 |
| chart 밖 (11/18 결정) | Secret 3개 · ConfigMap `iot-aws` (`create-secrets.sh`), PVC `verify-results` | 키는 Git 밖, PVC는 결과 보존. chart는 **이름으로만** 참조 |
| chart 밖 (11/22 추가) | 네임스페이스 `iot`, SA **`default`**(3.11에서 토큰 끔), **GatewayClass `eg`** | 클러스터 전체 것이거나 Kubernetes가 만든 것. `helm uninstall` 때 같이 지워지면 안 된다 (GatewayClass가 지워지면 Envoy 입구 전체가 사라진다) |
| release 밖 (렌더링만) | verify Job | `generateName`으로 실행마다 새 Job. 필요할 때 `helm template --show-only`로 만들어 `kubectl create` (9장) |

### 2.3 값 (values.yaml)

| 키 | 기본값 (step3) | values-eks.yaml (step4) | 어디서 |
| --- | --- | --- | --- |
| `image.registry` · `image.tag` | `goungbast251` · `step2.4` | `<계정>.dkr.ecr...` (자리 표시) | 이미지 5곳 → 한 곳 |
| `config.*` | 3.6 ConfigMap 값 그대로 | 그대로 | ConfigMap + `checksum/config` |
| `aws.useSecret` | `true` | **`false`** | `envFrom: secretRef aws-*` 를 **`if`로** 넣고 뺀다 (Kustomize라면 위치 지정 patch, 3.12) |
| `rollout.*` | maxUnavailable 0 · maxSurge 1 · minReadySeconds 5 · progressDeadline 120 · history 5 · grace 30 | 그대로 | 3.9 |
| `spread.enabled` · `pdb.*` | `true` · minAvailable 1 | 그대로 | 3.10 |
| `apps.<앱>.replicas · resources · *Probe · preStopSeconds` | 3.9 · 3.10 실측값 | 그대로 | 앱마다 |
| `gateway.enabled` · `gateway.envoy.*` | `true` · NodePort 30080 · 2개 · 20m/128Mi | **`false`** | 3.8 · 3.10 |
| `verify.job` | `false` | 그대로 | 9장에서만 `true` |

### 2.4 일부러 더한 것: `checksum/config`

```yaml
# templates/dashboard-api.yaml (Pod 템플릿)
annotations:
  checksum/config: {{ include (print $.Template.BasePath "/config.yaml") . | sha256sum }}
```

ConfigMap 내용이 바뀌면 이 값이 바뀌고 → Pod 템플릿이 바뀌어 → **롤링 재시작**된다 (Kustomize의 `configMapGenerator`가 해 주던 일, 3.12). web은 `web-nginx-template`을 본다.

- 원시 매니페스트에는 없던 값이다 → **6장에서 넘겨받을 때 앱 3개가 한 번 롤링된다** (3.9 설정이라 실패 0이어야 한다).
- 라벨 · selector는 원시와 **똑같이** 두었다. Deployment의 selector는 바꿀 수 없어서, 다르면 넘겨받지 못한다.

---

## 3. 확인 ① chart 렌더링 · 원시와 비교

chart를 cp로 보내고, helm으로 검사 · 렌더링한다:

```bash
cd ~/iot-cloud/iot-app
ssh cp 'rm -rf ~/k8s/charts' && scp -rq deploy/charts cp:k8s/
ssh cp 'helm lint k8s/charts/iot-app; helm lint k8s/charts/iot-app -f k8s/charts/iot-app/values-eks.yaml | tail -n 1
        helm template iot k8s/charts/iot-app -n iot | grep "^kind:" | sort | uniq -c'
```

**이렇게 보이면 성공**:

```txt
==> Linting k8s/charts/iot-app
[INFO] Chart.yaml: icon is recommended

1 chart(s) linted, 0 chart(s) failed
1 chart(s) linted, 0 chart(s) failed
      2 kind: ConfigMap
      3 kind: Deployment
      1 kind: EnvoyProxy
      1 kind: Gateway
      1 kind: HTTPRoute
      3 kind: PodDisruptionBudget
      3 kind: Service
      4 kind: ServiceAccount
```

- **`0 chart(s) failed`** 두 번 (step3 값 · step4 값). `icon is recommended`는 정보일 뿐이다.
- 합계 **18개** = 2.2 표의 chart 안.

원시 매니페스트와 값을 하나하나 비교한다 (렌더링은 cp, 비교는 WSL):

```bash
{ ssh cp 'helm template iot k8s/charts/iot-app -n iot'
  echo ---
  ssh cp 'helm template iot k8s/charts/iot-app -n iot --set verify.job=true --show-only templates/verify-job.yaml'; } > /tmp/chart.yaml
.venv/bin/python infra/step3/check/chart-vs-raw.py /tmp/chart.yaml
```

**이렇게 보이면 성공**:

```txt
원시 22개 · chart 19개 · 둘 다 19개 (chart가 더한 checksum 주석 3개는 빼고 비교)
  원시에만: GatewayClass//eg   (chart 밖, 일부러)
  원시에만: Namespace//iot   (chart 밖, 일부러)
  원시에만: ServiceAccount/iot/default   (chart 밖, 일부러)
다른 값 0
```

| 보이는 것 | 뜻 |
| --- | --- |
| 원시 22개 · chart 19개 | chart 18개 + verify Job 1개. 원시의 나머지 3개는 일부러 chart 밖 (2.2) |
| **`다른 값 0`** | 이미지 · 라벨 · probe · resources · 분산 · SA · 보안 · 명령 · 볼륨까지 **값이 모두 같다** (주석 · 순서 · 공백은 안 봄) |
| `checksum 주석 3개는 빼고` | 2.4에서 일부러 더한 것 |

> `.venv/bin/python`이 없다고 나오면 3.6의 가상 환경이 없는 것이다 → 12장. 값이 다르면 그 줄(`값 다름 Deployment/iot/web/spec/replicas: 원시 2 / chart 3` 같은)을 보내 준다. **6장으로 가지 않는다.**

---

## 4. 확인 ② 지금 클러스터와 비교 · step4 값

### 4.1 `kubectl diff`: chart를 지금 클러스터에 대면?

3장은 **Git의 파일끼리** 비교였다. 이번에는 **지금 클러스터에 떠 있는 것**과 비교한다 (3.11에서 실습으로 바꾼 것이 남아 있지 않은지까지 본다):

```bash
ssh cp 'helm template iot k8s/charts/iot-app -n iot | kubectl diff -f - | grep -E "^diff|checksum" ; echo "kubectl diff 종료 코드 ${PIPESTATUS[1]}"'
```

**이렇게 보이면 성공**:

```txt
diff -u -N /tmp/LIVE-xxxxxxxx/apps.v1.Deployment.iot.dashboard-api /tmp/MERGED-xxxxxxxx/apps.v1.Deployment.iot.dashboard-api
+        checksum/config: d56a0f44cd4b28987f4c686fe47e51fb4ab62bc75a598116d722376cdf9637d5
diff -u -N /tmp/LIVE-xxxxxxxx/apps.v1.Deployment.iot.sensor-worker /tmp/MERGED-xxxxxxxx/apps.v1.Deployment.iot.sensor-worker
+        checksum/config: d56a0f44cd4b28987f4c686fe47e51fb4ab62bc75a598116d722376cdf9637d5
diff -u -N /tmp/LIVE-xxxxxxxx/apps.v1.Deployment.iot.web /tmp/MERGED-xxxxxxxx/apps.v1.Deployment.iot.web
+        checksum/config: 1fe6d83dad688338b3a6c2d962a9df69f9e1e16b309290f2d918ce97b157e9c8
kubectl diff 종료 코드 1
```

| 보이는 것 | 뜻 |
| --- | --- |
| **`diff` 줄이 Deployment 3개뿐**, 각각 `+ checksum/config` | 나머지 15개(Service · ConfigMap · SA · PDB · Gateway 등)는 **지금 클러스터와 똑같다** → 넘겨받아도 바뀌는 것이 없다 |
| (grep으로 숨긴 줄) Deployment마다 `generation` · `last-applied-configuration` | 바뀌면 생기는 부수 값이다. 전체를 보려면 `grep` 없이 `kubectl diff`만 실행한다 |
| 종료 코드 **1** | `kubectl diff`는 다른 곳이 있으면 1이다 (오류 아님). 0이면 다른 곳이 하나도 없는 것, 2 이상이면 오류 |
| `+` 줄이 Pod 템플릿 안 (`spec.template.metadata.annotations`) | 6장에서 이 값이 들어가면 앱 3개가 **한 번 롤링**된다 |

- `checksum` 값은 내 화면도 같아야 한다 (같은 chart · 같은 값이면 같은 hash).
- `diff` 줄에 Deployment가 아닌 것(Service · ConfigMap · PDB …)이 있으면 클러스터가 Git과 다르다 (예: 3.11 10장 실습 뒤 되돌리지 않음, 손으로 `kubectl edit`). `grep` 없이 다시 돌려 그 부분을 보내 준다 → 12장.

### 4.2 step4 값으로 렌더링

```bash
ssh cp 'f=k8s/charts/iot-app/values-eks.yaml
        helm template iot k8s/charts/iot-app -n iot -f $f > /tmp/eks.yaml
        echo "Secret 참조 aws-*: $(grep -c "name: aws-" /tmp/eks.yaml)"
        echo "Gateway 경로:      $(grep -cE "^kind: (Gateway|HTTPRoute|EnvoyProxy)" /tmp/eks.yaml)"
        echo "ECR 이미지:        $(grep -c "dkr.ecr" /tmp/eks.yaml)"
        grep -m1 -A3 "envFrom" /tmp/eks.yaml'
```

**이렇게 보이면 성공**:

```txt
Secret 참조 aws-*: 0
Gateway 경로:      0
ECR 이미지:        6
          envFrom:
            - configMapRef:
                name: iot-app-config
          securityContext:
```

- **Secret 참조 0** = 본 컨테이너 · init container 모두에서 `secretRef`가 빠졌다 (`aws.useSecret: false`). step3 값으로 같은 명령을 돌리면 4가 나온다.
- 이미지 6 = 앱 3개 본 컨테이너 3 + init container 3. 이 값은 **렌더링만** 한다 (EKS는 step4).

---

## 5. 확인 ③ 넘겨받기 전 연습 (dry-run)

### 5.1 그냥 설치하면?

```bash
ssh cp 'helm install iot k8s/charts/iot-app -n iot --dry-run=server 2>&1 | tail -n 3'
```

**이렇게 보이면 성공** (거절된다):

```txt
Error: INSTALLATION FAILED: unable to continue with install: PodDisruptionBudget "dashboard-api" in namespace "iot" exists and cannot be imported into the current release: invalid ownership metadata; label validation error: missing key "app.kubernetes.io/managed-by": must be set to "Helm"; annotation validation error: missing key "meta.helm.sh/release-name": must be set to "iot"; annotation validation error: missing key "meta.helm.sh/release-namespace": must be set to "iot"
```

| 보이는 것 | 뜻 |
| --- | --- |
| **`exists and cannot be imported into the current release`** | 같은 이름이 이미 있고, Helm 표시(라벨 · 주석)가 없다 |
| 첫 리소스가 PDB (종류 · 이름은 다를 수 있다) | Helm은 정해진 종류 순서로 넣는다 (PDB · SA → ConfigMap → Service → Deployment …). 그래서 3.11의 "SA 먼저"를 사람이 지킬 필요가 없다 |
| 거절이 기본인 이유 | 다른 사람이 만든 리소스를 실수로 가져가 `helm uninstall` 때 지워 버리는 사고를 막는다 |

### 5.2 `--take-ownership`으로 연습

```bash
ssh cp 'helm install iot k8s/charts/iot-app -n iot --take-ownership --dry-run=server 2>&1 | grep -E "^(NAME|NAMESPACE|STATUS|REVISION|Error)"; helm list -n iot'
```

**이렇게 보이면 성공**:

```txt
NAME: iot
NAMESPACE: iot
STATUS: pending-install
REVISION: 1
NAME    NAMESPACE   REVISION   UPDATED   STATUS   CHART   APP VERSION
```

- **`Error` 줄이 없다** = 서버가 받아들인다. 특히 **`conflict`** 가 없다 (Helm 4는 server-side apply로 올린다. 같은 필드를 다른 값으로 가진 주인이 있으면 여기서 `conflict with "kubectl-client-side-apply"`가 난다 → 12장).
- `STATUS: pending-install`은 dry-run이라서다. **`helm list -n iot`가 비어 있다** = 아무것도 만들지 않았다.

> **실제 (11/22): 5.2는 통과했지만 6장에서 HTTPRoute `conflict`가 났다.** `helm install --dry-run=server`는 server-side apply 충돌까지는 잡지 못한다. 충돌은 아래처럼 `kubectl`로 Helm과 같은 주인 이름(`helm`)을 써서 미리 볼 수 있다 (아무것도 바꾸지 않는다):
>
> ```bash
> ssh cp 'helm template iot k8s/charts/iot-app -n iot | kubectl apply --server-side --field-manager=helm --dry-run=server -f - 2>&1 | grep -E "^- |conflict"'
> ```
>
> 아무것도 안 나오면 충돌 없음. `- .spec.parentRefs` 같은 줄이 나오면 6.2의 방법(`--force-conflicts`)을 처음부터 쓴다.

---

## 6. 넘겨받기: `helm install --take-ownership`

요청을 보내면서 넘겨받는다. 앱 3개가 한 번 롤링된다 (2.4).

> **실제 (11/22)는 두 번에 걸쳐 넘겨받았다.** 첫 실행(아래 상자)이 HTTPRoute의 필드 2개에서 `conflict`로 멈췄다 → 6.1에서 상태 · 충돌 필드를 확인 → 6.2에서 `helm upgrade --take-ownership --force-conflicts`로 마저 넘겨받았다. **두 번 모두 요청 실패 0.** 그래서 release 번호가 하나씩 밀린다 (넘겨받기 REVISION **2**, upgrade **4**, rollback **5**. 7장도 같은 이유로 한 번 충돌했다).

```bash
bash infra/step3/check/probe-loop.sh -d 150 -l helm-take -u "$GW" > /tmp/probe-helm-take.log 2>&1 & P=$!
sleep 5
ssh cp 'time helm install iot k8s/charts/iot-app -n iot --take-ownership --wait --timeout 5m 2>&1 | grep -E "^(NAME|STATUS|REVISION|Error)"'
echo "probe-loop 끝날 때까지 기다림..."; wait $P
grep '실패  ' /tmp/probe-helm-take.log | head -n 20
sed -n '/== probe-loop 결과/,$p' /tmp/probe-helm-take.log
```

**이렇게 보이면 성공** (충돌이 없을 때):

```txt
NAME: iot
STATUS: deployed
REVISION: 1

real	0m4x.xxxs
probe-loop 끝날 때까지 기다림...
[1]+  Done                    bash infra/step3/check/probe-loop.sh -d 150 -l helm-take -u "$GW" > /tmp/probe-helm-take.log 2>&1
== probe-loop 결과 (helm-take) ==
주소      http://<worker1 공인 IP>:30080
시간      xx:xx:xx ~ xx:xx:xx
/api/sensors  요청 3xx · 실패 0
/             요청 3xx · 실패 0
합계          요청 6xx · 실패 0
```

| 보이는 것 | 뜻 |
| --- | --- |
| **`STATUS: deployed` · `REVISION: 1`** | release `iot`가 생겼다 |
| `real` 40초 안팎 | `--wait`가 롤링(3개 동시) 끝까지 기다렸다. 3.11 `sa-apply`(39.4초)와 비슷해야 한다 |
| **`실패 0`** | 지우고 다시 설치했다면 끊겼을 전환이 무중단으로 끝났다 |

> **`--rollback-on-failure`는 여기서 쓰지 않는다.** install에서 이 옵션은 실패하면 release를 **uninstall** 한다 → 방금 넘겨받은 앱 · SA · ConfigMap · Gateway까지 **지운다**.

**실제 결과 (11/22 첫 실행)**: 1초 만에 멈췄다.

```txt
Error: INSTALLATION FAILED: conflict occurred while applying object iot/iot gateway.networking.k8s.io/v1, Kind=HTTPRoute: Apply failed with 2 conflicts: conflicts with "kubectl-client-side-apply" using gateway.networking.k8s.io/v1:

real    0m0.952s
== probe-loop 결과 (helm-take) ==
시간      22:26:15 ~ 22:28:45
/api/sensors  요청 379 · 실패 0
/             요청 379 · 실패 0
합계          요청 758 · 실패 0
```

| 보이는 것 | 뜻 |
| --- | --- |
| **`conflict ... HTTPRoute`** · `2 conflicts with "kubectl-client-side-apply"` | Helm 4는 server-side apply로 넣는다. HTTPRoute의 필드 2개는 예전 `kubectl apply`가 주인이라 Helm이 가져가지 않고 멈췄다 |
| `real` 1초 | 롤링을 기다리기 전에 멈췄다. 하지만 HTTPRoute보다 **먼저 넣는 것(Deployment 등)은 이미 들어갔다** → 앱 3개 롤링은 이때 일어났다 |
| 요청 758 · **실패 0** | 멈췄어도 사이트는 그대로. `--rollback-on-failure`를 안 붙였으므로 **지워진 것도 없다** |

### 6.1 실패 뒤 상태 · 충돌 필드 확인 (바꾸는 것 없음)

```bash
ssh cp 'helm status iot -n iot 2>&1 | grep -E "^(STATUS|REVISION|Error)"
        kubectl get secret -n iot -l owner=helm
        kubectl get deploy -n iot -o custom-columns=NAME:.metadata.name,READY:.status.readyReplicas,MANAGED:.metadata.labels.app\.kubernetes\.io/managed-by,CHECKSUM:.spec.template.metadata.annotations.checksum/config
        helm template iot k8s/charts/iot-app -n iot --show-only templates/gateway.yaml | kubectl apply --server-side --field-manager=helm --dry-run=server -f - 2>&1 | grep -E "^- |conflict"'
```

**실제 결과**:

```txt
STATUS: failed
REVISION: 1
NAME                        TYPE                 DATA   AGE
sh.helm.release.v1.iot.v1   helm.sh/release.v1   1      6m38s
NAME            READY   MANAGED   CHECKSUM
dashboard-api   2       <none>    d56a0f44cd4b28987f4c686fe47e51fb4ab62bc75a598116d722376cdf9637d5
sensor-worker   2       <none>    d56a0f44cd4b28987f4c686fe47e51fb4ab62bc75a598116d722376cdf9637d5
web             2       <none>    1fe6d83dad688338b3a6c2d962a9df69f9e1e16b309290f2d918ce97b157e9c8
error: Apply failed with 2 conflicts: conflicts with "kubectl-client-side-apply" using gateway.networking.k8s.io/v1:
- .spec.parentRefs
- .spec.rules
```

| 보이는 것 | 뜻 |
| --- | --- |
| **`STATUS: failed` · `REVISION: 1`**, Secret `v1` | 실패한 release 기록이 남았다 → 같은 이름으로 `helm install`은 다시 못 한다. **`helm upgrade`로 이어 간다** |
| Deployment에 **checksum이 이미 있다**, MANAGED `<none>` | 값(롤링)은 이미 들어갔고, Helm 소유 표시(라벨 · 주석)는 붙기 전에 멈췄다 |
| 충돌 필드 **`.spec.parentRefs` · `.spec.rules`** | Gateway API에서 이 둘은 **목록 전체가 값 하나**(atomic list)다. 클러스터 값에는 서버가 채운 기본값(`group` · `kind` · `weight` 등)이 들어 있고 chart가 보내는 값에는 없어서 "다른 값"으로 본다. 넣은 뒤에는 같은 기본값이 다시 채워지므로 **결과는 같다** (4.1 diff에서 HTTPRoute 차이 0) |

> Helm 4에는 `helm list -a`가 없다 (`unknown shorthand flag: 'a'`). 실패한 release는 `helm status iot -n iot`로 본다.

### 6.2 다시 넘겨받기: `helm upgrade --take-ownership --force-conflicts`

`--force-conflicts` = 충돌한 필드의 **주인을 Helm으로 바꾼다** (값은 chart 값 = 지금 값과 같다):

```bash
bash infra/step3/check/probe-loop.sh -d 150 -l helm-take2 -u "$GW" > /tmp/probe-helm-take2.log 2>&1 & P=$!
sleep 5
ssh cp 'time helm upgrade iot k8s/charts/iot-app -n iot --take-ownership --force-conflicts --wait --timeout 5m 2>&1 | grep -E "^(Release|STATUS|REVISION|Error)"'
echo "probe-loop 끝날 때까지 기다림..."; wait $P
grep '실패  ' /tmp/probe-helm-take2.log | head -n 20
sed -n '/== probe-loop 결과/,$p' /tmp/probe-helm-take2.log
```

**실제 결과**:

```txt
Release "iot" has been upgraded. Happy Helming!
STATUS: deployed
REVISION: 2

real    0m1.273s
== probe-loop 결과 (helm-take2) ==
시간      22:47:03 ~ 22:49:33
/api/sensors  요청 369 · 실패 0
/             요청 369 · 실패 0
합계          요청 738 · 실패 0
```

| 보이는 것 | 뜻 |
| --- | --- |
| **`STATUS: deployed` · `REVISION: 2`** | 넘겨받기 끝. 실패한 REVISION 1 위에 새 번호로 쌓였다 |
| `real` 1.3초 | checksum은 첫 실행 때 이미 들어가 **롤링이 없었다**. 소유 표시만 붙였다 |
| 요청 738 · **실패 0** | 첫 실행(758 · 0)과 합쳐 넘겨받는 내내 무중단 |

> 처음부터 6장 install에 `--force-conflicts`를 붙였다면 한 번에 끝났다 (5.2 아래 확인 명령에서 충돌이 보일 때).

### 6.3 넘겨받은 표시

```bash
ssh cp 'helm list -n iot
        kubectl get deploy,svc,cm,sa,pdb,gateway,httproute,envoyproxy -n iot -o custom-columns="KIND:.kind,NAME:.metadata.name,MANAGED-BY:.metadata.labels.app\.kubernetes\.io/managed-by,RELEASE:.metadata.annotations.meta\.helm\.sh/release-name"
        kubectl get secret -n iot -l owner=helm
        kubectl get deploy dashboard-api -n iot -o jsonpath="{range .metadata.managedFields[*]}{.manager}{\" \"}{.operation}{\"\n\"}{end}"'
```

**이렇게 보이면 성공**:

```txt
NAME   NAMESPACE   REVISION   UPDATED   STATUS     CHART           APP VERSION
iot    iot         2          ...       deployed   iot-app-0.1.0   step2.4
KIND                    NAME                 MANAGED-BY   RELEASE
Deployment              dashboard-api        Helm         iot
Deployment              sensor-worker        Helm         iot
Deployment              web                  Helm         iot
Service                 dashboard-api        Helm         iot
...
ConfigMap               iot-app-config       Helm         iot
ConfigMap               iot-aws              <none>       <none>
ConfigMap               kube-root-ca.crt     <none>       <none>
ConfigMap               web-nginx-template   Helm         iot
ServiceAccount          dashboard-api        Helm         iot
ServiceAccount          default              <none>       <none>
...
PodDisruptionBudget     web                  Helm         iot
Gateway                 iot-gw               Helm         iot
HTTPRoute               iot                  Helm         iot
EnvoyProxy              iot-proxy            Helm         iot
NAME                        TYPE                 DATA   AGE
sh.helm.release.v1.iot.v1   helm.sh/release.v1   1      2xm
sh.helm.release.v1.iot.v2   helm.sh/release.v1   1      1m
kubectl-client-side-apply Update
kube-controller-manager Update
kubectl-rollout Update
helm Apply
```

| 보이는 것 | 뜻 |
| --- | --- |
| chart 안 18개 **`Helm` · `iot`** | 넘겨받았다 (Helm이 라벨 · 주석을 붙였다) |
| `iot-aws` · `default` SA · `kube-root-ca.crt` **`<none>`** | chart 밖은 그대로 (`kube-root-ca.crt`는 Kubernetes가 네임스페이스마다 만든다) |
| Secret **`sh.helm.release.v1.iot.v1` · `v2`** | release 기록. REVISION마다 하나씩 생긴다 (`v1` = 실패한 첫 실행, `v2` = 6.2) |
| managedFields **`helm Apply`** | Helm 4가 **server-side apply**로 넣었다. 예전 주인(`kubectl-client-side-apply`)도 남아 있다 (같은 값을 함께 가진다) |

where로 노드마다 1개씩인지 (롤링 뒤에도 3.10 규칙):

```bash
where
```

---

## 7. `helm upgrade`: 값 바꾸기

두 가지를 함께 바꾼다: **설정(ConfigMap)에 값 하나**, **web replicas 2 → 3**.

```bash
bash infra/step3/check/probe-loop.sh -d 240 -l helm-up-back -u "$GW" > /tmp/probe-helm-up-back.log 2>&1 & P=$!
sleep 5
ssh cp 'helm upgrade iot k8s/charts/iot-app -n iot --set-string config.IOT_CHART_TEST=step3.13 --set apps.web.replicas=3 --wait --timeout 5m 2>&1 | grep -E "^(Release|STATUS|REVISION|Error)"
        kubectl get cm iot-app-config -n iot -o jsonpath="{.data.IOT_CHART_TEST}{\"\n\"}"
        kubectl get deploy -n iot -o custom-columns=NAME:.metadata.name,READY:.status.readyReplicas,CHECKSUM:.spec.template.metadata.annotations.checksum/config
        helm history iot -n iot'
```

**실제 결과 (11/22 첫 실행)**: web에서 충돌로 멈췄다.

```txt
Error: UPGRADE FAILED: conflict occurred while applying object iot/web apps/v1, Kind=Deployment: Apply failed with 1 conflict: conflict with "kubectl-client-side-apply" using apps/v1: .spec.replicas
step3.13
NAME            READY   CHECKSUM
dashboard-api   2       2268940c45a5f8eda6c60501f316a5e4a8284f226415deb6a0911ac3e8842bf8
sensor-worker   2       2268940c45a5f8eda6c60501f316a5e4a8284f226415deb6a0911ac3e8842bf8
web             2       1fe6d83dad688338b3a6c2d962a9df69f9e1e16b309290f2d918ce97b157e9c8
REVISION   UPDATED   STATUS       CHART           APP VERSION   DESCRIPTION
1          ...       superseded   iot-app-0.1.0   step2.4       Release "iot" failed: conflict ... Kind=HTTPRoute ...
2          ...       deployed     iot-app-0.1.0   step2.4       Upgrade complete
3          ...       failed       iot-app-0.1.0   step2.4       Upgrade "iot" failed: conflict ... iot/web ... .spec.replicas
```

| 보이는 것 | 뜻 |
| --- | --- |
| **`conflict` · `iot/web` · `.spec.replicas`** | 6.2의 `--force-conflicts`는 **그때 충돌한 필드(HTTPRoute 2개)만** Helm으로 넘겼다. 나머지 필드는 값이 같아서 Helm과 `kubectl-client-side-apply`가 **같이 가진다**. 같이 가진 값을 Helm이 **바꾸려 하면**(replicas 2 → 3) 다시 충돌한다 |
| ConfigMap `step3.13`, api · worker checksum `2268…` | 새 키 · 새 checksum은 Helm만 가진 필드라 들어갔다 → 두 앱은 롤링까지 끝났다 |
| web READY 2, REVISION **3 `failed`** | web만 멈췄다. 기준 release는 REVISION 2 그대로, 지워진 것 없음 |
| probe-loop `helm-up-back` 요청 1306 · **실패 0** | 실패한 upgrade(두 앱 롤링 포함) 동안에도 무중단 |

### 7.1 다시: `--force-conflicts`

같은 값에 `--force-conflicts`만 붙인다. 앞 probe-loop 결과를 보고, 7.1 · 8장용 probe-loop를 새로 켠다:

```bash
wait $P 2>/dev/null; grep -c '실패  ' /tmp/probe-helm-up-back.log; sed -n '/== probe-loop 결과/,$p' /tmp/probe-helm-up-back.log
bash infra/step3/check/probe-loop.sh -d 240 -l helm-up-back2 -u "$GW" > /tmp/probe-helm-up-back2.log 2>&1 & P=$!
sleep 5
ssh cp 'helm upgrade iot k8s/charts/iot-app -n iot --set-string config.IOT_CHART_TEST=step3.13 --set apps.web.replicas=3 --force-conflicts --wait --timeout 5m 2>&1 | grep -E "^(Release|STATUS|REVISION|Error)"
        kubectl get deploy -n iot -o custom-columns=NAME:.metadata.name,READY:.status.readyReplicas,CHECKSUM:.spec.template.metadata.annotations.checksum/config
        helm history iot -n iot | tail -n 2'
```

**실제 결과**:

```txt
0
== probe-loop 결과 (helm-up-back) ==
시간      22:56:24 ~ 23:00:24
/api/sensors  요청 653 · 실패 0
/             요청 653 · 실패 0
합계          요청 1306 · 실패 0
Release "iot" has been upgraded. Happy Helming!
STATUS: deployed
REVISION: 4
NAME            READY   CHECKSUM
dashboard-api   2       2268940c45a5f8eda6c60501f316a5e4a8284f226415deb6a0911ac3e8842bf8
sensor-worker   2       2268940c45a5f8eda6c60501f316a5e4a8284f226415deb6a0911ac3e8842bf8
web             3       1fe6d83dad688338b3a6c2d962a9df69f9e1e16b309290f2d918ce97b157e9c8
3          ...       failed       iot-app-0.1.0   step2.4       Upgrade "iot" failed: conflict ...
4          ...       deployed     iot-app-0.1.0   step2.4       Upgrade complete
```

> `--force-conflicts`로 replicas의 주인이 Helm 하나가 됐다 → 8장 rollback(3 → 2)은 충돌하지 않는다. 다른 필드는 아직 예전 주인과 같이 가지고 있으므로, 그 값을 바꾸는 upgrade는 같은 충돌이 난다 (예전 주인 기록 정리는 8장 뒤).

| 보이는 것 | 뜻 |
| --- | --- |
| ConfigMap에 **`IOT_CHART_TEST=step3.13`** | 설정이 바뀌었다 (앱 코드는 이 값을 쓰지 않는다. 실습용) |
| api · worker **checksum이 바뀜** (`d56a…` → `2268…`) | `iot-app-config`를 보는 두 앱이 **롤링 재시작**됐다 → 새 Pod에 새 환경 변수 |
| web checksum **그대로**, READY **3** | web은 `web-nginx-template`만 본다 → 재시작 없이 1개만 늘었다 |
| history **REVISION 4** · `Upgrade complete` (6장 · 7장이 각각 두 번이라 밀림) | 언제 · 무엇으로 바꿨는지 클러스터에 남는다 |

- 원시 매니페스트였다면 ConfigMap을 고친 뒤 `rollout restart`를 **따로** 해야 Pod가 새 값을 받았다.
- web 3개 = worker1 · worker2에 2 · 1 (maxSkew 1이라 허용).

이어서 바로 8장을 한다 (7.1에서 켠 probe-loop `helm-up-back2`가 계속 돌고 있다).

---

## 8. `helm rollback`: 묶음으로 되돌리기

```bash
ssh cp 'helm rollback iot 2 -n iot --wait --timeout 5m 2>&1 | tail -n 1
        echo "IOT_CHART_TEST=[$(kubectl get cm iot-app-config -n iot -o jsonpath="{.data.IOT_CHART_TEST}")]"
        kubectl get deploy -n iot -o custom-columns=NAME:.metadata.name,READY:.status.readyReplicas,CHECKSUM:.spec.template.metadata.annotations.checksum/config
        helm history iot -n iot'
echo "probe-loop 끝날 때까지 기다림..."; wait $P
grep '실패  ' /tmp/probe-helm-up-back2.log | head -n 20
sed -n '/== probe-loop 결과/,$p' /tmp/probe-helm-up-back2.log
```

**이렇게 보이면 성공**:

```txt
Rollback was a success! Happy Helming!
IOT_CHART_TEST=[]
NAME            READY   CHECKSUM
dashboard-api   2       d56a0f44cd4b28987f4c686fe47e51fb4ab62bc75a598116d722376cdf9637d5
sensor-worker   2       d56a0f44cd4b28987f4c686fe47e51fb4ab62bc75a598116d722376cdf9637d5
web             2       1fe6d83dad688338b3a6c2d962a9df69f9e1e16b309290f2d918ce97b157e9c8
REVISION   UPDATED   STATUS       CHART           APP VERSION   DESCRIPTION
1          ...       superseded   iot-app-0.1.0   step2.4       Release "iot" failed: conflict ...
2          ...       superseded   iot-app-0.1.0   step2.4       Upgrade complete
3          ...       failed       iot-app-0.1.0   step2.4       Upgrade "iot" failed: conflict ...
4          ...       superseded   iot-app-0.1.0   step2.4       Upgrade complete
5          ...       deployed     iot-app-0.1.0   step2.4       Rollback to 2
probe-loop 끝날 때까지 기다림...
== probe-loop 결과 (helm-up-back2) ==
...
합계          요청 1xxx · 실패 0
```

| 보이는 것 | 3.11 `rollout undo`와 비교 |
| --- | --- |
| **`IOT_CHART_TEST=[]`** (ConfigMap에서 사라짐) | `rollout undo`는 ConfigMap을 **되돌리지 못한다** (Deployment만) |
| checksum **REVISION 2 값으로** · api · worker 다시 롤링 | 설정과 Pod가 함께 돌아왔다 |
| web **READY 2** | replicas도 되돌아왔다 |
| history **REVISION 5 `Rollback to 2`** | 되돌림도 새 REVISION으로 기록된다 (지우지 않는다) |
| upgrade + rollback 내내 **실패 0** | 롤링 두 번이 3.9 설정으로 무중단 |

- 숫자 `2`는 되돌아갈 REVISION(넘겨받은 직후)이다. **`1`은 실패한 기록이라 쓰지 않는다.** 숫자를 빼면 바로 앞 REVISION으로 간다.
- checksum 값이 4.1과 **같은 값**(`d56a…` · `1fe6…`)으로 돌아왔다 = 클러스터가 chart 기본값과 같다.

---

## 9. verify Job을 chart 값으로 (16/16)

verify Job은 release에 넣지 않았다 (2.2). chart 값으로 **렌더링만** 해서 `kubectl create` 한다:

```bash
pkill -f 'python -m sim'; sleep 2; pgrep -f 'python -m sim' || echo "simulator 꺼짐"
JOB=$(ssh cp 'helm template iot k8s/charts/iot-app -n iot --set verify.job=true --show-only templates/verify-job.yaml | kubectl create -f - -o name'); echo "$JOB"
ssh cp "kubectl logs -n iot -f ${JOB} --tail=-1 2>/dev/null || (sleep 10; kubectl logs -n iot -f ${JOB} --tail=-1)" | grep -E '^결과|verify-.*\.log$'
ssh cp "kubectl get -n iot ${JOB} -o custom-columns=NAME:.metadata.name,STATUS:.status.conditions[-1].type; kubectl get pods -n iot -l batch.kubernetes.io/job-name=${JOB#job.batch/} -o custom-columns=POD:.metadata.name,SA:.spec.serviceAccountName,IMAGE:.spec.containers[0].image"
n=$(ssh cp 'helm get manifest iot -n iot | grep -c "^kind: Job"'); echo "release 안 Job: $n"
```

**이렇게 보이면 성공**:

```txt
simulator 꺼짐
job.batch/verify-xxxxx
결과: 16개 중 16개 통과
-rw-r--r-- 1 10001 10001 2767 ... verify-....log
...
NAME           STATUS
verify-xxxxx   Complete
POD                  SA       IMAGE
verify-xxxxx-yyyyy   verify   goungbast251/iot-simulator:step3
release 안 Job: 0
```

- **`16개 중 16개 통과`**, Job **`Complete`**, SA **`verify`**(chart가 만든 SA를 쓴다), 이미지는 `values.yaml`의 registry + `verify.tag`.
- **release 안 Job 0** = verify는 Helm이 관리하지 않는다. `helm rollback` · `uninstall`이 실행 기록(Job · PVC 결과)을 건드리지 않는다.
- 첫 `kubectl logs -f`가 Pod가 뜨기 전이면 실패하므로 10초 뒤 한 번 더 붙는다.

---

## 10. 이제부터 배포하는 법 (원시 매니페스트와의 관계)

| 하고 싶은 것 | 3.13부터 | 하지 않는 것 |
| --- | --- | --- |
| 값 바꾸기 (이미지 태그 · replicas · resources) | `values.yaml` 고치고 커밋 → `scp` → `helm upgrade iot k8s/charts/iot-app -n iot --wait` | `kubectl apply -f deploy/raw/apps/` (**Helm과 주인 다툼**, 다음 upgrade 때 conflict) |
| 되돌리기 | `helm rollback iot -n iot` | `kubectl rollout undo` (Helm 기록과 어긋난다) |
| 지금 값 보기 | `helm get values iot -n iot --all`, `helm get manifest iot -n iot` | |
| 바꾸기 전에 보기 | `helm template ... \| kubectl diff -f -` (4.1) | |
| Secret · iot-aws · PVC | 그대로 `create-secrets.sh` · `kubectl apply` (chart 밖) | |

- `deploy/raw/`는 **3.6 ~ 3.11 기록 · 비교용**으로 남긴다 (`chart-vs-raw.py`가 쓴다). 그중 `00-namespace.yaml`, `01-serviceaccounts.yaml`의 `default` SA, `gateway/gateway.yaml`의 `GatewayClass`는 chart 밖이라 계속 여기가 원본이다. `deploy/raw/README.md` 참고.
- **`helm uninstall iot`는 하지 않는다.** chart 안 18개(앱 · Service · SA · Gateway …)가 모두 지워진다. 그러면 사이트가 내려간다. 지울 일이 있으면 3.14(정리)에서 클러스터째 지운다.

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

- release 기록(Secret)도 etcd에 있으므로 다시 켜도 `helm list -n iot`에 `iot`가 그대로 있다.

---

## 12. 문제 해결

| 증상 | 원인 | 해결 |
| --- | --- | --- |
| `rebalance: command not found` | 셸 함수라 새 터미널에는 없다 | 0장 함수 상자를 다시 붙여 넣는다 |
| 3장 `.venv/bin/python: No such file or directory` | WSL 가상 환경이 없다 | `python3 -m venv .venv && .venv/bin/pip install -r simulator/requirements.txt` (PyYAML이 들어 있다) |
| 3장 `다른 값` 1 이상 | chart 값 또는 원시 매니페스트가 바뀌었다 (누가 한쪽만 고침) | 그 줄을 보내 준다. **6장으로 가지 않는다** |
| 3장 `Error: ... parse error` · `nindent` | 템플릿 문법 · 들여쓰기 | `git pull`로 레포 그대로인지. 손으로 고쳤다면 `helm template --debug`로 줄 위치 확인 |
| 4.1 `diff` 줄에 Deployment 말고 다른 것도 있다 | 클러스터가 Git과 다르다 (예: 3.11 10장 뒤 undo 안 함, 손으로 `kubectl edit`) | 다른 줄을 보고 Git 쪽 값으로 맞춘다: `kubectl apply -f k8s/raw/<해당 파일>` 한 번 → 4.1 다시 |
| 6장 `conflict with "kubectl-client-side-apply"` (11/22 실제: HTTPRoute `.spec.parentRefs` · `.spec.rules`) | 그 필드를 다른 주인이 가지고 있고 값이 "다르다". atomic list(목록 전체가 값 하나)는 서버가 채운 기본값 때문에 같은 내용이어도 다르게 보인다. 5.2 dry-run은 이것을 못 잡는다 | 4.1 diff에 그 리소스가 없으면 결과는 같다 → release가 `failed`면 **`helm upgrade ... --take-ownership --force-conflicts --wait`** (6.2), 없으면 install에 `--force-conflicts`. diff에 보이면 값이 진짜 다른 것이니 먼저 확인. 7장처럼 넘겨받은 뒤 **값을 바꿀 때**도 예전 주인과 같이 가진 필드면 충돌한다 (실제: web `.spec.replicas`) → 그 실행에 `--force-conflicts` |
| 5.1에서 거절이 안 되고 성공처럼 보인다 | 이미 release `iot`가 있다 (`helm list -n iot`) | 6장이 끝난 상태다. 7장부터 |
| 6장 `Error: INSTALLATION FAILED: context deadline exceeded` | 5분 안에 롤링이 안 끝남 (이미지 · init · probe) | `ssh cp kubectl get pods -n iot` · `describe`. release는 `failed`로 남는다 (`helm status iot -n iot`, Helm 4에는 `helm list -a`가 없다). **uninstall 하지 않는다** (넘겨받은 리소스가 지워진다). 원인을 고친 뒤 `helm upgrade iot k8s/charts/iot-app -n iot --wait` |
| 7 · 8장 probe-loop 실패가 있다 | 롤링 중 끊김 | 3.9 · 3.10과 같은 방법 (실패 시각 · `where`). 값이 3.9 · 3.10 그대로인지 4.1로 확인 |
| 8장 `Rollback` 뒤 web이 3개로 남음 · checksum이 그대로 | rollback 대상 번호를 잘못 줌 | `helm history iot -n iot`로 REVISION 확인 후 `helm rollback iot <번호> -n iot --wait` |
| 9장 Job 이름이 `verify-` 로 끝남 · `generateName` 오류 | `kubectl apply`로 넣었다 | `kubectl create -f -` 를 쓴다 (generateName은 create만) |
| 9장 `16개 중 1x개 통과` | simulator가 켜져 있었음 (3.6) | `pkill -f 'python -m sim'` 후 다시 |
| `helm upgrade` 뒤 값이 기본값으로 돌아감 | `--set`은 그 실행에만 쓴다. 다음 upgrade에서 빼면 기본값 | 계속 쓸 값은 `values.yaml`에 적고 커밋한다 |
| 실수로 `kubectl apply -f deploy/raw/apps/` 함 | 원시 값으로 덮였다 (checksum 주석은 남음) | 4.1 diff → `helm upgrade iot k8s/charts/iot-app -n iot --wait` (conflict 나면 `--force-conflicts`) |

---

## 13. 결과 요약

### 완료 기준

| 확인 | 기준 | 어디서 |
| --- | --- | --- |
| chart 검사 | `helm lint` 두 번 **0 failed**, 렌더링 18개 | 3장 |
| 원시와 같은지 | `chart-vs-raw.py` **다른 값 0** | 3장 |
| 클러스터와 같은지 | `kubectl diff` = Deployment 3개 `checksum/config`만 | 4.1 |
| step4 값 | Secret 참조 **0**, Gateway 0, ECR 6 | 4.2 |
| 소유권 보호 | 그냥 install → **`invalid ownership metadata`** | 5.1 |
| **넘겨받기** | `--take-ownership` **deployed** (실제: 충돌 → `--force-conflicts`로 REVISION 2), 요청 **실패 0**, 18개 `Helm` · `iot` | 6장 |
| **upgrade** | ConfigMap 값 · checksum 바뀜, web 3 (실제: replicas 충돌 → `--force-conflicts`로 REVISION 4) | 7장 |
| **rollback** | ConfigMap · replicas · checksum이 REVISION 2로 (REVISION 5), upgrade + rollback 내내 **실패 0** | 8장 |
| 회귀 | verify **16/16**, SA `verify`, release 안 Job 0 | 9장 |
| 정리 | `stop-step.sh` 끝에 **`시간당 요금 없음`** | 11장 |

### 상태 (시작 → 끝)

| 항목 | 시작 (3.11 끝) | 끝 (3.13) |
| --- | --- | --- |
| 배포 방법 | `kubectl apply -f deploy/raw/...` | **`helm upgrade iot k8s/charts/iot-app -n iot`** |
| 배포 기록 | 없음 | release `iot` (`helm history`) |
| 되돌리기 | `rollout undo` (Deployment만) | **`helm rollback`** (ConfigMap · SA · PDB · Service · Gateway 포함) |
| 설정 변경 → Pod 재시작 | 손으로 `rollout restart` | **`checksum/config`** 로 자동 |
| 환경 차이 | 없음 (EC2만) | `values.yaml` (EC2) · `values-eks.yaml` (EKS, 렌더링 확인) |
| chart 밖 | Secret 3 · `iot-aws` · PVC | 그대로 + 네임스페이스 · `default` SA · GatewayClass |
| 앱 · 설정 값 | 3.11 그대로 | **같다** (다른 값 0, checksum 주석만 더함) |
| 측정 도구 | `probe-loop.sh` · `sa-check.sh` 등 | + **`chart-vs-raw.py`** |
| AWS | 변화 없음 | 변화 없음 |

### 실제 실행 결과 (실행 후 채움)

| 항목 | 결과 |
| --- | --- |
| 실행 날짜 | 2026-11-22 |
| 3장 lint · 렌더링 개수 · chart-vs-raw | 0 failed ×2, 18개, 원시 22 · chart 19 · **다른 값 0** |
| 4.1 kubectl diff (다른 줄) | Deployment 3개 `checksum/config`만 (`d56a…` ×2 · `1fe6…`), 종료 코드 1 |
| 4.2 step4 값 (Secret 참조 · Gateway · ECR) | 0 · 0 · 6 |
| 5.1 그냥 install 오류 · 5.2 dry-run | PDB `dashboard-api` `invalid ownership metadata` · `pending-install`, Error 없음 (단, SSA 충돌은 못 잡음) |
| 6장 `helm-take` 요청 · 실패 · 시간, 18개 Helm 표시 | 첫 실행 HTTPRoute `.spec.parentRefs` · `.spec.rules` conflict → `failed` REVISION 1 (758 · 실패 0). `upgrade --take-ownership --force-conflicts` → **deployed REVISION 2**, 1.3초 (738 · **실패 0**). 18개 표시: (6.3 후 채움) |
| 7장 upgrade (ConfigMap · checksum · web 3 · REVISION) | 첫 실행 web `.spec.replicas` conflict → REVISION 3 `failed` (ConfigMap · api/worker checksum `2268…`은 들어감, 1306 · 실패 0). `--force-conflicts` → **REVISION 4**, `step3.13`, web **3**, web checksum 그대로 |
| 8장 rollback (값 · REVISION 3) · `helm-up-back` 요청 · 실패 | |
| 9장 verify 결과 · SA · release 안 Job | |

다음 단계: **3.14 정리** (runbook · report, step3 · step4 차이표, AWS · EC2 삭제 후 고아 자원 0).
