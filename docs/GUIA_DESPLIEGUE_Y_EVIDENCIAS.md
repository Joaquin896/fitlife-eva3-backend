# Guía de despliegue en AWS Academy y lista de evidencias (E01–E40)

Esta guía crea toda la arquitectura con **un script** y luego indica **qué captura tomar y dónde** en la consola de AWS. Cada captura debe mostrar la **configuración o el resultado**, no solo el nombre del servicio. Guárdelas como `docs/evidencias/capturas/E01.png`, `E02.png`, …

---

## Parte A – Despliegue (≈ 25 minutos, casi todo es espera)

### A1. Preparar
1. Fusionar esta rama en `main` en GitHub (el *User data* de las EC2 clona `main`; si prefiere otra rama cambie `REPO_BRANCH` en `deploy/aws/config.env`).
2. AWS Academy → **Learner Lab** → **Start Lab** → esperar el círculo verde → **AWS** (abre la consola en us-east-1).
3. Abrir una terminal con AWS CLI configurado: en la consola, ícono **CloudShell** (arriba a la derecha). Si CloudShell no está disponible, usar la terminal del propio Learner Lab.

### A2. Ejecutar
```bash
git clone https://github.com/Joaquin896/fitlife-eva3-backend.git
cd fitlife-eva3-backend
nano deploy/aws/config.env        # poner ALERTA_EMAIL=su_correo  (Ctrl+O, Enter, Ctrl+X)
bash deploy/aws/desplegar.sh
```
El script imprime cada paso con ✔. El paso 7 espera a que RDS esté disponible (~10 min). Al final muestra el **RESUMEN** con las URLs: **cópielas**.

4. Revisar el correo y hacer clic en **Confirm subscription** del mensaje de AWS SNS.
5. Esperar ~5 minutos más a que las EC2 terminen de instalarse. Comprobar:
```bash
source deploy/aws/estado.env
curl -s $API_URL/api/salud/        # {"estado":"ok","base_de_datos":"PostgreSQL 17..."}
```
6. Clave del usuario `admin`:
```bash
aws ssm get-parameter --name /fitlife/admin_password --with-decryption --query Parameter.Value --output text
```
Usuarios demo: `recepcion`, `ana`, `bruno`, … con clave `FitLife2026!`.

### A3. Al reiniciar el laboratorio
Las EC2 y RDS se detienen solas al acabar la sesión de Academy y vuelven a encender al hacer **Start Lab** (las Elastic IP se mantienen, así que las URLs no cambian). Si algo no responde: `bash deploy/aws/desplegar.sh resumen` y revisar el estado de las instancias en EC2.

Para actualizar el código en una EC2 ya creada:
```bash
ssh -i labsuser.pem ubuntu@IP_BACKEND
sudo -i
export REPO_URL=https://github.com/Joaquin896/fitlife-eva3-backend.git DB_HOST=<endpoint> S3_BUCKET=<bucket> SSM_PREFIX=/fitlife
bash /opt/fitlife/deploy/backend/setup_backend.sh
```
(`labsuser.pem` se descarga desde *AWS Details → Download PEM* en el Learner Lab.)

---

## Parte B – Evidencias

### B1. Aplicación e integración (P1, P2)
| N.º | Dónde | Qué debe verse |
|---|---|---|
| E01 | Navegador `http://IP_FRONTEND/` | Pantalla de login del frontend React (URL visible) |
| E02 | Frontend → *Inicio* (usuario `recepcion`) | Payload del JWT y “Estado del backend: ok · PostgreSQL” |
| E03 | DevTools (F12) → Network → una llamada a `/api/planes/` | Request URL = **API Gateway**, cabecera `Authorization: Bearer …`, respuesta JSON |
| E04 | Frontend → *Planes* → crear “Plan Evaluación 4” | Mensaje “Plan creado (POST 201)” y la fila en la tabla |
| E05 | Frontend → *Planes* → Editar / desactivar / Eliminar | PUT, PATCH y DELETE funcionando |
| E06 | Frontend (usuario `ana`) → *Clases* → Reservar | Reserva confirmada / lista de espera |
| E07 | SSH a la EC2 backend (ver comando abajo) | `SELECT` en RDS mostrando el plan creado desde el frontend |
| E08 | CloudShell: `bash deploy/aws/probar_api.sh` | 401 sin token, login JWT, 200/201/400/204, 401 token alterado, 403 socio |

Comando E07 (en la EC2 backend):
```bash
sudo -u fitlife /opt/fitlife/venv/bin/python /opt/fitlife/manage.py dbshell
SELECT id, nombre, precio FROM gym_plan ORDER BY id DESC LIMIT 5;
SELECT inet_server_addr(), current_database(), version();
```

