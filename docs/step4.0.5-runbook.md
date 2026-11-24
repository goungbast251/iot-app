# step4.0.5 chart를 iot-manifests로 이동 · EKS 넘길 준비

4.0.4에서 ECR 이미지로 검증한 chart를 **`iot-manifests` 레포로 옮긴다.** 앞으로 chart와 배포 값은 `iot-manifests` 한 곳에만 있고, `iot-app`은 코드 · 이미지 · 배포 스크립트만 가진다. 옮긴 chart로 다시 배포해도 **클러스터는 바뀌지 않아야** 한다 (REVISION만 +1, Pod 그대로).

| 이번에 하는 것 | 결과 |
| --- | --- |
| `iot-manifests` 정리 (커밋됨) | 옛 뼈대(Kustomize · KEDA · Argo CD) 삭제, **`charts/iot-app`** 추가 |
| 값 정리 (커밋됨) | ECR 주소를 **`values.yaml` 한 곳**에 (EC2 · EKS 공통), `--set` 없음 |
| `iot-app` 정리 (커밋됨) | `deploy/charts` 삭제, 배포 스크립트가 **`../iot-manifests/charts`**를 본다 |
| `check-chart.sh` | 지금 release와 **차이 0줄**, EKS 값은 이미지 같고 Secret · Gateway만 빠짐 |
| `helm-upgrade.sh` | REVISION +1 (`iot-manifests@<커밋>`), **Pod 그대로**, probe-loop 실패 0 |
| `verify-job.sh` | **16/16** |

- 회색 상자 안의 명령을 **복사해서 붙여 넣고 Enter**만 누르면 된다. 명령은 **모두 WSL**에서 실행한다.
- 상자마다 **"이렇게 보이면 성공"** 출력이 있다. 다르면 8. 문제 해결에서 같은 증상을 찾는다.
- **클러스터를 켠다** (EC2 시간당 요금). 끝나면 6장에서 `stop-step.sh`로 정지한다.

> **이 문서의 출력은 11/24 실제 실행 결과다** (화면 그림과 같다). 결과는 9장 끝 표에 모았다.<br />
> 계정 ID(`111122223333`) · Pod 이름 · 커밋 · 시각은 내 화면과 다르다. **굵은 글자**가 같으면 성공이다.<br />
> 화면 그림을 노션에 올릴 때 **계정 ID는 가린다.** 노드 공인 IP는 보여도 된다.

---

## 목차

0. 시작 전에
1. 바뀌는 것
2. 배포 전에 확인 (`check-chart.sh`)
3. 옮긴 chart로 `helm upgrade` (Pod 그대로)
4. verify Job (16/16)
5. 앞으로 새 이미지를 배포하는 방법
6. 단계를 마칠 때: 요금 멈추기
7. 요금
8. 문제 해결
9. 결과 요약

---

## 0. 시작 전에

두 레포를 **같은 폴더에 나란히** 둔다 (`~/iot-cloud/iot-app`, `~/iot-cloud/iot-manifests`). 스크립트는 `iot-app` 옆의 `../iot-manifests`를 본다.

```bash
cd ~/iot-cloud
ls -d iot-manifests 2>/dev/null || git clone https://github.com/goungbast251/iot-manifests.git
git -C iot-manifests pull
cd iot-app
git pull
bash infra/step3/ec2/start-cluster.sh
```

1 ~ 2분 뒤:

| 항목 | 확인 (WSL) | 이렇게 나오면 됨 |
| --- | --- | --- |
| 노드 | `ssh cp kubectl get nodes` | 3대 **`Ready`** |
| 앱 | `ssh cp kubectl get pods -n iot` | 앱 3개 × 2 **`Running`** |
| release | `ssh cp helm history iot -n iot \| tail -n 1` | **`6 ... deployed ... Upgrade complete`** (4.0.4 끝) |
| iot-manifests | `git -C ../iot-manifests log --oneline -1` | **`585ed0d step4.0.5: chart를 iot-app에서 옮김 ...`** |
| iot-manifests 폴더 | `ls ../iot-manifests ../iot-manifests/charts/iot-app` | `README.md  charts` / `Chart.yaml  templates  values-eks.yaml  values.yaml` |
| iot-app | `ls deploy infra/step4/deploy` | `kubectl  raw` (**`charts` 없음**) / `check-chart.sh  env.sh  helm-upgrade.sh  verify-job.sh` |
| simulator | WSL에서 `python -m sim`을 켜 두지 않는다 | 4장 verify가 스스로 보낸다 |

