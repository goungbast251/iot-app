# step4.0.4 따라 하기: chart를 ECR 이미지로 배포

3.13에서 Helm으로 넘겨받은 앱(`iot` release)을 **Docker Hub 이미지 → ECR 이미지(`eeb9afa`)**로 바꾼다. chart에서 바뀌는 것은 **이미지 주소 · 태그뿐**이고, 3.9의 롤링 설정(maxUnavailable 0)으로 **요청 실패 없이** 교체한다. 4.0.3에서 worker가 ECR에서 받을 수 있게 해 두었으므로 이제 앱 Pod가 실제로 ECR 이미지를 쓴다.

| 이번에 하는 것 | 결과 |
| --- | --- |
| chart 값 바꾸기 (커밋됨) | `image.tag` · `verify.tag` = **`eeb9afa`**, `image.registry`는 **chart 밖** (계정 ID → 스크립트가 넣음) |
| 렌더링으로 먼저 확인 | 바뀌는 줄은 **`image:` 줄뿐** (앱 3개 × init · 앱 컨테이너), registry가 없으면 렌더링이 **멈춘다** |
| `helm-upgrade.sh` (probe-loop와 함께) | 앱 3개 롤링, **probe-loop 실패 0**, release REVISION +1 |
| 모든 Pod가 ECR 이미지 | Pod 6개 이미지 `…dkr.ecr…/iot-*:eeb9afa`, `Pulled` 이벤트 6개 |
| `verify-job.sh` | **16/16**, verify 이미지도 ECR |

- 회색 상자 안의 명령을 **복사해서 붙여 넣고 Enter**만 누르면 된다. 명령은 **모두 WSL**에서 실행한다.
- 상자마다 **"이렇게 보이면 성공"** 출력이 있다. 다르면 8. 문제 해결에서 같은 증상을 찾는다.
- **클러스터를 켠다** (EC2 시간당 요금). 끝나면 6장에서 `stop-step.sh`로 정지한다.

> **이 문서의 출력은 11/23 실제 실행 결과다** (화면 그림과 같다). 결과는 9장 끝 표에 모았다.<br />
> 계정 ID(`111122223333`) · Pod 이름 · REVISION 번호 · 시각은 내 화면과 다르다. **굵은 글자**가 같으면 성공이다.<br />
> 화면 그림을 노션에 올릴 때 **계정 ID는 가린다.** 노드 공인 IP는 보여도 된다.

---

## 목차

- 0. 시작 전에
- 1. 바뀌는 값
- 2. 렌더링으로 먼저 확인 (`helm template` · diff · dry-run)
- 3. `helm upgrade` (probe-loop 실패 0)
- 4. 모든 Pod가 ECR 이미지인지
- 5. verify Job (16/16)
- 6. 단계를 마칠 때: 요금 멈추기
- 7. 요금
- 8. 문제 해결
- 9. 결과 요약

---

## 0. 시작 전에

```bash
cd ~/iot-cloud/iot-app
git pull
bash infra/step3/ec2/start-cluster.sh
```

1 ~ 2분 뒤:

| 항목 | 확인 (WSL) | 이렇게 나오면 됨 |
| --- | --- | --- |
| 노드 | `ssh cp kubectl get nodes` | 3대 **`Ready`** |
| 앱 | `ssh cp kubectl get pods -n iot` | 앱 3개 × 2 **`Running`** |
| release | `ssh cp helm history iot -n iot \| tail -n 1` | 마지막 줄 **`deployed`** (3.13 끝: `Rollback to 2`) |
| 지금 이미지 | `ssh cp "kubectl get deploy -n iot -o custom-columns=NAME:.metadata.name,IMAGE:.spec.template.spec.containers[0].image"` | **`goungbast251/iot-*:step2.4`** 3개 (Docker Hub) |
| 4.0.3 (노드 → ECR) | `bash infra/step4/node/ecr-pull-test.sh worker1` | **`Running`** · `Successfully pulled image` |
| 4.0.2 (ECR 이미지) | `aws ecr describe-images --repository-name iot-simulator --query 'imageDetails[?imageTags].imageTags[0]' --output text` | **`eeb9afa`** |
| 최신 코드 | `ls infra/step4/deploy` | `env.sh  helm-upgrade.sh  verify-job.sh` |
| simulator | WSL에서 `python -m sim`을 켜 두지 않는다 | 5장 verify가 스스로 보낸다 (켜져 있으면 스크립트가 끈다) |

