# step3.12 Helm vs Kustomize 비교 · 선택

3.11까지 앱은 **원시 매니페스트**(`deploy/raw/`)를 `kubectl apply`로 올렸다. 3.13에서 이것을 **배포 도구**로 바꾼다. 후보는 Helm과 Kustomize 두 가지이고, 처음 계획(11/18)은 "Helm chart를 만들고 Kustomize overlay가 그것을 감싸는" **둘 다 쓰는** 구조였다.

이번 단계는 명령을 실행하지 않는다. 두 도구를 **이 프로젝트 기준으로** 비교해서 하나를 고르고, 그 이유와 **고른 쪽으로 못 하는 일을 어떻게 메우는지**를 정리한다.

> **결정 (11/22): Helm만 쓴다.** Kustomize는 쓰지 않는다. 3.13은 "Helm chart 적용"이 된다.

---

## 목차

- 1\. 두 도구가 푸는 문제
- 2\. 한눈에 비교
- 3\. Helm으로 안 되는 것 (또는 어려운 것)
- 4\. Kustomize로 안 되는 것 (또는 어려운 것)
- 5\. 이 프로젝트에서 Helm을 고른 이유
- 6\. 둘 다 쓰지 않는 이유 (처음 계획을 바꾼 이유)
- 7\. Helm만 쓸 때 잃는 것과 메우는 방법
- 8\. 3.13에서 할 것 (Helm chart 적용)
- 9\. 바뀐 계획
- 참고 자료

---

## 1. 두 도구가 푸는 문제

원시 매니페스트로 3.6 ~ 3.11을 하며 불편했던 것:

| 불편 | 예 (이 프로젝트) |
| --- | --- |
| 같은 값이 여러 파일에 흩어져 있다 | 이미지 태그 `step2.4`가 Deployment 3개 + init container 2개에 각각, 라벨 `app.kubernetes.io/part-of: iot`가 모든 파일에 |
| 환경마다 조금씩 다르다 | step3(EC2): Secret 키로 AWS 접근, Docker Hub 이미지, local-path / step4(EKS): Pod Identity(키 없음), ECR, gp3 |
| 무엇이 배포됐는지 기록이 없다 | "지금 클러스터에 있는 게 어느 커밋의 파일인가"를 사람이 기억 (`scp deploy/raw cp:k8s/` 후 apply) |
| 되돌리기가 Deployment 단위뿐이다 | `rollout undo`는 Deployment 하나만. ConfigMap · Service · PDB · SA는 되돌리지 않는다 (3.11 10장 Warning) |
| 순서를 사람이 지킨다 | SA를 먼저 apply 하지 않으면 Pod를 못 만든다 (3.11 10장) |

두 도구는 이 문제를 **정반대 방식**으로 푼다.

| | Helm | Kustomize |
| --- | --- | --- |
| 방식 | **템플릿**: YAML 안에 빈칸(`{{ .Values.image.tag }}`)을 두고 values 파일로 채운다 | **덧씌우기(overlay)**: 완성된 YAML(base)을 두고, 환경마다 바꿀 부분만 patch로 덮는다 |
| 결과물 | **chart**(패키지) + 클러스터 안의 **release**(설치 기록) | YAML 한 덩어리 (`kustomize build` 출력). 클러스터에 기록이 남지 않는다 |
| 비유 | 빈칸 채우기 양식 | 원본 위에 투명 필름을 겹치기 |

---

## 2. 한눈에 비교

