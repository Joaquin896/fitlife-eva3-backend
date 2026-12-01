# Preparación evaluación oral (O1–O4)

Cada respuesta: **concepto** (5 pts) + **cómo se aplica en FitLife** (5 pts). Responder en ~1 minuto.

## Bloque A – Desarrollo seguro, SAST y DAST (O1)

**¿Qué diferencia hay entre SAST y DAST?**
SAST analiza el código fuente sin ejecutarlo (caja blanca) y señala archivo y línea; DAST ataca/observa la aplicación en ejecución por HTTP (caja negra). *FitLife:* SonarCloud + Bandit en cada push vía GitHub Actions; ZAP Baseline contra el frontend y API Gateway en AWS.

**¿Qué hallazgo encontraste y cómo lo trataste?**
`SECRET_KEY` con valor por defecto en el código: en producción sin variable se usaba una clave pública que permitía falsificar sesiones y JWT. Ahora la app no arranca sin la variable y la clave real está en SSM. Otro: un falso positivo de Bandit (mensaje de error con la palabra password) justificado.

**¿Por qué ZAP Baseline y no un escaneo activo?**
Baseline es pasivo: recorre y observa respuestas sin enviar ataques, seguro para ejecutar en un entorno real. El activo inyecta payloads (SQLi, XSS) y puede dañar datos; solo en un entorno autorizado y de pruebas.

**Limitaciones:** SAST no ve la configuración de infraestructura ni el runtime y tiene falsos positivos; DAST solo cubre lo que alcanza y no dice la línea. Ninguno detecta bien errores de lógica de negocio → pruebas automáticas (33 tests).

**¿Qué es un Security Hotspot en SonarQube?** Código sensible que requiere revisión humana (puede ser seguro según el contexto); se marca *Safe* o *Fixed*. Una *Vulnerability* es un problema confirmado.

**Uso de IA:** sugirió Argon2, rotación de JWT, cabecera secreta en el Gateway; se contrastó con documentación oficial (Django, SimpleJWT, AWS) y se descartó WAF (no se asocia a HTTP API) y localStorage (OWASP).

## Bloque B – Criptografía y contraseñas (O2)

**¿Qué es una función hash? Propiedades.** Salida de tamaño fijo, determinista, unidireccional, resistente a colisiones y segunda preimagen, efecto avalancha.

**Hash vs cifrado vs codificación.** Hash: no reversible (contraseñas). Cifrado: reversible con clave (TLS a RDS, SSE-S3, KMS). Codificación: reversible sin clave, no es seguridad (Base64 del JWT, por eso no pongo datos sensibles en el payload).

**¿Por qué no MD5?** Colisiones prácticas desde 2004 y es extremadamente rápido: miles de millones de intentos por segundo en GPU; sin salt ni costo. No está en mis `PASSWORD_HASHERS`.

**SHA-1 vs SHA-2 vs SHA-3.** SHA-1 160 bits, roto (SHAttered 2017). SHA-2 (256/512) seguro, Merkle–Damgård, lo uso en HS256 del JWT y PBKDF2. SHA-3 (Keccak) construcción esponja, alternativa si SHA-2 cayera. Ninguno sirve solo para contraseñas porque son rápidos.

**¿Qué es el salt?** Valor aleatorio único por contraseña (CSPRNG `secrets`), se guarda con el hash; evita rainbow tables y que dos usuarios con la misma clave tengan el mismo hash. *Demo:* test `test_salt_distinto_misma_clave` y `manage.py demo_hash`.

**¿Cómo guarda Django las contraseñas?** `algoritmo$parámetros$salt$hash` en `auth_user.password`. Uso **Argon2id** (m=100 MiB, t=2, p=8) como principal y PBKDF2-SHA256 (1 000 000 iteraciones) para hashes antiguos, que se actualizan solos al iniciar sesión. PBKDF2/Argon2 son **lentos a propósito** (key stretching); Argon2 además consume memoria, encareciendo ataques con GPU.

**¿Cómo verifica Django sin descifrar?** Toma el salt y parámetros guardados, hashea la clave ingresada y compara en tiempo constante (`check_password`).

## Bloque C – API Gateway y protección de servicios (O3)