> 클러스터를 막 켰다면 `ssh cp`가 새 공인 IP로 바뀌었는지 본다 (`start-cluster.sh`가 ssh_config를 다시 쓴다).

---

## 1. 바뀌는 것

### 1.1 레포 구조

```txt
 전 (4.0.4)                                   후 (4.0.5)
 iot-app/                                     iot-app/
 ├── deploy/charts/iot-app/  ← chart          ├── deploy/{kubectl,raw}/   (chart 없음)
 ├── deploy/{kubectl,raw}/                    └── infra/step4/deploy/     배포 스크립트 → ../iot-manifests/charts
 └── infra/step4/deploy/
                                              iot-manifests/
 iot-manifests/  (11/18 뼈대, 빈 폴더뿐)      ├── charts/iot-app/         ← chart (여기 한 곳)
 ├── base/ · overlays/aws/   Kustomize         │   ├── Chart.yaml
 ├── addons/keda/ 외 3개                       │   ├── values.yaml         EC2 개발/테스트 (기본값)
 └── apps/children/          Argo CD           │   ├── values-eks.yaml     EKS 운영 (다른 것만)
                                              │   └── templates/
                                              └── README.md               배포 규칙
```

| 지운 것 | 이유 |
| --- | --- |
| `base/` · `overlays/` | 3.12에서 Kustomize 대신 Helm으로 정했다 |
| `addons/keda` | KEDA 안 씀 (4.0) |
| `apps/children` · README의 Argo CD 규칙 | Argo CD 안 씀 → EC2 · EKS 모두 `helm upgrade` 스크립트로 배포 |
| `addons/` 나머지 3개 | 빈 폴더. EKS 단계에서 필요할 때 다시 만든다 |
| `.gitignore`의 `charts/` | 이 줄이 있으면 chart가 Git에 안 올라간다 |
| `iot-app/deploy/charts` | chart가 두 곳에 있으면 어느 쪽이 진짜인지 헷갈린다 |

### 1.2 chart 값

| 파일 | 전 (4.0.4) | 후 (4.0.5) | 이유 |
| --- | --- | --- | --- |
| `values.yaml` `image.registry` | `""` (스크립트가 `--set`) | **`111122223333.dkr.ecr.ap-northeast-2.amazonaws.com`** | EC2 · EKS가 같은 계정 · 같은 ECR → 한 곳에. private 레포, 주소는 비밀이 아니다 |
| `values-eks.yaml` `image.registry` | `123456789012...` (자리 표시) | **삭제** | 이미지는 `values.yaml` 그대로 = EC2에서 검증한 이미지가 운영에 간다 |
| `values-eks.yaml` 나머지 | `aws.useSecret: false`, `gateway.enabled: false` | 그대로 | EKS는 Pod Identity(Secret 키 없음), 입구는 EKS 단계에서 (ALB 등) |
| `Chart.yaml` `version` | `0.1.0` | **`0.2.0`** | 기본값을 바꿨다 (라벨에는 안 들어가므로 Pod는 바뀌지 않는다) |
| `Chart.yaml` `appVersion` | `step2.4` | **`eeb9afa`** | 4.0.4에서 남긴 표시 정리 = `image.tag`와 같게 |
| `_helpers.tpl` `required` | 메시지: `helm-upgrade.sh로 배포한다` | 메시지: `values.yaml의 image.registry를 확인한다` | 빈 주소면 렌더링을 멈추는 검사는 그대로 |

### 1.3 배포 스크립트 (`iot-app/infra/step4/deploy/`)

| 파일 | 바뀐 것 |
| --- | --- |
| `env.sh` | chart 위치 `MANIFESTS=../iot-manifests`. `iot-manifests/charts`에 **커밋 안 한 변경이 있으면 멈춘다** (배포한 chart = Git에 있는 chart) |
| `helm-upgrade.sh` | `--set image.registry` 대신 **`values.yaml` 주소가 지금 계정인지 확인**. `--reset-values`, `--description iot-manifests@<커밋>` |
| `verify-job.sh` | `--set image.registry` 삭제 |
| **`check-chart.sh`** (새로) | 배포 전 확인: 값 · lint · 지금 release와 차이 · EC2/EKS 렌더링 비교 (클러스터는 바꾸지 않는다) |

