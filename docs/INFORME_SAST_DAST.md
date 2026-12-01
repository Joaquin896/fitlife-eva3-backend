# Informe SAST / DAST · FitLife EVA 4

## 1. Herramientas y alcance

| | SAST – SonarQube (SonarCloud) | DAST – OWASP ZAP Baseline |
|---|---|---|
| Qué analiza | **Código fuente** sin ejecutarlo: `gym/`, `config/`, `frontend/src/`, `deploy/` | La **aplicación en ejecución** desde afuera, como un atacante, mediante HTTP |
| Cuándo | En cada push / PR (GitHub Actions `sast-sonar.yml`) | Sobre el despliegue en AWS (Actions `dast-zap.yml`, manual) |
| Ejecución | Scanner + reglas Python/JS/Bash; además pruebas con cobertura y Bandit | Spider + reglas **pasivas** (Baseline no ataca) sobre frontend y API Gateway |
| Entorno | Repositorio | `http://IP_FRONTEND/` y `https://<api-id>.execute-api.us-east-1.amazonaws.com/api/` (infraestructura propia, autorizada) |

## 2. SAST

### 2.1 Pre-análisis local con Bandit (ejecutado)
Bandit (analizador estático de seguridad para Python) se ejecutó antes y después de los cambios:
- Antes (código EVA 3): [`evidencias/sast/bandit_antes.txt`](evidencias/sast/bandit_antes.txt) → 1 hallazgo Low.
- Después (EVA 4): [`evidencias/sast/bandit_despues.txt`](evidencias/sast/bandit_despues.txt) → 2 hallazgos Low, ambos analizados abajo.

### 2.2 Hallazgos y tratamiento

**H1 – Clave secreta de Django con valor por defecto en el código (CWE-798 / CWE-259) – CORREGIDO**
- Código EVA 3 (`config/settings.py`):
  `SECRET_KEY = os.environ.get("DJANGO_SECRET_KEY", "solo-para-desarrollo-cambiar-en-produccion")`
- Riesgo: si en producción faltaba la variable, Django arrancaba con una clave **pública** (está en GitHub). Con ella se pueden falsificar cookies de sesión firmadas, tokens de restablecimiento de contraseña y, en EVA 4, los **JWT** (que se firman con esa clave por defecto). SonarQube clasifica los secretos en código como *Security Hotspot* / vulnerabilidad (reglas de “hard-coded credentials/secrets”).
- Corrección: si `DEBUG=False` y no hay `DJANGO_SECRET_KEY`, la aplicación **no arranca** (`RuntimeError`). La clave real se genera aleatoria y se guarda en SSM Parameter Store (SecureString). El valor de desarrollo restante solo se usa con `DEBUG=True` y quedó marcado `# NOSONAR` con justificación. Bandit lo sigue reportando (B105, Low) por la cadena literal: **falso positivo aceptado** porque no se usa en producción.

**H2 – Bandit B105 en `gym/serializers.py` (“Possible hardcoded password: 'Requerido al crear un socio.'”) – FALSO POSITIVO**
- Es el **mensaje de error** de validación del campo `password`, no una contraseña. Se documenta y no se modifica.

**H3 – Validadores de archivo omitidos en el serializer (CWE-434, subida de archivos sin restricción) – CORREGIDO**
- Al agregar `comprobante = serializers.FileField(...)` explícito en `PagoSerializer`, DRF **no hereda** los validadores del modelo (`FileExtensionValidator`, tamaño máximo). La prueba `test_rechaza_extension_no_permitida` falló: un `.exe` era aceptado (201).
- Corrección: validadores explícitos en el serializer. Ahora responde 400. Lección: un análisis estático no siempre detecta este tipo de error de lógica; las pruebas automáticas lo complementan.

**Resultados SonarCloud (completar tras ejecutar el workflow)**
| Métrica | Valor |
|---|---|
| Quality Gate | _Passed / Failed_ |
| Bugs | _n_ |
| Vulnerabilities | _n_ |
| Security Hotspots | _n (revisados: n)_ |
| Code Smells | _n_ |
| Coverage | _n %_ |
| Duplications | _n %_ |

