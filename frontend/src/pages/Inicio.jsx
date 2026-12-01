import { useEffect, useState } from "react";
import { api, payloadJWT, tokens } from "../api";
import { Aviso, Estado, pesos } from "./ui";

export default function Inicio() {
  const [yo, setYo] = useState(null);
  const [salud, setSalud] = useState(null);
  const [error, setError] = useState("");

  useEffect(() => {
    api("/api/me/").then(setYo).catch((e) => setError(e.message));
    api("/api/salud/").then(setSalud).catch(() => {});
  }, []);

  const jwt = payloadJWT(tokens.access || "");
  const m = yo?.membresia;

  return (
    <div className="grid gap-4 md:grid-cols-2">
      <Aviso>{error}</Aviso>
      <div className="tarjeta">
        <h2 className="mb-2 text-lg font-semibold">Hola, {yo?.nombre || yo?.username}</h2>
        {m ? (
          <dl className="grid grid-cols-2 gap-y-1 text-sm">
            <dt className="text-slate-500">Plan</dt><dd>{m.plan_nombre}</dd>
            <dt className="text-slate-500">Estado</dt><dd><Estado valor={m.estado} /></dd>
            <dt className="text-slate-500">Vence</dt><dd>{m.fecha_fin} ({m.dias_restantes} días)</dd>
            <dt className="text-slate-500">Pagado</dt><dd>{pesos(m.total_pagado)} {m.esta_pagada ? "✅" : "⚠️ pendiente"}</dd>
          </dl>
        ) : (
          <p className="text-sm text-slate-500">{yo?.es_personal ? "Usuario de recepción / administración." : "Sin membresía vigente."}</p>
        )}
      </div>
      <div className="tarjeta text-sm">
        <h2 className="mb-2 text-lg font-semibold">Sesión JWT</h2>
        <p className="text-slate-500">Datos del payload del access token (firmado con HS256, no cifrado):</p>
        <pre className="mt-2 overflow-x-auto rounded bg-slate-900 p-3 text-xs text-emerald-300">{JSON.stringify(jwt, null, 2)}</pre>
        {jwt?.exp && <p className="mt-2">Expira: {new Date(jwt.exp * 1000).toLocaleString("es-CL")}</p>}
      </div>
      {salud && (
        <div className="tarjeta text-sm md:col-span-2">
          <h2 className="mb-1 font-semibold">Estado del backend</h2>
          <p>✅ {salud.estado} · {salud.base_de_datos} · hora servidor {salud.hora_servidor}</p>
        </div>
      )}
    </div>
  );
}