> **`--reset-values`**: `helm upgrade`에 값(`--set` · `-f`)을 하나도 안 주면 Helm은 **지난 release의 값을 이어받는다.** 4.0.4에서 `--set image.registry=...`로 넣은 값이 계속 따라오지 않게, 이번부터는 chart의 `values.yaml`만 쓰도록 끊는다. 3장 끝에서 `--set 으로 넣은 값: null`로 확인한다.

---

## 2. 배포 전에 확인 (`check-chart.sh`)

```bash
bash infra/step4/deploy/check-chart.sh
```

**이렇게 보이면 성공** — 1/4 모두 **같음 · 있음**, lint 2개 **`0 chart(s) failed`**, 3/4 **`차이 0줄`**, 4/4 이미지 **EC2 = EKS**, EKS는 **secretRef 0 · gateway 0**. 실제(11/24):

```txt
chart iot-manifests@585ed0d (../iot-manifests/charts/iot-app)

== 1/4 값 확인
같음 image.registry               = 지금 계정 ECR
같음 image.tag                    = appVersion (eeb9afa)
있음 iot-sensor-worker:eeb9afa    ECR
있음 iot-dashboard-api:eeb9afa    ECR
있음 iot-web:eeb9afa              ECR
있음 iot-simulator:eeb9afa        ECR

== 2/4 chart 복사 → cp:k8s/charts/iot-app
lint EC2 값  1 chart(s) linted, 0 chart(s) failed
lint EKS 값  1 chart(s) linted, 0 chart(s) failed

== 3/4 지금 release ↔ 새 chart (옮기기만 했으면 0줄)
차이 0줄 (빈 줄 2줄은 빼고 비교)

== 4/4 EC2 값 ↔ EKS 값 렌더링
             EC2   EKS
image        3     3
secretRef    4     0
gateway      3     0
Deployment   3     3
이미지: EC2와 EKS가 같다
111122223333.dkr.ecr.ap-northeast-2.amazonaws.com/iot-dashboard-api:eeb9afa
111122223333.dkr.ecr.ap-northeast-2.amazonaws.com/iot-sensor-worker:eeb9afa
111122223333.dkr.ecr.ap-northeast-2.amazonaws.com/iot-web:eeb9afa
```

| 보이는 것 | 뜻 |
| --- | --- |
| `image.registry` **같음** | Git에 적은 ECR 주소가 지금 로그인한 계정의 ECR이다 (다른 계정으로 배포하면 여기서 멈춘다) |
| `image.tag` = `appVersion` | `helm history`의 APP VERSION이 실제 이미지 태그와 같다 |
| **`차이 0줄`** | 지금 돌고 있는 release(REVISION 6, 4.0.4 chart + `--set`)와 옮긴 chart의 렌더링이 **내용이 같다** → 3장 upgrade는 클러스터를 바꾸지 않는다 |
| `빈 줄 2줄은 빼고 비교` | Helm이 release에 저장한 manifest(`helm get manifest`)에는 문서 사이 빈 줄이 2개 더 있다. 빈 줄은 YAML 내용이 아니므로 빼고 비교한다 (처음 실행 때 이 2줄이 `차이 2줄 <`로 보였다) |
| image 3 = 3, **이미지가 같다** | EKS에도 EC2에서 검증한 그 이미지(`eeb9afa`)가 간다 |
| secretRef **4 → 0** | EC2는 dashboard-api · sensor-worker의 init container · 앱 컨테이너 4곳이 Secret 키를 쓴다. EKS는 Pod Identity라 0 |
| gateway **3 → 0** | EnvoyProxy · Gateway · HTTPRoute (3.8 입구)는 EC2에서만. EKS 입구는 EKS 단계에서 정한다 |

> 3/4에 차이가 보이면 3장으로 가지 말고 멈춘다 (8장). 차이 내용은 cp의 `/tmp/chart-diff.txt`에 남는다.

---

## 3. 옮긴 chart로 `helm upgrade` (Pod 그대로)

지금 Pod 이름을 적어 두고, probe-loop를 켠 채 배포한 뒤 다시 비교한다:

