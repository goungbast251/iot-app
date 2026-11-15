import { useEffect, useMemo, useRef, useState } from "react";
import { fmtClock, fmtValue, unit, usePoll } from "../lib.js";

// 센서 하나의 최근 N분 선 그래프 + 경고 · 위험 기준선.
// 단일 계열이라 범례 없음 (제목이 무엇인지 말함). 마우스 · 방향키로 값 확인, 표 보기 제공.

const H = 260;
const M = { top: 14, right: 78, bottom: 28, left: 46 };
const GAP_MS = 15_000; // 이 간격 넘게 비면 선을 끊는다 (끊김이 그래프에 보이게)

/** 깔끔한 눈금. 범위를 눈금 단위로 넓혀서 맨 위 · 맨 아래에도 눈금이 오게 한다 */
function niceScale(lo, hi, count = 5) {
  const span = hi - lo || 1;
  const pow = 10 ** Math.floor(Math.log10(span / count));
  const step = [1, 2, 2.5, 5, 10].map((m) => m * pow).find((s) => span / s <= count) ?? 10 * pow;
  const nlo = Math.floor(lo / step) * step;
  const nhi = Math.ceil(hi / step) * step;
  const ticks = [];
  for (let v = nlo; v <= nhi + step / 1e6; v += step) ticks.push(Number(v.toFixed(6)));
  return { lo: nlo, hi: nhi, ticks };
}

function thresholdLines(th, values) {
  if (!th) return [];
  const max = values.length ? Math.max(...values) : -Infinity;
  const min = values.length ? Math.min(...values) : Infinity;
  const lines = [];
  // 경고선은 항상 (여유가 얼마나 남았는지 보이게), 위험선은 값이 경고선을 넘었을 때만 (그래프가 납작해지지 않게)
  if (th.warn_high != null) lines.push({ v: th.warn_high, kind: "warn", label: "경고" });
  if (th.crit_high != null && th.warn_high != null && max >= th.warn_high) lines.push({ v: th.crit_high, kind: "crit", label: "위험" });
  if (th.warn_low != null) lines.push({ v: th.warn_low, kind: "warn", label: "경고" });
  if (th.crit_low != null && th.warn_low != null && min <= th.warn_low) lines.push({ v: th.crit_low, kind: "crit", label: "위험" });
  return lines;
}

function useWidth(ref) {
  const [w, setW] = useState(600);
  useEffect(() => {
    if (!ref.current) return undefined;
    const ro = new ResizeObserver(([e]) => setW(Math.max(280, Math.floor(e.contentRect.width))));
    ro.observe(ref.current);
    return () => ro.disconnect();
  }, [ref]);
  return w;
}

