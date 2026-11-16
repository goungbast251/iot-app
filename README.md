# iot-app: sensor-worker, dashboard-api, web, simulator

이름 규칙: https://github.com/goungbast251/iot-infra/blob/main/docs/naming.md

## 결과 보고서

- [step1: 컨테이너 없이 로컬에서 전체 흐름 구현 · 검증](docs/step1-report.md)
- [step1 실행 안내서: 이 문서만 보고 혼자 따라 하기](docs/step1-runbook.md)

## 로컬 실행 (step1)

[local/README.md](local/README.md): Mosquitto + moto 서버 + IoT Rule 브리지로 컨테이너 없이 전체 흐름 실행

| 폴더 | 내용 |
|---|---|
| [simulator](simulator/README.md) | 가상 센서 6개, 실행 중 시나리오 전환 |
| [services/sensor-worker](services/sensor-worker/README.md) | SQS 소비 → 검증 · 저장 · 임계치 감지 · 알림 |
| [services/dashboard-api](services/dashboard-api/README.md) | 대시보드용 읽기 API (현재 상태 · 끊김 판정 · 그래프 · 이상징후 · 알림) |
| [services/web](services/web/README.md) | 대시보드 화면 (React + Vite, 운영은 nginx) |
| [schema](schema/README.md) | 메시지 스키마 v1 (시뮬레이터와 worker의 계약) |
| [local](local/README.md) | step1 로컬 실행 도구 |
