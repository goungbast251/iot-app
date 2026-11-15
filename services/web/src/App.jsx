import { useMemo, useState } from "react";
import EventFeed from "./components/EventFeed.jsx";
import SensorTile from "./components/SensorTile.jsx";
import StatusIcon from "./components/StatusIcon.jsx";
import {
  STATUS_KO, TYPE_KO, TYPE_ORDER, displayStatus, fmtAgo, fmtValue, niceScale, rackOf,
  thresholdLines, thresholdText, unit, useNow, usePoll,
} from "./lib.js";

// 한 화면에 전부: 행 = 랙, 열 = 측정 종류. 같은 열은 같은 y축 → 랙끼리 바로 비교.
// 기간 선택은 모든 그래프에 함께 적용되고, 마우스를 올린 시각도 6개 그래프가 함께 짚는다.

const RANGES = [5, 15, 60];

function headline(summary, sensors) {
  if (!summary) return { kind: null, text: "센서 상태를 불러오는 중입니다" };
  if (summary.total === 0) return { kind: null, text: "아직 들어온 센서 데이터가 없습니다. 시뮬레이터를 실행하세요" };
  if (summary.pipeline_down) return { kind: "offline", text: `모든 센서에서 ${summary.offline_after_seconds}초 넘게 데이터가 오지 않습니다` };
  const live = sensors.filter((s) => s.connection !== "offline");
  const crit = live.filter((s) => s.level === "crit").length;
  const warn = live.filter((s) => s.level === "warn").length;
  const parts = [];
  if (crit) parts.push(`위험 ${crit}개`);
  if (warn) parts.push(`경고 ${warn}개`);
  if (summary.stale) parts.push(`응답 지연 ${summary.stale}개`);
  if (summary.offline) parts.push(`응답 없음 ${summary.offline}개`);
  if (!parts.length) return { kind: "ok", text: `센서 ${summary.total}개 모두 정상입니다` };
  const kind = crit ? "crit" : warn ? "warn" : summary.offline ? "offline" : "stale";
  return { kind, text: `센서 ${summary.total}개 중 ${parts.join(", ")}` };
}