### B2. Arquitectura separada (P3)
| N.º | Dónde | Qué debe verse |
|---|---|---|
| E09 | EC2 → Instances | `fitlife-frontend` y `fitlife-backend` *Running*, tipo, Elastic IP, SG de cada una |
| E10 | EC2 backend → `curl localhost/api/salud/` o `/api/salud/` vía Gateway | Conexión a RDS (versión de PostgreSQL) |
| E11 | EC2 → Security Groups → `fitlife-rds-sg` → Inbound rules | **PostgreSQL 5432 ← sg-… (fitlife-backend-sg)**, nada más |
| E12 | RDS → `fitlife-db` → *Configuration* | **Encryption: Enabled**, KMS key `aws/rds`; *Connectivity*: **Publicly accessible: No** |
| E13 | EC2 backend, `dbshell`: `SELECT ssl, version FROM pg_stat_ssl WHERE pid = pg_backend_pid();` | `ssl = t` y versión TLS |
| E14 | Systems Manager → Parameter Store → `/fitlife/*` | Parámetros tipo **SecureString** (no mostrar el valor) + `cat /opt/fitlife/.env` mostrando `DB_PASSWORD_SSM_PARAM` y `DB_SSLMODE=verify-full` |

### B3. Contraseñas (Actividad 3)
| N.º | Dónde | Qué debe verse |
|---|---|---|
| E15 | EC2 backend: `sudo -u fitlife /opt/fitlife/venv/bin/python /opt/fitlife/manage.py demo_hash ana` | Algoritmo argon2, parámetros, salt enmascarado |
| E16 | `dbshell`: `SELECT username, left(password,50) FROM auth_user;` | Hashes `argon2$argon2id$…`, ninguna clave en texto plano |
| E17 | `config/settings.py` (GitHub) | Bloque `PASSWORD_HASHERS` |

### B4. API Gateway y rate limit (P6)
| N.º | Dónde | Qué debe verse |
|---|---|---|
| E18 | API Gateway → `fitlife-api` → Routes / Integrations | `ANY /api/{proxy+}` → HTTP proxy `http://IP_BACKEND/api/{proxy}` |
| E19 | API Gateway → Protect → **Throttling** (stage `$default`) | **Rate 2, Burst 5** |
| E20 | Integration → *Parameter mapping* | `overwrite:header.X-Origin-Verify` |
| E21 | CloudShell: `bash deploy/aws/probar_rate_limit.sh 30` | Conteo de **200 vs 429**, ejemplo de respuesta 429 y el **403** del acceso directo a la EC2 |
| E22 | Frontend → *Prueba rate limit* → Ejecutar ráfaga (20) | Cuadros verdes (200) y rojos (bloqueadas/429) |
| E23 | CloudWatch → Metrics → ApiGateway → `4xx` y `Count` | Pico de 4xx en el momento de la prueba |

### B5. S3 (P7)
| N.º | Dónde | Qué debe verse |
|---|---|---|
| E24 | S3 → bucket → *Properties* | **Default encryption SSE-S3**, **Bucket Versioning: Enabled** |
| E25 | S3 → bucket → *Permissions* | Block public access (ACLs bloqueadas) y **Bucket policy** (`static/*` + Deny sin TLS) |
| E26 | Navegador | (a) `https://BUCKET.s3.amazonaws.com/static/fitlife/app.css` → 200; (b) URL de `media/comprobantes/...` **sin** firma → `AccessDenied` |
| E27 | Frontend → *Pagos* → registrar pago con PDF → “Ver” | El PDF se abre con URL prefirmada (`X-Amz-Signature`, `X-Amz-Expires=300`) y el objeto aparece en S3 `media/comprobantes/` |
| E28 | `http://IP_BACKEND/admin/` | Admin con estilos cargados desde S3 (DevTools → Network: `…s3.amazonaws.com/static/admin/css/base.css`) |

### B6. CloudWatch y respaldos (P8)
| N.º | Dónde | Qué debe verse |
|---|---|---|
| E29 | CloudWatch → Dashboards → `fitlife-dashboard` | Gráficos de CPU EC2, API Gateway, RDS y alarmas |
| E30 | CloudWatch → Alarms | Las 4 alarmas, detalle de `fitlife-backend-cpu-alta` (umbral, periodos, acción SNS) |
| E31 | SNS → Topics → `fitlife-alertas` → Subscriptions | Suscripción email **Confirmed** (+ correo recibido si llegó alguno) |
| E32 | RDS → `fitlife-db` → *Maintenance & backups* | Automated backups **Enabled, 7 days**, ventana, “Latest restore time” |
| E33 | RDS → Snapshots → Manual | Snapshot `fitlife-manual-…` y, tras 7 h, `fitlife-7h-…` |
| E34 | Lambda → `fitlife-respaldo-7h` → Test (evento vacío `{}`) | Ejecución exitosa + log en CloudWatch Logs |
| E35 | EventBridge → Schedules (o Rules) | `rate(7 hours)` con destino la Lambda |
| E36 | RDS → *Actions* → **Restore to point in time** (solo mostrar el formulario, no confirmar) | Alternativa de recuperación disponible |

