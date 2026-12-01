export function Aviso({ tipo = "error", children }) {
  if (!children) return null;
  const estilos = { error: "bg-rose-50 text-rose-700 border-rose-200", ok: "bg-emerald-50 text-emerald-700 border-emerald-200", info: "bg-sky-50 text-sky-700 border-sky-200" };
  return <div className={`mb-3 rounded-lg border px-3 py-2 text-sm ${estilos[tipo]}`}>{children}</div>;
}

export function Estado({ valor }) {
  const colores = {
    ACTIVA: "bg-emerald-100 text-emerald-700", PAGADO: "bg-emerald-100 text-emerald-700", CONFIRMADA: "bg-emerald-100 text-emerald-700",
    VENCIDA: "bg-rose-100 text-rose-700", ANULADO: "bg-rose-100 text-rose-700", CANCELADA: "bg-slate-200 text-slate-600",
    CONGELADA: "bg-sky-100 text-sky-700", PENDIENTE: "bg-amber-100 text-amber-700", EN_ESPERA: "bg-amber-100 text-amber-700",
  };
  return <span className={`badge ${colores[valor] || "bg-slate-100 text-slate-600"}`}>{valor ?? "—"}</span>;
}

export const pesos = (n) => `$${Number(n || 0).toLocaleString("es-CL")}`;