> 클러스터를 막 켰다면 `ssh cp`가 새 공인 IP로 바뀌었는지 본다 (`start-cluster.sh`가 ssh_config를 다시 쓴다).

---

## 1. 바뀌는 값

`deploy/charts/iot-app/` (커밋에 들어 있다):

| 파일 | 전 (3.13 ~ 3.14) | 후 (4.0.4) | 이유 |
| --- | --- | --- | --- |
| `values.yaml` `image.registry` | `goungbast251` (Docker Hub) | **`""` (chart 밖)** | ECR 주소 = **계정 ID**. 3.6부터 계정 · 엔드포인트 값은 chart 밖(`iot-aws` ConfigMap)에 둔 것과 같은 규칙 |
| `values.yaml` `image.tag` | `step2.4` | **`eeb9afa`** | 4.0.2에서 ECR에 올린 커밋 (앱 3개 공통) |
| `values.yaml` `verify.tag` | `step3` | **`eeb9afa`** | verify 이미지도 같은 커밋 |
| `templates/_helpers.tpl` | `{{ .Values.image.registry }}/...` | **`required`** 로 감쌈 → `iot.registry` | registry를 빠뜨리면 **렌더링이 멈춘다** (빈 주소로 배포되지 않게) |
| `templates/verify-job.yaml` | `{{ .Values.image.registry }}` | `{{ include "iot.registry" . }}` | 같은 검사 |

```txt
              전                                        후
 goungbast251/iot-web:step2.4   ──helm upgrade──▶   111122223333.dkr.ecr.ap-northeast-2.amazonaws.com/iot-web:eeb9afa
 (Docker Hub, 공개, 익명 pull)                       (ECR, 비공개, 4.0.3 노드 역할 + 플러그인으로 pull)
```

registry는 **`infra/step4/deploy/helm-upgrade.sh`**가 넣는다:

| 스크립트가 하는 일 | 명령 |
| --- | --- |
| ECR 주소 만들기 | `aws sts get-caller-identity` → `<계정>.dkr.ecr.ap-northeast-2.amazonaws.com` |
| 이미지가 다 있는지 | `aws ecr describe-images` (4개 × 태그) — 없으면 **배포하지 않는다** |
| chart 복사 | `scp -r deploy/charts cp:k8s/` (3.13과 같다) |
| upgrade | `helm upgrade iot k8s/charts/iot-app -n iot --set image.registry=<ECR> --force-conflicts --wait --timeout 5m` |

> **`--force-conflicts`**: Deployment의 `image` 필드는 3.6의 `kubectl apply`와 Helm이 **같이 가진** 필드다 (3.13 6.2). 값을 바꾸면 3.13 7장처럼 `conflict`가 나므로 처음부터 Helm 쪽으로 가져온다.<br />
> **이제부터 배포는 `helm-upgrade.sh`로 한다.** `helm upgrade`를 손으로 치면 registry가 없어 렌더링에서 멈춘다 (2장에서 확인).

---

## 2. 렌더링으로 먼저 확인 (`helm template` · diff · dry-run)

바꾸기 전에 cp의 Helm으로 결과만 본다 (클러스터는 바뀌지 않는다):