export default function App() {
  const [minutes, setMinutes] = useState(5);
  const [hoverT, setHoverT] = useState(null);
  const sensorsQ = usePoll("/api/sensors", 3000);
  const readingsQ = usePoll(`/api/readings?minutes=${minutes}`, 5000);
  const eventsQ = usePoll("/api/anomalies?hours=24", 10000);
  const now = useNow();

  const sensors = sensorsQ.data?.sensors ?? [];
  const summary = sensorsQ.data?.summary;
  const readings = readingsQ.data?.minutes === minutes ? readingsQ.data : null;

  const view = useMemo(() => {
    const racks = [...new Set(sensors.map((s) => rackOf(s.sensor_id)))].sort();
    const presentTypes = new Set(sensors.map((s) => s.sensor_type));
    const types = [...TYPE_ORDER.filter((t) => presentTypes.has(t)), ...[...presentTypes].filter((t) => !TYPE_ORDER.includes(t)).sort()];
    const pointsBy = Object.fromEntries((readings?.series ?? []).map((s) => [s.sensor_id, s.points]));
    const thBy = Object.fromEntries((readings?.thresholds ?? []).map((t) => [t.sensor_type, t]));
    const cols = types.map((type) => {
      const ofType = sensors.filter((s) => s.sensor_type === type);
      const values = ofType.flatMap((s) => [s.value, ...(pointsBy[s.sensor_id] ?? []).map((p) => p.value)]);
      const lines = thresholdLines(thBy[type], values);
      const all = [...values, ...lines.map((l) => l.v)];
      const lo = all.length ? Math.min(...all) : 0;
      const hi = all.length ? Math.max(...all) : 1;
      const pad = (hi - lo || 1) * 0.06;
      return { type, unit: ofType[0]?.unit ?? "", th: thBy[type], lines, scale: niceScale(lo - pad, hi + pad) };
    });
    const cell = (rack, type) => sensors.find((s) => rackOf(s.sensor_id) === rack && s.sensor_type === type);
    return { racks, cols, cell, pointsBy };
  }, [sensors, readings]);

  const span = readings ? [readings.from_ms, readings.to_ms] : [now - minutes * 60_000, now];
  const head = headline(summary, sensors);
  const ago = sensorsQ.lastOkAt ? (now - sensorsQ.lastOkAt) / 1000 : null;
  const live = sensors.filter((s) => s.connection !== "offline");
  const tally = [
    { k: "crit", n: live.filter((s) => s.level === "crit").length },
    { k: "warn", n: live.filter((s) => s.level === "warn").length },
    { k: "stale", n: summary?.stale ?? 0 },
    { k: "offline", n: summary?.offline ?? 0 },
    { k: "ok", n: live.filter((s) => s.level === "ok" && s.connection === "online").length },
  ];
  const events = eventsQ.data?.items;
  const sent = events?.filter((e) => e.notified).length ?? 0;

  return (
    <div className="shell">
      <header className="bar">
        <h1>데이터센터 센서 모니터링</h1>
        <p className={`head${head.kind ? ` hk-${head.kind}` : ""}`} aria-live="polite">
          {head.kind && <StatusIcon kind={head.kind} />}
          {head.text}
        </p>
        <ul className="tally" aria-label="상태별 센서 수">
          {tally.map(({ k, n }) => (
            <li key={k} className={n ? "" : "is-zero"}>
              <StatusIcon kind={k} />
              <span className="tally-label">{STATUS_KO[k]}</span>
              <b>{n}</b>
            </li>
          ))}
        </ul>
        <div className="bar-right">
          <div className="range" role="group" aria-label="그래프 기간 (모든 그래프)">
            {RANGES.map((m) => (
              <button key={m} type="button" aria-pressed={minutes === m} onClick={() => setMinutes(m)}>
                {m}분
              </button>
            ))}
          </div>
          <p className={`fresh${sensorsQ.error ? " is-error" : ""}`} aria-live="polite">
            {sensorsQ.error
              ? `API 연결 실패${ago != null ? `, ${fmtAgo(ago)} 값` : ""}`
              : ago != null ? `${fmtAgo(ago)} 갱신` : "연결 중"}
          </p>
        </div>
      </header>

      {summary?.pipeline_down && (
        <div className="alarm" role="alert">
          <strong>수집 경로 장애 가능성</strong>
          <span>센서 6개가 동시에 고장 날 가능성은 낮습니다. 시뮬레이터(게이트웨이) → 브로커(IoT Core) → 브리지(IoT Rule) → SQS → sensor-worker 순서로 확인하세요.</span>
        </div>
      )}
      {sensorsQ.error && !sensorsQ.data && (
        <div className="alarm a-error" role="alert">
          <strong>dashboard-api에 연결할 수 없습니다</strong>
          <span>{sensorsQ.error.message}. dashboard-api가 :8000에서 실행 중인지 확인하세요.</span>
        </div>
      )}

      <main className="board">
        <section className="matrix" style={{ "--cols": view.cols.length || 3 }} aria-label="랙별 센서">
          <div className="corner" aria-hidden="true" />
          {view.cols.map((c) => {
            const t = thresholdText(c.th);
            return (
              <div key={c.type} className="col-head">
                <span className="col-name">{TYPE_KO[c.type] ?? c.type}<small>{unit(c.unit)}</small></span>
                {c.th && (
                  <span className="col-th">
                    <span><i className="key k-warn" />경고 {t.warn}</span>
                    <span><i className="key k-crit" />위험 {t.crit}</span>
                  </span>
                )}
              </div>
            );
          })}
          {view.racks.map((rack) => [
            <div key={`rail-${rack}`} className="rack-rail"><span>랙 {rack}</span></div>,
            ...view.cols.map((c) => {
              const s = view.cell(rack, c.type);
              return s ? (
                <SensorTile
                  key={s.sensor_id}
                  sensor={s}
                  points={view.pointsBy[s.sensor_id] ?? []}
                  window={span}
                  scale={c.scale}
                  lines={c.lines}
                  hoverT={hoverT}
                  onHover={setHoverT}
                />
              ) : (
                <div key={`${rack}-${c.type}`} className="tile tile-missing">이 랙에는 {TYPE_KO[c.type]} 센서가 없습니다</div>
              );
            }),
          ])}
        </section>

        <aside className="side" aria-labelledby="feed-title">
          <div className="side-head">
            <h2 id="feed-title">이상징후</h2>
            <span className="side-meta">최근 24시간 {events?.length ?? 0}건, 알림 {sent}건</span>
          </div>
          <EventFeed items={events} />
          <details className="table-view">
            <summary>지금 값 표로 보기</summary>
            <table>
              <thead><tr><th scope="col">센서</th><th scope="col">값</th><th scope="col">상태</th><th scope="col">수신</th></tr></thead>
              <tbody>
                {sensors.map((s) => (
                  <tr key={s.sensor_id}>
                    <td>{s.sensor_id}</td>
                    <td>{fmtValue(s.value, s.sensor_type)}{unit(s.unit)}</td>
                    <td>{STATUS_KO[displayStatus(s)]}</td>
                    <td>{fmtAgo(s.seconds_since_seen)}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </details>
        </aside>
      </main>
    </div>
  );
}