export default function ReadingsChart({ sensor, minutes }) {
  const path = sensor ? `/api/sensors/${encodeURIComponent(sensor.sensor_id)}/readings?minutes=${minutes}` : null;
  const { data, error, loading } = usePoll(path, 5000);
  const wrap = useRef(null);
  const W = useWidth(wrap);
  const [hover, setHover] = useState(null); // 점 인덱스

  // 다른 센서 · 범위로 바뀌면 이전 데이터를 쓰지 않는다
  const fresh = data && data.sensor_id === sensor?.sensor_id && data.minutes === minutes ? data : null;
  const points = fresh?.points ?? [];
  const type = sensor?.sensor_type;
  const u = unit(fresh?.unit ?? sensor?.unit ?? "");

  const geo = useMemo(() => {
    const now = Date.now();
    const x0 = now - minutes * 60_000;
    const values = points.map((p) => p.value);
    const lines = thresholdLines(fresh?.threshold, values);
    const all = [...values, ...lines.map((l) => l.v)];
    let lo = all.length ? Math.min(...all) : 0;
    let hi = all.length ? Math.max(...all) : 1;
    const pad = (hi - lo || Math.abs(hi) || 1) * 0.04;
    const scale = niceScale(lo - pad, hi + pad);
    const ticks = scale.ticks;
    lo = scale.lo;
    hi = scale.hi;
    const iw = W - M.left - M.right;
    const ih = H - M.top - M.bottom;
    const x = (t) => M.left + ((t - x0) / (now - x0)) * iw;
    const y = (v) => M.top + (1 - (v - lo) / (hi - lo)) * ih;
    // 끊긴 구간은 선을 새로 시작
    let d = "";
    points.forEach((p, i) => {
      const jump = i === 0 || p.ts_ms - points[i - 1].ts_ms > GAP_MS;
      d += `${jump ? "M" : "L"}${x(p.ts_ms).toFixed(1)},${y(p.value).toFixed(1)}`;
    });
    const stepMin = minutes <= 5 ? 1 : minutes <= 15 ? 3 : 10;
    const xticks = [];
    const first = Math.ceil(x0 / (stepMin * 60_000)) * stepMin * 60_000;
    for (let t = first; t <= now; t += stepMin * 60_000) xticks.push(t);
    return { x, y, d, ticks, xticks, lines, iw, ih, x0, now };
  }, [points, fresh, minutes, W]);

  if (!sensor) return null;

  function pick(clientX) {
    if (!points.length) return;
    const rect = wrap.current.getBoundingClientRect();
    const t = geo.x0 + ((clientX - rect.left - M.left) / geo.iw) * (geo.now - geo.x0);
    let best = 0;
    points.forEach((p, i) => {
      if (Math.abs(p.ts_ms - t) < Math.abs(points[best].ts_ms - t)) best = i;
    });
    setHover(best);
  }

  function onKey(e) {
    if (!points.length) return;
    if (e.key === "ArrowLeft") setHover((h) => Math.max(0, (h ?? points.length) - 1));
    else if (e.key === "ArrowRight") setHover((h) => Math.min(points.length - 1, (h ?? -1) + 1));
    else if (e.key === "Escape") setHover(null);
    else return;
    e.preventDefault();
  }

  const last = points[points.length - 1];
  const hp = hover != null ? points[hover] : null;

  return (
    <div className={`chart${loading && !fresh ? " is-loading" : ""}`}>
      <div
        ref={wrap}
        className="chart-plot"
        tabIndex={0}
        role="img"
        aria-label={`${sensor.sensor_id} 최근 ${minutes}분 그래프. 방향키로 값 확인`}
        onPointerMove={(e) => pick(e.clientX)}
        onPointerLeave={() => setHover(null)}
        onKeyDown={onKey}
        onBlur={() => setHover(null)}
      >
        <svg width={W} height={H} aria-hidden="true">
          {geo.ticks.map((t) => (
            <g key={`y${t}`}>
              <line className="grid" x1={M.left} x2={M.left + geo.iw} y1={geo.y(t)} y2={geo.y(t)} />
              <text className="tick" x={M.left - 8} y={geo.y(t)} dy="0.32em" textAnchor="end">{t}</text>
            </g>
          ))}
          {geo.xticks.map((t) => (
            <text key={`x${t}`} className="tick" x={geo.x(t)} y={H - 8} textAnchor="middle">{fmtClock(t, false)}</text>
          ))}
          <line className="axis" x1={M.left} x2={M.left + geo.iw} y1={M.top + geo.ih} y2={M.top + geo.ih} />

          {geo.lines.map((l) => (
            <g key={`${l.kind}${l.v}`}>
              <line className={`threshold t-${l.kind}`} x1={M.left} x2={M.left + geo.iw} y1={geo.y(l.v)} y2={geo.y(l.v)} />
              <line className={`threshold-key t-${l.kind}`} x1={M.left + geo.iw + 6} x2={M.left + geo.iw + 16} y1={geo.y(l.v)} y2={geo.y(l.v)} />
              <text className="threshold-label" x={M.left + geo.iw + 20} y={geo.y(l.v)} dy="0.32em">{l.label} {l.v}</text>
            </g>
          ))}

          <path className="series" d={geo.d} />
          {last && !hp && (
            <circle className="end-dot" cx={geo.x(last.ts_ms)} cy={geo.y(last.value)} r="4" />
          )}
          {hp && (
            <g>
              <line className="crosshair" x1={geo.x(hp.ts_ms)} x2={geo.x(hp.ts_ms)} y1={M.top} y2={M.top + geo.ih} />
              <circle className="end-dot" cx={geo.x(hp.ts_ms)} cy={geo.y(hp.value)} r="4" />
            </g>
          )}
        </svg>
        {hp && (
          <div
            className="tooltip"
            // 오른쪽 절반에서는 십자선 왼쪽에 띄워 기준선 라벨을 가리지 않게
            style={geo.x(hp.ts_ms) > W / 2
              ? { right: W - geo.x(hp.ts_ms) + 12, top: Math.max(4, geo.y(hp.value) - 52) }
              : { left: geo.x(hp.ts_ms) + 12, top: Math.max(4, geo.y(hp.value) - 52) }}
          >
            <strong>{fmtValue(hp.value, type)}{u}</strong>
            <span>{fmtClock(hp.ts_ms)}</span>
          </div>
        )}
        {fresh && points.length === 0 && (
          <p className="chart-empty">최근 {minutes}분 동안 받은 값이 없습니다. 시뮬레이터가 이 센서를 보내고 있는지 확인하세요.</p>
        )}
      </div>
      {error && <p className="inline-error">그래프를 새로 받지 못했습니다: {error.message}</p>}
      <details className="table-view">
        <summary>표로 보기</summary>
        <table>
          <thead><tr><th scope="col">시각</th><th scope="col">값 ({u})</th></tr></thead>
          <tbody>
            {[...points].reverse().slice(0, 60).map((p) => (
              <tr key={`${p.ts_ms}`}><td>{fmtClock(p.ts_ms)}</td><td>{fmtValue(p.value, type)}</td></tr>
            ))}
          </tbody>
        </table>
      </details>
    </div>
  );
}