```bash
REG=$(aws sts get-caller-identity --query Account --output text).dkr.ecr.ap-northeast-2.amazonaws.com
ssh cp 'rm -rf ~/k8s/charts' && scp -rq deploy/charts cp:k8s/
ssh cp "diff <(helm get manifest iot -n iot) <(helm template iot k8s/charts/iot-app -n iot --set image.registry=$REG) | grep '^[<>]'"
```

**이렇게 보이면 성공** — 바뀌는 줄은 **`image:` 줄 12개뿐** (`<` 지금 release 6, `>` 새 chart 6). 실제(11/23):

```txt
<           image: goungbast251/iot-dashboard-api:step2.4
>           image: 111122223333.dkr.ecr.ap-northeast-2.amazonaws.com/iot-dashboard-api:eeb9afa
<           image: goungbast251/iot-dashboard-api:step2.4
>           image: 111122223333.dkr.ecr.ap-northeast-2.amazonaws.com/iot-dashboard-api:eeb9afa
<           image: goungbast251/iot-sensor-worker:step2.4
>           image: 111122223333.dkr.ecr.ap-northeast-2.amazonaws.com/iot-sensor-worker:eeb9afa
<           image: goungbast251/iot-sensor-worker:step2.4
>           image: 111122223333.dkr.ecr.ap-northeast-2.amazonaws.com/iot-sensor-worker:eeb9afa
<           image: goungbast251/iot-web:step2.4
>           image: 111122223333.dkr.ecr.ap-northeast-2.amazonaws.com/iot-web:eeb9afa
<           image: goungbast251/iot-web:step2.4
>           image: 111122223333.dkr.ecr.ap-northeast-2.amazonaws.com/iot-web:eeb9afa
```

| 앱 | 이미지를 쓰는 곳 (2곳) |
| --- | --- |
| dashboard-api · sensor-worker | init container `check-dynamodb` (3.6, DynamoDB 확인) + 앱 컨테이너 |
| web | init container `render-nginx-conf` (nginx 설정 만들기) + 앱 컨테이너 |

> 앱마다 **init container도 같은 이미지**를 쓰므로 `image:`가 2번씩 바뀐다. **`image:` 줄 말고 다른 줄이 없으면** 된다. 다른 줄이 보이면 3장으로 가지 말고 멈춘다.

registry를 빠뜨리면 멈추는지:

```bash
ssh cp 'helm template iot k8s/charts/iot-app -n iot 2>&1 | grep -E "^Error|registry"'
```

**이렇게 보이면 성공** — **`Error`** 줄에 **`image.registry가 비어 있다`**. 실제(11/23):

```txt
Error: execution error at (iot-app/templates/web.yaml:28:20): image.registry가 비어 있다: bash infra/step4/deploy/helm-upgrade.sh 로 배포한다 (ECR 주소는 계정 ID라 chart 밖)
```

> Helm은 렌더링이 실패하면 끝에 `Use --debug flag to render out invalid YAML`을 붙인다 (어떤 실패든 붙는 안내). 그래서 마지막 줄만 보면 원인이 안 보인다 → `Error` 줄을 골라 본다.

API 서버까지 보내 보는 dry-run (저장하지 않는다):

```bash
ssh cp "helm upgrade iot k8s/charts/iot-app -n iot --set image.registry=$REG --force-conflicts --dry-run=server 2>&1 | grep -E '^(Release|STATUS|REVISION|Error)'"
```

**이렇게 보이면 성공** — **`STATUS: pending-upgrade`**, **`Error` 없음**. 실제(11/23):

```txt
Release "iot" has been upgraded. Happy Helming!
STATUS: pending-upgrade
REVISION: 6
```

> dry-run의 REVISION은 "다음 번호"다 (실제로 쌓이지 않는다). 내 화면에서는 3.13 끝 번호 + 1.

---

## 3. `helm upgrade` (probe-loop 실패 0)

3.13처럼 probe-loop(0.2초마다 `/api/sensors` · `/`)를 켜 두고 바꾼다:

```bash
GW="http://$(ssh -G worker1 | awk '/^hostname /{print $2}'):30080"
bash infra/step3/check/probe-loop.sh -d 240 -l ecr-upgrade -u "$GW" > /tmp/probe-ecr-upgrade.log 2>&1 & P=$!
sleep 5
bash infra/step4/deploy/helm-upgrade.sh
echo "probe-loop 끝날 때까지 기다림..."; wait $P
sed -n '/== probe-loop 결과/,$p' /tmp/probe-ecr-upgrade.log
```

**이렇게 보이면 성공** — 이미지 4개 **있음**, lint **`0 chart(s) failed`**, **`STATUS: deployed`**, Deployment 3개 **READY 2 · ECR 이미지**, probe-loop **실패 0**. 실제(11/23):

```txt
레지스트리 111122223333.dkr.ecr.ap-northeast-2.amazonaws.com · 앱 태그 eeb9afa · verify 태그 eeb9afa

== 1/4 ECR에 이미지가 있는지 (없으면 Pod가 ImagePullBackOff → 배포하지 않는다)
있음      iot-sensor-worker:eeb9afa
있음      iot-dashboard-api:eeb9afa
있음      iot-web:eeb9afa
있음      iot-simulator:eeb9afa

== 2/4 chart 복사 → cp:k8s/charts/iot-app (3.13과 같은 방법)
1 chart(s) linted, 0 chart(s) failed

== 3/4 helm upgrade iot (--force-conflicts --wait )
Release "iot" has been upgraded. Happy Helming!
STATUS: deployed
REVISION: 6

== 4/4 결과
NAME            READY   IMAGE
dashboard-api   2       111122223333.dkr.ecr.ap-northeast-2.amazonaws.com/iot-dashboard-api:eeb9afa
sensor-worker   2       111122223333.dkr.ecr.ap-northeast-2.amazonaws.com/iot-sensor-worker:eeb9afa
web             2       111122223333.dkr.ecr.ap-northeast-2.amazonaws.com/iot-web:eeb9afa
REVISION   UPDATED   STATUS       CHART           APP VERSION   DESCRIPTION
5          Sun Nov 22 14:04:49 2026   superseded   iot-app-0.1.0   step2.4   Rollback to 2
6          Mon Nov 23 05:10:43 2026   deployed     iot-app-0.1.0   step2.4   Upgrade complete
probe-loop 끝날 때까지 기다림...
== probe-loop 결과 (ecr-upgrade) ==
주소      http://<worker1 공인 IP>:30080
시간      14:10:32 ~ 14:14:32
/api/sensors  요청 549 · 실패 0
/             요청 549 · 실패 0
합계          요청 1098 · 실패 0
```

| 보이는 것 | 뜻 |
| --- | --- |
| **`실패 0`** | 앱 3개 × 2 Pod가 모두 새 이미지로 바뀌는 동안 요청이 하나도 실패하지 않았다 (3.9: maxUnavailable 0 · readiness · preStop) |
| READY **2** · 이미지 `…dkr.ecr…:eeb9afa` | 새 Pod가 ECR에서 이미지를 받아 Ready가 됐다 (4.0.3이 없으면 여기서 `ImagePullBackOff`, 옛 Pod가 그대로 남아 서비스는 계속된다) |
| `APP VERSION step2.4` | `Chart.yaml`의 `appVersion` 표시일 뿐 (이미지와 상관없음). 4.0.5에서 chart를 옮길 때 정리한다 |
| REVISION +1 `Upgrade complete` | 되돌릴 때는 바로 앞 번호로 `helm rollback` (8장) |
| history 시각 (`05:10:43`) | Helm은 UTC로 적는다 → 한국 시각 14:10:43, probe-loop 시간(14:10:32 ~ 14:14:32) 안이다 |

---

## 4. 모든 Pod가 ECR 이미지인지