| 항목 | Helm (v4) | Kustomize (v5) |
| --- | --- | --- |
| 설치 | 별도 CLI (cp에 v4.3.1 있음, 3.8) | `kubectl apply -k`에 **내장** (단, 내장판으로는 `helmCharts` 불가) |
| 값 바꾸기 | values 파일 · `--set` | overlay의 patch · `images:` · `replicas:` 등 |
| 조건 · 반복 | **있다** (`if` · `range` · 함수) | **없다** (일부러 뺐다) |
| 설치 기록 · 되돌리기 | **release · `helm history` · `helm rollback`** (ConfigMap · SA · PDB까지 한 번에) | 없음. Git으로 되돌려 다시 apply |
| 지운 리소스 정리 | chart에서 빼면 upgrade 때 **클러스터에서도 지운다** | apply만으로는 안 지운다 (`--prune` 따로, 주의 필요) |
| 설치 순서 · 전후 작업 | hook (pre-install · pre-upgrade · post-install Job), `helm test` | 없음 |
| 배포 기다리기 | `--wait` (Helm 4: kstatus 기반) | 없음 (`kubectl rollout status`를 따로) |
| 남의 YAML 고치기 | chart가 values로 열어 둔 곳만. 나머지는 chart 복사(fork) 또는 post-renderer | **아무 필드나 patch** (원본은 그대로) |
| 설정이 바뀌면 Pod 재시작 | 직접 `checksum/config` 주석을 넣어야 한다 | `configMapGenerator`가 이름 뒤에 hash를 붙여 **자동** |
| 배포 · 공유 | chart를 OCI 레지스트리(Docker Hub · ECR)에 올림, 버전 | Git 경로(remote base)로 참조 |
| 결과 미리 보기 | `helm template`, `helm upgrade --dry-run` | `kustomize build` |
| 문법 | Go template (들여쓰기 · `nindent` · 따옴표 실수가 잦다) | 순수 YAML |
| 적용 방식 | Helm 4: 새 release는 **server-side apply** 기본 | `kubectl apply` 방식 그대로 |

---

## 3. Helm으로 안 되는 것 (또는 어려운 것)

| 안 되는 것 | 이 프로젝트에서 실제로 걸리나 | 대신 |
| --- | --- | --- |
| **chart가 열어 두지 않은 필드 고치기** | 우리 chart는 우리가 만든다 → 필요한 값은 values로 연다. **남의 chart**(Envoy Gateway)는 이미 values로 충분했다 (3.10 `envoy-gateway-values.yaml`) | 꼭 필요하면 Helm 4 post-renderer 플러그인 (안 씀) |
| **원본 YAML을 손대지 않고 덮어쓰기** | Calico manifest는 원본에서 두 곳만 고쳤다(3.4). Kustomize라면 patch로 할 수 있었다 | 3.4처럼 원본을 복사해 고치고 `[iot step3]` 주석으로 표시 (이미 그렇게 함). 앱 배포와는 상관없다 |
| **설정 변경 → 자동 재시작** | `web-nginx-template` ConfigMap · `iot-app-config`가 바뀌어도 Pod는 그대로다 | Deployment에 `checksum/config: {{ include ... \| sha256sum }}` 주석 (3.13) |
| **CRD 업그레이드** | chart의 `crds/` 폴더는 처음 설치 때만 들어가고 업그레이드되지 않는다 | 우리 chart에는 CRD가 없다 (Gateway API CRD는 Envoy Gateway가 설치). 걸리지 않는다 |
| **템플릿이 읽기 어렵다** | `{{- include "iot.labels" . \| nindent 4 }}` 같은 줄이 생긴다. 들여쓰기 실수가 렌더링해야 보인다 | `helm lint` + `helm template \| kubeconform` 로 매번 확인 (3.13) |
| **release 상태가 클러스터 Secret에 있다** | `sh.helm.release.v1.iot.v1` 같은 Secret이 생긴다. 클러스터를 지우면 기록도 사라진다 | 진실은 Git(chart + values). release는 "지금 무엇이 깔렸나" 기록용 |
| **이미 있는 리소스는 바로 설치 못 함** | 3.11까지 `kubectl apply`로 만든 Deployment 등이 있다 → 그냥 `helm install`하면 `invalid ownership metadata`로 거절 | **`--take-ownership`**(Helm 3.17+)으로 기존 리소스를 지우지 않고 넘겨받는다 → 중단 없이 전환 (3.13) |

## 4. Kustomize로 안 되는 것 (또는 어려운 것)