```bash
APPS='app.kubernetes.io/name in (dashboard-api,sensor-worker,web)'
ssh cp "kubectl get pods -n iot -l '$APPS' -o name | sort" > /tmp/pods-before.txt
GW="http://$(ssh -G worker1 | awk '/^hostname /{print $2}'):30080"
bash infra/step3/check/probe-loop.sh -d 90 -l manifests-move -u "$GW" > /tmp/probe-manifests-move.log 2>&1 & P=$!
sleep 5
bash infra/step4/deploy/helm-upgrade.sh
echo "probe-loop 끝날 때까지 기다림..."; wait $P
sed -n '/== probe-loop 결과/,$p' /tmp/probe-manifests-move.log
ssh cp "kubectl get pods -n iot -l '$APPS' -o name | sort" > /tmp/pods-after.txt
diff /tmp/pods-before.txt /tmp/pods-after.txt && echo "Pod 그대로 $(wc -l < /tmp/pods-after.txt)개"
```

**이렇게 보이면 성공** — **`STATUS: deployed`**, REVISION **7** · CHART **`iot-app-0.2.0`** · APP VERSION **`eeb9afa`** · DESCRIPTION **`iot-manifests@585ed0d`**, **`--set 으로 넣은 값: null`**, probe-loop **실패 0**, **`Pod 그대로 6개`**. 실제(11/24):

```txt
chart iot-manifests@585ed0d · 레지스트리 111122223333.dkr.ecr.ap-northeast-2.amazonaws.com · 앱 태그 eeb9afa · verify 태그 eeb9afa

== 1/4 ECR에 이미지가 있는지 (없으면 Pod가 ImagePullBackOff → 배포하지 않는다)
있음      iot-sensor-worker:eeb9afa
있음      iot-dashboard-api:eeb9afa
있음      iot-web:eeb9afa
있음      iot-simulator:eeb9afa

== 2/4 chart 복사 → cp:k8s/charts/iot-app (3.13과 같은 방법)
1 chart(s) linted, 0 chart(s) failed

== 3/4 helm upgrade iot (--reset-values --force-conflicts --wait )
Release "iot" has been upgraded. Happy Helming!
STATUS: deployed
REVISION: 7

== 4/4 결과
NAME            READY   IMAGE
dashboard-api   2       111122223333.dkr.ecr.ap-northeast-2.amazonaws.com/iot-dashboard-api:eeb9afa
sensor-worker   2       111122223333.dkr.ecr.ap-northeast-2.amazonaws.com/iot-sensor-worker:eeb9afa
web             2       111122223333.dkr.ecr.ap-northeast-2.amazonaws.com/iot-web:eeb9afa
6          Mon Nov 23 05:10:43 2026   superseded   iot-app-0.1.0   step2.4   Upgrade complete
7          Tue Nov 24 00:49:09 2026   deployed     iot-app-0.2.0   eeb9afa   iot-manifests@585ed0d
--set 으로 넣은 값: null
probe-loop 끝날 때까지 기다림...
== probe-loop 결과 (manifests-move) ==
주소      http://<worker1 공인 IP>:30080
시간      09:48:55 ~ 09:50:25
/api/sensors  요청 209 · 실패 0
/             요청 209 · 실패 0
합계          요청 418 · 실패 0
Pod 그대로 6개
```

| 보이는 것 | 뜻 |
| --- | --- |
| REVISION **7**, `iot-app-0.2.0` · `eeb9afa` | release는 새 chart(iot-manifests)를 기록했다. 되돌릴 때 이 번호를 쓴다 |
| DESCRIPTION **`iot-manifests@585ed0d`** | 어느 커밋의 chart로 배포했는지 history에 남는다 (4.0.4까지는 `Upgrade complete`뿐) |
| **`--set 으로 넣은 값: null`** | 이제 release 값은 Git의 `values.yaml`뿐이다 (`--reset-values`) |
| **`Pod 그대로 6개`** | 렌더링이 같으니(2장 `차이 0줄`) Deployment가 바뀌지 않아 **롤링이 일어나지 않았다.** `diff`가 아무것도 출력하지 않은 것 |
| probe-loop 실패 0 | 옮기는 동안 서비스에 영향 없음 |

> REVISION 6 줄의 `step2.4`는 4.0.4 때 `Chart.yaml`에 남아 있던 표시다 (기록이라 바뀌지 않는다).

---

## 4. verify Job (16/16)

```bash
bash infra/step4/deploy/verify-job.sh
```

**이렇게 보이면 성공** — **`16개 중 16개 통과`**, Job **`Complete`**, verify 이미지 **ECR `iot-simulator:eeb9afa`**. 실제(11/24):