```bash
ssh cp 'APPS="app.kubernetes.io/name in (dashboard-api,sensor-worker,web)"
        kubectl get pods -n iot -l "$APPS" -o custom-columns=POD:.metadata.name,NODE:.spec.nodeName,READY:.status.containerStatuses[0].ready,IMAGE:.spec.containers[0].image
        echo "Docker Hub 이미지 앱 Pod: $(kubectl get pods -n iot -l "$APPS" -o jsonpath="{.items[*].spec.containers[*].image}" | tr " " "\n" | grep -c goungbast251)"
        echo "ECR에서 받은 이벤트: $(kubectl get events -n iot --field-selector reason=Pulled -o custom-columns=M:.message --no-headers | grep -c dkr.ecr)"'
```

**이렇게 보이면 성공** — Pod **6개** 모두 `true` · **ECR 이미지**, worker1 · worker2에 나뉨, Docker Hub **0**, ECR 이벤트 **12 안팎**. 실제(11/23):

```txt
POD                             NODE      READY   IMAGE
dashboard-api-56cd54686d-fr8zx   worker1   true    111122223333.dkr.ecr.ap-northeast-2.amazonaws.com/iot-dashboard-api:eeb9afa
dashboard-api-56cd54686d-pqq4v   worker2   true    111122223333.dkr.ecr.ap-northeast-2.amazonaws.com/iot-dashboard-api:eeb9afa
sensor-worker-7b7c868c84-7rpfg   worker2   true    111122223333.dkr.ecr.ap-northeast-2.amazonaws.com/iot-sensor-worker:eeb9afa
sensor-worker-7b7c868c84-xqlwl   worker1   true    111122223333.dkr.ecr.ap-northeast-2.amazonaws.com/iot-sensor-worker:eeb9afa
web-5cc45b6b8c-ttnzc             worker1   true    111122223333.dkr.ecr.ap-northeast-2.amazonaws.com/iot-web:eeb9afa
web-5cc45b6b8c-x2ww5             worker2   true    111122223333.dkr.ecr.ap-northeast-2.amazonaws.com/iot-web:eeb9afa
Docker Hub 이미지 앱 Pod: 0
ECR에서 받은 이벤트: 12
```

- `ECR에서 받은 이벤트`는 Pod 이벤트(1시간 보관)의 `Pulled` 중 ECR 주소를 센다. Pod 6개 × (init container + 앱 컨테이너) = **12** (2장 diff가 12줄인 것과 같은 이유). 노드에 이미 있던 이미지는 `already present`로 나와 빠질 수 있다 → **8 ~ 12면 된다**.
- 앱 Pod만 센다 (3.x의 끝난 verify Pod는 Docker Hub 이미지라 빼야 한다).
- 노드가 나뉜 것은 3.10 topologySpread 그대로다 (chart 값은 바뀌지 않았다).

화면도 본다 (브라우저): `http://<worker1 공인 IP>:30080` — 대시보드가 3.x와 같이 뜨고 센서 목록이 보이면 된다.

---

## 5. verify Job (16/16)

3.13 9장과 같다. registry만 스크립트가 넣는다:

```bash
bash infra/step4/deploy/verify-job.sh
```

**이렇게 보이면 성공** — **`16개 중 16개 통과`**, Job **`Complete`**, verify 이미지 **ECR `iot-simulator:eeb9afa`**. 실제(11/23):

```txt
simulator 꺼짐
job.batch/verify-8x6vg
결과 파일: /results/verify-20261123T051559Z.log (노드 worker2, uid 10001)
결과: 16개 중 16개 통과
-rw-r--r--. 1 10001 10001 2767 Nov 19 15:48 verify-20261119T154446Z.log
-rw-r--r--. 1 10001 10001 2767 Nov 19 15:54 verify-20261119T155054Z.log
-rw-r--r--. 1 10001 10001 2767 Nov 22 11:54 verify-20261122T115137Z.log
-rw-r--r--. 1 10001 10001 2767 Nov 22 14:09 verify-20261122T140628Z.log
-rw-r--r--. 1 10001 10001 2767 Nov 23 05:19 verify-20261123T051559Z.log
NAME           STATUS
verify-8x6vg   <none>
POD                  NODE      IMAGE
verify-8x6vg-9qb8s   worker2   111122223333.dkr.ecr.ap-northeast-2.amazonaws.com/iot-simulator:eeb9afa
```