| 안 되는 것 | 이 프로젝트에서 실제로 걸리나 | Kustomize만 쓴다면 |
| --- | --- | --- |
| **조건문** ("EKS면 Secret을 안 붙인다") | **걸린다.** step3는 `envFrom: secretRef aws-*`, step4는 Pod Identity라 Secret이 없어야 한다. init container의 `secretRef`도 같이 빠져야 한다 | eks overlay에서 JSON patch로 `envFrom` 항목을 **번호(`/spec/template/spec/containers/0/envFrom/1`)로 지운다** → 순서가 바뀌면 조용히 엉뚱한 것을 지운다 |
| **반복문** (앱 3개에 같은 블록) | 걸린다. 앱 3개의 topologySpread · securityContext · probe 틀이 거의 같다 | 파일마다 따로 적는다 (지금 원시 매니페스트와 같다) |
| **설치 기록 · 한 번에 되돌리기** | **걸린다.** 3.9 · 3.11에서 `rollout undo`는 Deployment만 되돌렸다. ConfigMap · SA · PDB는 그대로 | Git revert → 다시 build · apply. "직전 배포가 무엇이었나"는 클러스터가 모른다 |
| **chart에서 뺀 리소스 정리** | 걸린다. 예: 나중에 PDB 하나를 빼면 클러스터에 남는다 | `kubectl apply --prune -l ...` (라벨을 잘못 주면 다른 것까지 지운다) |
| **설치 전후 작업 (hook)** | 지금은 없다. verify Job은 사람이 직접 돌린다 (CronJob 안 씀, 11/18) | - |
| **패키지로 배포 · 버전** | 지금은 혼자 쓴다. step4에서 ECR에 chart를 같이 둘 수 있다 | Git 태그로 대신 |
| **`kubectl -k` 내장판의 한계** | `helmCharts:`(Helm chart 감싸기)는 내장판에서 안 된다. 별도 `kustomize` CLI + `--enable-helm` 필요하고, 그 안에서 결국 helm을 부른다 | 처음 계획(둘 다)은 cp에 kustomize를 따로 설치해야 했다 |

---

## 5. 이 프로젝트에서 Helm을 고른 이유

| 이유 | 근거 |
| --- | --- |
| **환경 차이가 "값"보다 "있다/없다"다** | step3 ↔ step4 차이 = Secret 참조 있음/없음, 이미지 레지스트리, (step4) SA 주석. `if`로 쓰면 한 줄, patch로 쓰면 위치에 의존하는 JSON patch |
| **되돌리기가 앱 묶음 단위로 필요하다** | 3.9 · 3.11에서 확인: `rollout undo`는 Deployment만. `helm rollback`은 ConfigMap · SA · PDB · Service까지 직전 release로 |
| **배포 기록이 클러스터에 남는다** | `helm history iot` = 언제, 몇 번째, 어떤 값으로. 지금은 "cp의 `~/k8s/raw`가 어느 커밋인가"를 사람이 기억한다 |
| **이미 Helm을 쓰고 있다** | cp에 Helm v4.3.1, Envoy Gateway가 Helm release(`eg`, REVISION 3). 도구가 하나로 맞춰진다 |
| **반복을 줄인다** | 앱 3개 공통 블록(라벨 · securityContext · topologySpread · preStop)을 helper 하나로 |
| **기존 리소스를 끊김 없이 넘겨받는다** | `--take-ownership` → 3.9부터 지켜 온 "배포 중 실패 0"을 전환 때도 지킬 수 있다 (처음 계획은 지우고 다시 설치 = 중단 시간 기록) |
| **step4로 그대로 간다** | EKS에서도 같은 chart + `values-eks.yaml`. Argo CD도 Helm chart를 그대로 읽는다 (CI/CD는 이번 범위 밖) |

## 6. 둘 다 쓰지 않는 이유 (처음 계획을 바꾼 이유)

처음 계획: **chart를 만들고, Kustomize overlay(ec2 · eks)가 `helmCharts:`로 그 chart를 감싸 patch.**

| 문제 | 설명 |
| --- | --- |
| 도구가 3개가 된다 | helm + 별도 kustomize CLI(내장판은 `helmCharts` 불가) + kubectl. 버전 맞추기도 셋 |
| Helm의 장점이 사라진다 | `kustomize build --enable-helm`은 chart를 **렌더링만** 한다 → release · history · rollback · `--wait` · 리소스 정리가 **전부 없다**. 결국 Kustomize만 쓴 것과 같아진다 |
| 같은 일을 두 곳에서 한다 | 환경 차이를 values로도, patch로도 바꿀 수 있다 → "이 값은 어디서 왔나"를 두 곳에서 찾아야 한다 |
| 얻는 것이 적다 | Kustomize가 꼭 필요한 경우(남의 chart가 열어 두지 않은 필드)는 이 프로젝트에 없다. 우리 chart는 우리가 고친다 |

→ **values 파일 두 개(`values.yaml` = step3 EC2, `values-eks.yaml` = step4)로 overlay를 대신한다.**

