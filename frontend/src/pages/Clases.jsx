import { useEffect, useState } from "react";
import { api, resultados } from "../api";
import { Aviso, Estado } from "./ui";

export default function Clases({ usuario }) {
  const [sesiones, setSesiones] = useState([]);
  const [msg, setMsg] = useState({ tipo: "", texto: "" });

  const cargar = () => api("/api/sesiones/").then((d) => setSesiones(resultados(d))).catch((e) => setMsg({ tipo: "error", texto: e.message }));
  useEffect(() => { cargar(); }, []);

  async function reservar(s) {
    try {
      const r = await api(`/api/sesiones/${s.id}/reservar/`, { method: "POST", body: {} });
      setMsg({ tipo: "ok", texto: `Reserva ${r.estado === "CONFIRMADA" ? "confirmada" : `en lista de espera (posición ${r.posicion_espera})`} para ${s.clase_nombre}.` });
      cargar();
    } catch (e) { setMsg({ tipo: "error", texto: e.message }); }
  }

  async function cancelar(s) {
    try {
      await api(`/api/reservas/${s.mi_reserva.id}/cancelar/`, { method: "POST", body: {} });
      setMsg({ tipo: "ok", texto: "Reserva cancelada." });
      cargar();
    } catch (e) { setMsg({ tipo: "error", texto: e.message }); }
  }

  return (
    <div>
      <h2 className="mb-3 text-xl font-semibold">Próximas clases</h2>
      <Aviso tipo={msg.tipo}>{msg.texto}</Aviso>
      <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-3">
        {sesiones.map((s) => (
          <div key={s.id} className="tarjeta">
            <div className="flex items-start justify-between">
              <div>
                <h3 className="font-semibold">{s.clase_nombre}</h3>
                <p className="text-xs text-slate-500">{s.inicio} · {s.sala} · {s.instructor}</p>
              </div>
              {s.mi_reserva && <Estado valor={s.mi_reserva.estado} />}
            </div>
            <div className="my-3 h-2 rounded bg-slate-100">
              <div className="h-2 rounded bg-marca" style={{ width: `${Math.min(100, (s.confirmadas / s.cupo_maximo) * 100)}%` }} />
            </div>
            <p className="mb-3 text-xs text-slate-500">{s.confirmadas}/{s.cupo_maximo} cupos · {s.en_espera} en espera</p>
            {!usuario.es_personal && (s.mi_reserva
              ? <button className="btn-sec" onClick={() => cancelar(s)}>Cancelar reserva</button>
              : <button className="btn-primario" onClick={() => reservar(s)}>{s.cupos_disponibles > 0 ? "Reservar" : "Unirme a la lista de espera"}</button>)}
          </div>
        ))}
      </div>
      {!sesiones.length && <p className="text-sm text-slate-500">No hay sesiones programadas.</p>}
    </div>
  );
}
