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
