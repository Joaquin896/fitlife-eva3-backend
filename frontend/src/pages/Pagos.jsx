import { useEffect, useState } from "react";
import { api, resultados } from "../api";
import { Aviso, Estado, pesos } from "./ui";

export default function Pagos() {
  const [pagos, setPagos] = useState([]);
  const [membresias, setMembresias] = useState([]);
  const [form, setForm] = useState({ membresia: "", monto: "", metodo: "DEBITO", estado: "PAGADO", referencia: "" });
  const [archivo, setArchivo] = useState(null);
  const [msg, setMsg] = useState({ tipo: "", texto: "" });

  const cargar = () => api("/api/pagos/").then((d) => setPagos(resultados(d))).catch((e) => setMsg({ tipo: "error", texto: e.message }));
  useEffect(() => {
    cargar();
    api("/api/membresias/").then((d) => setMembresias(resultados(d))).catch(() => {});
  }, []);

  async function registrar(e) {
    e.preventDefault();
    // multipart/form-data: el comprobante se sube al backend, que lo guarda en S3 (prefijo privado media/)
    const fd = new FormData();
    Object.entries(form).forEach(([k, v]) => fd.append(k, v));
    if (archivo) fd.append("comprobante", archivo);
    try {
      await api("/api/pagos/", { method: "POST", form: fd });
      setMsg({ tipo: "ok", texto: "Pago registrado." + (archivo ? " Comprobante almacenado en S3 cifrado (SSE-S3)." : "") });
      setForm({ ...form, monto: "", referencia: "" }); setArchivo(null); e.target.reset(); cargar();
    } catch (err) { setMsg({ tipo: "error", texto: err.message }); }
  }

  async function anular(p) {
    try { await api(`/api/pagos/${p.id}/`, { method: "PATCH", body: { estado: "ANULADO" } }); cargar(); }
    catch (err) { setMsg({ tipo: "error", texto: err.message }); }
  }

  const campo = (k) => ({ value: form[k], onChange: (e) => setForm({ ...form, [k]: e.target.value }) });

  return (
    <div className="grid gap-4 lg:grid-cols-3">
      <form onSubmit={registrar} className="tarjeta">
        <h2 className="mb-3 text-lg font-semibold">Registrar pago</h2>
        <label className="text-sm">Membresía</label>
        <select className="input mb-2" required {...campo("membresia")}>
          <option value="">— seleccione —</option>
          {membresias.map((m) => <option key={m.id} value={m.id}>#{m.id} {m.socio_nombre} · {m.plan_nombre}</option>)}
        </select>
        <label className="text-sm">Monto (CLP)</label><input className="input mb-2" type="number" min={1} required {...campo("monto")} />
        <label className="text-sm">Método</label>
        <select className="input mb-2" {...campo("metodo")}>
          {["EFECTIVO", "DEBITO", "CREDITO", "TRANSFERENCIA"].map((m) => <option key={m}>{m}</option>)}
        </select>
        <label className="text-sm">Estado</label>
        <select className="input mb-2" {...campo("estado")}>{["PAGADO", "PENDIENTE"].map((m) => <option key={m}>{m}</option>)}</select>
        <label className="text-sm">Referencia</label><input className="input mb-2" {...campo("referencia")} />
        <label className="text-sm">Comprobante (PDF/JPG/PNG, máx. 5 MB)</label>
        <input className="input mb-3" type="file" accept=".pdf,.png,.jpg,.jpeg" onChange={(e) => setArchivo(e.target.files[0] || null)} />
        <button className="btn-primario">Registrar</button>
      </form>
      <div className="tarjeta lg:col-span-2">
        <h2 className="mb-3 text-lg font-semibold">Pagos</h2>
        <Aviso tipo={msg.tipo}>{msg.texto}</Aviso>
        <div className="overflow-x-auto">
          <table className="tabla">
            <thead><tr><th>#</th><th>Socio</th><th>Monto</th><th>Método</th><th>Estado</th><th>Comprobante</th><th></th></tr></thead>
            <tbody>
              {pagos.map((p) => (
                <tr key={p.id}>
                  <td>{p.id}</td><td>{p.socio_nombre}</td><td>{pesos(p.monto)}</td><td>{p.metodo}</td><td><Estado valor={p.estado} /></td>
                  <td>{p.comprobante_url ? <a className="text-marca underline" href={p.comprobante_url} target="_blank" rel="noreferrer">Ver (URL prefirmada 5 min)</a> : "—"}</td>
                  <td>{p.estado !== "ANULADO" && <button className="btn-sec" onClick={() => anular(p)}>Anular</button>}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      </div>
    </div>
  );
}
