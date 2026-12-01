# Informe técnico · Evaluación N.º 4 – Programación Backend

**Proyecto:** FitLife – Control de asistencia y reserva de clases (reutiliza y amplía la EVA 3)
**Estudiante:** Joaquín Figueroa
**Unidad 3:** Aplicación API RESTful – Arquitectura AWS, integración y seguridad

> Las capturas se numeran **E01…E40** según [`GUIA_DESPLIEGUE_Y_EVIDENCIAS.md`](GUIA_DESPLIEGUE_Y_EVIDENCIAS.md) y se guardan en `docs/evidencias/capturas/`. Donde este informe dice *(Exx)* va la captura correspondiente.

---

## 1. Arquitectura

```
                         ┌───────────────────────── AWS (us-east-1, VPC por defecto) ─────────────────────────┐
 Usuario ──HTTP──► EC2 FRONTEND (fitlife-frontend)                                                           │
 (navegador)       Nginx + React 18 + Tailwind (build Vite)                                                  │
     │             CSP: connect-src solo API Gateway                                                         │
     │                                                                                                       │
     └──HTTPS + JWT──► API GATEWAY (HTTP API "fitlife-api", stage $default)                                  │
                        · Throttling: rate 2 req/s, burst 5  ──► exceso = 429 (no llega a la EC2)            │
                        · CORS: solo http://IP_FRONTEND                                                      │
                        · Agrega cabecera secreta X-Origin-Verify                                            │
                              │ HTTP_PROXY  ANY /api/{proxy+}                                                │
                              ▼                                                                              │
                   EC2 BACKEND (fitlife-backend)  Nginx ► Gunicorn ► Django 5.2 + DRF + SimpleJWT            │
                   · rol IAM LabInstanceProfile (sin llaves en disco)                                        │
                   · secretos en SSM Parameter Store (SecureString/KMS)                                      │
                     │  TLS verify-full :5432                     │ HTTPS (boto3)                            │
                     ▼                                            ▼                                          │
          RDS PostgreSQL (fitlife-db)                S3 fitlife-estaticos-<cuenta>                           │
          · privado, SG solo desde backend           · static/  → lectura pública acotada (CSS, JS, img)    │
          · cifrado en reposo (KMS aws/rds)          · media/   → PRIVADO, URLs prefirmadas 5 min (PDF)     │
          · backups automáticos 7 días + PITR        · SSE-S3, versionado, deny sin TLS                     │
          · logs → CloudWatch Logs                                                                           │
                                                                                                             │
   CloudWatch: métricas EC2/RDS/API GW, 4 alarmas, dashboard ──► SNS "fitlife-alertas" ──► correo          │
   EventBridge rate(7 hours) ──► Lambda fitlife-respaldo-7h ──► snapshot RDS + aviso SNS                    │
                         └───────────────────────────────────────────────────────────────────────────────────┘
   Fuera del flujo: SonarCloud/SonarQube (SAST, GitHub Actions) · OWASP ZAP Baseline (DAST, GitHub Actions)
```

| Componente | Recurso | Requisito cubierto |
|---|---|---|
| EC2 frontend | `fitlife-frontend` (Ubuntu 24.04, t3.small, EIP) | Servir la interfaz web |
| EC2 backend | `fitlife-backend` (Ubuntu 24.04, t3.small, EIP) | Ejecutar Django REST Framework |
| RDS PostgreSQL | `fitlife-db` (db.t3.micro, cifrado) | Persistencia separada |
| S3 | `fitlife-estaticos-<cuenta>` | Estáticos y archivos |
| API Gateway | `fitlife-api` (HTTP API) | Exposición + rate limit |
| CloudWatch + SNS | dashboard `fitlife-dashboard`, 4 alarmas, tópico `fitlife-alertas` | Métricas y alarmas |
| Lambda + EventBridge | `fitlife-respaldo-7h` | Respaldo cada 7 h (ampliación) |
| SonarQube | SonarCloud vía `.github/workflows/sast-sonar.yml` | SAST |
| OWASP ZAP | `.github/workflows/dast-zap.yml` | DAST |
| JWT | `djangorestframework-simplejwt` | Autenticación |

