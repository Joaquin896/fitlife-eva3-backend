"""
Configuración de Django para FitLife.

Los valores sensibles (SECRET_KEY, credenciales de PostgreSQL, hosts permitidos)
se leen desde variables de entorno o desde un archivo .env en la raíz del proyecto.
Ver .env.example.
"""
import os
from datetime import timedelta
from pathlib import Path

BASE_DIR = Path(__file__).resolve().parent.parent


def _cargar_env(ruta: Path) -> None:
    """Carga un archivo .env simple (CLAVE=valor) sin dependencias externas."""
    if not ruta.exists():
        return
    for linea in ruta.read_text(encoding="utf-8").splitlines():
        linea = linea.strip()
        if not linea or linea.startswith("#") or "=" not in linea:
            continue
        clave, valor = linea.split("=", 1)
        os.environ.setdefault(clave.strip(), valor.strip().strip('"').strip("'"))


_cargar_env(BASE_DIR / ".env")


def env_bool(nombre: str, defecto: bool = False) -> bool:
    return os.environ.get(nombre, str(defecto)).lower() in ("1", "true", "yes", "si", "on")


def env_list(nombre: str, defecto: str = "") -> list[str]:
    return [v.strip() for v in os.environ.get(nombre, defecto).split(",") if v.strip()]


DEBUG = env_bool("DJANGO_DEBUG", False)
SECRET_KEY = os.environ.get("DJANGO_SECRET_KEY", "")
if not SECRET_KEY:
    if not DEBUG:
        raise RuntimeError("Defina DJANGO_SECRET_KEY (ver .env.example).")
    SECRET_KEY = "solo-para-desarrollo-local-no-usar-en-produccion"  # NOSONAR: solo con DEBUG=True
ALLOWED_HOSTS = env_list("DJANGO_ALLOWED_HOSTS", "localhost,127.0.0.1")
CSRF_TRUSTED_ORIGINS = env_list("DJANGO_CSRF_TRUSTED_ORIGINS", "")

INSTALLED_APPS = [
    "django.contrib.admin",
    "django.contrib.auth",
    "django.contrib.contenttypes",
    "django.contrib.sessions",
    "django.contrib.messages",
    "django.contrib.staticfiles",
    "django.contrib.humanize",
    "corsheaders",
    "rest_framework",
    "rest_framework_simplejwt",
    "rest_framework_simplejwt.token_blacklist",
    "storages",
    "gym",
]

MIDDLEWARE = [
    "django.middleware.security.SecurityMiddleware",
    "corsheaders.middleware.CorsMiddleware",
    "django.contrib.sessions.middleware.SessionMiddleware",
    "django.middleware.common.CommonMiddleware",
    "django.middleware.csrf.CsrfViewMiddleware",
    "django.contrib.auth.middleware.AuthenticationMiddleware",
    "gym.middleware.SoloViaApiGatewayMiddleware",
    "django.contrib.messages.middleware.MessageMiddleware",
    "django.middleware.clickjacking.XFrameOptionsMiddleware",
]

ROOT_URLCONF = "config.urls"

TEMPLATES = [
    {
        "BACKEND": "django.template.backends.django.DjangoTemplates",
        "DIRS": [BASE_DIR / "templates"],
        "APP_DIRS": True,
        "OPTIONS": {
            "context_processors": [
                "django.template.context_processors.request",
                "django.contrib.auth.context_processors.auth",
                "django.contrib.messages.context_processors.messages",
                "gym.context_processors.roles",
            ],
        },
    },
]

WSGI_APPLICATION = "config.wsgi.application"

# --- Base de datos: PostgreSQL (Amazon RDS en producción) -------------------
def _password_bd() -> str:
    """
    La contraseña de la BD NO se guarda en el repositorio. Orden de búsqueda:
      1. AWS SSM Parameter Store (SecureString cifrado con KMS) si DB_PASSWORD_SSM_PARAM
         está definido. La EC2 accede con su rol IAM (LabInstanceProfile), sin llaves.
      2. Variable de entorno DB_PASSWORD (archivo .env con permisos 600).
    """
    parametro = os.environ.get("DB_PASSWORD_SSM_PARAM")
    if parametro:
        import boto3
        ssm = boto3.client("ssm", region_name=os.environ.get("AWS_REGION", "us-east-1"))
        return ssm.get_parameter(Name=parametro, WithDecryption=True)["Parameter"]["Value"]
    return os.environ.get("DB_PASSWORD", "")


