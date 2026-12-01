import { useEffect, useState } from "react";
import { api, resultados } from "../api";
import { Aviso, Estado } from "./ui";

const VACIO = { username: "", first_name: "", last_name: "", email: "", password: "", rut: "", telefono: "" };

export default function Socios() {
  const [socios, setSocios] = useState([]);
  const [q, setQ] = useState("");
  const [form, setForm] = useState(VACIO);
  const [msg, setMsg] = useState({ tipo: "", texto: "" });

  const cargar = (filtro = q) => api(`/api/socios/?q=${encodeURIComponent(filtro)}`).then((d) => setSocios(resultados(d))).catch((e) => setMsg({ tipo: "error", texto: e.message }));
  useEffect(() => { cargar(""); }, []);

  async function crear(e) {
    e.preventDefault();
    try {
      await api("/api/socios/", { method: "POST", body: form });
      setMsg({ tipo: "ok", texto: "Socio creado. Su contraseña quedó guardada como hash Argon2 (no en texto plano)." });
      setForm(VACIO); cargar();
    } catch (err) { setMsg({ tipo: "error", texto: err.message }); }
  }

  async function eliminar(s) {
    if (!confirm(`¿Eliminar a ${s.first_name} ${s.last_name}?`)) return;
    try { await api(`/api/socios/${s.id}/`, { method: "DELETE" }); cargar(); }
    catch (err) { setMsg({ tipo: "error", texto: err.message }); }
  }

  const campo = (k, extra = {}) => ({ value: form[k], onChange: (e) => setForm({ ...form, [k]: e.target.value }), className: "input mb-2", ...extra });

  return (
    <div className="grid gap-4 lg:grid-cols-3">
      <form onSubmit={crear} className="tarjeta">
        <h2 className="mb-3 text-lg font-semibold">Nuevo socio</h2>
        <input placeholder="Usuario" {...campo("username", { required: true })} />
        <div className="grid grid-cols-2 gap-2">
          <input placeholder="Nombre" {...campo("first_name", { required: true })} />
          <input placeholder="Apellido" {...campo("last_name", { required: true })} />
        </div>
        <input placeholder="RUT (12.345.678-5)" {...campo("rut", { required: true })} />
        <input placeholder="Email" type="email" {...campo("email")} />
        <input placeholder="Teléfono" {...campo("telefono")} />
        <input placeholder="Contraseña (mín. 8)" type="password" {...campo("password", { required: true, minLength: 8 })} />
        <button className="btn-primario">Crear socio</button>
      </form>
      <div className="tarjeta lg:col-span-2">
        <div className="mb-3 flex gap-2">
          <input className="input" placeholder="Buscar por nombre, RUT o usuario" value={q} onChange={(e) => setQ(e.target.value)} onKeyDown={(e) => e.key === "Enter" && cargar()} />
          <button className="btn-sec" onClick={() => cargar()}>Buscar</button>
        </div>
        <Aviso tipo={msg.tipo}>{msg.texto}</Aviso>
        <div className="overflow-x-auto">
          <table className="tabla">
            <thead><tr><th>#</th><th>Nombre</th><th>RUT</th><th>Usuario</th><th>Membresía</th><th></th></tr></thead>
            <tbody>
              {socios.map((s) => (
                <tr key={s.id}>
                  <td>{s.id}</td><td>{s.first_name} {s.last_name}</td><td>{s.rut}</td><td>{s.username}</td>
                  <td><Estado valor={s.estado_membresia} /></td>
                  <td><button className="btn-peligro" onClick={() => eliminar(s)}>Eliminar</button></td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      </div>
    </div>
  );
}