Todo se crea con [`deploy/aws/desplegar.sh`](../deploy/aws/desplegar.sh) (AWS CLI) y cada recurso se verifica en la consola (capturas).

### Decisiones de arquitectura

1. **Reutilizar la EVA 3.** El dominio (9 entidades relacionadas, reglas de negocio, 20 pruebas) ya cumplía la Actividad 1. Se agregó lo nuevo: JWT, frontend separado, RDS, S3, API Gateway, monitoreo y respaldo.
2. **Frontend en su propia EC2** (React + Tailwind compilado y servido como estático por Nginx). Separa la presentación del procesamiento; el frontend solo conoce la URL de API Gateway.
3. **El backend solo acepta `/api/` que viene desde API Gateway.** El Gateway agrega `X-Origin-Verify: <secreto>` y un middleware (`gym/middleware.py`) responde **403** si falta. Así el rate limit no se puede saltar llamando directo a la IP de la EC2 (requisito “demostrar el rate limit, no solo el acceso a una URL directa a EC2”).
4. **Sin llaves de AWS en el código.** La EC2 usa el rol `LabInstanceProfile`; boto3 obtiene credenciales temporales desde el servicio de metadatos (IMDSv2 obligatorio).
5. **Infraestructura como script** reproducible e idempotente, para recrear el laboratorio después de que AWS Academy lo apague.

---

## 2. Actividad 1 – API RESTful (P1, P2)

- **Django 5.2 + DRF 3.16 + PostgreSQL** (`psycopg 3`). Configuración en `config/settings.py` según la documentación oficial de DRF (`DEFAULT_AUTHENTICATION_CLASSES`, `DEFAULT_PERMISSION_CLASSES`, paginación, throttling).
- **Entidades relacionadas (9):** `Plan`, `Socio` (1–1 con `User`), `Membresia` (FK Socio y Plan), `Pago` (FK Membresía, ahora con `comprobante` en S3), `Clase`, `Sesion` (FK Clase), `Reserva` (FK Socio y Sesión), `RegistroAcceso` (FK Socio), `Instalacion`.
- **CRUD** con `ModelViewSet` (GET, POST, PUT, PATCH, DELETE) en `/api/planes/`, `/api/socios/`, `/api/membresias/`, `/api/pagos/`, `/api/clases/`, `/api/sesiones/`.
- **Validaciones:** serializers + `Model.clean()` reutilizado (`ValidacionModeloMixin`), RUT con módulo 11, membresías no superpuestas, cupos, extensión y tamaño de archivos. Errores → **400** con JSON `{campo: [mensajes]}`.
- **Códigos HTTP:** 200, 201, 204, 205 (logout), 400, 401 (sin token / token inválido), 403 (sin permiso o acceso directo), 404, 429 (throttling).
- **Frontend ↔ API en JSON:** `frontend/src/api.js` (fetch con `Authorization: Bearer`). Operaciones desde la interfaz: crear/editar/activar/eliminar planes, crear/eliminar socios, registrar pagos con comprobante, reservar y cancelar clases.
- **Persistencia verificada en RDS:** después de crear un plan desde el frontend se consulta la tabla con `psql` desde la EC2 backend (E07, E08).