_opciones_bd = {}
if os.environ.get("DB_SSLMODE"):
    # En RDS: "verify-full" + certificado raíz de AWS => tráfico cifrado con TLS y
    # verificación del servidor (evita ataques man-in-the-middle).
    _opciones_bd["sslmode"] = os.environ["DB_SSLMODE"]
    if os.environ.get("DB_SSLROOTCERT"):
        _opciones_bd["sslrootcert"] = os.environ["DB_SSLROOTCERT"]

DATABASES = {
    "default": {
        "ENGINE": "django.db.backends.postgresql",
        "NAME": os.environ.get("DB_NAME", "fitlife"),
        "USER": os.environ.get("DB_USER", "fitlife"),
        "PASSWORD": _password_bd(),
        "HOST": os.environ.get("DB_HOST", "localhost"),
        "PORT": os.environ.get("DB_PORT", "5432"),
        "CONN_MAX_AGE": 60,
        "OPTIONS": _opciones_bd,
    }
}

# --- Hash de contraseñas -------------------------------------------------------
# Argon2id (ganador de la Password Hashing Competition) como algoritmo principal.
# Los demás quedan para verificar hashes antiguos: al iniciar sesión Django
# re-hashea automáticamente la contraseña con el primero de la lista.
PASSWORD_HASHERS = [
    "django.contrib.auth.hashers.Argon2PasswordHasher",
    "django.contrib.auth.hashers.PBKDF2PasswordHasher",
    "django.contrib.auth.hashers.PBKDF2SHA1PasswordHasher",
    "django.contrib.auth.hashers.ScryptPasswordHasher",
]

AUTH_PASSWORD_VALIDATORS = [
    {"NAME": "django.contrib.auth.password_validation.UserAttributeSimilarityValidator"},
    {"NAME": "django.contrib.auth.password_validation.MinimumLengthValidator", "OPTIONS": {"min_length": 8}},
    {"NAME": "django.contrib.auth.password_validation.CommonPasswordValidator"},
    {"NAME": "django.contrib.auth.password_validation.NumericPasswordValidator"},
]

LANGUAGE_CODE = "es-cl"
TIME_ZONE = "America/Santiago"
USE_I18N = True
USE_TZ = True

STATICFILES_DIRS = [BASE_DIR / "static"]
STATIC_ROOT = BASE_DIR / "staticfiles"
MEDIA_ROOT = BASE_DIR / "media"

# --- Amazon S3 (django-storages) ----------------------------------------------
# USE_S3=True en la EC2: los estáticos (CSS, JS, imágenes, fuentes) van al prefijo
# público de solo lectura "static/" y los archivos subidos (comprobantes PDF) al
# prefijo PRIVADO "media/", accesible solo mediante URLs prefirmadas temporales.
# Las credenciales vienen del rol IAM de la instancia (no hay llaves en el código).
USE_S3 = env_bool("USE_S3", False)
if USE_S3:
    AWS_STORAGE_BUCKET_NAME = os.environ["AWS_STORAGE_BUCKET_NAME"]
    AWS_S3_REGION_NAME = os.environ.get("AWS_REGION", "us-east-1")
    AWS_S3_SIGNATURE_VERSION = "s3v4"
    AWS_S3_FILE_OVERWRITE = False
    AWS_DEFAULT_ACL = None  # el acceso lo controla la política del bucket, no ACLs
    _s3_comun = {
        "bucket_name": AWS_STORAGE_BUCKET_NAME,
        "region_name": AWS_S3_REGION_NAME,
        "object_parameters": {"ServerSideEncryption": "AES256"},  # SSE-S3
    }
    STORAGES = {
        "default": {
            "BACKEND": "storages.backends.s3.S3Storage",
            "OPTIONS": {**_s3_comun, "location": "media", "querystring_auth": True,
                        "querystring_expire": 300},  # URL prefirmada válida 5 minutos
        },
        "staticfiles": {
            "BACKEND": "storages.backends.s3.S3Storage",
            "OPTIONS": {**_s3_comun, "location": "static", "querystring_auth": False,
                        "object_parameters": {**_s3_comun["object_parameters"],
                                              "CacheControl": "max-age=86400"}},
        },
    }
    STATIC_URL = f"https://{AWS_STORAGE_BUCKET_NAME}.s3.{AWS_S3_REGION_NAME}.amazonaws.com/static/"
    MEDIA_URL = f"https://{AWS_STORAGE_BUCKET_NAME}.s3.{AWS_S3_REGION_NAME}.amazonaws.com/media/"
else:
    STATIC_URL = "/static/"
    MEDIA_URL = "/media/"

DEFAULT_AUTO_FIELD = "django.db.models.BigAutoField"

