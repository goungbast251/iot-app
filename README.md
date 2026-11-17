# iot-app: sensor-worker, dashboard-api, web, simulator

이름 규칙: https://github.com/goungbast251/iot-infra/blob/main/docs/naming.md

## 결과 보고서

- [단계별 계획: step1 → step2 → step2.1 ~ 2.4 → step3 → step4](docs/roadmap.md)
- [워크로드 분석: 구성도, 실행 조건(언어 · 런타임 · 포트), 데이터 저장 위치, 설정 항목](docs/workload-analysis.md)
- [테스트 시나리오: TC-01 ~ TC-16, 모든 단계 공통 기준 + 자동 검증 `python -m sim.verify`](docs/test-scenarios.md)
- [기능명세서: 무엇을 하는지, 언제 어떻게 동작하는지, 어떻게 확인하는지](docs/functional-spec.md)

- [step1: 컨테이너 없이 로컬에서 전체 흐름 구현 · 검증](docs/step1-report.md)
- [step1 실행 안내서: 이 문서만 보고 혼자 따라 하기](docs/step1-runbook.md)
- [step2 실행 안내서: 같은 시스템을 Docker 컨테이너로 띄우기](docs/step2-runbook.md)
- [step2.1 실행 안내서: 서비스 이미지 3개(sensor-worker · dashboard-api · web)를 root가 아닌 사용자로 실행](docs/step2.1-runbook.md)
- [step2.x 실행 안내서: 이미지 개선 (2.1 비루트 실행 ~ 2.4 Compose)](docs/step2x-runbook.md)
- [step2.2 실행 안내서 (앱 이미지 3개): step2 → step2.2 빌드 속도 개선, Docker Hub push까지](docs/step2.2-runbook.md)
- [step2.3 실행 안내서 (앱 이미지 3개): step2.2 → step2.3 이미지 크기 줄이기 (바탕 이미지 alpine · 멀티 스테이지 · .dockerignore), Docker Hub push까지](docs/step2.3-runbook.md)
- [step2.3 요약: 이미지별(dashboard-api · sensor-worker · web) Dockerfile 변화 · 의미 · 크기 비교](docs/step2.3-summary.md)
- [step2.4 요약: 컨테이너별 `docker run` → `compose.yaml` 변화 · 의미 · 명령 수 비교](docs/step2.4-summary.md)
- [step2.4 실행 안내서: `compose.yaml` 하나로 APP · DB 함께 실행 (up · ps · logs · 자동 검증 · down), Docker Hub push까지](docs/step2.4-runbook.md)
- [step2.x 결과 보고서: 실행 사용자 적용 전 · 후, 빌드 시간 · 크기 비교](docs/step2x-report.md)

## 로컬 실행 (step1)

[local/README.md](local/README.md): Mosquitto + moto 서버 + IoT Rule 브리지로 컨테이너 없이 전체 흐름 실행

## 컨테이너 실행 (step2 → step2.x)

| 단계 | 이미지 태그 | 바뀐 것 | 안내서 |
|---|---|---|---|
| step2 | `iot-*:step2` | 가장 기본 형태 (root 실행, web 컨테이너 포트 80) | [step2-runbook](docs/step2-runbook.md) (커밋 `87293bb` 기준) |
| step2.1 | `iot-sensor-worker` · `iot-dashboard-api` · `iot-web` `:step2.1` (나머지는 `:step2`) | 서비스 이미지 3개를 root가 아닌 사용자로 실행 (worker · api UID 10001, web UID 1000 · 포트 8080) | [step2.1-runbook](docs/step2.1-runbook.md) (11/17, 3개 기준) |
| step2.2 | `iot-sensor-worker` · `iot-dashboard-api` · `iot-web` `:step2.2` (나머지는 `:step2`) | 빌드 속도 (명령 순서 · 빌드 캐시 마운트): 소스만 고친 재빌드 43초 → 2.5초 (3개 합계) | [step2.2-runbook](docs/step2.2-runbook.md) (11/17, 3개 기준) |
| step2.3 | `iot-sensor-worker` · `iot-dashboard-api` · `iot-web` `:step2.3` (나머지는 `:step2`) | 이미지 크기 (바탕 이미지 alpine · 멀티 스테이지 · `.dockerignore`): 1.68/1.73/1.73GB → 136/184/20MB (-93%, 3개 합계), web은 nginx alpine-slim(UID 101) | [step2.3-runbook](docs/step2.3-runbook.md) (11/17, 3개 기준) |
| step2.4 | `iot-sensor-worker` · `iot-dashboard-api` · `iot-web` `:step2.4` (내용은 step2.3과 같음, 나머지는 `:step2`) | Compose: 레포 맨 위 `compose.yaml` 하나로 띄우기 · 지우기 각 한 줄 (`docker run` 11개 → `docker compose` 1개) | [step2.4-runbook](docs/step2.4-runbook.md) (11/17) |

step2.4부터는 [compose.yaml](compose.yaml)로 한 번에 띄운다 ([step2.4 안내서](docs/step2.4-runbook.md)):

```bash
docker compose up -d --build --wait                        # 앱 3개 빌드(:step2.4) + 9개 띄우기 + healthy까지 기다림
docker compose ps                                          # 상태
docker compose run --rm simulator                          # 시뮬레이터 (quit으로 끝)
docker compose run --rm simulator python -m sim.verify     # 자동 검증 16개
docker compose down                                        # 모두 지우기
```

아래는 step2 ~ 2.3 방식이다 (앞 단계 안내서를 다시 해 볼 때).
[docs/step2-runbook.md](docs/step2-runbook.md): 이미지 5개 + 공개 이미지 4개(Mosquitto, DynamoDB Local, ElasticMQ, moto)를 `docker run`으로 띄운다 (compose 없음).

```bash
bash docker/build.sh   # 이미지 5개 (지금 단계 태그 :step2.3). 3개만: IMAGES="sensor-worker dashboard-api web" bash docker/build.sh
bash docker/up.sh      # 컨테이너 9개 + 큐 · 테이블 생성 (step2와 비교: IMAGE_TAG=step2 bash docker/up.sh)
docker run -it --rm --name simulator --network iot-net --env-file docker/env.docker iot-simulator:step2.2
bash docker/check-users.sh   # 컨테이너별 실행 사용자 표
bash docker/down.sh    # 모두 지우기
bash docker/push.sh    # Docker Hub(goungbast251)에 linux/amd64로 올리기 (태그 step2.3 · step2.3-커밋)
```

| 폴더 | 내용 |
|---|---|
| [simulator](simulator/README.md) | 가상 센서 6개, 실행 중 시나리오 전환 |
| [services/sensor-worker](services/sensor-worker/README.md) | SQS 소비 → 검증 · 저장 · 임계치 감지 · 알림 |
| [services/dashboard-api](services/dashboard-api/README.md) | 대시보드용 읽기 API (현재 상태 · 끊김 판정 · 그래프 · 이상징후 · 알림) |
| [services/web](services/web/README.md) | 대시보드 화면 (React + Vite, 운영은 nginx) |
| [schema](schema/README.md) | 메시지 스키마 v1 (시뮬레이터와 worker의 계약) |
| [local](local/README.md) | 로컬 실행 도구 (step1 직접 실행, step2 `iot-local` 이미지) |
| docker | step2 공통 설정(`env.docker`)과 build · up · down · test · push · check-users · measure 스크립트 |