Endpoints documentados en el [README](../README.md#-endpoints-de-la-api) y en la API navegable de DRF. Evidencia de pruebas HTTP: `deploy/aws/probar_api.sh` (salida local en `docs/evidencias/api/probar_api_local.txt`) y **33 pruebas automáticas** (`python manage.py test gym`).

---

## 3. Actividad 4 previa – Autenticación JWT y autorización (P4)

| Endpoint | Función |
|---|---|
| `POST /api/token/` | `{username, password}` → `{access, refresh}`. Limitado a 10 intentos/min (fuerza bruta) |
| `POST /api/token/refresh/` | Nuevo access; **rota** el refresh y pone el anterior en *blacklist* |
| `POST /api/token/verify/` | Verifica firma y expiración |
| `POST /api/token/logout/` | Revoca el refresh (blacklist) |

- Access token: 30 min · refresh: 8 h · firma **HS256** con una clave aleatoria guardada en SSM (no en el repositorio).
- El payload incluye solo `username`, `es_personal`, `es_socio` (un JWT está **firmado, no cifrado**: cualquiera puede leer el payload, por eso no lleva datos sensibles).
- **Autorización por recursos:** permisos DRF propios (`EsPersonal`, `LecturaAutenticadaEscrituraPersonal`) y filtrado por dueño en `get_queryset` (un socio solo ve sus membresías y reservas). Evidencia: socio → `/api/pagos/` = 403.
- En el navegador los tokens viven en `sessionStorage` (se borran al cerrar la pestaña). Riesgo residual: XSS; mitigado con CSP estricta en Nginx del frontend (`script-src 'self'`). Alternativa evaluada: cookie `HttpOnly` con el refresh (más segura ante XSS pero requiere CSRF y mismo sitio; descartada por usar dominios distintos frontend/API Gateway sin HTTPS en el frontend).

**Protección de credenciales**

| Credencial | Dónde vive |
|---|---|
| Contraseña maestra RDS, `SECRET_KEY`, secreto del Gateway, clave admin | SSM Parameter Store `SecureString` (`/fitlife/*`) cifrado con KMS |
| Lectura de esos secretos | Rol IAM de la EC2 (sin llaves) |
| Variables locales | `.env` con permisos `600`, ignorado por git; `.env.example` sin valores reales |
| Contraseñas de usuarios | Hash **Argon2id** (ver Actividad 3) |

---

## 4. Actividad 2 – SAST y DAST (P5)

Detalle completo, hallazgos y comparación en [`INFORME_SAST_DAST.md`](INFORME_SAST_DAST.md).

---

## 5. Actividad 3 – Contraseñas y criptografía

### 5.1 Función hash y propiedades
Una **función hash criptográfica** transforma una entrada de cualquier tamaño en una salida de tamaño fijo (*digest*). Propiedades:
- **Determinista:** la misma entrada produce siempre el mismo hash.
- **Resistencia a preimagen (unidireccional):** dado `h`, es inviable encontrar `m` tal que `H(m)=h`.
- **Resistencia a segunda preimagen:** dado `m1`, es inviable encontrar `m2≠m1` con el mismo hash.
- **Resistencia a colisiones:** es inviable encontrar cualquier par `m1≠m2` con `H(m1)=H(m2)`.
- **Efecto avalancha:** cambiar un bit de la entrada cambia ~50 % de los bits de salida.
- **Rápida de calcular** (bueno para integridad, **malo para contraseñas**: facilita fuerza bruta).

### 5.2 Hash vs cifrado vs codificación
| | Objetivo | ¿Reversible? | ¿Usa clave? | Ejemplo en FitLife |
|---|---|---|---|---|
| **Hash** | Integridad / verificar sin guardar el original | No | No (salvo HMAC) | Contraseñas (Argon2id), `hmac.compare_digest` |
| **Cifrado** | Confidencialidad | Sí, con la clave | Sí | TLS hacia RDS y API Gateway, SSE-S3 (AES-256), KMS en RDS y SSM |
| **Codificación** | Representar datos en otro formato | Sí, sin secreto | No | Base64url en las 3 partes del JWT, JSON |

Base64 **no protege nada**: el payload de un JWT se decodifica sin clave (la pestaña *Inicio* del frontend lo muestra).

### 5.3 MD5
Hash de 128 bits (1992). **Roto para colisiones** desde 2004 (se generan en segundos) y extremadamente rápido: una GPU calcula decenas de miles de millones de MD5 por segundo, por lo que una contraseña filtrada se recupera por fuerza bruta o *rainbow tables*. No tiene salt ni factor de costo. Django lo mantiene solo como `UnsaltedMD5PasswordHasher`/`MD5PasswordHasher` para migraciones antiguas y para tests; **no** está en `PASSWORD_HASHERS` de FitLife.

### 5.4 SHA-1, SHA-2, SHA-3
*Secure Hash Algorithm*, estandarizado por NIST.
| | Salida | Estructura | Estado |
|---|---|---|---|
| **SHA-1** (1995) | 160 bits | Merkle–Damgård | **Obsoleto**: colisión práctica *SHAttered* (2017). No usar en firmas |
| **SHA-2** (2001): SHA-224/256/384/512 | 224–512 bits | Merkle–Damgård | Seguro y el más usado (TLS, JWT HS256 = HMAC-SHA-256, PBKDF2-SHA256) |
| **SHA-3** (2015, Keccak) | 224–512 bits | Esponja (*sponge*) | Seguro; diseño distinto que sirve de respaldo si SHA-2 fallara; inmune a *length extension* |

Aun siendo seguros, SHA-2/SHA-3 **solos** no sirven para contraseñas por ser rápidos: deben usarse dentro de un KDF lento (PBKDF2) o usar un algoritmo especializado (Argon2, bcrypt, scrypt).

### 5.5 Salt
Valor **aleatorio y único por contraseña** que se concatena antes de hashear y se guarda junto al hash. Django lo genera con `secrets` (CSPRNG del sistema operativo, `get_random_string`). Sirve para:
- Que dos usuarios con la misma clave tengan hashes distintos (prueba `test_salt_distinto_misma_clave`).
- Invalidar *rainbow tables* precalculadas.
- Obligar al atacante a atacar cada hash por separado.

(*Pepper* = secreto global adicional fuera de la BD; Django no lo usa por defecto, la `SECRET_KEY` no participa en el hash de contraseñas.)

### 5.6 Almacenamiento en Django
Campo `auth_user.password` con formato `<algoritmo>$<parámetros>$<salt>$<hash>`:
```
argon2$argon2id$v=19$m=102400,t=2,p=8$<salt base64>$<hash base64>
```
- **Argon2id** (ganador de la *Password Hashing Competition* 2015, recomendado por OWASP): costo de **memoria** (`m`=100 MiB), **tiempo** (`t`=2 iteraciones) y **paralelismo** (`p`=8). La memoria lo hace caro en GPU/ASIC.
- **PBKDF2-HMAC-SHA256** (por defecto en Django, NIST SP 800-132): aplica HMAC-SHA256 cientos de miles de veces (1 000 000 en Django 5.2) para que cada intento sea lento.
- **scrypt / bcrypt:** alternativas con costo de memoria (scrypt) o de CPU (bcrypt).

Configuración aplicada (`config/settings.py`):
```python
PASSWORD_HASHERS = [
    "django.contrib.auth.hashers.Argon2PasswordHasher",   # principal (argon2-cffi)
    "django.contrib.auth.hashers.PBKDF2PasswordHasher",   # verifica hashes antiguos
    "django.contrib.auth.hashers.PBKDF2SHA1PasswordHasher",
    "django.contrib.auth.hashers.ScryptPasswordHasher",
]
```
Los usuarios de la EVA 3 (PBKDF2) se **re-hashean automáticamente a Argon2** en su siguiente inicio de sesión. Se usan solo funciones del framework: `create_user`, `set_password`, `check_password` (comparación en tiempo constante).

**Evidencia práctica (E15, E16):**
```bash
python manage.py demo_hash ana
psql ... -c "SELECT username, left(password,45) FROM auth_user;"
```
Resultado obtenido en la prueba local: `ana | argon2$argon2id$v=19$m=102400,t=2,p=8$WX…` (la clave `FitLife2026!` no aparece).

---

## 6. Actividad 4 – API Gateway y protección de la API (P6)

### 6.1 HTTP API vs REST API
| | **HTTP API** (elegida) | REST API |
|---|---|---|
| Costo | ~70 % más barata | Mayor |
| Latencia | Menor | Mayor |
| Throttling | Por stage y por ruta (rate/burst) | Por stage, método y **por cliente con API keys + Usage Plans** |
| Autorizadores | JWT nativo, Lambda, IAM | Cognito, Lambda, IAM |
| WAF | No se asocia directamente | **Sí** (AWS WAF) |
| Otros | CORS automático, parameter mapping | Validación de requests, transformaciones VTL, caché, API keys |

**Justificación:** FitLife necesita un proxy hacia Django con limitación de solicitudes y CORS; HTTP API lo resuelve más simple y barato. Si se necesitara WAF, cuotas por cliente con API keys o caché, se migraría a REST API.

### 6.2 Configuración
- Integración `HTTP_PROXY` `ANY http://EIP_BACKEND/api/{proxy}`, ruta `ANY /api/{proxy+}`.
- Stage `$default` con **ThrottlingRateLimit = 2** y **ThrottlingBurstLimit = 5** (E19).
- Parameter mapping: `overwrite:header.X-Origin-Verify` (E20).
- CORS: origen `http://EIP_FRONTEND`, métodos CRUD, cabeceras `authorization, content-type`.

### 6.3 Verificación (E21, E22)
`bash deploy/aws/probar_rate_limit.sh 30` envía 30 solicitudes simultáneas: las primeras ~5 (burst) reciben **200** y el resto **429 `{"message":"Too Many Requests"}`** generado por el Gateway (no llega a la EC2). Tras unos segundos el *token bucket* se recarga y vuelve a responder 200. La pestaña *Prueba rate limit* del frontend muestra lo mismo gráficamente. Los límites son objetivos de *throttling* (algoritmo token bucket) y no garantizan el corte exacto en cada umbral. La métrica `4xx` de API Gateway en CloudWatch registra los rechazos.

El acceso directo `http://EIP_BACKEND/api/planes/` responde **403** (no se puede evadir el límite).

Defensa en profundidad: DRF también limita (`anon` 60/min, `user` 600/min, `login` 10/min).

### 6.4 Autenticación vs autorización vs rate limiting vs DDoS
| Control | Pregunta que responde | En FitLife |
|---|---|---|
| **Autenticación** | ¿Quién eres? | JWT (`/api/token/`) → 401 si falta o es inválido |
| **Autorización** | ¿Qué puedes hacer? | Roles Recepción/Socio y filtro por dueño → 403 |
| **Rate limiting / throttling** | ¿Cuántas solicitudes por unidad de tiempo? | API Gateway 2 rps / burst 5 → 429; DRF login 10/min |
| **Protección DDoS** | ¿Resiste tráfico masivo distribuido que satura red/infraestructura? | AWS Shield Standard (automático en API Gateway); el throttling protege el backend pero no la red |

### 6.5 AWS Shield y AWS WAF
- **AWS Shield Standard:** gratis y automático para todos los clientes; mitiga ataques DDoS de capas 3/4 (SYN flood, UDP reflection) en el borde de AWS (CloudFront, Route 53, API Gateway, ELB). **Shield Advanced** (pago): protección de capa 7, equipo de respuesta (SRT), protección de costos.
- **AWS WAF:** firewall de aplicaciones web (capa 7) con reglas sobre la solicitud HTTP: SQLi, XSS, IP/geo bloqueo, *rate-based rules* por IP, reglas administradas (Core Rule Set). Se asocia a REST API de API Gateway, ALB, CloudFront, AppSync. No se desplegó (no obligatorio y HTTP API no lo admite directo); sería el siguiente paso poniendo CloudFront + WAF delante.

---

## 7. Actividad 5 – Seguridad de PostgreSQL en RDS (P3, P7)

| Requisito | Implementación | Evidencia |
|---|---|---|
| Separación | RDS `fitlife-db` es un servicio distinto de la EC2 backend (`DB_HOST` = endpoint RDS) | E09 |
| Conectividad | `migrate` y `/api/salud/` muestran la versión de PostgreSQL de RDS | E10 |
| Security Group | `fitlife-rds-sg`: **entrada 5432 solo desde `fitlife-backend-sg`** (referencia a SG, no a IP ni 0.0.0.0/0); `--no-publicly-accessible` | E11 |
| Cifrado en reposo | `--storage-encrypted` al **crear** la instancia (clave KMS `aws/rds`). Cubre datos, backups, snapshots y réplicas | E12 |
| TLS en tránsito | Django `sslmode=verify-full` + bundle de CA de RDS (verifica certificado y nombre del host). PostgreSQL 15+ en RDS trae `rds.force_ssl=1` | E13 |
| Credenciales | Contraseña aleatoria en SSM SecureString; Django la lee con `DB_PASSWORD_SSM_PARAM` | E14 |

Verificación de TLS desde la EC2:
```sql
SELECT ssl, version, cipher FROM pg_stat_ssl WHERE pid = pg_backend_pid();
-- resultado esperado: ssl = t, version = TLSv1.2 o TLSv1.3 (capturar el real en E13)
```
**Nota:** el cifrado en reposo no se puede activar sobre una instancia creada sin cifrar; habría que crear un snapshot, copiarlo cifrado (`copy-db-snapshot --kms-key-id`) y restaurar una instancia nueva. Por eso se definió desde la creación.

---

## 8. Actividad 6 – Seguridad del bucket S3 (P7)

| Control | Configuración |
|---|---|
| Bucket | `fitlife-estaticos-<cuenta>`: `static/` (CSS, JS, imágenes, fuentes de Django Admin/DRF) y `media/comprobantes/` (PDF/imagenes de pagos) |
| Cifrado en reposo | Default encryption **SSE-S3 (AES-256)** + Bucket Key; además Django envía `ServerSideEncryption: AES256` |
| Block Public Access | `BlockPublicAcls` y `IgnorePublicAcls` **activados**; se permite solo la política acotada |
| Object Ownership | *Bucket owner enforced* (ACLs desactivadas) |
| Política de bucket | `s3:GetObject` público **solo** para `static/*`; **Deny** a todo acceso sin TLS (`aws:SecureTransport=false`) |
| `media/` privado | Sin política pública. El backend (rol IAM) genera **URLs prefirmadas SigV4** que expiran en 300 s |
| Versionado | Activado + ciclo de vida que borra versiones antiguas a los 30 días |

Acceso desde la aplicación: Django Admin y la API navegable cargan su CSS desde S3; subir un comprobante desde la pestaña *Pagos* lo guarda en `media/` y el enlace “Ver” es una URL prefirmada. Probar la URL directa sin firma → **AccessDenied** (E26).

**Cifrado vs control de acceso vs versionado:** el **cifrado** protege los datos si alguien obtiene el medio físico o la copia (confidencialidad en reposo), pero no decide quién lee; el **control de acceso** (IAM, política de bucket, Block Public Access, URLs prefirmadas) decide *quién* puede leer/escribir; el **versionado** conserva versiones anteriores para recuperarse de borrados o sobrescrituras accidentales/maliciosas (disponibilidad/integridad), sin proteger la confidencialidad.

*Mecanismo controlado para archivos públicos:* lectura anónima solo de un prefijo, solo `GetObject`, solo por HTTPS. Mejora posible: CloudFront con *Origin Access Control* para que el bucket quede 100 % privado.

---

## 9. Actividad 7 – Monitoreo con CloudWatch (P8)

- **Métricas EC2** (namespace `AWS/EC2`): `CPUUtilization`, `NetworkIn/Out`, `NetworkPacketsIn/Out`, `DiskReadOps`, `StatusCheckFailed`, `StatusCheckFailed_Instance/System`, `CPUCreditBalance` (t3). Memoria y disco **no** vienen por defecto (requieren CloudWatch Agent).
- **Alarmas** (todas notifican al tópico SNS `fitlife-alertas` → correo):
  1. `fitlife-backend-cpu-alta`: CPU promedio > 70 % durante 2 × 5 min.
  2. `fitlife-backend-status-check`: falla de chequeo de estado.
  3. `fitlife-rds-almacenamiento-bajo`: `FreeStorageSpace` < 2 GB.
  4. `fitlife-api-4xx`: > 20 respuestas 4xx/min en API Gateway (detecta abuso/throttling).
- **Dashboard** `fitlife-dashboard`: CPU EC2, red, API Gateway (Count/4xx/5xx), RDS (CPU, conexiones), estado de alarmas.
- **Logs:** RDS exporta el log de PostgreSQL a CloudWatch Logs; la Lambda escribe en `/aws/lambda/fitlife-respaldo-7h`; Gunicorn/Nginx en `journalctl` de la EC2.

**Métricas vs logs vs alarmas:** una **métrica** es una serie numérica en el tiempo (CPU = 12 % cada 5 min); un **log** es el registro textual de eventos individuales (“POST /api/planes/ 201 por recepcion”), útil para investigar *qué* pasó; una **alarma** observa una métrica contra un umbral durante N periodos y cambia de estado (OK/ALARM/INSUFFICIENT_DATA) ejecutando acciones (SNS, Auto Scaling).

---

## 10. Actividad 8 – Respaldos y recuperación (P8)

| Mecanismo | Configuración |
|---|---|
| Respaldos automáticos RDS | Retención **7 días**, ventana 07:00–07:30 UTC, + logs de transacciones cada ~5 min |
| Snapshot manual | `fitlife-manual-AAAAMMDD-HHMM` creado por el script (E31) |
| Cada 7 horas (ampliación) | EventBridge `rate(7 hours)` → Lambda `fitlife-respaldo-7h` → `create_db_snapshot` + limpieza (retiene 8) + aviso SNS |

**Snapshot vs respaldo automático**
| | Automático | Snapshot manual |
|---|---|---|
| Quién lo crea | RDS, diario en la ventana | Usuario / script / Lambda |
| Retención | 1–35 días, se borra solo | Hasta que se elimine |
| Recuperación a un punto en el tiempo (PITR) | **Sí**, a cualquier segundo dentro de la retención (snapshot + logs) | No: solo al momento exacto del snapshot |
| Al borrar la instancia | Se pierden (salvo snapshot final) | Se conservan |
| Copia a otra región/cuenta | Copiando | Sí |

**Alternativas de recuperación:** (1) *Restore to point in time* → nueva instancia en el segundo elegido; (2) *Restore snapshot* → nueva instancia desde un snapshot; (3) copiar snapshot a otra región (DR); (4) `pg_dump`/`pg_restore` lógico (tablas puntuales); (5) Multi-AZ para falla de zona (alta disponibilidad, no es respaldo). La restauración siempre crea una **instancia nueva**: luego se cambia `DB_HOST` en el backend.

**¿Por qué Lambda + EventBridge para 7 horas?** RDS no tiene un parámetro de frecuencia; los automáticos son diarios. EventBridge Scheduler (expresión `rate(7 hours)`) invoca la Lambda, que crea snapshots manuales adicionales. Es complementario: no reemplaza PITR.

---

## 11. Uso de IA – recomendaciones contrastadas

Detalle en [`../prompts_ia.md`](../prompts_ia.md). Resumen de recomendaciones evaluadas:

| # | Recomendación de la IA | Documentación oficial | Decisión |
|---|---|---|---|
| 1 | Usar Argon2id en vez de PBKDF2 | Django docs “Password management – Using Argon2”; OWASP Password Storage Cheat Sheet (Argon2id primero) | **Aplicada** |
| 2 | Cifrado en reposo de RDS al crear | AWS RDS User Guide “Encrypting Amazon RDS resources” (no se puede habilitar después) | **Aplicada** |
| 3 | Rotar refresh tokens y blacklist | SimpleJWT docs `ROTATE_REFRESH_TOKENS`, `BLACKLIST_AFTER_ROTATION` | **Aplicada** |
| 4 | Bloquear acceso directo a la EC2 (cabecera secreta del Gateway) | API Gateway docs “Transforming API requests and responses (parameter mapping)” | **Aplicada** (limitación: el secreto es estático; ideal VPC Link privado) |
| 5 | Poner AWS WAF delante de la API | AWS WAF docs: solo REST API/ALB/CloudFront, no HTTP API | **Descartada** por costo y por el tipo de API; documentada |
| 6 | Guardar tokens en `localStorage` | OWASP HTML5 Security Cheat Sheet desaconseja datos sensibles en localStorage | **Descartada**: se usa `sessionStorage` + CSP |
