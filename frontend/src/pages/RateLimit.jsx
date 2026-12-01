import { useState } from "react";
import { API_URL, tokens } from "../api";

/**
 * Demostración del throttling de API Gateway: envía N solicitudes simultáneas y
 * cuenta cuántas responden 200 y cuántas 429 (Too Many Requests).
 * Con rate=2 req/s y burst=5, una ráfaga de 20 debería producir varios 429.
 */
export default function RateLimit() {
  const [n, setN] = useState(20);
  const [ruta, setRuta] = useState("/api/planes/");
  const [res, setRes] = useState([]);
  const [corriendo, setCorriendo] = useState(false);

  async function ejecutar() {
    setCorriendo(true); setRes([]);
    const t0 = performance.now();
    const headers = tokens.access ? { Authorization: `Bearer ${tokens.access}` } : {};
    const promesas = Array.from({ length: n }, (_, i) =>
      fetch(`${API_URL}${ruta}`, { headers })
        .then((r) => ({ i: i + 1, status: r.status, ms: Math.round(performance.now() - t0) }))
        .catch(() => ({ i: i + 1, status: "bloqueada", ms: Math.round(performance.now() - t0) }))
    );
    setRes(await Promise.all(promesas));
    setCorriendo(false);
  }

  // Si API Gateway rechaza una solicitud por throttling, el navegador puede no exponer el
  // código 429 (respuesta sin cabecera CORS) y fetch lanza un error de red: se cuenta como "bloqueada".
  const conteo = res.reduce((acc, r) => ({ ...acc, [r.status]: (acc[r.status] || 0) + 1 }), {});

  return (
    <div className="tarjeta">
      <h2 className="mb-1 text-xl font-semibold">Prueba de rate limit (API Gateway)</h2>
      <p className="mb-4 text-sm text-slate-500">Envía solicitudes simultáneas a <code>{API_URL}{ruta}</code>. Las que superan el límite reciben <b>429 Too Many Requests</b> desde API Gateway, sin llegar a la EC2.</p>
      <div className="mb-4 flex flex-wrap items-end gap-2">
        <label className="text-sm">Solicitudes<input className="input w-24" type="number" min={1} max={100} value={n} onChange={(e) => setN(Number(e.target.value))} /></label>
        <label className="text-sm">Ruta<input className="input w-56" value={ruta} onChange={(e) => setRuta(e.target.value)} /></label>
        <button className="btn-primario" onClick={ejecutar} disabled={corriendo}>{corriendo ? "Enviando…" : "Ejecutar ráfaga"}</button>
      </div>
      {res.length > 0 && (
        <>
          <p className="mb-2 text-xs text-slate-500">"bloqueada" = rechazada antes de llegar al backend (el navegador oculta el 429 cuando la respuesta del Gateway no trae cabecera CORS). La prueba con <code>deploy/aws/probar_rate_limit.sh</code> muestra el 429 exacto.</p>
          <div className="mb-3 flex flex-wrap gap-3 text-sm">
            {Object.entries(conteo).map(([s, c]) => (
              <span key={s} className={`badge text-sm ${s === "200" ? "bg-emerald-100 text-emerald-700" : s === "429" || s === "bloqueada" ? "bg-rose-100 text-rose-700" : "bg-slate-100"}`}>HTTP {s}: {c}</span>
            ))}
          </div>
          <div className="grid grid-cols-5 gap-1 sm:grid-cols-10">
            {res.map((r) => (
              <div key={r.i} title={`${r.ms} ms`} className={`rounded p-1 text-center text-xs ${r.status === 200 ? "bg-emerald-500 text-white" : r.status === 429 || r.status === "bloqueada" ? "bg-rose-500 text-white" : "bg-slate-300"}`}>
                #{r.i}<br />{r.status}
              </div>
            ))}
          </div>
        </>
      )}
    </div>
  );
}
