// 상태 아이콘: 색만으로 구분하지 않도록 모양이 모두 다르다.
// 정상 = 채운 원, 경고 = 삼각형, 위험 = 마름모, 지연 = 반쯤 찬 원, 응답 없음 = 빗금 그은 빈 원

const SIZE = 14;

export default function StatusIcon({ kind, title }) {
  const common = { width: SIZE, height: SIZE, viewBox: "0 0 14 14", className: `status-icon s-${kind}`, "aria-hidden": !title, role: title ? "img" : undefined };
  return (
    <svg {...common}>
      {title && <title>{title}</title>}
      {kind === "ok" && <circle cx="7" cy="7" r="5" />}
      {kind === "warn" && <path d="M7 1.6 L12.8 12 H1.2 Z" />}
      {kind === "crit" && <path d="M7 0.8 L13.2 7 L7 13.2 L0.8 7 Z" />}
      {kind === "stale" && (
        <>
          <circle cx="7" cy="7" r="5" className="hollow" />
          <path d="M7 2 A5 5 0 0 1 7 12 Z" />
        </>
      )}
      {kind === "offline" && (
        <>
          <circle cx="7" cy="7" r="5" className="hollow" />
          <line x1="3.4" y1="10.6" x2="10.6" y2="3.4" className="slash" />
        </>
      )}
    </svg>
  );
}