Hallazgo SonarCloud seleccionado (E38): _regla, archivo:línea, severidad, explicación, corrección o justificación (Safe / Fixed / Acknowledged)._

## 3. DAST – OWASP ZAP Baseline

Ejecución: GitHub Actions → *DAST - OWASP ZAP Baseline* (E39). Reportes: artefactos `zap-frontend` y `zap-api` (`report_html.html`, `report_json.json`).

**Resultados (completar con el reporte real)**
| Objetivo | High | Medium | Low | Informational |
|---|---|---|---|---|
| Frontend | | | | |
| API Gateway | | | | |

Alerta analizada (E40): _nombre, ID de regla, URL, riesgo, evidencia, causa y tratamiento._

Guía para analizar las alertas más probables en esta arquitectura:
| Alerta ZAP | Causa probable | Tratamiento |
|---|---|---|
| *Strict-Transport-Security Header Not Set* | El frontend se sirve por HTTP (sin dominio ni certificado en Academy) | Riesgo aceptado en laboratorio; en producción: dominio + ACM + CloudFront/ALB con HTTPS y HSTS |
| *Content Security Policy (CSP) Header Not Set* en la API | Respuestas JSON de la API sin CSP | Bajo impacto (no es HTML); se puede agregar CSP `default-src 'none'` en Nginx del backend |
| *Cross-Domain Misconfiguration* | CORS en la API | Verificar que `Access-Control-Allow-Origin` sea solo el frontend (no `*`) |
| *Cookie without Secure Flag* | Cookies de sesión/CSRF de Django por HTTP | La API usa JWT en cabecera, no cookies; activar `DJANGO_SECURE_COOKIES=True` con HTTPS |
| *Server Leaks Version* | Cabecera `Server` | Mitigado con `server_tokens off` en Nginx |
| Muchas respuestas 429 | Throttling de API Gateway | Esperado: evidencia el control (subir temporalmente el límite para un escaneo completo) |

Controles ya presentes que ZAP debería confirmar: CSP estricta, `X-Frame-Options: DENY`, `X-Content-Type-Options: nosniff`, `Referrer-Policy`, `Permissions-Policy` en el frontend; `nosniff` y `X-Frame-Options` en el backend; 401/403 en recursos protegidos.

## 4. Comparación SAST vs DAST

| | SAST | DAST |
|---|---|---|
| Visión | Caja blanca (ve el código) | Caja negra (ve solo HTTP) |
| Momento | Temprano, en desarrollo/CI, sin desplegar | Tarde, con la app desplegada |
| Detecta | Secretos en código, inyección SQL/comandos por flujo de datos, criptografía débil, uso inseguro de APIs, bugs, code smells, duplicación, cobertura | Cabeceras de seguridad faltantes, cookies inseguras, CORS, exposición de información, errores de configuración del servidor/TLS, XSS/SQLi reflejados (escaneo activo) |
| Ubica el problema | Archivo y línea exactos | URL y parámetro; no la línea |
| Falsos positivos | Más frecuentes (H2) | Menos, pero depende del alcance del spider |
| Limitaciones | No ve configuración de infraestructura, ni el runtime, ni dependencias externas en ejecución; no entiende lógica de negocio (H3) | Solo prueba lo que alcanza a recorrer; no ve código ni rutas no enlazadas; Baseline es pasivo (no explota); el rate limit y la autenticación reducen la cobertura |
| En FitLife | SonarCloud + Bandit en cada push | ZAP Baseline sobre frontend y API Gateway |

**Conclusión:** son complementarios. SAST encontró y evitó un secreto inseguro antes de desplegar; DAST verifica que la configuración real (Nginx, API Gateway, CORS, cabeceras) sea segura en el entorno desplegado. Las pruebas automáticas cubren errores de lógica que ninguno de los dos detecta bien.