| 확인 | 뜻 |
| --- | --- |
| 16/16 | 수집 → 판정 → 저장 → 알림 → 조회 흐름이 **ECR 이미지로도 3.x와 같다** (같은 코드 · 같은 시나리오) |
| verify 이미지 ECR | 확인 도구까지 ECR → **EKS(운영)에서도 같은 이미지로 같은 검증**을 할 수 있다 |

> 실제 실행 때 STATUS가 `<none>`이었다: 로그가 끝나자마자 상태를 읽어 Job이 `Complete`로 바뀌기 직전이었다 (결과는 16/16). 커밋 `18be2d5`부터 스크립트가 `kubectl wait --for=condition=Complete`(최대 60초) 뒤에 상태를 보여 주므로 지금 받으면 **`Complete`**로 나온다.

---

## 6. 단계를 마칠 때: 요금 멈추기

```bash
bash infra/step3/stop-step.sh
```

**이렇게 보이면 성공** — 끝에 **`시간당 요금 없음`** (3.x와 같다). 다시 켜면 앱은 ECR 이미지로 그대로 뜬다 (노드에 이미지가 남아 있고, 없으면 4.0.3 방식으로 다시 받는다).

---

## 7. 요금

| 항목 | 요금 |
| --- | --- |
| ECR → worker pull (같은 리전) | 데이터 전송 요금 없음 |
| ECR 저장 | 4.0.2와 같음 (새 이미지 없음) |
| verify Job · probe-loop | 앱 쪽 요청 몇 천 건 (SQS · DynamoDB 쓴 만큼, 몇 원 수준) |
| **EC2 3대 (켜 둔 동안)** | 시간당 → 6장에서 정지 |

---

## 8. 문제 해결

| 증상 | 원인 | 해결 |
| --- | --- | --- |
| 2장 diff에 `image:` 말고 다른 줄 | chart가 이미지 말고도 바뀌었거나 release가 3.13 상태가 아님 | 멈추고 그 줄을 본다. `git log -- deploy/charts`로 바뀐 커밋 확인 |
| 2장 · 3장 `image.registry가 비어 있다` | `helm upgrade`를 손으로 쳐서 registry가 없다 | `bash infra/step4/deploy/helm-upgrade.sh` 로 한다 |
| 3장 `없음 iot-...:eeb9afa` | ECR에 그 태그가 없다 | 4.0.2 `push-images.sh` · `values.yaml` 태그 확인 |
| 3장 `conflict ... .spec.template.spec.containers` | `--force-conflicts`가 빠졌다 | 스크립트로 다시 (스크립트에는 들어 있다) |
| 3장 `UPGRADE FAILED: context deadline exceeded`, Pod `ImagePullBackOff` | worker가 ECR에서 못 받는다 (4.0.3 역할 · 플러그인) | 옛 Pod가 남아 서비스는 계속된다. `bash infra/step4/node/ecr-pull-test.sh worker1`로 4.0.3 확인 → 고친 뒤 `helm-upgrade.sh` 다시, 또는 8장 아래 되돌리기 |
| 3장 probe-loop `실패` 몇 건 | 롤링 중 끊김 | `grep '실패  ' /tmp/probe-ecr-upgrade.log`로 시각 · 경로 확인 (3.9 · 3.10 방법) |
| 4장 Docker Hub 이미지 앱 Pod가 1 이상 | 롤링이 덜 끝남 | 1분 뒤 다시. 계속이면 `ssh cp kubectl rollout status -n iot deploy/<이름>` |
| 5장 16/16이 아님 | 앱 문제 또는 simulator가 켜져 있었음 | 로그 파일 이름으로 3.7 방법대로 실패 TC 확인. 이미지 탓인지 보려면 되돌린 뒤 같은 verify |

