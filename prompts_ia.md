# Registro de apoyo de Inteligencia Artificial

**Proyecto:** FitLife – Plataforma de Control de Asistencia y Reserva de Clases
**Asignatura:** Desarrollo Backend – Evaluación Parcial N°3
**Herramienta utilizada:** Claude (Anthropic), modo agente con acceso a terminal y navegador
**Fecha:** 11-11-2026

---

## 1. Consulta inicial

Se entregaron a la IA dos documentos: el enunciado del Proyecto 2 (FitLife) y la pauta de la EVA 3 con su rúbrica.

> **Prompt:** "ok claude, ayúdame a hacer todo lo que pide en las rúbricas, levanta la máquina en AWS igual, y dame un guion de cómo probar que funciona todo correctamente"

Aclaraciones respondidas a la IA antes de comenzar:
- El repositorio se sube a mi cuenta de GitHub desde el navegador.
- El entorno de AWS es **AWS Academy Learner Lab**.

## 2. Apoyos solicitados y resultado

| # | Apoyo solicitado | Qué entregó la IA | Criterio de rúbrica |
|---|---|---|---|
| 1 | Análisis de la rúbrica y del caso FitLife | Desglose de los 4 requerimientos del caso en modelos, reglas de negocio y pantallas | Todos |
| 2 | Diseño del modelo de datos relacional | Modelos `Plan`, `Socio`, `Membresia`, `Pago`, `Clase`, `Sesion`, `Reserva`, `RegistroAcceso`, `Instalacion` con FK, `UniqueConstraint` parcial (una reserva vigente por socio y sesión), `CheckConstraint` (fin ≥ inicio) e índice | 1 |
| 3 | Configuración de PostgreSQL | `settings.py` leyendo credenciales desde `.env`, driver `psycopg 3`, migraciones del ORM | 1 |
| 4 | Personalización del Django Admin | `list_display`, `list_filter` (incluye filtro propio por estado de membresía), `search_fields`, `date_hierarchy`, inlines, acciones (congelar, descongelar, cancelar con promoción de lista de espera, regenerar QR), estados con colores, vista del QR, bitácora de solo lectura y template `admin/base_site.html` con la marca FitLife | 2 |
| 5 | Lógica de lista de espera sin sobrecupo | Servicio `reservar()` con `select_for_update()` y `promover_lista_espera()` por orden de llegada | 3 |
| 6 | Validación de acceso por QR de baja latencia | UUID por socio, QR en SVG con la librería `qrcode`, servicio `validar_acceso()` que mide la latencia con `time.perf_counter()`, anti-passback y control de aforo | 3 |
| 7 | Reglas de membresía | Cálculo automático de `fecha_fin`, paso a vencida, congelar/descongelar extendiendo vigencia, bloqueo por pago pendiente, no superposición | 3 |
| 8 | API REST con DRF | ViewSets, serializers que reutilizan `Model.clean()`, acciones personalizadas (`reservar`, `cancelar`, `congelar`), endpoints de aforo y validación | 3, 4 |
| 9 | Seguridad y roles | Grupos *Recepcion* y *Socio*, permisos DRF propios, mixins para vistas HTML, CSRF en `fetch`, configuración de sesión y cookies | 4 |
| 10 | Frontend responsivo | Templates con Bootstrap 5, dashboard que se refresca cada 3 s con `fetch`, pantalla de torniquete, reservas asíncronas, vista "Mi cuenta" con QR | 3, 4 |
| 11 | Pruebas automáticas | 20 tests (`gym/tests.py`) sobre cupos, lista de espera, congelamiento, accesos, aforo, permisos por rol y CRUD por API | 3 |
| 12 | Script de despliegue en EC2 | `deploy/setup_ec2.sh`: PostgreSQL, entorno virtual, migraciones, `collectstatic`, datos demo, servicio systemd para Gunicorn, Nginx en el puerto 80 y tareas `cron` | 5 |
| 13 | Despliegue en AWS Academy | Creación del Security Group, la instancia EC2 Ubuntu 24.04 con *User data* y la Elastic IP desde la consola web | 5 |
| 14 | Guion de pruebas para la defensa | Paso a paso para demostrar cada criterio en la IP pública y en el Admin | 5 |

## 3. Validación del resultado

- `python manage.py test gym` → **20 pruebas OK** sobre PostgreSQL.
- Prueba de punta a punta en navegador (local): login por rol, escaneo de los 6 socios demo (permitidos y denegados con su motivo), reserva hasta llenar el cupo, ingreso a lista de espera, cancelación con promoción automática, socio sin permiso al dashboard (403), vista móvil.
- Verificación en la EC2 del health-check `/api/salud/` mostrando la versión de PostgreSQL.

## 4. Decisiones tomadas con apoyo de la IA

- **Toda la lógica de negocio en `services.py`** para que la API, las vistas HTML, el Admin y los tests usen las mismas reglas.
- **Bootstrap 5.3.3 desde CDN (jsDelivr)** con versión fija para mantener el repositorio liviano.
- **`ALLOWED_HOSTS=*`** porque en AWS Academy la IP pública cambia al reiniciar el laboratorio (se mitiga con Elastic IP).
- La cámara del navegador exige HTTPS, por eso el acceso se valida con lector USB (modo teclado) o con la simulación de escaneo.

## 5. Evaluación N.º 4 – Arquitectura AWS, integración y seguridad

**Fecha:** 01-12-2026 · **Herramienta:** Claude (Anthropic), modo agente con terminal.

> **Prompt:** "necesito que me realices la evaluación de los archivos que te acabo de adjuntar [pauta EVA 4 y diagrama de arquitectura], te puse que trabajaras en el anterior proyecto que está subido a GitHub por si sirve de algo…"