## 7. Helm만 쓸 때 잃는 것과 메우는 방법

| Kustomize에서 쓰려던 것 | Helm에서는 |
| --- | --- |
| overlays/ec2 · overlays/eks | `values.yaml`(기본 = ec2) · `values-eks.yaml`(덮어쓰기). `helm template -f values-eks.yaml`로 렌더링 검증 |
| eks overlay: Secret 참조 제거 patch | `{{- if .Values.aws.secretRef }}` (values-eks에서 비움) |
| eks overlay: ECR 이미지 자리 | `image.registry` 값 |
| `configMapGenerator` 자동 재시작 | `checksum/config` 주석 |
| 순수 YAML이라 읽기 쉬움 | `helm template`으로 렌더링 결과를 보고, `kubeconform`으로 스키마 검사. 템플릿은 helper로 짧게 |
| `kubectl apply -k` 한 줄 | `helm upgrade --install iot deploy/charts/iot-app -n iot --wait` 한 줄 |

## 8. 3.13에서 할 것 (Helm chart 적용)

| 항목 | 내용 |
| --- | --- |
| chart | `deploy/charts/iot-app/` (Chart.yaml, values.yaml, values-eks.yaml, templates/) |
| chart에 넣는 것 | 앱 3개 Deployment · Service, ConfigMap 2개(`iot-app-config`, `web-nginx-template`), **SA 4개**(3.11, 순서 문제 해결), PDB 3개, verify Job 틀, (선택) Gateway · HTTPRoute |
| chart 밖에 두는 것 (11/18 결정 그대로) | PVC `verify-results`, Secret 3개, ConfigMap `iot-aws` → `kubectl`로 직접. chart는 이름으로만 참조 |
| values로 여는 것 | 이미지 · 태그, replicas, resources, probe 시간, 롤링 값, preStop, topologySpread, Secret 이름 · 사용 여부, PVC 이름 |
| 확인 | `helm lint`, `helm template \| kubeconform`, **원시 매니페스트와 렌더링 결과 diff**(같아야 한다) |
| 전환 | `helm install --take-ownership` 으로 **기존 리소스를 지우지 않고** 넘겨받기, `probe-loop` 로 **실패 0** 확인 |
| 운영 | `helm upgrade`(값 하나 바꾸기) → `helm history` → `helm rollback` → 같은 시나리오 **16/16** |
| 3.13에서 먼저 확인할 것 | Helm 4는 새 release를 server-side apply로 올린다. `kubectl apply`(client-side)로 만든 리소스를 넘겨받을 때 필드 소유자 충돌이 나는지 → 렌더링 diff가 0이면 충돌할 값이 없다. 나면 그 출력을 기록하고 해결 |

## 9. 바뀐 계획

| 단계 | 처음 (11/18) | 바뀐 것 (11/22) |
| --- | --- | --- |
| 3.12 | Helm chart | **Helm vs Kustomize 비교 · 선택** (이 문서) |
| 3.13 | Kustomize (helmCharts 감싸기, ec2 · eks overlay) | **Helm chart 적용** (`values.yaml` · `values-eks.yaml`, `--take-ownership` 무중단 전환) |
| 3.14 | 정리 | 그대로 |
| 패키징 결정 | Helm chart + Kustomize overlay | **Helm chart만** |
| 레포 구조 | `deploy/charts/iot-app/` + `deploy/kustomize/{base,overlays/ec2,overlays/eks}` | `deploy/charts/iot-app/` 만 |

> roadmap의 "필수 요소"에 Kustomize(base/overlay)가 적혀 있었다. 이 비교 문서로 개념을 정리하고 실제 적용은 Helm으로 한다. 실습으로 꼭 써 봐야 한다면 3.13 끝에 `kubectl kustomize`로 같은 결과를 만들어 보는 작은 비교만 덧붙인다 (선택).

---

## 참고 자료

- Helm 4 릴리스 (2025-11): https://helm.sh/blog/helm-4-released
- Helm 4 개요 (server-side apply 기본값, 기존 release는 이전 방식 유지): https://helm.sh/docs/overview
- Helm `--take-ownership`: https://helm.sh/docs/topics/advanced
- Kustomize `helmCharts`는 Helm 기능의 일부만 지원, `--enable-helm` 필요: https://kubectl.docs.kubernetes.io/references/kustomize/kustomization/helmcharts
