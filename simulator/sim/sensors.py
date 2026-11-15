"""센서 값 모델: 기준값으로 당겨지는 랜덤 워크 + 노이즈."""

from __future__ import annotations

import random

from .config import TypeModel


class SensorModel:
    def __init__(self, sensor_id: str, sensor_type: str, model: TypeModel, rng: random.Random | None = None):
        self.sensor_id = sensor_id
        self.sensor_type = sensor_type
        self.model = model
        self.rng = rng or random.Random()
        self.value = model.baseline

    def _round(self, v: float) -> float:
        return round(v, self.model.decimals)

    def next_normal(self) -> float:
        """정상 범위 안에서 한 걸음 움직인다."""
        m = self.model
        pull = (m.baseline - self.value) * m.reversion
        step = self.rng.uniform(-m.step, m.step)
        self.value = min(max(self.value + pull + step, m.min), m.max)
        return self._round(self.value + self.rng.gauss(0, m.noise))

    def anomaly_value(self) -> float:
        """임계 초과 값 (내부 상태는 바꾸지 않음 → 끝나면 바로 정상으로 돌아옴)."""
        return self._round(self.model.anomaly + self.rng.gauss(0, self.model.noise))

    def next_drift(self) -> float:
        """매 주기 drift_step씩 상승. 정상 범위 상한에 묶이지 않는다."""
        self.value += self.model.drift_step
        return self._round(self.value + self.rng.gauss(0, self.model.noise))

    def recover(self) -> None:
        """drift 후 normal로 돌아올 때 값이 정상 범위를 벗어나 있으면 범위 안으로 되돌린다."""
        self.value = min(max(self.value, self.model.min), self.model.max)
