# FitLife · API RESTful segura en AWS (EVA 4)

Evaluación N.º 4 – Programación Backend (INACAP) · Unidad 3: Arquitectura AWS, integración y seguridad
Estudiante: Joaquín Figueroa · Reutiliza y amplía el proyecto FitLife de la EVA 3.

**Django 5.2 + Django REST Framework + JWT · React 18 + Tailwind · PostgreSQL en Amazon RDS · S3 · API Gateway (rate limit) · CloudWatch + SNS · Lambda (respaldo cada 7 h) · SonarQube · OWASP ZAP**

## 📚 Documentación

| Documento | Contenido |
|---|---|
| [docs/INFORME_TECNICO.md](docs/INFORME_TECNICO.md) | Arquitectura, configuraciones, seguridad, criptografía, decisiones |
| [docs/GUIA_DESPLIEGUE_Y_EVIDENCIAS.md](docs/GUIA_DESPLIEGUE_Y_EVIDENCIAS.md) | Despliegue en AWS Academy e **índice de evidencias E01–E40** |
| [docs/INFORME_SAST_DAST.md](docs/INFORME_SAST_DAST.md) | SonarQube, OWASP ZAP, hallazgos y comparación |
| [docs/PREGUNTAS_ORALES.md](docs/PREGUNTAS_ORALES.md) | Preparación de la evaluación oral |
| [prompts_ia.md](prompts_ia.md) | Uso de IA: recomendaciones, validación y aplicación |

## 🏗️ Arquitectura

```
Navegador ─► EC2 FRONTEND (React/Nginx) ─HTTPS+JWT─► API GATEWAY HTTP API (2 req/s, burst 5)
                                                          │ X-Origin-Verify
                                                          ▼
                      S3 (static/ público acotado,  ◄── EC2 BACKEND (DRF + Gunicorn + Nginx)
                          media/ privado prefirmado)       │ TLS verify-full, SG solo backend
                                                          ▼
                                                   RDS PostgreSQL (cifrado, backups 7 días)
CloudWatch (métricas, 4 alarmas, dashboard) ─► SNS correo · EventBridge 7 h ─► Lambda ─► snapshot
```

## 📁 Estructura

```
config/                 settings (JWT, CORS, Argon2, RDS TLS, S3, SSM, throttling)
gym/                    app Django: modelos, API DRF, servicios, permisos, tests (33)
  auth_jwt.py           login/refresh/logout JWT con throttling
  middleware.py         bloquea /api/ que no venga de API Gateway
  management/commands/  seed_demo, demo_hash, generar_sesiones, actualizar_membresias
frontend/               React 18 + Vite + Tailwind (cliente JWT de la API)
deploy/aws/             desplegar.sh (toda la infraestructura), config.env, pruebas, Lambda
deploy/backend/         instalación EC2 backend (RDS + S3 + SSM)
deploy/frontend/        instalación EC2 frontend (build + Nginx con CSP)
.github/workflows/      SAST (pruebas + Bandit + SonarCloud) y DAST (ZAP Baseline)
docs/                   informes y evidencias
```

## 🔌 Endpoints de la API

Base: `https://<api-id>.execute-api.us-east-1.amazonaws.com/api/` (API Gateway). Todas las respuestas en JSON.

| Método | Ruta | Acceso |
|---|---|---|
| POST | `/api/token/` · `/api/token/refresh/` · `/api/token/verify/` | público (login limitado 10/min) |
| POST | `/api/token/logout/` | autenticado (revoca refresh) |
| GET/POST/PUT/PATCH/DELETE | `/api/planes/` | lectura: autenticado · escritura: recepción |
| CRUD | `/api/socios/`, `/api/pagos/` (multipart con `comprobante` → S3) | recepción |
| CRUD | `/api/membresias/` (+ `/{id}/congelar/`, `/{id}/descongelar/`) | recepción (socio: lectura propia) |
| CRUD | `/api/clases/`, `/api/sesiones/` · POST `/api/sesiones/{id}/reservar/` | lectura autenticado |
| GET/POST | `/api/reservas/` · POST `/api/reservas/{id}/cancelar/` | socio (propias) / recepción |
| POST | `/api/acceso/validar/` · GET `/api/aforo/`, `/api/accesos/` | recepción |
| GET | `/api/me/` · `/api/salud/` | autenticado · público |