### B7. SAST y DAST (P5)
| N.º | Dónde | Qué debe verse |
|---|---|---|
| E37 | SonarCloud → proyecto → Overview | Quality Gate, Bugs, Vulnerabilities, Security Hotspots, Code Smells, Coverage |
| E38 | SonarCloud → un hallazgo (issue o hotspot) | Detalle de la regla y la línea; y luego el estado *Fixed/Reviewed* |
| E39 | GitHub → Actions → *DAST - OWASP ZAP Baseline* | Ejecución completada sobre frontend y API Gateway |
| E40 | Reporte ZAP (artefacto `zap-frontend`/`zap-api` → `report_html.html`) | Resumen de alertas por riesgo y detalle de una alerta analizada |

---

## Parte C – SonarCloud y ZAP paso a paso

### SonarCloud (SonarQube en la nube, gratis para repos públicos)
1. Entrar a <https://sonarcloud.io> → *Log in with GitHub*.
2. **+ → Analyze new project** → seleccionar `fitlife-eva3-backend` → *Set up*.
3. Elegir **With GitHub Actions**. Copiar el **SONAR_TOKEN**.
4. GitHub → repo → *Settings → Secrets and variables → Actions → New repository secret* → `SONAR_TOKEN`.
5. Si SonarCloud muestra otra *organization key* o *project key*, corregirlas en `sonar-project.properties`.
6. En SonarCloud: *Administration → Analysis Method* → desactivar *Automatic Analysis* (se usa el workflow).
7. GitHub → *Actions → SAST - Pruebas y SonarCloud → Run workflow*. Al terminar, revisar el proyecto en SonarCloud (E37, E38).

Alternativa local (si el docente exige SonarQube “instalado”):
```bash
docker run -d --name sonarqube -p 9000:9000 sonarqube:community
# http://localhost:9000  (admin/admin → cambiar) → Create project manually → token
docker run --rm --network host -e SONAR_HOST_URL=http://localhost:9000 -e SONAR_TOKEN=<token> \
  -v "$PWD:/usr/src" sonarsource/sonar-scanner-cli -Dsonar.projectKey=fitlife
```

### OWASP ZAP Baseline
- **GitHub Actions:** *Actions → DAST - OWASP ZAP Baseline → Run workflow* con `http://IP_FRONTEND/` y `https://API_ID.execute-api.us-east-1.amazonaws.com/api/`. Descargar los artefactos (E39, E40). **Solo contra su propia infraestructura.**
- **Local con Docker:**
```bash
docker run --rm -v "$PWD:/zap/wrk" -t ghcr.io/zaproxy/zaproxy:stable \
  zap-baseline.py -t http://IP_FRONTEND/ -r zap_frontend.html -J zap_frontend.json
```
- **ZAP de escritorio:** *Automated Scan* → URL del frontend → desmarcar *Use traditional spider* si no aplica → solo exploración pasiva.

Con el throttling de 2 req/s, ZAP recibirá muchos 429 en la API: es esperable y demuestra el control. Para un análisis más completo de la API se puede subir temporalmente el límite (`THROTTLE_RATE=50` en `config.env` y `bash deploy/aws/desplegar.sh apigw`) y volver a 2 después.

---

## Parte D – Guion de la defensa (5 minutos)

1. **(1:00) Demo funcional:** login en el frontend como `recepcion` → crear un plan → mostrar DevTools (petición a API Gateway con Bearer) → `SELECT` en RDS desde la EC2 (o el plan visible en el Admin).
2. **(1:30) AWS:** abrir este índice; API Gateway (throttling 2/5) y ejecutar `probar_rate_limit.sh`; RDS (cifrado, no público, SG 5432); S3 (SSE-S3, política, URL prefirmada).
3. **(0:30) SAST/DAST/monitoreo:** SonarCloud overview + hallazgo corregido; reporte ZAP; dashboard y alarmas; backups + snapshot.
4. **(2:00) Preguntas:** ver [`PREGUNTAS_ORALES.md`](PREGUNTAS_ORALES.md).

## Parte E – Apagar / limpiar
El laboratorio se detiene solo. Para borrar todo al final del semestre: terminar las 2 EC2, liberar las 2 Elastic IP, borrar `fitlife-db` (sin snapshot final si no se necesita), vaciar y borrar el bucket, borrar `fitlife-api`, la Lambda, la regla/schedule, alarmas, dashboard, tópico SNS y los parámetros `/fitlife/*`.