# --- Autenticación y sesiones ------------------------------------------------
LOGIN_URL = "login"
LOGIN_REDIRECT_URL = "inicio"
LOGOUT_REDIRECT_URL = "login"
SESSION_COOKIE_AGE = 60 * 60 * 8          # 8 horas (un turno de recepción)
SESSION_EXPIRE_AT_BROWSER_CLOSE = True
SESSION_COOKIE_HTTPONLY = True
SESSION_COOKIE_SECURE = env_bool("DJANGO_SECURE_COOKIES", False)  # True si se usa HTTPS
CSRF_COOKIE_SECURE = SESSION_COOKIE_SECURE
SESSION_COOKIE_SAMESITE = "Lax"
CSRF_COOKIE_HTTPONLY = False  # el JS de las plantillas lee el token CSRF
X_FRAME_OPTIONS = "DENY"
SECURE_CONTENT_TYPE_NOSNIFF = True
SECURE_REFERRER_POLICY = "same-origin"
# Detrás de API Gateway / Nginx: confiar en X-Forwarded-Proto para saber si fue HTTPS.
SECURE_PROXY_SSL_HEADER = ("HTTP_X_FORWARDED_PROTO", "https")
SECURE_HSTS_SECONDS = int(os.environ.get("DJANGO_HSTS_SECONDS", "0"))

# --- CORS: solo el frontend autorizado puede llamar a la API desde el navegador ---
CORS_ALLOWED_ORIGINS = env_list("CORS_ALLOWED_ORIGINS", "http://localhost:5173")
CORS_URLS_REGEX = r"^/api/.*$"

# --- Acceso solo vía API Gateway ---------------------------------------------------
# API Gateway agrega la cabecera X-Origin-Verify con este secreto a cada solicitud.
# Si está definido, /api/ rechaza (403) las llamadas que llegan directo a la EC2,
# obligando a pasar por el rate limit del Gateway. Excepciones: /api/salud/
# (health-check) y el personal con sesión de Django iniciada en el propio backend
# (plantillas internas de recepción y API navegable).
API_GATEWAY_SECRET = os.environ.get("API_GATEWAY_SECRET", "")

# --- Django REST Framework --------------------------------------------------
REST_FRAMEWORK = {
    "DEFAULT_AUTHENTICATION_CLASSES": [
        # JWT para el frontend separado (cabecera Authorization: Bearer <token>)
        "rest_framework_simplejwt.authentication.JWTAuthentication",
        # Sesión para la API navegable y las plantillas internas de recepción
        "rest_framework.authentication.SessionAuthentication",
    ],
    "DEFAULT_PERMISSION_CLASSES": [
        "rest_framework.permissions.IsAuthenticated",
    ],
    "DEFAULT_PAGINATION_CLASS": "rest_framework.pagination.PageNumberPagination",
    "PAGE_SIZE": 20,
    "DATETIME_FORMAT": "%Y-%m-%d %H:%M",
    # Throttling en la aplicación (defensa en profundidad; el límite principal está
    # en API Gateway). El de login frena ataques de fuerza bruta de contraseñas.
    "DEFAULT_THROTTLE_CLASSES": [
        "rest_framework.throttling.AnonRateThrottle",
        "rest_framework.throttling.UserRateThrottle",
    ],
    "DEFAULT_THROTTLE_RATES": {
        "anon": os.environ.get("THROTTLE_ANON", "60/min"),
        "user": os.environ.get("THROTTLE_USER", "600/min"),
        "login": os.environ.get("THROTTLE_LOGIN", "10/min"),
    },
}

SIMPLE_JWT = {
    "ACCESS_TOKEN_LIFETIME": timedelta(minutes=30),
    "REFRESH_TOKEN_LIFETIME": timedelta(hours=8),
    "ROTATE_REFRESH_TOKENS": True,
    "BLACKLIST_AFTER_ROTATION": True,  # un refresh usado no puede reutilizarse
    "UPDATE_LAST_LOGIN": True,
    "ALGORITHM": "HS256",
    "SIGNING_KEY": os.environ.get("JWT_SIGNING_KEY", SECRET_KEY),
    "AUTH_HEADER_TYPES": ("Bearer",),
}

# --- Reglas de negocio --------------------------------------------------------
FITLIFE_CAPACIDAD_DEFECTO = int(os.environ.get("FITLIFE_CAPACIDAD", "30"))

LOGGING = {
    "version": 1,
    "disable_existing_loggers": False,
    "handlers": {"console": {"class": "logging.StreamHandler"}},
    "root": {"handlers": ["console"], "level": "INFO"},
}