**¿HTTP API o REST API? ¿Por qué?** HTTP API: más barata, menor latencia, throttling por stage/ruta, CORS y JWT authorizer nativos; suficiente para proxy a Django. REST API agrega API keys/usage plans por cliente, WAF, caché, validación de requests.

**¿Cómo configuraste el rate limit?** Stage `$default`: rate 2 req/s, burst 5 (token bucket: el burst es el tamaño del balde, el rate la recarga). Prueba: 30 solicitudes simultáneas → ~5 con 200 y el resto 429 *Too Many Requests* generado por el Gateway, sin tocar la EC2. Es un objetivo de throttling, no un corte exacto.

**¿Cómo evitas que se salten el Gateway?** El Gateway agrega `X-Origin-Verify` con un secreto (parameter mapping); el middleware de Django responde 403 si falta → acceso directo a la IP de la EC2 = 403. Mejora: VPC Link + ALB privado.

**Autenticación vs autorización vs rate limiting vs DDoS.** Quién eres (JWT, 401) / qué puedes hacer (roles, 403) / cuántas solicitudes (429) / ataque volumétrico distribuido que satura red e infraestructura (Shield). El throttling protege al backend pero no a la red.

**Shield y WAF.** Shield Standard: gratis y automático, DDoS capa 3/4 en API Gateway/CloudFront. Shield Advanced: pago, capa 7, equipo SRT. WAF: reglas capa 7 (SQLi, XSS, IP, rate por IP, reglas administradas); se asocia a REST API, ALB, CloudFront (no a HTTP API).

**¿Cómo funciona JWT?** `header.payload.firma` en Base64url; firma HMAC-SHA256 con clave secreta; el servidor valida firma y `exp` sin consultar la BD. Access 30 min, refresh 8 h rotado y con blacklist; logout revoca el refresh.

**CORS.** El navegador bloquea llamadas a otro origen salvo que el servidor lo permita; el Gateway solo permite `http://IP_FRONTEND`. CORS no es autenticación: no protege de curl.

## Bloque D – AWS, cifrado, monitoreo y respaldos (O4)

**Cifrado en reposo de RDS.** Activado al crear (`--storage-encrypted`, KMS `aws/rds`, AES-256): cifra datos, logs, backups y snapshots. No se puede activar después: snapshot → copia cifrada → restaurar nueva instancia.

**TLS hacia RDS.** `sslmode=verify-full` con el bundle de CA de RDS: cifra y verifica que el servidor sea el endpoint real (evita MITM). Comprobado con `pg_stat_ssl`.

**Security Group de RDS.** Entrada 5432 solo desde el SG del backend (referencia a SG), RDS no público. Los SG son stateful y solo de permiso.

**Credenciales.** SSM Parameter Store SecureString (KMS), leídas con el rol IAM de la EC2 (credenciales temporales vía IMDSv2). Nada en GitHub; `.env` con permisos 600.

**S3: cifrado vs control de acceso vs versionado.** SSE-S3 protege los datos en reposo; política de bucket + Block Public Access + URLs prefirmadas deciden quién accede; versionado permite recuperar versiones borradas/sobrescritas. `static/` lectura pública acotada; `media/` privado con URL prefirmada de 5 min.

**URL prefirmada.** URL con firma SigV4 generada con las credenciales del backend, válida X segundos, que da acceso temporal a un objeto privado sin hacerlo público.

**CloudWatch: métricas, logs, alarmas.** Métrica = número en el tiempo (CPUUtilization); log = evento textual (log de PostgreSQL, Lambda); alarma = regla sobre una métrica (CPU > 70 % por 10 min) que notifica por SNS. Memoria/disco requieren CloudWatch Agent.

**Snapshot vs respaldo automático.** Automático: diario + logs de transacciones, retención 7 días, permite restaurar a cualquier segundo (PITR), se borra con la retención. Snapshot manual: punto fijo, persiste hasta borrarlo.

**¿Cómo respaldas cada 7 horas?** RDS no tiene esa frecuencia nativa. EventBridge Scheduler `rate(7 hours)` invoca la Lambda `fitlife-respaldo-7h` que crea un snapshot, borra los antiguos (retiene 8) y avisa por SNS. Complementa, no reemplaza, PITR.

**Recuperación.** Restore to point in time, restore desde snapshot, copia de snapshot a otra región, pg_dump. Siempre crea una instancia nueva → actualizar `DB_HOST`.
