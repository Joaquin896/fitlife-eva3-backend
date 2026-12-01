import { useEffect, useState } from "react";
import { api, resultados } from "../api";
import { Aviso, Estado } from "./ui";

export default function MisReservas({ usuario }) {
  const [reservas, setReservas] = useState([]);
  const [msg, setMsg] = useState({ tipo: "", texto: "" });
  const cargar = () => api("/api/reservas/").then((d) => setReservas(resultados(d))).catch((e) => setMsg({ tipo: "error", texto: e.message }));
  useEffect(() => { cargar(); }, []);

  async function cancelar(r) {
    try {
      const d = await api(`/api/reservas/${r.id}/cancelar/`, { method: "POST", body: {} });
      setMsg({ tipo: "ok", texto: d.promovida ? `Cancelada. ${d.promovida.socio_nombre} pasó de la lista de espera a confirmado.` : "Reserva cancelada." });
      cargar();
    } catch (e) { setMsg({ tipo: "error", texto: e.message }); }
  }

  return (
    <div className="tarjeta">
      <h2 className="mb-3 text-xl font-semibold">{usuario.es_personal ? "Reservas" : "Mis reservas"}</h2>
      <Aviso tipo={msg.tipo}>{msg.texto}</Aviso>
      <div className="overflow-x-auto">
        <table className="tabla">
          <thead><tr><th>#</th><th>Sesión</th>{usuario.es_personal && <th>Socio</th>}<th>Estado</th><th>Creada</th><th></th></tr></thead>
          <tbody>
            {reservas.map((r) => (
              <tr key={r.id}>
                <td>{r.id}</td><td>{r.sesion_detalle}</td>{usuario.es_personal && <td>{r.socio_nombre}</td>}
                <td><Estado valor={r.estado} />{r.posicion_espera ? ` #${r.posicion_espera}` : ""}</td><td>{r.creada}</td>
                <td>{r.estado !== "CANCELADA" && <button className="btn-sec" onClick={() => cancelar(r)}>Cancelar</button>}</td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
    </div>
  );
}