```txt
simulator 꺼짐
job.batch/verify-mjvxx
결과 파일: /results/verify-20261124T005107Z.log (노드 worker2, uid 10001)
결과: 16개 중 16개 통과
-rw-r--r--. 1 10001 10001 2767 Nov 19 15:48 verify-20261119T154446Z.log
-rw-r--r--. 1 10001 10001 2767 Nov 19 15:54 verify-20261119T155054Z.log
-rw-r--r--. 1 10001 10001 2767 Nov 22 11:54 verify-20261122T115137Z.log
-rw-r--r--. 1 10001 10001 2767 Nov 22 14:09 verify-20261122T140628Z.log
-rw-r--r--. 1 10001 10001 2767 Nov 23 05:19 verify-20261123T051559Z.log
-rw-r--r--. 1 10001 10001 2767 Nov 24 00:54 verify-20261124T005107Z.log
NAME           STATUS
verify-mjvxx   Complete
POD                  NODE      IMAGE
verify-mjvxx-2qprv   worker2   111122223333.dkr.ecr.ap-northeast-2.amazonaws.com/iot-simulator:eeb9afa
```

> verify Job은 3장에서 cp에 복사한 chart(= iot-manifests)로 렌더링한다. `--set` 없이도 ECR 주소가 들어갔으면 `values.yaml` 값이 쓰인 것이다.

---

## 5. 앞으로 새 이미지를 배포하는 방법

이번 단계로 흐름이 정해졌다 (`iot-manifests/README.md`에도 적었다). **지금 실행하지 않는다.**

```txt
 iot-app (코드)                  ECR                     iot-manifests (배포 상태)            클러스터
 커밋 ─▶ push-images.sh ───▶ iot-*:<새 커밋> ──┐     values.yaml image.tag · verify.tag
       (4.0.2)                                  └──▶  Chart.yaml appVersion  = <새 커밋>
                                                      커밋 · push ─────────────────────▶ EC2: check-chart.sh → helm-upgrade.sh → verify-job.sh
                                                                                        EKS: 같은 chart + -f values-eks.yaml (4.1~)
```

| 할 일 | 어디서 |
| --- | --- |
| 1. 이미지 만들고 올리기 | `iot-app`: `bash infra/step4/ecr/push-images.sh` → 새 태그 (커밋 앞 7자리) |
| 2. 태그 바꾸기 (3곳) | `iot-manifests`: `values.yaml` `image.tag` · `verify.tag`, `Chart.yaml` `appVersion` → 커밋 · push |
| 3. 개발/테스트에서 확인 | `iot-app`: `check-chart.sh`(차이 = `image:` 줄만) → `helm-upgrade.sh` → `verify-job.sh` 16/16 |
| 4. 운영 | EKS에 같은 커밋의 chart (4.1부터) |

---

## 6. 단계를 마칠 때: 요금 멈추기

```bash
bash infra/step3/stop-step.sh
```

**이렇게 보이면 성공** — 끝에 **`시간당 요금 없음`** (3.x와 같다).

---

## 7. 요금

| 항목 | 요금 |
| --- | --- |
| GitHub 레포 정리 · chart 이동 | 없음 |
| `check-chart.sh` · upgrade (Pod 변화 없음) | 없음 (ECR pull도 일어나지 않는다) |
| verify Job · probe-loop | 앱 쪽 요청 몇 백 ~ 천 건 (몇 원 수준) |
| **EC2 3대 (켜 둔 동안)** | 시간당 → 6장에서 정지 |

---

## 8. 문제 해결

| 증상 | 원인 | 해결 |
| --- | --- | --- |
| `../iot-manifests/charts/iot-app/values.yaml 이 없다` | `iot-manifests`가 `iot-app` 옆에 없다 | 0장 `git clone` (`~/iot-cloud/iot-manifests`). 다른 곳에 있으면 `MANIFESTS=<경로> bash ...` |
| `iot-manifests/charts 에 커밋하지 않은 변경이 있다` | chart를 고치고 커밋하지 않았다 | 커밋 · push 한 뒤 다시 (배포한 chart = Git의 chart) |
| `다름 image.registry` | 다른 AWS 계정으로 로그인했거나 `values.yaml` 주소가 틀렸다 | `aws sts get-caller-identity` 확인 |
| `다름 image.tag ≠ appVersion` | 태그를 한 곳만 바꿨다 | 5장 2번: 3곳을 같은 태그로 |
| 2장 3/4 `차이`가 0이 아님 | release가 4.0.4 끝(REVISION 6)이 아니거나 chart가 옮기면서 바뀌었다 | cp `/tmp/chart-diff.txt` 확인. `image:` 줄만이면 태그 차이, 다른 줄이면 멈추고 `git -C ../iot-manifests log -p -- charts` |
| `image.registry가 비어 있다` | `values.yaml`의 registry가 비었다 | `iot-manifests` 최신인지 (`git pull`) |
| 3장 `Pod 그대로`가 안 나오고 `diff` 출력 | Deployment가 바뀌어 롤링이 일어났다 | 2장 `차이 0줄`이었는지 확인. probe-loop 실패 0이면 서비스 영향은 없다 |
| 3장 `conflict` | `--force-conflicts` 빠짐 | 스크립트로 다시 |
| 4장 16/16이 아님 | 앱 문제 또는 simulator가 켜져 있었다 | 3.7 방법대로 실패 TC 확인 |