### 5.1 Qué se pidió y qué entregó la IA
| # | Apoyo | Resultado |
|---|---|---|
| 1 | Evaluar si reutilizar la EVA 3 | Se reutilizó: ya cumplía DRF, PostgreSQL, ≥ 4 entidades y CRUD |
| 2 | JWT | SimpleJWT con rotación, blacklist, logout y throttling del login (`gym/auth_jwt.py`) |
| 3 | Frontend separado | React 18 + Vite + Tailwind en `frontend/` con cliente JWT, CRUD de planes/socios/pagos, reservas y prueba de rate limit |
| 4 | Contraseñas | Argon2id como hasher principal, comando `demo_hash`, pruebas de salt |
| 5 | RDS / S3 / SSM | Settings para TLS `verify-full`, django-storages con prefijos público/privado, lectura de secretos desde SSM |
| 6 | API Gateway | HTTP API con throttling 2/5, CORS y cabecera secreta + middleware que bloquea el acceso directo |
| 7 | Infraestructura | `deploy/aws/desplegar.sh` (AWS CLI) para SG, S3, SSM, RDS, EIP, API Gateway, EC2, CloudWatch, SNS, Lambda y EventBridge |
| 8 | Respaldo cada 7 h | Lambda `lambda_respaldo/lambda_function.py` + EventBridge `rate(7 hours)` |
| 9 | SAST/DAST | Workflows de GitHub Actions (SonarCloud + Bandit, ZAP Baseline) y análisis de hallazgos |
| 10 | Documentación | Informe técnico, informe SAST/DAST, guía de evidencias E01–E40, preparación oral |

### 5.2 Recomendaciones de seguridad contrastadas con documentación oficial

**R1. Usar Argon2id en lugar de PBKDF2 para las contraseñas.**
- Fuente oficial: Django 5.2 docs, *Password management in Django → Using Argon2 with Django* (requiere `argon2-cffi`, se agrega primero en `PASSWORD_HASHERS`). OWASP *Password Storage Cheat Sheet*: “Use Argon2id with a minimum configuration of 19 MiB of memory, an iteration count of 2, and 1 degree of parallelism”.
- Validación: los parámetros por defecto de Django (m=102400 KiB, t=2, p=8) superan el mínimo de OWASP. Se comprobó en la BD que el hash queda como `argon2$argon2id$v=19$m=102400,t=2,p=8$…`.
- **Aplicada.** Los hashes PBKDF2 de la EVA 3 se actualizan automáticamente al iniciar sesión.

**R2. Habilitar cifrado en reposo de RDS al crear la instancia.**
- Fuente oficial: *Amazon RDS User Guide → Encrypting Amazon RDS resources*: el cifrado solo puede habilitarse al crear la instancia; para una existente hay que copiar un snapshot cifrado y restaurarlo.
- **Aplicada** con `--storage-encrypted` en `desplegar.sh`.

**R3. Rotar refresh tokens y usar blacklist.**
- Fuente oficial: documentación de *djangorestframework-simplejwt → Settings* (`ROTATE_REFRESH_TOKENS`, `BLACKLIST_AFTER_ROTATION`, app `token_blacklist`).
- Validación: prueba `test_refresh_rota_y_logout_revoca` (un refresh usado o revocado devuelve 401).
- **Aplicada.**

**R4. Impedir que se llame al backend sin pasar por API Gateway.**
- Fuente oficial: *API Gateway Developer Guide → Transforming API requests and responses for HTTP APIs* (parameter mapping `overwrite:header.<nombre>`).
- Validación: prueba `ApiGatewayHeaderTests` y comprobación con curl directo a la EC2 (403).
- **Aplicada con limitación documentada:** el secreto es estático; la solución ideal es una integración privada (VPC Link + ALB interno).

**R5. Poner AWS WAF delante de la API.**
- Fuente oficial: *AWS WAF Developer Guide → Resources you can protect*: REST APIs de API Gateway, ALB, CloudFront, AppSync, Cognito… pero no HTTP APIs.
- **Descartada:** se usa HTTP API, WAF tiene costo y la pauta no lo exige; se documenta Shield Standard (automático) y WAF como mejora futura.

**R6. Guardar el JWT en `localStorage`.** (sugerencia típica de tutoriales)
- Fuente: OWASP *HTML5 Security Cheat Sheet → Local Storage*: no almacenar identificadores de sesión ni información sensible porque cualquier XSS puede leerlos.
- **Descartada:** se usa `sessionStorage` (vida de la pestaña) + CSP estricta en el frontend.

### 5.3 Validación técnica realizada
- `python manage.py test gym` → **33 pruebas OK** en PostgreSQL (incluye JWT, hash, middleware del Gateway, subida de archivos).
- Prueba de navegador (Playwright) del frontend React contra la API: login JWT, creación de plan (verificada con `SELECT` en PostgreSQL), reserva de un socio.
- `deploy/aws/probar_api.sh` en local: 401/200/400/201/200/200/204/401/403 (`docs/evidencias/api/probar_api_local.txt`).
- Bandit antes/después (`docs/evidencias/sast/`).
- La IA no tuvo acceso a la cuenta AWS: la infraestructura se crea ejecutando `desplegar.sh` en el Learner Lab y las capturas se toman según la guía de evidencias.

### 5.4 Error detectado gracias a las pruebas
Al agregar el campo `comprobante` al serializer, la IA omitió que DRF no hereda los validadores del modelo; la prueba `test_rechaza_extension_no_permitida` lo detectó (un `.exe` era aceptado) y se corrigió. Se documenta como hallazgo H3 en el informe SAST/DAST.