Ejemplo:
```bash
TOKEN=$(curl -s -X POST $API/api/token/ -H 'Content-Type: application/json' \
  -d '{"username":"recepcion","password":"FitLife2026!"}' | python3 -c 'import json,sys;print(json.load(sys.stdin)["access"])')
curl -H "Authorization: Bearer $TOKEN" $API/api/planes/
```
Script completo de pruebas: `bash deploy/aws/probar_api.sh`. Códigos: 200, 201, 204, 400, 401, 403, 404, 429.

## ☁️ Despliegue en AWS Academy

```bash
# En CloudShell / terminal del Learner Lab
git clone https://github.com/Joaquin896/fitlife-eva3-backend.git && cd fitlife-eva3-backend
nano deploy/aws/config.env          # ALERTA_EMAIL=...
bash deploy/aws/desplegar.sh        # crea SG, S3, SSM, RDS, EIPs, API Gateway, 2 EC2, CloudWatch, SNS, Lambda
bash deploy/aws/probar_rate_limit.sh 30
```
Detalle y capturas: [docs/GUIA_DESPLIEGUE_Y_EVIDENCIAS.md](docs/GUIA_DESPLIEGUE_Y_EVIDENCIAS.md).

## 💻 Ejecución local

Requisitos: Python 3.12+, PostgreSQL 14+, Node 18+.

```bash
python3 -m venv venv && source venv/bin/activate
pip install -r requirements.txt
sudo -u postgres psql -c "CREATE USER fitlife WITH PASSWORD 'fitlife_local' CREATEDB;"
sudo -u postgres psql -c "CREATE DATABASE fitlife OWNER fitlife;"
cp .env.example .env                 # DJANGO_DEBUG=True, DB_PASSWORD=fitlife_local
python manage.py migrate
python manage.py seed_demo           # usuarios demo, clave FitLife2026!
python manage.py runserver           # http://127.0.0.1:8000  (admin y plantillas de recepción)
python manage.py test gym            # 33 pruebas

cd frontend && cp .env.example .env && npm install && npm run dev   # http://localhost:5173
```

### Usuarios demo
| Usuario | Rol |
|---|---|
| `admin` | Superusuario (clave en SSM `/fitlife/admin_password`) |
| `recepcion` | Recepción: CRUD de planes, socios, pagos, membresías, clases |
| `ana`, `bruno`, `felipe` | Socio con membresía activa · `carla` vencida · `diego` congelada · `elena` pago pendiente |

Clave demo: `FitLife2026!`

## 🔐 Seguridad (resumen)
- JWT (SimpleJWT): access 30 min, refresh 8 h con rotación y blacklist; login con throttling.
- Autorización por rol y por dueño del recurso (DRF `BasePermission` + `get_queryset`).
- Contraseñas con **Argon2id** (`python manage.py demo_hash ana`).
- RDS privado, cifrado (KMS), SG 5432 solo desde el backend, TLS `verify-full`, backups 7 días + snapshot cada 7 h.
- S3 con SSE-S3, versionado, Block Public Access (ACLs), política `static/*` + deny sin TLS, URLs prefirmadas para `media/`.
- Secretos en SSM Parameter Store; EC2 con rol IAM e IMDSv2; nada sensible en el repositorio.
- API Gateway con throttling 2/5, CORS acotado y cabecera secreta (acceso directo a la EC2 = 403).
- Nginx: CSP, X-Frame-Options, nosniff, Referrer-Policy, `server_tokens off`.
- SAST (SonarCloud + Bandit) en cada push y DAST (ZAP Baseline) sobre el despliegue.
