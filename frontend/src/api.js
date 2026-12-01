/**
 * Cliente HTTP de la API FitLife (JSON + JWT).
 *
 * - Todas las llamadas van a VITE_API_URL (URL de API Gateway en producción).
 * - El access token se envía en la cabecera Authorization: Bearer <token>.
 * - Si la API responde 401 se intenta UNA vez renovar con el refresh token.
 * - Los tokens se guardan en sessionStorage: se borran al cerrar la pestaña.
 *   (localStorage persistiría más tiempo y amplía la ventana de robo por XSS).
 */
export const API_URL = (import.meta.env.VITE_API_URL || "http://localhost:8000").replace(/\/$/, "");

const K_ACCESS = "fitlife_access";
const K_REFRESH = "fitlife_refresh";

export const tokens = {
  get access() { return sessionStorage.getItem(K_ACCESS); },
  get refresh() { return sessionStorage.getItem(K_REFRESH); },
  guardar({ access, refresh }) {
    if (access) sessionStorage.setItem(K_ACCESS, access);
    if (refresh) sessionStorage.setItem(K_REFRESH, refresh);
  },
  limpiar() { sessionStorage.removeItem(K_ACCESS); sessionStorage.removeItem(K_REFRESH); },
};

/** Decodifica el payload del JWT (solo para mostrar datos; la validación la hace el backend). */
export function payloadJWT(token) {
  try {
    const base64 = token.split(".")[1].replace(/-/g, "+").replace(/_/g, "/");
    return JSON.parse(decodeURIComponent(escape(atob(base64))));
  } catch {
    return null;
  }
}

export class ApiError extends Error {
  constructor(status, data) {
    super(mensajeError(status, data));
    this.status = status;
    this.data = data;
  }
}

function mensajeError(status, data) {
  if (status === 429) return "Demasiadas solicitudes (429): se superó el límite de API Gateway. Espere un momento.";
  if (!data) return `Error HTTP ${status}`;
  if (typeof data === "string") return data;
  if (data.detail) return data.detail;
  if (data.message) return `${data.message} (HTTP ${status})`;
  return Object.entries(data)
    .map(([campo, msgs]) => `${campo}: ${[].concat(msgs).join(" ")}`)
    .join(" · ");
}

async function renovar() {
  if (!tokens.refresh) return false;
  const r = await fetch(`${API_URL}/api/token/refresh/`, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ refresh: tokens.refresh }),
  });
  if (!r.ok) { tokens.limpiar(); return false; }
  tokens.guardar(await r.json());
  return true;
}

export async function api(ruta, { method = "GET", body, form, reintento = true } = {}) {
  const headers = {};
  if (tokens.access) headers.Authorization = `Bearer ${tokens.access}`;
  let payload;
  if (form) payload = form; // multipart/form-data (subida de archivos)
  else if (body !== undefined) { headers["Content-Type"] = "application/json"; payload = JSON.stringify(body); }

  const resp = await fetch(`${API_URL}${ruta}`, { method, headers, body: payload });
  if (resp.status === 401 && reintento && tokens.refresh) {
    if (await renovar()) return api(ruta, { method, body, form, reintento: false });
  }
  if (resp.status === 204 || resp.status === 205) return null;
  const texto = await resp.text();
  let data = null;
  try { data = texto ? JSON.parse(texto) : null; } catch { data = texto; }
  if (!resp.ok) throw new ApiError(resp.status, data);
  return data;
}

export async function login(username, password) {
  const data = await api("/api/token/", { method: "POST", body: { username, password }, reintento: false });
  tokens.guardar(data);
  return payloadJWT(data.access);
}

export async function logout() {
  try {
    if (tokens.refresh) await api("/api/token/logout/", { method: "POST", body: { refresh: tokens.refresh } });
  } finally {
    tokens.limpiar();
  }
}

/** Lista resultados paginados de DRF ({count, results}) o listas simples. */
export const resultados = (d) => (Array.isArray(d) ? d : d?.results ?? []);
