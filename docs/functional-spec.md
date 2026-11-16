# 기능명세서: 데이터센터 IoT 센서 모니터링

| 항목 | 내용 |
|---|---|
| 대상 | `iot-app` 레포 main (2026-11-16 기준, step2.1 커밋 `93506dc`까지) |
| 구현 단계 | step1(로컬 직접 실행) · step2(Docker 컨테이너) · step2.1(비루트 실행) 완료. step2.2 ~ 2.4 · step3 · step4는 **예정** ([단계별 계획](roadmap.md)) |
| 근거 | 이 문서의 숫자와 규칙은 모두 레포의 코드 · 설정 파일에서 확인한 값이다. 각 기능 끝의 "근거 파일"에 위치를 적었다 |
| 함께 볼 문서 | [워크로드 분석](workload-analysis.md), [테스트 시나리오](test-scenarios.md), [step1 보고서](step1-report.md), [step1 안내서](step1-runbook.md), [step2 안내서](step2-runbook.md), [step2.x 안내서](step2x-runbook.md) · [보고서](step2x-report.md) |

---

## 목차

1. [개요](#1-개요)
2. [시스템 구성](#2-시스템-구성)
3. [기능 목록](#3-기능-목록)
4. [기능 상세](#4-기능-상세)
5. [인터페이스 명세](#5-인터페이스-명세)
6. [화면 명세](#6-화면-명세)
7. [비기능 요구사항](#7-비기능-요구사항)
8. [추적표](#8-추적표)
9. [제약 · 가정 · 알려진 한계](#9-제약--가정--알려진-한계)
10. [부록: 설계 문서와 코드가 다른 점](#10-부록-설계-문서와-코드가-다른-점)

---

## 1. 개요

### 1.1 목적

데이터센터 서버 랙에 붙은 센서(온도 · 습도 · 전력)의 값을 계속 받아서,

1. **이상한 값이 계속되면 알린다** (Slack · 이메일)
2. **센서가 값을 보내지 않으면 알아챈다** (끊김 감지)
3. **지금 상태와 최근 흐름을 한 화면에 보여 준다** (대시보드)

### 1.2 범위

| 구분 | 내용 |
|---|---|
| **포함 (구현됨)** | 가상 센서 6개 발행, 수집 · 전달, 검증, 저장, 이상 감지, 알림, 끊김 판정, 조회 API, 대시보드 화면, 운영 상태 확인 |
| **포함 (예정)** | 실제 AWS(IoT Core · SQS · DynamoDB · SNS)에서 실행, Kubernetes 배포, 자동 확장(KEDA), Grafana 모니터링 → [7.5](#75-예정-비기능-요구사항) |
| **제외** | 원본 데이터 장기 보관(S3), 사용자 로그인 · 권한별 화면, 임계치를 화면에서 바꾸는 기능, 실제 센서 하드웨어 연결, CI/CD · Terraform |

### 1.3 용어

| 용어 | 뜻 |
|---|---|
| 센서 | 값을 재는 장치. 이 시스템에서는 가상 센서(시뮬레이터)가 대신한다 |
| 측정값 | 센서가 한 번 보내는 값 하나 (예: 24.3°C) |
| 메시지 | 측정값 하나를 담은 JSON 한 덩어리 ([5.1](#51-mqtt-토픽과-메시지-스키마-v1)) |
| seq | 센서별 메시지 순서 번호. 클수록 나중 메시지 |
| 임계치 | 경고 · 위험을 가르는 기준 값 |
| 수준 | 값 하나를 판정한 결과: 정상(ok) · 경고(warn) · 위험(crit) |
| 알림 수준 | 지금 알림이 걸려 있는 수준 (alert_level). 수준과 다르다 |
| 이상징후 | 알림 수준이 바뀐 사건: 발생(opened) · 악화(escalated) · 복구(resolved) |
| 연결 상태 | 센서가 값을 잘 보내는지: 정상(online) · 지연(stale) · 응답 없음(offline) |
| 수집 경로 장애 | 모든 센서가 응답 없음 → 센서가 아니라 중간 경로 문제로 보는 상태 (pipeline_down) |
| 대기 줄 (큐) | 처리할 메시지가 기다리는 곳 (SQS). DLQ는 처리에 3번 실패한 메시지를 따로 모으는 줄 |
| 장부 (테이블) | 상태 · 이력을 저장하는 곳 (DynamoDB) |
| worker | 대기 줄에서 메시지를 꺼내 검증 · 저장 · 감지 · 알림하는 프로그램 (sensor-worker) |
| UTC | 세계 표준시. 저장되는 날짜 · 시각의 기준 (한국 = UTC + 9시간) |

---

## 2. 시스템 구성

### 2.1 데이터 흐름

![데이터 흐름과 기능 ID](images/spec/flow.png)

### 2.2 구성 요소

| 구성 요소 | 하는 일 | 코드 위치 | 담당 기능 |
|---|---|---|---|
| 가상 센서 (simulator) | 측정값을 만들어 MQTT로 발행 | `simulator/` | F-01 |
| 수신 창구 + 규칙 | 받은 시각을 붙여 대기 줄로 전달 | (AWS IoT Core · IoT Rule), 로컬 대역 `local/rule_bridge.py` | F-02 |
| 대기 줄 | 처리 전 메시지 보관, 실패 시 재전달 · DLQ | (AWS SQS) | F-02 |
| sensor-worker | 검증 · 저장 · 이상 감지 · 알림 | `services/sensor-worker/` | F-03 ~ F-06, F-10 |
| 장부 | 상태 · 이력 · 이상징후 · 알림 이력 저장 | (AWS DynamoDB 테이블 6개) | F-04 ~ F-06 |
| 알림 통로 | Slack · 이메일로 전달 | (AWS SNS) | F-06 |
| dashboard-api | 장부를 읽어 화면에 전달, 연결 상태 판정 | `services/dashboard-api/` | F-07, F-08, F-10 |
| web | 대시보드 화면 | `services/web/` | F-09 |
| 메시지 계약 | 메시지 형식의 기준 | `schema/telemetry.v1.json` | F-01, F-03 |

### 2.3 단계별로 무엇이 대신하나

앱 코드는 단계마다 같고, **연결할 주소(환경 변수)만 바뀐다** (boto3 표준 `AWS_ENDPOINT_URL`, 서비스별 `AWS_ENDPOINT_URL_SQS` · `_SNS` · `_DYNAMODB`).

| 역할 | step1 (로컬 직접) | step2 (Docker) | step3 · step4 (예정) |
|---|---|---|---|
| 수신 창구 (IoT Core) | Mosquitto 설치본 (1883) | `eclipse-mosquitto:2.0.20` 컨테이너 | AWS IoT Core (MQTT over TLS, X.509 인증서) |
| 규칙 (IoT Rule) | `local/rule_bridge.py` | 같은 코드, `iot-local:step2` 컨테이너 (step2.1부터 `:step2.1`) | IoT Rule `iot_ingest_to_sqs` |
| 대기 줄 (SQS) | moto 서버 | ElasticMQ 컨테이너 | AWS SQS |
| 장부 (DynamoDB) | moto 서버 | DynamoDB Local 컨테이너 | AWS DynamoDB |
| 알림 (SNS) | moto 서버 → 로컬 알림함 큐 | moto 컨테이너 → 로컬 알림함 큐 | SNS → 이메일, SNS → Amazon Q Developer → Slack |
| worker · api | Python 직접 실행 | 이미지 `iot-sensor-worker` · `iot-dashboard-api` (태그 `:step2` → `:step2.1`) | Kubernetes Pod (step3: EC2, step4: EKS) |
| web | Vite 개발 서버 (5173) | Vite 미리보기 서버 컨테이너 (호스트 8080 → 컨테이너 80, step2.1부터 컨테이너도 8080 · node 사용자, step2.3에서 nginx) | nginx Pod + 로드밸런서 |

근거 파일: `local/env.local.sh`, `docker/env.docker`, `docker/up.sh`

---

## 3. 기능 목록

| ID | 기능 | 한 줄 설명 | 담당 |
|---|---|---|---|
| [F-01](#f-01-센서-측정값-발행) | 센서 측정값 발행 | 센서 6개가 5초마다 측정값을 보낸다. 시험용 상황(시나리오)을 실행 중에 바꿀 수 있다 | simulator |
| [F-02](#f-02-측정값-수집--전달) | 측정값 수집 · 전달 | 받은 시각을 붙여 대기 줄에 넣고, 처리에 실패하면 다시 시도한다 | 규칙 · 대기 줄 · worker |
| [F-03](#f-03-메시지-검증) | 메시지 검증 | 형식이 틀린 메시지를 걸러 낸다 | worker |
| [F-04](#f-04-측정값-저장--센서-상태-관리) | 측정값 저장 · 센서 상태 관리 | 측정값을 1시간 보관하고, 센서별 최신 상태를 유지한다. 중복 · 늦은 메시지를 가려낸다 | worker |
| [F-05](#f-05-이상-감지) | 이상 감지 | 기준을 3번 연속 넘으면 이상으로 판단하고 발생 · 악화 · 복구를 기록한다 | worker |
| [F-06](#f-06-알림-발송) | 알림 발송 | 이상이 생기거나 풀리면 Slack · 이메일로 알린다. 5분 안 같은 알림은 생략한다 | worker |
| [F-07](#f-07-센서-연결-상태-판정) | 센서 연결 상태 판정 | 값을 마지막으로 받은 시각으로 정상 · 지연 · 응답 없음, 수집 경로 장애를 판단한다 | dashboard-api |
| [F-08](#f-08-대시보드-데이터-조회-api) | 대시보드 데이터 조회 (API) | 화면이 쓸 상태 · 그래프 · 이상징후 · 알림 · 임계치를 제공한다 | dashboard-api |
| [F-09](#f-09-실시간-대시보드-화면) | 실시간 대시보드 화면 | 센서 6개의 지금 상태와 최근 흐름, 이상징후를 한 화면에 보여 준다 | web |
| [F-10](#f-10-운영-상태-확인) | 운영 상태 확인 | 살아 있는지(health), 처리 숫자(metrics), 로그를 제공한다 | worker · dashboard-api |

---

## 4. 기능 상세

각 기능은 같은 순서로 적었다: **설명 → 입력 → 처리 규칙 → 출력 → 예외 · 오류 → 수용 기준 → 근거 파일**.
수용 기준의 "S1~S9"는 [step2 안내서 4장](step2-runbook.md#4-기능-하나씩-확인하기-시나리오-9개)(step1 안내서 3장과 같음)의 시나리오, `test_...`는 자동 테스트 이름이다.

### F-01 센서 측정값 발행

**설명.** 가상 센서 6개가 실제 센서처럼 일정 주기로 측정값을 만들어 보낸다. 시험을 위해 "계속 높은 값", "끊김" 같은 상황을 실행 중에 골라 바꿀 수 있다.

**입력**

| 입력 | 값 |
|---|---|
| 센서 목록 | 랙 2개 × 3종 = 6개: `temp-r01-01` `humidity-r01-01` `power-r01-01` `temp-r02-01` `humidity-r02-01` `power-r02-01` |
| 발행 주기 | 5초 (`interval_seconds: 5`, 실행 옵션 `--interval`로 바꿀 수 있음) |
| 실행 중 명령 | 터미널 입력 (아래 표) |
| 연결 정보 | `SIM_MQTT_HOST` · `SIM_MQTT_PORT` · `SIM_MQTT_CLIENT_ID`(기본 `iot-sensor-sim`) · 인증서 3개 `SIM_MQTT_CA/CERT/KEY` |

**처리 규칙**

1. 주기마다 센서 6개가 각자 메시지를 만든다. 형식은 [스키마 v1](#51-mqtt-토픽과-메시지-스키마-v1).
2. 정상 값은 기준값 주변을 조금씩 움직인다(기준값으로 당기는 힘 + 무작위 걸음 + 흔들림). 정상 범위를 넘지 않는다.

   | 종류 | 단위 | 기준값 | 정상 범위 | 이상값 (spike · sustained) | drift 1주기 상승 |
   |---|---|---|---|---|---|
   | 온도 temp | C | 24.0 | 22.0 ~ 26.0 | 35.0 | 0.5 |
   | 습도 humidity | % | 50.0 | 40.0 ~ 60.0 | 80.0 | 1.5 |
   | 전력 power | kW | 4.0 | 3.0 ~ 5.0 | 7.5 | 0.2 |

3. `seq`는 시뮬레이터 **시작 시각(Unix ms)** 에서 시작해 센서별로 1씩 늘어난다. 다시 켜도 이전보다 큰 값에서 시작한다.
4. `msg_id`는 메시지마다 새 UUID v4. (duplicate 시나리오만 같은 메시지를 두 번 보낸다)
5. 토픽 `sensors/<sensor_id>/telemetry`, QoS 1로 발행한다.
6. 인증서 3개가 모두 있으면 TLS(기본 포트 8883), 없으면 평문(기본 1883). 하나나 둘만 있으면 시작하지 않는다.

**시나리오 8종** (센서마다 따로 지정, 처음엔 모두 normal)

| 시나리오 | 동작 | 확인하려는 것 |
|---|---|---|
| normal | 정상 범위 | 기본 흐름 |
| spike | 이상값 **1번**만 보내고 저절로 normal로 | 1번 튄 값은 알림 안 함 (F-05) |
| sustained | 이상값을 계속 | 알림 · 중복 방지 (F-05, F-06) |
| drift | 주기마다 조금씩 상승 (정상 범위 상한에 묶이지 않음). normal로 돌리면 정상 범위 안으로 되돌림 | 경고 → 위험 악화 (F-05) |
| invalid | 잘못된 메시지 6종류를 돌아가며: seq 빠짐 → 단위 틀림 → 값이 문자 → 범위 밖(999) → 시각 형식 틀림 → JSON 아님 | 검증 (F-02, F-03) |
| duplicate | 같은 메시지를 2번 | 중복 처리 (F-04) |
| out_of_order | 2건씩 묶어 순서를 뒤집어 보냄. 시나리오를 바꿀 때 붙잡아 둔 1건도 보냄 | 늦은 메시지 처리 (F-04) |
| burst | 한 주기에 50건 | 처리량 (7.1) |

**실행 중 명령**

| 명령 | 동작 | 응답 예 |
|---|---|---|
| `set <센서ID\|all> <시나리오>` | 시나리오 바꾸기 | `sustained ← temp-r01-01` |
| `drop <센서ID\|all>` | 발행 멈춤 (센서 끊김 흉내) | `발행 중지: humidity-r02-01` |
| `resume <센서ID\|all>` | 발행 다시 | `발행 재개: humidity-r02-01` |
| `list` | 센서별 시나리오 · 멈춤 여부 | 표 |
| `scenarios` · `help` · `quit` | 목록 · 도움말 · 종료 | |

**출력.** MQTT 메시지 (주기마다 센서당 1건, duplicate 2건, burst 50건, drop이면 0건).

**예외 · 오류**

| 상황 | 동작 |
|---|---|
| 15초 안에 브로커에 연결 못 함 | `연결 실패: 15초 안에 <host>:<port>에 연결하지 못했습니다 ...` 출력 후 종료 |
| 실행 중 연결이 끊김 | 1초 ~ 30초 간격으로 자동 재연결. 그동안 메시지는 최대 10,000건까지 쌓아 둠 |
| 없는 센서 · 시나리오 | `없는 센서: ...` / `알 수 없는 시나리오: ... (가능: ...)` 출력, 아무것도 안 바꿈 |
| 인증서 일부만 지정 | 시작하지 않음 (`셋 다 주거나 셋 다 비워야 합니다`) |

**수용 기준**

| 확인 | 방법 |
|---|---|
| 6개 센서 · 토픽 · 스키마 통과 | `test_config_has_six_sensors`, `test_schema_and_topic`, `test_valid_scenarios_pass_real_schema` |
| seq 증가 · 재시작 시 더 큼 | `test_seq_increments_per_sensor`, `test_seq_starts_from_epoch_ms_so_restart_is_larger` |
| 시나리오별 동작 | `test_normal_stays_in_range`, `test_spike_is_one_shot`, `test_sustained_keeps_exceeding`, `test_drift_rises_and_recovers`, `test_invalid_cycles_through_kinds`, `test_duplicate_sends_same_seq_twice`, `test_out_of_order_reverses_pairs`, `test_out_of_order_held_message_not_lost_on_switch`, `test_burst_sends_many` |
| 명령 · 끊김 | `test_drop_and_resume`, `test_all_target`, `test_unknown_scenario_rejected`, `test_console_commands`, `test_console_thread_reads_stream` |
| 실제 실행 | 시뮬레이터 화면에 `MQTT 연결됨`, `시작: 센서 6개, 주기 5.0초`, `list`에 6개 normal |

근거 파일: `simulator/config/sensors.yaml`, `simulator/sim/{message,sensors,scenarios,simulator,console,config}.py`, `simulator/sim/publishers/mqtt.py`

---

### F-02 측정값 수집 · 전달

**설명.** 센서가 보낸 메시지에 **서버가 받은 시각**을 붙여 대기 줄(SQS)에 넣는다. worker가 처리에 실패하면 메시지를 지우지 않아 나중에 다시 처리되고, 3번 실패하면 따로 모아 둔다(DLQ). 값이 쌓여 있어도 잃어버리지 않게 하는 기능이다.

**입력.** 토픽 `sensors/+/telemetry`로 들어오는 MQTT 메시지.

**처리 규칙**

1. 규칙 `SELECT *, timestamp() AS received_at FROM 'sensors/+/telemetry'`: 메시지 내용 그대로 + `received_at`(받은 시각, Unix ms)을 붙인다.
2. 붙인 결과를 대기 줄 `iot-ingest-queue`에 넣는다. **형식(스키마) 검사는 여기서 하지 않는다** (F-03이 한다).
3. 대기 줄 설정

   | 항목 | 값 |
   |---|---|
   | 보관 기간 | 4일 (345,600초) |
   | 처리 중 숨김 시간 (VisibilityTimeout) | 30초 |
   | DLQ로 보내는 기준 (maxReceiveCount) | 3번 받고도 지워지지 않으면 |
   | DLQ `iot-ingest-dlq` 보관 기간 | 14일 |

4. worker는 한 번에 최대 10건을, 최대 20초 기다리며 받는다(long polling).
5. 처리에 **성공한 메시지만 지운다**. 실패한 메시지는 지우지 않아 30초 뒤 다시 받는다.

**출력.** 대기 줄의 메시지 (원래 내용 + `received_at`).

**예외 · 오류**

| 상황 | 동작 |
|---|---|
| JSON이 아님 / JSON 객체가 아님 | 대기 줄에 넣지 않고 규칙 에러 로그에 기록 (`JSONParseError`). 실제 AWS는 CloudWatch Logs, 로컬은 `out/iot-rule-errors.jsonl` |
| 대기 줄에 넣기 실패 | 규칙 에러 로그에 기록 (`SQSActionFailed`) |
| worker가 처리 중 일시적 오류 (장부 · 알림 통로 장애) | 지우지 않음 → 30초 뒤 다시 처리 → 3번 실패하면 DLQ. 실패 수는 `sensor_worker_failures_total` |
| worker가 대기 줄에서 받기 실패 | 로그 남기고 5초 뒤 다시 시도 |
| worker가 멈춰 있음 | 메시지가 대기 줄에 쌓였다가 worker가 돌아오면 처리 (최대 4일) |

**수용 기준**

| 확인 | 방법 |
|---|---|
| received_at 붙이기, JSON 아님 거르기 | `test_transform_adds_received_at`, `test_transform_rejects_non_object`, `test_bridge_forwards_json_and_logs_errors` |
| 대기 줄 · DLQ 설정 | `test_init_creates_queue_with_dlq` |
| 성공만 지우고 실패는 남김 | `test_worker_deletes_processed_and_keeps_failed` |
| 실제 실행 | S5: 규칙 에러 로그에 `JSONParseError` 1줄. [step2 안내서 5.3](step2-runbook.md#53-worker를-잠깐-멈추면): worker를 멈추면 대기 줄이 쌓이고(`대기 29`) 다시 켜면 0 |

근거 파일: `local/rule_bridge.py`, `local/init_aws.py` (FOUR_DAYS · FOURTEEN_DAYS · VISIBILITY_TIMEOUT · MAX_RECEIVE_COUNT), `services/sensor-worker/app/main.py` (run_once), `services/sensor-worker/app/config.py` (SQS_MAX_MESSAGES 10 · SQS_WAIT_SECONDS 20)

---

### F-03 메시지 검증

**설명.** 형식이 틀린 메시지가 장부와 알림을 망가뜨리지 않도록 처음에 걸러 낸다.

**입력.** 대기 줄에서 받은 메시지 본문.

**처리 규칙**

1. JSON으로 읽는다. JSON이 아니거나 객체가 아니면 위반(이유 `json`).
2. [스키마 v1](#51-mqtt-토픽과-메시지-스키마-v1)로 검사한다. 위반이 여러 개면 첫 번째 위반의 종류를 이유로 쓴다 (`required` 빠짐, `const` 값이 틀림, `type` 타입 틀림, `maximum` · `minimum` 범위 밖, `pattern` 형식 틀림, `enum` 허용 값 아님 등).
3. 위반 메시지는 **버린다**: 장부에 쓰지 않고, 알림도 없고, 대기 줄에서도 지운다 (다시 처리해도 똑같이 틀리므로 DLQ로 보내지 않음).
4. 위반 수를 이유별로 센다: `invalid_messages_total{reason}`, `sensor_worker_messages_total{result="invalid"}`.

**출력.** 통과한 메시지 → F-04로. 위반 → 로그(`스키마 위반(<이유>), 버림: <본문 앞 300자>`) + 숫자.

**예외 · 오류.** 검증 자체는 실패하지 않는다. 메시지에 `received_at`이 없으면(규칙을 거치지 않은 경우) worker가 처리한 시각을 넣는다.

**수용 기준**

| 확인 | 방법 |
|---|---|
| 위반은 버리고 아무것도 안 씀 | `test_invalid_is_dropped_without_writes` |
| 시뮬레이터의 잘못된 메시지가 실제 스키마에 걸림 | `test_invalid_scenario_fails_real_schema`, `python schema/validate_examples.py` (PASS 4줄) |
| 실제 실행 | S5: `invalid_messages_total`이 `required` · `const` · `type` · `maximum` · `pattern` 5가지 모두 1 이상 |

근거 파일: `services/sensor-worker/app/processor.py` (`_parse`, `process`), `schema/telemetry.v1.json`, `services/sensor-worker/app/metrics.py`

---

### F-04 측정값 저장 · 센서 상태 관리

**설명.** 모든 측정값을 그래프용으로 1시간 저장하고, 센서마다 "지금 상태"를 하나씩 유지한다. 같은 메시지가 두 번 오거나 순서가 뒤바뀌어 와도 지금 상태가 거꾸로 가지 않게 한다.

**입력.** 검증을 통과한 메시지 + F-05가 판정한 수준.

**처리 규칙**

1. **측정 이력**(`iot_sensor_readings`)에는 **늦은 메시지 · 중복 메시지도 항상** 저장한다.
   - 정렬 키 `<측정 시각 ms 13자리>#<seq>` → 같은 ms에 여러 건(burst)이어도 겹치지 않고, 같은 메시지 두 번은 한 줄로 덮어써진다.
   - 자동 삭제 시각(TTL) = 받은 시각 + **3,600초(1시간)**.
2. **센서 상태**(`iot_sensor_state`)는 **이번 seq가 저장된 seq보다 클 때만** 바꾼다 (조건부 쓰기, 처음 오는 센서는 바로 저장).
   - 바꾸는 것: 마지막 seq · msg_id · 값 · 측정 시각 · 받은 시각(`last_seen`) · 수준 · 종류 · 단위
   - 연속 초과 횟수(`breach_count`): 수준이 정상이면 0으로, 경고 · 위험이면 1 더함
   - 알림 수준(`alert_level`)은 처음엔 ok
3. 결과 구분

   | 결과 | 조건 | 다음 단계 |
   |---|---|---|
   | processed | 상태를 바꿈 | F-05 진행 |
   | stale (늦은 메시지) | seq가 저장값 이하, msg_id가 다름 | 멈춤 (이력만 남음) |
   | duplicate (중복) | seq가 저장값 이하, msg_id가 같음 (재전달 포함) | **저장된 상태로** F-05 다시 판단 (알림 직전에 실패했던 경우 복구) |

**출력.** 측정 이력 1줄, 센서 상태 갱신, `sensor_worker_messages_total{result}`.

**예외 · 오류.** 장부 쓰기 실패 → 예외 → 메시지를 지우지 않음 → 재전달 (F-02).

**수용 기준**

| 확인 | 방법 |
|---|---|
| 정상 메시지가 상태 · 이력에 저장 | `test_normal_writes_state_and_reading` |
| 늦은 메시지는 상태 안 바꾸고 이력만 | `test_stale_message_ignored_but_history_kept` |
| 중복은 한 번만 | `test_duplicate_counts_once` |
| 같은 ms 여러 건 모두 저장 | `test_burst_same_ms_keeps_every_reading` |
| 실제 실행 | S6: `result="duplicate"` · `result="stale"`이 0보다 크고 센서 6개 상태가 모두 ok |

근거 파일: `services/sensor-worker/app/store.py` (`put_reading`, `update_state`, `READINGS_TTL_SECONDS = 3600`), `services/sensor-worker/app/processor.py`

---

### F-05 이상 감지

**설명.** 측정값을 임계치와 비교해 정상 · 경고 · 위험을 판정한다. 값이 한 번 튀는 것은 무시하고, **3번 연속** 기준을 넘어야 이상(이상징후)으로 본다.

**입력.** 측정값, 그 종류의 임계치(`iot_thresholds`), 센서 상태(연속 횟수 · 알림 수준).

**임계치 (초기값)**

| 종류 | 경고 | 위험 | 연속 횟수 | 중복 방지 |
|---|---|---|---|---|
| 온도 (C) | 30 이상 | 33 이상 | 3 | 300초 |
| 습도 (%) | 30 이하 또는 70 이상 | 20 이하 또는 78 이상 | 3 | 300초 |
| 전력 (kW) | 6 이상 | 7 이상 | 3 | 300초 |

**처리 규칙**

1. 판정 순서: 위험 기준을 먼저 보고, 아니면 경고 기준. `_high`는 이상(≥), `_low`는 이하(≤).
2. 임계치는 장부에서 읽어 메모리에 두고 **60초마다** 다시 읽는다 (장부의 값을 바꾸면 1분 안에 반영).
3. 알림 수준 전환 규칙

   ![알림 수준 전환](images/spec/alert-states.png)

   | 사건 | 조건 |
   |---|---|
   | 발생 (opened) | 지금 알림이 없고(ok), 연속 초과 횟수 ≥ 3. 새 알림 수준 = 지금 값의 수준 |
   | 악화 (escalated) | 알림 중이고, 지금 값의 수준이 알림 수준보다 높음 (경고 → 위험) |
   | 복구 (resolved) | 알림 중이고, 지금 값이 정상 |
   | (알리지 않음) | 위험 → 경고처럼 덜해짐. 알림 수준은 위험으로 그대로 둠 (깜빡임 방지) |

4. 사건이 생기면 알림 수준을 바꾼다. 여러 worker가 동시에 바꾸려 해도 **한 곳만** 성공한다 (조건부 쓰기 `alert_level = 이전 값`).
5. 바꾼 worker가 **이상징후**(`iot_anomalies`)에 기록한다: 사건 · 수준 · 이전 수준 · 값 · 넘은 기준 · 알림을 보냈는지(`notified`). 날짜(UTC)별로 모은다.

**출력.** 알림 수준 변경, 이상징후 1줄, F-06 호출.

**예외 · 오류**

| 상황 | 동작 |
|---|---|
| 임계치가 없는 종류 (예: vibration) | 정상으로 처리, 알림 없음 (로그 경고) |
| 처음 임계치 읽기 실패 | 처리 실패 → 재전달 |
| 나중에 다시 읽기 실패 | 이전 임계치를 계속 씀 |

**수용 기준**

| 확인 | 방법 |
|---|---|
| 전환 규칙 | `test_decide` |
| 1번 튄 값은 알림 없음 | `test_spike_does_not_alert` / S1 `알림 0건` |
| 3번째에 한 번만 발생 | `test_sustained_alerts_once_after_n` / S2: 9초 뒤 `crit ok 2`, 18초 뒤 `[CRIT]` |
| 경고 → 위험 → 복구 | `test_drift_escalates_then_resolves` / S4 `[WARN]` 다음 `[CRIT] ... 더 나빠져` |
| 낮은 쪽 기준 (습도) | `test_humidity_low_side` |
| 임계치 없는 종류 | `test_unknown_type_without_threshold_is_ok` |

근거 파일: `services/sensor-worker/thresholds.json`, `services/sensor-worker/app/thresholds.py` (`Threshold.level`, `ThresholdCache` 60초), `services/sensor-worker/app/processor.py` (`decide`, `_apply`), `services/sensor-worker/app/store.py` (`set_alert_level`, `put_anomaly`)

---

### F-06 알림 발송

**설명.** 이상징후가 생기면(발생 · 악화 · 복구) Slack과 이메일로 알린다. 같은 알림이 짧은 시간에 반복되면 보내지 않아 알림 폭탄을 막는다.

**입력.** F-05의 사건 (센서 · 사건 · 새 수준 · 값 · 넘은 기준).

**처리 규칙**

1. **중복 방지 키** = `<센서ID>#<수준>` (복구는 `<센서ID>#resolved`). 키가 없거나 만료됐을 때만 보낸다. 만료 = 보낸 시각 + **300초**.
2. 보내지 않은 경우에도 알림 수준 변경과 이상징후 기록은 한다 (`notified = false`, 화면에 "알림 생략 (5분 안 중복)").
3. SNS 토픽 `iot-alert-topic`에 한 번 보내면 받는 곳별 본문이 나뉜다 ([5.4](#54-sns-알림-형식)):
   - Slack(Amazon Q Developer): 이모지 + `[CRIT]` 제목, 한국어 설명, 같은 센서 알림은 한 스레드로
   - 이메일: 제목 `[IoT CRIT] temp-r01-01 35.2C` (100자 제한), 한국어 문장
4. 보낸 알림은 **알림 이력**(`iot_alert_history`)에 남긴다 (제목, SNS 메시지 ID).

**문장 예** (실제 출력)

| 사건 | 문장 |
|---|---|
| 발생 | 랙 r01 온도 센서(temp-r01-01)가 34.8C로 위험 기준(33C)을 3회 연속 넘었습니다. |
| 악화 | 랙 r02 온도 센서(temp-r02-01)가 더 나빠져 33.1C로 위험 기준(33C)을 3회 연속 넘었습니다. |
| 복구 | 랙 r01 온도 센서(temp-r01-01)가 23.9C로 정상 범위로 돌아왔습니다. (이전 수준: 위험) |

**출력.** SNS 메시지 1건, 알림 이력 1줄, `sensor_worker_alerts_total{event,level,notified}`.

**예외 · 오류**

| 상황 | 동작 |
|---|---|
| SNS 발송 실패 | 중복 방지 키를 지우고 처리 실패 → 메시지가 재전달되면 저장된 상태로 다시 판단해 **알림을 다시 보냄** (알림을 잃지 않음) |
| 중복 방지 기간 안 | 보내지 않음, 기록만 |

**수용 기준**

| 확인 | 방법 |
|---|---|
| 한 번만 발송 | `test_sustained_alerts_once_after_n` |
| 5분 안 반복은 생략, 5분 뒤엔 다시 | `test_dedup_suppresses_flapping_within_window` / S3 `알림 0건`, `알림=생략(중복 방지)` |
| SNS 실패 후 재전달 때 발송 | `test_sns_failure_then_redelivery_still_alerts` |
| 실제 실행 | S2 `[CRIT]` → `[RESOLVED]`, `python local/show.py alerts`(로컬 알림함) |

근거 파일: `services/sensor-worker/app/notifier.py`, `services/sensor-worker/app/processor.py` (`_apply`), `services/sensor-worker/app/store.py` (`acquire_dedup`, `release_dedup`, `put_alert_history`)

---

### F-07 센서 연결 상태 판정

**설명.** 센서가 고장 나면 이상한 값이 오는 게 아니라 **값이 아예 안 온다**. 그래서 마지막으로 값을 받은 뒤 지난 시간으로 연결 상태를 판정한다. 모든 센서가 끊기면 센서 고장이 아니라 중간 경로 장애로 본다.

**입력.** 센서 상태의 `last_seen`(서버가 마지막으로 받은 시각), 지금 시각.

**처리 규칙**

![연결 상태 판정](images/spec/connection.png)

| 상태 | 조건 (마지막 수신 뒤 지난 초) |
|---|---|
| 정상 online | ≤ 15 |
| 지연 stale | 15 초과 ~ 60 이하 |
| 응답 없음 offline | 60 초과 |
| 수집 경로 장애 pipeline_down | 센서가 1개 이상 있고 **모두** offline |

- 판정은 API를 부를 때마다 계산한다 (저장하지 않음).
- 이 판정으로 알림을 보내지는 않는다 (화면 표시만). → [9.3](#93-알려진-한계)
- 기준 초는 환경 변수 `STALE_AFTER_SECONDS`(15) · `OFFLINE_AFTER_SECONDS`(60)로 바꿀 수 있다.

**출력.** `/api/sensors` 응답의 `connection`, `seconds_since_seen`, `summary.online/stale/offline/pipeline_down`.

**수용 기준**

| 확인 | 방법 |
|---|---|
| 상태 구분 · 요약 | `test_sensors_connection_and_summary` |
| 모두 offline → 장애 | `test_pipeline_down_when_all_offline` |
| 센서 없음 → 장애 아님 | `test_no_sensors_is_not_pipeline_down` |
| 실제 실행 | S8: 20초 뒤 `stale`, 1분 10초 뒤 `offline`. S9: `'offline': 6`, `'pipeline_down': True` |

근거 파일: `services/dashboard-api/app/main.py` (`connection`, `sensors`), `services/dashboard-api/app/config.py`

---

### F-08 대시보드 데이터 조회 (API)

**설명.** 화면이 필요한 데이터를 장부에서 읽어 JSON으로 준다. **읽기만** 하고 쓰지 않는다.

**엔드포인트** (요청 · 응답 예시는 [5.6](#56-dashboard-api-엔드포인트))

| 요청 | 주는 것 | 범위 · 기본값 |
|---|---|---|
| `GET /api/sensors` | 센서별 현재 상태 + 연결 상태 + 요약 (F-07) | - |
| `GET /api/sensors/{sensor_id}/readings?minutes=` | 한 센서의 최근 측정값 + 그 종류의 임계치 | minutes 1 ~ 60, 기본 60 |
| `GET /api/readings?minutes=` | 모든 센서의 최근 측정값 + 임계치 전부 (화면 한 번에) | minutes 1 ~ 60, 기본 15 |
| `GET /api/anomalies?hours=` | 최근 이상징후 (최신순) | hours 1 ~ 72, 기본 24 |
| `GET /api/alerts?hours=` | 최근 보낸 알림 (최신순) | hours 1 ~ 72, 기본 24 |
| `GET /api/thresholds` | 임계치 (종류 이름순) | - |

**처리 규칙**

1. 센서 목록은 센서 ID 순으로 정렬한다.
2. 측정값은 정렬 키 범위(`sk ≥ 시작 시각`)로 찾고, **시각 조건으로 한 번 더 거른다** (장부의 자동 삭제가 늦을 수 있어서).
3. 이상징후 · 알림은 날짜(UTC)별로 저장되므로, 요청한 시간이 걸친 **날짜를 모두** 찾는다 (한국 시각 하루가 UTC 이틀에 걸침).
4. API 설명서: `/api/docs` (요청 · 응답 형식이 코드에서 자동 생성).

**예외 · 오류**

| 상황 | 응답 |
|---|---|
| 없는 센서의 readings | 404 `{"detail": "센서 없음: <id>"}` |
| 범위 밖 (minutes 0 · 61, hours 73 등) | 422 (어느 값이 왜 틀렸는지 설명) |
| 장부 연결 실패 · 테이블 없음 | 500 (화면은 마지막 값을 유지하고 "API 연결 실패" 표시, F-09) |

**수용 기준**

| 확인 | 방법 |
|---|---|
| 기간 범위 · 90분 전 데이터 제외 · 임계치 포함 | `test_readings_window_and_threshold` |
| 한 번에 모든 센서 | `test_all_readings_in_one_request` |
| 404 · 422 | `test_readings_errors` |
| UTC 날짜를 넘는 조회, 최신순 | `test_anomalies_across_utc_days_newest_first`, `test_utc_days_between_crosses_midnight` |
| 알림 · 임계치 | `test_alerts`, `test_thresholds` |
| 실제 실행 | `localhost:8080/api/docs`에서 각 요청 실행 |

근거 파일: `services/dashboard-api/app/main.py`, `services/dashboard-api/app/repo.py`, `services/dashboard-api/app/config.py`

---

### F-09 실시간 대시보드 화면

**설명.** 센서 6개의 지금 상태, 최근 그래프, 이상징후를 **클릭 없이 한 화면에** 보여 준다. 자세한 화면 구성은 [6장](#6-화면-명세).

**입력.** F-08의 API (`/api/sensors` 3초, `/api/readings` 5초, `/api/anomalies?hours=24` 10초마다).

**처리 규칙**

1. **한 줄 요약**: 상황을 문장으로 (우선순위: 데이터 없음 → 수집 경로 장애 → 위험 · 경고 · 지연 · 응답 없음 개수 → 모두 정상).
2. **상태별 개수**: 위험 · 경고 · 지연 · 응답 없음 · 정상. 응답 없음인 센서는 위험 · 경고 개수에서 빼고, 정상은 "수준 정상 + 연결 정상"인 센서만 센다.
3. **센서 칸**: 행 = 랙, 열 = 측정 종류. 같은 열은 같은 y축(랙끼리 바로 비교). 칸마다 지금 값, 상태, 그래프, 경고 · 위험 기준선.
4. **칸의 상태 표시**: 응답 없음이면 "응답 없음", 아니면 지금 값의 수준(정상 · 경고 · 위험). 지연 · 응답 없음이면 "마지막 수신 N초 전", 알림 중이면 "알림 중, 연속 N회", 기준만 넘었으면 "연속 N회 초과, 3회면 알림".
5. **그래프**: 15초 넘게 빈 구간은 선을 끊는다 (끊김이 그래프에도 보임).
6. **기간 전환**: 5분(기본) · 15분 · 60분. 6개 그래프에 함께 적용.
7. **같은 시각 짚기**: 한 그래프에 마우스를 올리면 6개 그래프가 같은 시각에 세로선을 긋고 그 시각(±15초 안)의 값을 보여 준다. 키보드 ←/→로도 이동, Esc로 끔.
8. **이상징후 목록**: 최근 24시간, 최신순 최대 40개. 발생 · 악화 · 복구, 값, 기준, 알림을 보냈는지/생략했는지.
9. **표 보기**: "지금 값 표로 보기"를 펼치면 센서 · 값 · 상태 · 수신 시각 표.
10. **장애 표시**: 수집 경로 장애면 경고 띠. API 실패 시 마지막으로 받은 화면을 유지하고 오른쪽 위에 "API 연결 실패, N초 전 값". 한 번도 받지 못했으면 빨간 띠.
11. 요청이 응답하지 않으면 갱신 주기 또는 8초 중 짧은 쪽에서 끊고 "응답 시간 초과"로 처리.

**출력.** 브라우저 화면.

**수용 기준** (화면은 자동 테스트가 없어 실제 실행으로 확인)

| 확인 | 방법 |
|---|---|
| 모두 정상 표시 | 안내서 2.7 / 3.10: "센서 6개 모두 정상입니다", 정상 6 |
| 위험 · 복구 · 생략 · 악화 | S2 · S3 · S4 화면 |
| 지연 · 응답 없음 · 수집 경로 장애 | S8 · S9 화면 |
| 같은 시각 짚기 · 기간 · 표 | 안내서 "화면에서 더 해 볼 것" |
| API 실패 표시 | step2 안내서 5.4 (dynamodb 재시작) |

근거 파일: `services/web/src/App.jsx` (`headline`, 폴링 주기), `services/web/src/components/SensorTile.jsx` (GAP_MS · SNAP_MS 15초), `services/web/src/components/EventFeed.jsx`, `services/web/src/components/StatusIcon.jsx`, `services/web/src/lib.js` (`usePoll`)

---

### F-10 운영 상태 확인

**설명.** 운영하는 사람(나중에 Kubernetes)이 프로그램이 살아 있는지, 얼마나 처리하는지 볼 수 있게 한다.

| 대상 | 요청 | 응답 |
|---|---|---|
| worker | `GET :8081/healthz` | 마지막으로 대기 줄을 확인한 지 90초 안이면 200 `ok`, 아니면 503 `stalled` |
| worker | `GET :8081/metrics` | Prometheus 형식 숫자 (아래) |
| dashboard-api | `GET /healthz` | 200 `{"status":"ok"}` |
| dashboard-api | `GET /metrics` | 요청 수 · 처리 시간 |

**지표**

| 이름 | 뜻 |
|---|---|
| `sensor_worker_messages_total{result}` | 처리 결과별 수: processed · stale · duplicate · invalid |
| `invalid_messages_total{reason}` | 검증 위반 이유별 수 |
| `sensor_worker_alerts_total{event,level,notified}` | 이상징후 · 알림 수 |
| `sensor_worker_failures_total` | 일시적 처리 실패 (재전달 대상) |
| `sensor_worker_process_seconds` | 메시지 하나 처리 시간 |
| `sensor_worker_end_to_end_seconds` | 측정 시각부터 처리 완료까지 |
| `dashboard_api_requests_total{route,status}` | API 요청 수 (route는 `/api/sensors/{sensor_id}/readings`처럼 묶음) |
| `dashboard_api_request_seconds{route}` | API 처리 시간 |

**로그**: worker는 시작 · 종료, 이상징후(`opened temp-r01-01 ok→crit 값=35.1 알림=보냄`), 검증 위반, 처리 실패를 남긴다. 레벨은 `LOG_LEVEL`(기본 INFO). 종료 신호를 받으면 지금 받은 묶음까지 처리하고 멈춘다.

**수용 기준**

| 확인 | 방법 |
|---|---|
| API health · metrics · 설명서 | `test_health_metrics_cors` |
| 실제 실행 | 안내서 3.10: `curl -s localhost:8081/healthz` → `ok`, `failures_total 0.0` |

근거 파일: `services/sensor-worker/app/main.py` (HEALTHY_IF_POLLED_WITHIN 90), `services/sensor-worker/app/metrics.py`, `services/dashboard-api/app/main.py`

---

## 5. 인터페이스 명세

### 5.1 MQTT 토픽과 메시지 스키마 v1

- 토픽: `sensors/<sensor_id>/telemetry` (예: `sensors/temp-r01-01/telemetry`), QoS 1
- 기준 파일: `schema/telemetry.v1.json` (시뮬레이터 테스트와 worker가 **같은 파일**로 검사 → 둘이 어긋나면 테스트가 실패)

```json
{"v":1,"msg_id":"0b7c8f2e-6a1d-4c3e-9f4b-2a1e5d6c7b8a","sensor_id":"temp-r01-01","type":"temp","value":24.7,"unit":"C","ts":"2026-11-16T02:56:27.465Z","seq":1794797762464}
```

| 필드 | 필수 | 형식 | 설명 |
|---|---|---|---|
| `v` | ○ | 1 | 스키마 버전 |
| `msg_id` | ○ | UUID v4 | 메시지마다 다름 |
| `sensor_id` | ○ | `<종류>-r<랙 2자리>-<번호 2자리>` | 예: `humidity-r02-01` |
| `type` | ○ | temp · humidity · power · vibration · leak | 센서 종류 |
| `value` | ○ | 숫자 | 측정값 |
| `unit` | ○ | C · % · kW · mm/s · bool | 종류와 짝이 맞아야 함 |
| `ts` | ○ | `YYYY-MM-DDTHH:MM:SS.mmmZ` (UTC, 밀리초) | 측정 시각 |
| `seq` | ○ | 정수 ≥ 1 | 센서별 순서 번호 |
| `received_at` | | 정수 (Unix ms) | 규칙이 붙임. 센서는 보내지 않음 |

종류별 짝: temp ↔ C (-40 ~ 100) · humidity ↔ % (0 ~ 100) · power ↔ kW (0 ~ 50) · vibration ↔ mm/s (0 ~ 100) · leak ↔ bool (0 또는 1). 위 필드 외에는 넣을 수 없다(`additionalProperties: false`).

### 5.2 IoT Rule

```sql
SELECT *, timestamp() AS received_at FROM 'sensors/+/telemetry'
```

| 항목 | 값 |
|---|---|
| 규칙 이름 | `iot_ingest_to_sqs` |
| 액션 | SQS `iot-ingest-queue`로 보냄 |
| 에러 액션 | CloudWatch Logs `iot-rule-errors` (로컬: `out/iot-rule-errors.jsonl`) |
| 에러 기록 형식 (로컬) | `{"time", "ruleName", "topic", "error", "payloadBase64"}` |

### 5.3 SQS 대기 줄

| 큐 | 보관 | VisibilityTimeout | 재전달 · DLQ |
|---|---|---|---|
| `iot-ingest-queue` | 4일 | 30초 | 3번 받고도 안 지워지면 `iot-ingest-dlq`로 |
| `iot-ingest-dlq` | 14일 | 기본값 | - |
| `iot-alert-inbox` (로컬 전용) | 기본값 | 기본값 | SNS를 구독해 알림을 받아 두는 곳 (Slack · 이메일 대신) |

### 5.4 SNS 알림 형식

토픽 `iot-alert-topic`, `MessageStructure=json`으로 받는 곳별 본문을 함께 보낸다.

**Slack용 (`default`, Amazon Q Developer 사용자 정의 알림 형식)** — 실제 출력:

```json
{"version": "1.0", "source": "custom",
 "content": {"textType": "client-markdown",
             "title": ":red_circle: [CRIT] power-r01-01 7.56kW",
             "description": "랙 r01 전력 센서(power-r01-01)가 7.56kW로 위험 기준(7kW)을 3회 연속 넘었습니다.\n측정 시각(UTC): `2026-11-16T02:57:27.465Z`",
             "keywords": ["power", "rack-r01", "CRIT"]},
 "metadata": {"threadId": "power-r01-01"}}
```

| 사건 | 이모지 · 꼬리표 |
|---|---|
| 발생 경고 | `:warning:` `[WARN]` |
| 발생 · 악화 위험 | `:red_circle:` `[CRIT]` |
| 복구 | `:white_check_mark:` `[RESOLVED]` |

**이메일용 (`email`)**: 제목 `[IoT CRIT] power-r01-01 7.56kW`, 본문 = 위 문장 + 센서 ID + 측정 시각(UTC).

### 5.5 DynamoDB 테이블 6개

모두 온디맨드(쓴 만큼 과금). 이름 앞 `iot_`는 `TABLE_PREFIX`로 바꿀 수 있다.

| 테이블 | 파티션 키 | 정렬 키 | 자동 삭제 (TTL) | 쓰는 곳 → 읽는 곳 | 주요 속성 |
|---|---|---|---|---|---|
| `iot_thresholds` | sensor_type | - | - | 초기화 → worker · API | warn_high · crit_high · warn_low · crit_low · consecutive_n · dedup_seconds · unit |
| `iot_sensor_state` | sensor_id | - | - | worker → API | last_seq · last_msg_id · last_value · last_ts · last_seen · level · alert_level · breach_count · sensor_type · unit |
| `iot_sensor_readings` | sensor_id | sk = `<ts_ms 13자리>#<seq>` | expires_at = 받은 시각 + 1시간 | worker → API | ts_ms · value · seq · msg_id · received_at |
| `iot_anomalies` | day (UTC `YYYY-MM-DD`) | sk = `<at_ms 13자리>#<sensor_id>#<seq>` | - | worker → API | event · level · prev_level · value · unit · limit · notified · ts · at_ms |
| `iot_alert_dedup` | alert_key = `<sensor_id>#<수준 또는 resolved>` | - | expires_at = 보낸 시각 + 300초 | worker | expires_at |
| `iot_alert_history` | day (UTC) | sk (위와 같은 형식) | - | worker → API | event · level · subject · sns_message_id · value · ts |

실제 저장 예 (`iot_anomalies` 1줄):

```json
{"day": "2026-11-16", "sk": "1794797787469#temp-r01-01#1794797762464", "at_ms": "1794797787469", "event": "opened",
 "level": "crit", "prev_level": "ok", "sensor_id": "temp-r01-01", "sensor_type": "temp", "value": "34.8", "unit": "C",
 "limit": "33", "notified": true, "seq": "1794797762464", "ts": "2026-11-16T02:56:27.465Z"}
```

### 5.6 dashboard-api 엔드포인트

모든 경로는 `/api` 아래 (운영에서 로드밸런서가 `/api`를 이 서비스로 보낸다). 아래 응답은 실제 실행에서 받은 것을 줄인 것이다 (`...` = 같은 형식 반복).

**`GET /api/sensors`** → 200

```json
{"summary": {"total": 6, "online": 5, "stale": 1, "offline": 0, "alerting": 0, "pipeline_down": false,
             "stale_after_seconds": 15, "offline_after_seconds": 60, "generated_at_ms": 1794797825673},
 "sensors": [{"sensor_id": "humidity-r02-01", "sensor_type": "humidity", "unit": "%", "value": 49.2,
              "level": "ok", "alert_level": "ok", "breach_count": 0, "last_ts": "2026-11-16T02:56:37.465Z",
              "last_seen_ms": 1794797797476, "seconds_since_seen": 28.2, "connection": "stale"}, ...]}
```

**`GET /api/sensors/temp-r01-01/readings?minutes=1`** → 200

```json
{"sensor_id": "temp-r01-01", "unit": "C", "minutes": 1,
 "threshold": {"sensor_type": "temp", "unit": "C", "warn_high": 30.0, "crit_high": 33.0, "warn_low": null, "crit_low": null,
               "consecutive_n": 3, "dedup_seconds": 300},
 "points": [{"ts_ms": 1794797767465, "value": 24.1}, {"ts_ms": 1794797772465, "value": 24.0}, ...]}
```

**`GET /api/readings?minutes=1`** → 200: `{"minutes", "from_ms", "to_ms", "thresholds": [임계치 3개], "series": [{"sensor_id", "sensor_type", "unit", "points": [...]}, ...]}`

**`GET /api/anomalies?hours=24`** → 200

```json
{"hours": 24,
 "items": [{"at_ms": 1794797797470, "sensor_id": "temp-r01-01", "sensor_type": "temp", "event": "resolved", "level": "ok",
            "prev_level": "crit", "value": 23.9, "unit": "C", "ts": "2026-11-16T02:56:37.465Z", "limit": null, "notified": true, "subject": null},
           {"at_ms": 1794797787469, "event": "opened", "level": "crit", "prev_level": "ok", "value": 34.8, "limit": 33.0, "notified": true, ...}]}
```

**`GET /api/alerts?hours=24`** → 200: 위와 같은 모양, `subject`에 알림 제목 (`"[IoT RESOLVED] temp-r01-01 23.9C"`)

**`GET /api/thresholds`** → 200: `[{"sensor_type": "humidity", "unit": "%", "warn_high": 70.0, "crit_high": 78.0, "warn_low": 30.0, "crit_low": 20.0, "consecutive_n": 3, "dedup_seconds": 300}, ...]`

**오류**

| 요청 | 응답 |
|---|---|
| `GET /api/sensors/nope/readings` | 404 `{"detail": "센서 없음: nope"}` |
| `GET /api/readings?minutes=61` | 422 `{"detail": [{"type": "less_than_equal", "loc": ["query", "minutes"], "msg": "Input should be less than or equal to 60", ...}]}` |

API 설명서 화면 (`/api/docs`):

![API 설명서](images/runbook2/api-docs.png)

### 5.7 포트 · 주소 (로컬)

| 대상 | step1 | step2 |
|---|---|---|
| 대시보드 화면 | `localhost:5173` | `localhost:8080` |
| dashboard-api | `localhost:8000` | `localhost:8000` (화면을 거치면 `localhost:8080/api/...`) |
| worker health · metrics | `localhost:8081` | `localhost:8081` |
| MQTT | `localhost:1883` | `localhost:1883` |

---

## 6. 화면 명세

### 6.1 화면 영역

![대시보드 영역](images/runbook/web-normal.png)

| 번호 | 영역 | 내용 | 기능 규칙 |
|---|---|---|---|
| ① | 한 줄 요약 | 지금 상황을 문장으로 + 상태 아이콘 | F-09 규칙 1 |
| ② | 랙 이름 | 행 = 랙 (r01, r02) | F-09 규칙 3 |
| ③ | 측정 종류 머리 | 열 = 온도 · 습도 · 전력, 단위, 경고 · 위험 기준 | F-09 규칙 3 |
| ④ | 이상징후 목록 + 표 보기 | 최근 24시간 사건, 아래 "지금 값 표로 보기" | F-09 규칙 8, 9 |
| ⑤ | 센서 칸 | 센서 ID, 상태 칩, 지금 값, 안내 문구, 그래프, 기준선 | F-09 규칙 4, 5 |
| ⑥ | 상태별 개수 | 위험 · 경고 · 지연 · 응답 없음 · 정상 | F-09 규칙 2 |
| ⑦ | 기간 + 갱신 | 5분 · 15분 · 60분, "N초 전 갱신" 또는 "API 연결 실패" | F-09 규칙 6, 10 |

### 6.2 한 줄 요약 문구

| 상황 | 문구 (실제 코드) |
|---|---|
| 아직 응답 전 | 센서 상태를 불러오는 중입니다 |
| 센서 0개 | 아직 들어온 센서 데이터가 없습니다. 시뮬레이터를 실행하세요 |
| 수집 경로 장애 | 모든 센서에서 60초 넘게 데이터가 오지 않습니다 |
| 이상 있음 | 센서 6개 중 위험 1개, 경고 1개, 응답 지연 1개, 응답 없음 1개 (해당하는 것만) |
| 모두 정상 | 센서 6개 모두 정상입니다 |

### 6.3 상태 표시 5가지

![상태 아이콘](images/spec/status-icons.png)

| 상태 | 칸 모양 |
|---|---|
| 정상 | 기본 칸 |
| 경고 | 노란 위 테두리 + 옅은 노란 배경 |
| 위험 | 빨간 위 테두리 + 옅은 빨간 배경 |
| 지연 | 주황 위 테두리, "◑ 마지막 수신 N초 전" (칩은 지금 값의 수준) |
| 응답 없음 | 회색 위 테두리 + 빗금 배경, 값이 흐려짐, "⊘ 마지막 수신 N초 전" |

| 위험 | 지연 | 응답 없음 |
|---|---|---|
| ![위험](images/runbook2/web-crit.png) | ![지연](images/runbook2/web-stale.png) | ![응답 없음](images/runbook2/web-offline.png) |

### 6.4 조작

| 조작 | 결과 |
|---|---|
| 5분 · 15분 · 60분 버튼 | 6개 그래프의 기간이 함께 바뀜 (기본 5분) |
| 그래프 위 마우스 | 6개 그래프에 같은 시각 세로선 + 칸마다 그 시각의 값 |
| 그래프에서 ← / → / Esc | 시각 이동 / 끄기 (키보드 사용자용) |
| "지금 값 표로 보기" | 센서 · 값 · 상태 · 수신 표 펼치기 |

![같은 시각 짚기](images/runbook/web-hover.png)

### 6.5 장애 표시

| 수집 경로 장애 | API 실패 (열어 둔 화면) | API 실패 (새로 연 화면) |
|---|---|---|
| ![수집 경로 장애](images/runbook2/web-pipeline.png) | ![API 실패](images/runbook/web-moto-down-open.png) | ![API 실패 새 화면](images/runbook/web-moto-down-new.png) |

### 6.6 자동 갱신

| 데이터 | 주기 | 실패 시 |
|---|---|---|
| `/api/sensors` | 3초 | 마지막 값 유지, 오른쪽 위 "API 연결 실패, N초 전 값" |
| `/api/readings?minutes=<기간>` | 5초 | 마지막 그래프 유지 |
| `/api/anomalies?hours=24` | 10초 | 마지막 목록 유지 |

---

## 7. 비기능 요구사항

표의 상태: **구현** = 지금 코드에 있고 확인함, **예정** = step3 · step4에서 할 일.

### 7.1 성능

| 항목 | 요구 | 상태 | 확인 |
|---|---|---|---|
| 평상시 처리 | 센서 6개 × 5초 = 초당 1.2건을 밀리지 않고 처리 | 구현 | 대기 줄 `대기 0` 유지 (안내서 3.10) |
| 순간 폭주 | 한 주기 50건(burst)을 받아도 모두 처리 | 구현 | S7: 처리 건수 50 넘게 증가, 대기 줄 다시 0 |
| 측정 → 처리 지연 | 실측 평균 약 0.13초 (step2, 73건, `sensor_worker_end_to_end_seconds` 합 9.76초) | 구현 (측정값) | `/metrics` |
| 화면 반영 | 상태 3초 · 그래프 5초 · 이상징후 10초 안 | 구현 | F-09 |
| 자동 확장 | 대기 줄 길이에 따라 worker 수 늘리기 (KEDA) | **예정** | - |

### 7.2 신뢰성

| 위험 | 대응 | 상태 | 확인 |
|---|---|---|---|
| 같은 메시지가 두 번 옴 (QoS 1, SQS 최소 1회 전달) | seq 조건 + 같은 정렬 키 → 한 번만 반영 | 구현 | S6, `test_duplicate_counts_once` |
| 순서가 뒤바뀜 (일반 SQS는 순서 보장 없음) | seq가 클 때만 상태 갱신, 늦은 것은 이력만 | 구현 | S6, `test_stale_message_ignored_but_history_kept` |
| 시뮬레이터 재시작 | seq 시작 = 시작 시각(ms) → 항상 이전보다 큼 | 구현 | `test_seq_starts_from_epoch_ms_so_restart_is_larger` |
| 장부 · 알림 일시 장애 | 지우지 않음 → 30초 뒤 재전달 → 3번 실패 시 DLQ | 구현 | `test_worker_deletes_processed_and_keeps_failed`, step2 안내서 5.4 |
| 상태는 바뀌었는데 알림 실패 | 중복 방지 키 해제 → 재전달 때 다시 판단해 발송 | 구현 | `test_sns_failure_then_redelivery_still_alerts` |
| worker 여러 개 동시 처리 | 조건부 쓰기로 알림 · 기록은 한 곳만 | 구현 (코드), 여러 worker 실행 확인은 **예정** | - |
| worker 중단 | 대기 줄 4일 보관, 돌아오면 처리 | 구현 | step2 안내서 5.3 |
| 경계값에서 알림 깜빡임 | 완화는 알리지 않음 + 5분 중복 방지 | 구현 | `test_dedup_suppresses_flapping_within_window` |
| 자동 삭제 지연 | 조회 때 시각 조건으로 다시 거름 | 구현 | `test_readings_window_and_threshold` |
| 잘못된 메시지 | 버림, DLQ로 안 보냄 (다시 해도 똑같이 틀림) | 구현 | S5 |
| 2개 가용 영역 분산, Pod 분산 · 중단 예산 | **예정** (step4) | - |

### 7.3 보안

| 항목 | 내용 | 상태 |
|---|---|---|
| 센서 인증 | 인증서 3개(CA · 기기 인증서 · 개인 키)가 있으면 TLS 상호 인증으로 연결 | 구현 (코드), 실제 IoT Core 연결은 **예정** |
| 인증서 보관 | 레포에 넣지 않음 (`.gitignore`: `*.pem`, `*.key`, `*.crt`, `certs/`) | 구현 |
| 실제 AWS 보호 | 로컬 도구(초기화 · 규칙 · 확인)는 로컬 주소가 비어 있으면 실행 거부 | 구현 (`test_init_refuses_without_local_endpoint`) |
| 화면 API | 읽기 전용(GET만). 로컬 개발용 CORS는 환경 변수로만 허용 | 구현 |
| 컨테이너 이미지 | 태그 `latest` 금지 (`:step2`, `:step2.1`) | 구현 |
| 비루트 컨테이너 | 우리 이미지 5개 모두 root가 아닌 사용자로 실행 (Python UID 10001, web UID 1000, `USER`는 숫자). 앱 파일은 root 소유 · 읽기 전용, 쓰기는 `/app/out`(브리지 · 시뮬레이터)과 web `node_modules/.vite-temp`만 | 구현 (step2.1, `bash docker/check-users.sh`, [보고서 1장](step2x-report.md#1-step21-root가-아닌-사용자로-실행)) |
| 최소 권한 (IAM 사용자 키 · 정책), 화면 접근을 내 IP로 제한, Kubernetes `runAsNonRoot` | **예정** (step3 · step4) | - |
| 사용자 로그인 | 범위 밖 | - |

### 7.4 운영

| 항목 | 내용 | 상태 |
|---|---|---|
| 살아 있는지 확인 | worker `/healthz`(90초 안 대기 줄 확인), API `/healthz` | 구현 |
| 처리 숫자 | `/metrics` (F-10) | 구현 |
| 로그 | 표준 출력, 이상징후 · 위반 · 실패 기록 | 구현 |
| 안전한 종료 | 종료 신호 → 받은 묶음까지 처리하고 멈춤 | 구현 |
| 컨테이너 실행 | 이미지 5개, `docker/up.sh` · `down.sh`, 실행 사용자 확인 `docker/check-users.sh` | 구현 (step2 · step2.1) |
| 수집 · 대시보드(Prometheus · Grafana), 로그 수집 | **예정** | - |

### 7.5 예정 비기능 요구사항

step2.1(비루트 실행)은 완료. step2.2: 빌드 속도(명령 순서, 빌드 캐시). step2.3: 이미지 크기(멀티 스테이지, 베이스 이미지, 빌드 컨텍스트 제외; 지금 step2 이미지는 공식 기본판 바탕이라 각 1.6 ~ 1.8GB). step2.4: Compose로 APP · DB 함께 실행. 자세히는 [단계별 계획](roadmap.md).
step3: EC2 위 Kubernetes, 실제 AWS 서비스, IAM 사용자 키를 Kubernetes Secret으로.
step4: EKS Auto Mode, 2개 가용 영역, KEDA 자동 확장, ALB, Grafana.

---

## 8. 추적표

| 기능 | 코드 | 자동 테스트 | 시나리오 · 실행 확인 |
|---|---|---|---|
| F-01 | `simulator/sim/*.py`, `simulator/config/sensors.yaml` | `simulator/tests/test_simulator.py` 22개 함수 (28건) | 안내서 2.6 · 3.9, S1~S9 입력 |
| F-02 | `local/rule_bridge.py`, `local/init_aws.py`, `sensor-worker/app/main.py` | `test_transform_adds_received_at`, `test_transform_rejects_non_object`, `test_bridge_forwards_json_and_logs_errors`, `test_init_creates_queue_with_dlq`, `test_worker_deletes_processed_and_keeps_failed` | S5(규칙 에러), step2 5.3 |
| F-03 | `sensor-worker/app/processor.py`, `schema/telemetry.v1.json` | `test_invalid_is_dropped_without_writes`, `test_invalid_scenario_fails_real_schema`, `schema/validate_examples.py` | S5 |
| F-04 | `sensor-worker/app/store.py`, `processor.py` | `test_normal_writes_state_and_reading`, `test_stale_message_ignored_but_history_kept`, `test_duplicate_counts_once`, `test_burst_same_ms_keeps_every_reading` | S6, S7 |
| F-05 | `sensor-worker/app/thresholds.py`, `processor.py`, `thresholds.json` | `test_decide`, `test_spike_does_not_alert`, `test_sustained_alerts_once_after_n`, `test_drift_escalates_then_resolves`, `test_humidity_low_side`, `test_unknown_type_without_threshold_is_ok` | S1, S2, S4 |
| F-06 | `sensor-worker/app/notifier.py`, `processor.py`, `store.py` | `test_sustained_alerts_once_after_n`, `test_dedup_suppresses_flapping_within_window`, `test_sns_failure_then_redelivery_still_alerts` | S2, S3 |
| F-07 | `dashboard-api/app/main.py`, `config.py` | `test_sensors_connection_and_summary`, `test_pipeline_down_when_all_offline`, `test_no_sensors_is_not_pipeline_down` | S8, S9 |
| F-08 | `dashboard-api/app/main.py`, `repo.py` | `test_readings_window_and_threshold`, `test_all_readings_in_one_request`, `test_readings_errors`, `test_anomalies_across_utc_days_newest_first`, `test_utc_days_between_crosses_midnight`, `test_alerts`, `test_thresholds` | `/api/docs` |
| F-09 | `services/web/src/*` | 없음 (화면 확인) | 안내서 화면 그림 전부 |
| F-10 | `sensor-worker/app/main.py`, `metrics.py`, `dashboard-api/app/main.py` | `test_health_metrics_cors` | 안내서 3.10 |

테스트 파일별 개수 (실행 기준): local 8 · simulator 28 · sensor-worker 24 · dashboard-api 11 = **71개 모두 통과**. 이와 별도로 시나리오 자동 검증(`python -m sim.verify`)이 TC-01 ~ TC-16을 실제 실행 환경에서 확인한다 ([테스트 시나리오](test-scenarios.md)). 함수 수보다 많은 것은 같은 테스트를 여러 입력으로 돌리기 때문이다.

---

## 9. 제약 · 가정 · 알려진 한계

### 9.1 가정

- 센서는 5초마다 보낸다. 연결 상태 기준(15초 · 60초)과 화면의 "3회면 알림" 문구가 이 주기를 전제로 한다.
- 센서 하나의 `seq`는 그 센서만 만든다. 한 실행에서 보내는 건수가 재시작까지 걸린 밀리초보다 적다고 가정한다.
- 센서는 수십 개 규모다. 그래서 상태 · 임계치 조회를 전체 읽기(Scan)로 한다.
- 시각은 모두 UTC로 저장한다. 화면만 브라우저 시간대로 보여 준다.

### 9.2 로컬 대체물이 실제 AWS와 다른 점

| 항목 | 로컬 (step1 · step2) | 실제 AWS |
|---|---|---|
| 데이터 보존 | 메모리에만 저장. 끄거나 다시 켜면 대기 줄 · 장부가 비어 초기화를 다시 해야 함 | 꺼지지 않음 |
| 자동 삭제 (TTL) | DynamoDB Local은 TTL로 지우지 않음 (조회 때 시각 조건으로 거르므로 화면은 같음) | 보통 수일 안에 삭제 |
| 알림 | Slack · 이메일 대신 로컬 알림함 큐 | SNS → 이메일 · Slack |
| 규칙 에러 기록 | 파일 `out/iot-rule-errors.jsonl` | CloudWatch Logs |
| 센서 인증 | 평문 MQTT, 로그인 없음 | X.509 인증서, IoT 정책 |
| 큐 주소 | ElasticMQ 계정 번호 `000000000000`, moto 계정 `123456789012` | 실제 계정 |

### 9.3 알려진 한계

| 한계 | 영향 | 비고 |
|---|---|---|
| 센서 끊김은 화면에만 표시, **알림은 없음** | 화면을 안 보고 있으면 끊김을 모름 | 설계 결정 (끊김 감지는 대시보드 기능). 필요하면 추가 |
| 늦게 온 메시지는 연속 횟수 계산에서 빠짐 | 순서가 뒤바뀐 이상값은 감지가 늦을 수 있음 | 일반 큐를 쓴 대가 (FIFO 큐는 IoT Rule이 지원 안 함) |
| 화면 문구 "3회면 알림", 장애 띠의 "센서 6개"가 코드에 고정 | 임계치의 연속 횟수나 센서 수를 바꾸면 문구가 맞지 않음 | web 수정 필요 |
| 중복 방지 키가 센서 · 수준 단위 | 5분 안에 발생 → 복구 → 발생이 반복되면 두 번째 복구 알림도 생략됨 | 기록(이상징후)에는 남음 |
| 이상징후 · 알림 이력은 자동 삭제 없음 | 장부가 계속 커짐 | 장기 보관 정책 미정 |
| 원본 메시지 장기 보관 안 함 | 1시간이 지나면 측정값이 사라짐 | 설계 결정 (S3 제외) |
| 화면(F-09) 자동 테스트 없음 | 화면 변경 시 사람이 확인해야 함 | 안내서 그림으로 확인 |
| 여러 worker 동시 실행은 코드로만 대비 | 실제로 2개 이상 돌려 본 적 없음 | step3에서 확인 예정 |
| vibration · leak은 스키마에만 있음 | 시뮬레이터가 만들지 않고, 임계치도 없음 (오면 정상 처리) | |

---

## 10. 부록: 설계 문서와 코드가 다른 점

이 문서는 **코드를 기준**으로 썼다. 아래는 설계 문서(프로젝트 문서)와 코드가 다른 부분이다.

| 설계 문서 | 설계 문서 내용 | 실제 코드 | 판단 |
|---|---|---|---|
| dashboard-api 설계 | API 5개 (sensors, sensors/{id}/readings, anomalies, alerts, thresholds), 테스트 10개 | **`GET /api/readings` 추가** (화면을 한 화면에 모두 보이도록 바꾸면서 6개 센서를 한 번에 조회). 테스트 11개 | 코드가 최신. 설계 문서 갱신 필요 |
| 아키텍처 결정 (Terraform 스택 메모) | "DynamoDB 상태 테이블 TTL" | TTL은 측정 이력(`iot_sensor_readings`)과 중복 방지(`iot_alert_dedup`)에만. 상태 테이블은 TTL 없음 | 코드가 맞음 (상태는 지우면 안 됨) |
| `local/init_aws.py` 맨 위 설명 | "DynamoDB 테이블 6개 (온디맨드, 상태 테이블은 TTL)" | 위와 같음 | 설명 문구만 틀렸음 → 이 문서를 쓰면서 "측정 이력 · 중복 방지 테이블은 TTL"로 고침 (동작은 그대로) |
| step1 보고서 · 구축 계획 (web 초기 버전) | 랙 패널에서 센서를 골라 그래프를 보는 화면 | 6개 센서 그래프를 한 화면에 모두 (11/16 다시 설계) | 구축 계획 문서는 갱신됨, 코드가 최신 |
| 시뮬레이터 설계 | 이상값 · 정상 범위 · 시나리오 | 같음 | 일치 |
| sensor-worker 설계 | 임계치 · 연속 3회 · 5분 · 처리 순서 · 테이블 키 · 알림 형식 | 같음 | 일치 |
| step2 계획 (구축 계획) | SNS(moto)와 SQS(ElasticMQ)가 달라 알림함이 그대로 안 됨 | 알림함 큐를 SNS 쪽(moto)에 만들도록 초기화 · 확인 도구 수정 | 계획대로 해결 |
