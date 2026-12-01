import { useEffect, useState } from "react";
import { api, resultados } from "../api";
import { Aviso, pesos } from "./ui";

const VACIO = { nombre: "", descripcion: "", precio: "", duracion_dias: 30, activo: true };

/** CRUD completo: GET (listar), POST (crear), PUT (editar), PATCH (activar/desactivar), DELETE. */
export default function Planes() {
  const [planes, setPlanes] = useState([]);
  const [form, setForm] = useState(VACIO);
  const [editando, setEditando] = useState(null);
  const [msg, setMsg] = useState({ tipo: "", texto: "" });

  const cargar = () => api("/api/planes/").then((d) => setPlanes(resultados(d))).catch((e) => setMsg({ tipo: "error", texto: e.message }));
  useEffect(() => { cargar(); }, []);

  async function guardar(e) {
    e.preventDefault();
    const body = { ...form, precio: Number(form.precio), duracion_dias: Number(form.duracion_dias) };
    try {
      if (editando) await api(`/api/planes/${editando}/`, { method: "PUT", body });
      else await api("/api/planes/", { method: "POST", body });
      setMsg({ tipo: "ok", texto: editando ? "Plan actualizado (PUT 200)." : "Plan creado (POST 201) y guardado en PostgreSQL." });
      setForm(VACIO); setEditando(null); await cargar();
    } catch (err) { setMsg({ tipo: "error", texto: err.message }); }
  }

  async function alternar(p) {
    try { await api(`/api/planes/${p.id}/`, { method: "PATCH", body: { activo: !p.activo } }); cargar(); }
    catch (err) { setMsg({ tipo: "error", texto: err.message }); }
  }

  async function eliminar(p) {
    if (!confirm(`¿Eliminar el plan "${p.nombre}"?`)) return;
    try { await api(`/api/planes/${p.id}/`, { method: "DELETE" }); setMsg({ tipo: "ok", texto: "Plan eliminado (DELETE 204)." }); cargar(); }
    catch (err) { setMsg({ tipo: "error", texto: err.message }); }
  }

  const campo = (k) => ({ value: form[k], onChange: (e) => setForm({ ...form, [k]: e.target.value }) });

  return (
    <div className="grid gap-4 lg:grid-cols-3">
      <form onSubmit={guardar} className="tarjeta lg:col-span-1">
        <h2 className="mb-3 text-lg font-semibold">{editando ? `Editar plan #${editando}` : "Nuevo plan"}</h2>
        <label className="text-sm">Nombre</label><input className="input mb-2" required maxLength={60} {...campo("nombre")} />
        <label className="text-sm">Descripción</label><textarea className="input mb-2" rows={2} {...campo("descripcion")} />
        <label className="text-sm">Precio (CLP)</label><input className="input mb-2" type="number" min={1} required {...campo("precio")} />
        <label className="text-sm">Duración (días)</label><input className="input mb-2" type="number" min={1} required {...campo("duracion_dias")} />
        <label className="mb-3 flex items-center gap-2 text-sm"><input type="checkbox" checked={form.activo} onChange={(e) => setForm({ ...form, activo: e.target.checked })} /> Activo</label>
        <div className="flex gap-2">
          <button className="btn-primario">{editando ? "Guardar cambios" : "Crear"}</button>
          {editando && <button type="button" className="btn-sec" onClick={() => { setEditando(null); setForm(VACIO); }}>Cancelar</button>}
        </div>
      </form>
      <div className="tarjeta lg:col-span-2">
        <h2 className="mb-3 text-lg font-semibold">Planes</h2>
        <Aviso tipo={msg.tipo}>{msg.texto}</Aviso>
        <div className="overflow-x-auto">
          <table className="tabla">
            <thead><tr><th>#</th><th>Nombre</th><th>Precio</th><th>Días</th><th>Activo</th><th></th></tr></thead>
            <tbody>
              {planes.map((p) => (
                <tr key={p.id}>
                  <td>{p.id}</td><td>{p.nombre}</td><td>{pesos(p.precio)}</td><td>{p.duracion_dias}</td>
                  <td><button className="btn-sec" onClick={() => alternar(p)}>{p.activo ? "✅ Sí" : "⛔ No"}</button></td>
                  <td className="space-x-1 whitespace-nowrap">
                    <button className="btn-sec" onClick={() => { setEditando(p.id); setForm({ ...p }); }}>Editar</button>
                    <button className="btn-peligro" onClick={() => eliminar(p)}>Eliminar</button>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      </div>
    </div>
  );
}