**되돌리기** (4.0.4 chart 기록으로): `ssh cp 'helm rollback iot 6 -n iot --wait --timeout 5m 2>&1 | tail -n 1'`. 렌더링이 같으므로 이것도 Pod는 바뀌지 않는다. 단, 4.0.4 상태의 release 값에는 `--set image.registry`가 다시 들어간다.

---

## 9. 결과 요약

| 확인 | 결과 | 장 |
| --- | --- | --- |
| 레포 | chart는 **`iot-manifests/charts/iot-app` 한 곳**, 옛 뼈대 삭제, `iot-app/deploy/charts` 삭제 | 0 · 1장 |
| 값 | ECR 주소 · 태그 모두 `values.yaml` (`--set` 없음), EKS는 다른 것만 | 1장 |
| 배포 전 확인 | 값 같음 · lint 통과 · 지금 release와 **차이 0줄**, EKS 이미지 = EC2 이미지 | 2장 |
| upgrade | REVISION 7 `iot-manifests@<커밋>`, `--set` 값 null, **Pod 그대로**, probe-loop 실패 0 | 3장 |
| verify | **16/16** | 4장 |
| 요금 | `stop-step.sh` → 시간당 없음 | 6장 |

### 상태 (시작 → 끝)

| 항목 | 시작 (4.0.4 끝) | 끝 (4.0.5) |
| --- | --- | --- |
| chart 위치 | `iot-app/deploy/charts/iot-app` | **`iot-manifests/charts/iot-app`** |
| ECR 주소 | 배포할 때 `--set` | **`values.yaml`** (EC2 · EKS 공통) |
| `values-eks.yaml` | 자리 표시 주소 + Secret 끔 + Gateway 끔 | **Secret 끔 + Gateway 끔** (이미지는 공통) |
| `iot-manifests` | 빈 뼈대 (Kustomize · KEDA · Argo CD) | **chart + 배포 규칙** |
| release `iot` | REVISION 6, `iot-app-0.1.0` · `step2.4` | **REVISION 7, `iot-app-0.2.0` · `eeb9afa`** |
| 앱 Pod | ECR `eeb9afa` 6개 | **그대로** |
| 클러스터 | 정지 | 정지 (6장) |

### 실제 실행 결과 (11/24)

| 항목 | 결과 |
| --- | --- |
| 실행 날짜 | 2026-11-24 (KST 09시대) |
| 2장 값 · lint · 차이 | registry · tag **같음**, ECR 태그 4개 **있음**, lint EC2 · EKS `0 failed`, **차이 0줄** (빈 줄 2줄 제외 — 처음에는 `차이 2줄`로 나와 스크립트 수정, 커밋 `7a476db`) |
| 2장 EC2 ↔ EKS (image · secretRef · gateway) | image 3 = 3 (**같은 이미지**), secretRef 4 → **0**, gateway 3 → **0**, Deployment 3 = 3 |
| 3장 REVISION · DESCRIPTION · `--set` 값 | 6 → **7** (`iot-app-0.2.0` · `eeb9afa`), `iot-manifests@585ed0d`, **`null`** |
| 3장 probe-loop · Pod 그대로 | 418건 (09:48:55 ~ 09:50:25) · **실패 0**, **Pod 그대로 6개** |
| 4장 verify | **16/16**, `Complete`, `iot-simulator:eeb9afa` (ECR) · worker2 |

**4.0 EKS 준비과정 끝.** 다음은 EKS 만들기: 같은 ECR 이미지 · 같은 chart(`-f values-eks.yaml`)로 운영 환경을 띄운다.
