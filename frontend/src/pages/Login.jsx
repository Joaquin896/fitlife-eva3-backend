import { useState } from "react";
import { login } from "../api";
import { Aviso } from "./ui";

export default function Login({ onLogin }) {
  const [username, setUsername] = useState("");
  const [password, setPassword] = useState("");
  const [error, setError] = useState("");
  const [cargando, setCargando] = useState(false);

  async function enviar(e) {
    e.preventDefault();
    setError(""); setCargando(true);
    try {
      onLogin(await login(username, password));
    } catch (err) {
      setError(err.status === 401 ? "Usuario o contraseña incorrectos." : err.message);
    } finally {
      setCargando(false);
    }
  }

  return (
    <div className="flex min-h-screen items-center justify-center bg-gradient-to-br from-marca to-slate-800 p-4">
      <form onSubmit={enviar} className="w-full max-w-sm rounded-2xl bg-white p-6 shadow-xl">
        <h1 className="mb-1 text-2xl font-bold text-marca">🏋️ FitLife</h1>
        <p className="mb-5 text-sm text-slate-500">Inicie sesión (autenticación JWT)</p>
        <Aviso>{error}</Aviso>
        <label className="mb-1 block text-sm font-medium">Usuario</label>
        <input className="input mb-3" value={username} onChange={(e) => setUsername(e.target.value)} autoComplete="username" required />
        <label className="mb-1 block text-sm font-medium">Contraseña</label>
        <input className="input mb-5" type="password" value={password} onChange={(e) => setPassword(e.target.value)} autoComplete="current-password" required />
        <button className="btn-primario w-full justify-center py-2" disabled={cargando}>{cargando ? "Ingresando…" : "Ingresar"}</button>
      </form>
    </div>
  );
}
