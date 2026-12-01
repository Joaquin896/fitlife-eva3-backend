import { useEffect, useState } from "react";
import { API_URL, logout, payloadJWT, tokens } from "./api";
import Login from "./pages/Login.jsx";
import Inicio from "./pages/Inicio.jsx";
import Clases from "./pages/Clases.jsx";
import MisReservas from "./pages/MisReservas.jsx";
import Planes from "./pages/Planes.jsx";
import Socios from "./pages/Socios.jsx";
import Pagos from "./pages/Pagos.jsx";
import RateLimit from "./pages/RateLimit.jsx";

const SECCIONES = [
  { id: "inicio", titulo: "Inicio", componente: Inicio },
  { id: "clases", titulo: "Clases", componente: Clases },
  { id: "reservas", titulo: "Reservas", componente: MisReservas },
  { id: "planes", titulo: "Planes", componente: Planes, personal: true },
  { id: "socios", titulo: "Socios", componente: Socios, personal: true },
  { id: "pagos", titulo: "Pagos", componente: Pagos, personal: true },
  { id: "ratelimit", titulo: "Prueba rate limit", componente: RateLimit },
];

export default function App() {
  const [usuario, setUsuario] = useState(() => (tokens.access ? payloadJWT(tokens.access) : null));
  const [seccion, setSeccion] = useState("inicio");

  useEffect(() => {
    const t = setInterval(() => { if (!tokens.refresh) setUsuario(null); }, 5000);
    return () => clearInterval(t);
  }, []);

  if (!usuario) return <Login onLogin={setUsuario} />;

  const visibles = SECCIONES.filter((s) => !s.personal || usuario.es_personal);
  const Actual = (visibles.find((s) => s.id === seccion) || visibles[0]).componente;

  return (
    <div className="min-h-screen">
      <header className="bg-marca text-white">
        <div className="mx-auto flex max-w-6xl flex-wrap items-center justify-between gap-2 px-4 py-3">
          <div className="text-lg font-bold">🏋️ FitLife <span className="font-normal opacity-80">· Portal</span></div>
          <div className="flex items-center gap-3 text-sm">
            <span>{usuario.username} · {usuario.es_personal ? "Recepción" : "Socio"}</span>
            <button className="btn bg-white/15 hover:bg-white/25" onClick={async () => { await logout(); setUsuario(null); }}>
              Salir
            </button>
          </div>
        </div>
        <nav className="mx-auto flex max-w-6xl gap-1 overflow-x-auto px-4">
          {visibles.map((s) => (
            <button key={s.id} onClick={() => setSeccion(s.id)}
              className={`whitespace-nowrap rounded-t-lg px-3 py-2 text-sm ${seccion === s.id ? "bg-slate-50 text-marca font-semibold" : "text-white/90 hover:bg-white/10"}`}>
              {s.titulo}
            </button>
          ))}
        </nav>
      </header>
      <main className="mx-auto max-w-6xl px-4 py-6">
        <Actual usuario={usuario} />
      </main>
      <footer className="pb-6 text-center text-xs text-slate-400">API: {API_URL}</footer>
    </div>
  );
}
