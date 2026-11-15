// 공통: API 호출, 폴링, 표시용 변환

import { useEffect, useRef, useState } from "react";

export async function getJson(path, signal) {
  const res = await fetch(path, { signal, headers: { Accept: "application/json" } });
  if (!res.ok) throw new Error(`${path} 응답 ${res.status}`);
  return res.json();
}

/**
 * path를 intervalMs마다 다시 불러온다.
 * 실패해도 마지막으로 받은 data는 유지한다 (화면이 비거나 깜빡이지 않게).
 */
export function usePoll(path, intervalMs) {
  const [state, setState] = useState({ data: null, error: null, lastOkAt: null, loading: true });
  const timer = useRef(null);

  useEffect(() => {
    if (!path) return undefined;
    let alive = true;
    let ctrl = null;
    setState((s) => ({ ...s, loading: true }));

    async function tick() {
      ctrl = new AbortController();
      const timeout = setTimeout(() => ctrl.abort(), Math.min(intervalMs, 8000));
      try {
        const data = await getJson(path, ctrl.signal);
        if (alive) setState({ data, error: null, lastOkAt: Date.now(), loading: false });
      } catch (e) {
        if (alive) setState((s) => ({ ...s, error: e.name === "AbortError" ? new Error("응답 시간 초과") : e, loading: false }));
      } finally {
        clearTimeout(timeout);
        if (alive) timer.current = setTimeout(tick, intervalMs);
      }
    }
    tick();
    return () => {
      alive = false;
      clearTimeout(timer.current);
      ctrl?.abort();
    };
  }, [path, intervalMs]);

  return state;
}

/** 1초마다 다시 그리게 하는 현재 시각 (‘3초 전’ 표시용) */
export function useNow(ms = 1000) {
  const [now, setNow] = useState(Date.now());
  useEffect(() => {
    const id = setInterval(() => setNow(Date.now()), ms);
    return () => clearInterval(id);
  }, [ms]);
  return now;
}

export const TYPE_ORDER = ["temp", "humidity", "power"];
export const TYPE_KO = { temp: "온도", humidity: "습도", power: "전력", vibration: "진동", leak: "누수" };
export const UNIT_KO = { C: "°C", "%": "%", kW: "kW", "mm/s": "mm/s", bool: "" };
export const LEVEL_KO = { ok: "정상", warn: "경고", crit: "위험" };
export const EVENT_KO = { opened: "발생", escalated: "악화", resolved: "복구" };

/** 랙 안 순서: 온도 → 습도 → 전력 → 그 밖 */
export function sortUnits(list) {
  const rank = (t) => (TYPE_ORDER.includes(t) ? TYPE_ORDER.indexOf(t) : TYPE_ORDER.length);
  return [...list].sort((a, b) => rank(a.sensor_type) - rank(b.sensor_type) || a.sensor_id.localeCompare(b.sensor_id));
}

export function rackOf(sensorId) {
  const parts = sensorId.split("-");
  return parts.length === 3 ? parts[1] : "?";
}

export function fmtValue(v, type) {
  if (v == null || Number.isNaN(v)) return "–";
  const digits = type === "power" ? 2 : 1;
  return v.toFixed(digits);
}

export function unit(u) {
  return UNIT_KO[u] ?? u;
}

export function fmtClock(ms, withSeconds = true) {
  return new Date(ms).toLocaleTimeString("ko-KR", {
    hour: "2-digit", minute: "2-digit", second: withSeconds ? "2-digit" : undefined, hour12: false,
  });
}

export function fmtAgo(seconds) {
  if (seconds < 1) return "방금";
  if (seconds < 60) return `${Math.round(seconds)}초 전`;
  if (seconds < 3600) return `${Math.floor(seconds / 60)}분 전`;
  return `${Math.floor(seconds / 3600)}시간 전`;
}

/** 화면에 보여줄 상태: 응답 없음이 가장 우선, 그다음 값의 수준 */
export function displayStatus(sensor) {
  if (sensor.connection === "offline") return "offline";
  return sensor.level; // ok / warn / crit
}

export const STATUS_KO = { ...LEVEL_KO, stale: "지연", offline: "응답 없음" };

/** 깔끔한 눈금. 범위를 눈금 단위로 넓혀서 맨 위 · 맨 아래에도 눈금이 오게 한다 */
export function niceScale(lo, hi, count = 4) {
  const span = hi - lo || 1;
  const pow = 10 ** Math.floor(Math.log10(span / count));
  const step = [1, 2, 2.5, 5, 10].map((m) => m * pow).find((s) => span / s <= count) ?? 10 * pow;
  const nlo = Math.floor(lo / step) * step;
  const nhi = Math.ceil(hi / step) * step;
  const ticks = [];
  for (let v = nlo; v <= nhi + step / 1e6; v += step) ticks.push(Number(v.toFixed(6)));
  return { lo: nlo, hi: nhi, ticks };
}

/**
 * 타입별 기준선. 경고선은 항상(여유가 보이게), 위험선은 값이 경고선을 넘었을 때만(평소 그래프가 납작해지지 않게).
 * values: 같은 타입 센서들의 값 전부 (같은 열은 같은 y축을 쓰므로)
 */
export function thresholdLines(th, values) {
  if (!th) return [];
  const max = values.length ? Math.max(...values) : -Infinity;
  const min = values.length ? Math.min(...values) : Infinity;
  const lines = [];
  if (th.warn_high != null) lines.push({ v: th.warn_high, kind: "warn", label: "경고" });
  if (th.crit_high != null && th.warn_high != null && max >= th.warn_high) lines.push({ v: th.crit_high, kind: "crit", label: "위험" });
  if (th.warn_low != null) lines.push({ v: th.warn_low, kind: "warn", label: "경고" });
  if (th.crit_low != null && th.warn_low != null && min <= th.warn_low) lines.push({ v: th.crit_low, kind: "crit", label: "위험" });
  return lines;
}

/** 기준 문구: "경고 ≥30 위험 ≥33" / 습도는 양쪽 */
export function thresholdText(th) {
  if (!th) return "";
  const hi = th.warn_high != null ? `${th.warn_high}↑` : "";
  const lo = th.warn_low != null ? `${th.warn_low}↓` : "";
  const chi = th.crit_high != null ? `${th.crit_high}↑` : "";
  const clo = th.crit_low != null ? `${th.crit_low}↓` : "";
  return { warn: [lo, hi].filter(Boolean).join(" "), crit: [clo, chi].filter(Boolean).join(" ") };
}