**되돌리기** (Docker Hub 이미지로):

```bash
ssh cp 'helm history iot -n iot | tail -n 3; helm rollback iot -n iot --wait --timeout 5m 2>&1 | tail -n 1'
```

숫자를 빼면 바로 앞 REVISION(`Rollback to 2`, Docker Hub `step2.4`)으로 돌아간다. 3.13 8장처럼 롤링으로 바뀌어 무중단이다. 단, chart 파일(`values.yaml`)은 Git에 그대로 ECR이므로 **다음 `helm-upgrade.sh`는 다시 ECR**로 간다.

---

## 9. 결과 요약

| 확인 | 결과 | 장 |
| --- | --- | --- |
| 바뀌는 값 | `image.tag` · `verify.tag` = `eeb9afa`, registry는 chart 밖 (`required`) | 1장 |
| 렌더링 diff | **`image:` 줄만** 바뀜 (전 6 · 후 6), registry 없으면 렌더링 멈춤, dry-run `Error` 없음 | 2장 |
| upgrade | `STATUS: deployed`, Deployment 3개 READY 2 · ECR 이미지 | 3장 |
| 무중단 | probe-loop **실패 0** | 3장 |
| Pod | 6개 모두 ECR `eeb9afa`, Docker Hub 0 | 4장 |
| verify | **16/16**, verify 이미지 ECR | 5장 |
| 요금 | `stop-step.sh` → 시간당 없음 | 6장 |

### 상태 (시작 → 끝)

| 항목 | 시작 (4.0.3 끝) | 끝 (4.0.4) |
| --- | --- | --- |
| 앱 이미지 | Docker Hub `goungbast251/iot-*:step2.4` | **ECR `…/iot-*:eeb9afa`** |
| verify 이미지 | Docker Hub `iot-simulator:step3` | **ECR `iot-simulator:eeb9afa`** |
| chart `image.registry` | `goungbast251` | **chart 밖** (`helm-upgrade.sh`가 넣음) |
| release `iot` | 3.13 끝 REVISION (`Rollback to 2`) | **+1 `Upgrade complete`** |
| 배포 방법 | `helm upgrade iot k8s/charts/iot-app -n iot` | **`bash infra/step4/deploy/helm-upgrade.sh`** |
| 클러스터 | 정지 | 정지 (6장) |

### 실제 실행 결과 (실행 후 채움)

| 항목 | 결과 |
| --- | --- |
| 실행 날짜 | 2026-11-23 (KST 14시대) |
| 2장 diff 줄 수 · dry-run | `image:` 줄 **12개**만 (전 6 · 후 6), registry 없으면 `web.yaml:28:20`에서 멈춤, dry-run `pending-upgrade` · Error 없음 |
| 3장 REVISION · 걸린 시간 | 5 → **6** `Upgrade complete` (14:10:43), probe-loop 4분 안에 끝 |
| 3장 probe-loop 요청 · 실패 | 1098건 (`/api/sensors` 549 · `/` 549) · **실패 0** |
| 4장 Pod 이미지 · Docker Hub 수 | 6개 모두 ECR `eeb9afa` (worker1 3 · worker2 3), Docker Hub **0**, ECR Pulled 이벤트 12 |
| 5장 verify | **16/16**, `iot-simulator:eeb9afa` (ECR) · worker2 |

다음 단계: **4.0.5 chart를 `iot-manifests`로 이동 · EKS 넘길 준비** (`iot-manifests` 예전 뼈대 정리, chart 옮기기, 새 위치에서 설치해도 변화 0, `values-eks.yaml`을 같은 ECR 주소 · 태그로).
