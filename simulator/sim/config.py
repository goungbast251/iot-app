"""설정 로드: YAML(센서 모델) + 환경 변수(연결 정보)."""

from __future__ import annotations

import os
from dataclasses import dataclass, field
from pathlib import Path

import yaml

DEFAULT_CONFIG = Path(__file__).resolve().parent.parent / "config" / "sensors.yaml"


@dataclass(frozen=True)
class TypeModel:
    unit: str
    baseline: float
    noise: float
    step: float
    reversion: float
    min: float
    max: float
    anomaly: float
    drift_step: float
    decimals: int = 1


@dataclass(frozen=True)
class SensorSpec:
    id: str
    type: str


@dataclass(frozen=True)
class SimConfig:
    interval_seconds: float
    topic_template: str
    burst_per_tick: int
    types: dict[str, TypeModel]
    sensors: list[SensorSpec]
    initial_scenarios: dict[str, str] = field(default_factory=dict)

    def topic_for(self, sensor_id: str) -> str:
        return self.topic_template.format(sensor_id=sensor_id)


@dataclass(frozen=True)
class MqttSettings:
    """MQTT 연결 정보. 인증서 3개가 모두 있으면 mTLS(IoT Core), 없으면 평문(로컬 브로커)."""

    host: str
    port: int
    client_id: str
    ca_path: str | None
    cert_path: str | None
    key_path: str | None

    @property
    def use_tls(self) -> bool:
        return bool(self.ca_path and self.cert_path and self.key_path)

    @classmethod
    def from_env(cls) -> "MqttSettings":
        ca = os.getenv("SIM_MQTT_CA") or None
        cert = os.getenv("SIM_MQTT_CERT") or None
        key = os.getenv("SIM_MQTT_KEY") or None
        given = [p for p in (ca, cert, key) if p]
        if given and len(given) != 3:
            raise ValueError("SIM_MQTT_CA, SIM_MQTT_CERT, SIM_MQTT_KEY는 셋 다 주거나 셋 다 비워야 합니다")
        for p in given:
            if not Path(p).is_file():
                raise ValueError(f"인증서 파일이 없습니다: {p}")
        default_port = 8883 if given else 1883
        return cls(
            host=os.getenv("SIM_MQTT_HOST", "localhost"),
            port=int(os.getenv("SIM_MQTT_PORT", default_port)),
            client_id=os.getenv("SIM_MQTT_CLIENT_ID", "iot-sensor-sim"),
            ca_path=ca,
            cert_path=cert,
            key_path=key,
        )


def load_config(path: str | Path | None = None) -> SimConfig:
    path = Path(path) if path else DEFAULT_CONFIG
    raw = yaml.safe_load(path.read_text(encoding="utf-8"))

    types = {name: TypeModel(**spec) for name, spec in raw["types"].items()}
    sensors = [SensorSpec(**s) for s in raw["sensors"]]

    ids = [s.id for s in sensors]
    if len(ids) != len(set(ids)):
        raise ValueError("sensor id가 중복됩니다")
    for s in sensors:
        if s.type not in types:
            raise ValueError(f"{s.id}: 알 수 없는 type '{s.type}'")

    initial = raw.get("initial_scenarios") or {}
    for sid in initial:
        if sid not in ids:
            raise ValueError(f"initial_scenarios: 없는 센서 '{sid}'")

    interval = float(raw.get("interval_seconds", 5))
    if interval <= 0:
        raise ValueError("interval_seconds는 0보다 커야 합니다")

    return SimConfig(
        interval_seconds=interval,
        topic_template=raw.get("topic_template", "sensors/{sensor_id}/telemetry"),
        burst_per_tick=int(raw.get("burst_per_tick", 50)),
        types=types,
        sensors=sensors,
        initial_scenarios=dict(initial),
    )
