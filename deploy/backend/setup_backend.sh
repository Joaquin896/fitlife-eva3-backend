#!/bin/bash
# =============================================================================
# FitLife - EC2 BACKEND (Ubuntu 24.04): Django REST Framework + Gunicorn + Nginx
#
# La base de datos NO está en esta máquina: se usa Amazon RDS PostgreSQL (TLS).
# Los estáticos se suben a Amazon S3 y los secretos se leen de SSM Parameter Store
# usando el rol IAM de la instancia (LabInstanceProfile): no hay llaves en disco.
#
# Variables (las entrega el "User data" generado por deploy/aws/desplegar.sh):
#   REPO_URL, REPO_BRANCH, AWS_REGION, DB_HOST, DB_NAME, DB_USER, S3_BUCKET,
#   SSM_PREFIX (ej. /fitlife), CORS_ORIGINS, ALLOWED_HOSTS
#   (opcionales si no se usa SSM: DB_PASSWORD, DJANGO_SECRET_KEY, API_GATEWAY_SECRET,
#    ADMIN_PASSWORD, DEMO_PASSWORD)
#
# Idempotente: se puede volver a ejecutar para actualizar el código.
# Log: /var/log/fitlife-backend.log
# =============================================================================
set -euo pipefail
exec > >(tee -a /var/log/fitlife-backend.log) 2>&1
echo "==== Inicio instalación backend FitLife: $(date) ===="

: "${REPO_URL:?Defina REPO_URL}" "${DB_HOST:?Defina DB_HOST}" "${S3_BUCKET:?Defina S3_BUCKET}"
REPO_BRANCH="${REPO_BRANCH:-main}"
AWS_REGION="${AWS_REGION:-us-east-1}"
DB_NAME="${DB_NAME:-fitlife}"
DB_USER="${DB_USER:-fitlife_admin}"
SSM_PREFIX="${SSM_PREFIX:-}"
APP_DIR="/opt/fitlife"
export DEBIAN_FRONTEND=noninteractive
export HOME="${HOME:-/root}"

# --- 1. Paquetes ---------------------------------------------------------------
apt-get update -y
apt-get install -y python3-venv python3-pip nginx git curl postgresql-client
timedatectl set-timezone America/Santiago || true
id fitlife &>/dev/null || useradd --system --shell /usr/sbin/nologin --home-dir "$APP_DIR" fitlife

# --- 2. Código -----------------------------------------------------------------
if [ -d "$APP_DIR/.git" ]; then
  git -c safe.directory="$APP_DIR" -C "$APP_DIR" fetch origin "$REPO_BRANCH"
  git -c safe.directory="$APP_DIR" -C "$APP_DIR" checkout -B "$REPO_BRANCH" "origin/$REPO_BRANCH"
else
  git clone --branch "$REPO_BRANCH" "$REPO_URL" "$APP_DIR"
fi

python3 -m venv "$APP_DIR/venv"
"$APP_DIR/venv/bin/pip" install --upgrade pip
"$APP_DIR/venv/bin/pip" install -r "$APP_DIR/requirements.txt"
PY="$APP_DIR/venv/bin/python"

# --- 3. Secretos desde SSM Parameter Store (SecureString, cifrado con KMS) ----------
leer_ssm() {  # $1 = nombre corto del parámetro
  "$PY" - "$SSM_PREFIX/$1" "$AWS_REGION" <<'PYEOF'
import sys, boto3
print(boto3.client("ssm", region_name=sys.argv[2]).get_parameter(Name=sys.argv[1], WithDecryption=True)["Parameter"]["Value"])
PYEOF
}
if [ -n "$SSM_PREFIX" ]; then
  DJANGO_SECRET_KEY="$(leer_ssm django_secret_key)"
  API_GATEWAY_SECRET="$(leer_ssm api_gateway_secret)"
  ADMIN_PASSWORD="$(leer_ssm admin_password)"
  DB_PASSWORD_LINE="DB_PASSWORD_SSM_PARAM=$SSM_PREFIX/db_password"   # Django la lee en tiempo de ejecución
else
  DB_PASSWORD_LINE="DB_PASSWORD=${DB_PASSWORD:?Defina DB_PASSWORD}"
fi
: "${DJANGO_SECRET_KEY:?}" "${ADMIN_PASSWORD:?}"
DEMO_PASSWORD="${DEMO_PASSWORD:-FitLife2026!}"

# --- 4. Certificado raíz de RDS (TLS verify-full) ---------------------------------
curl -fsSL https://truststore.pki.rds.amazonaws.com/global/global-bundle.pem -o "$APP_DIR/rds-ca.pem"

# --- 5. .env (permisos 600, fuera del repositorio por .gitignore) -------------------
cat > "$APP_DIR/.env" <<EOF
DJANGO_SECRET_KEY=${DJANGO_SECRET_KEY}
DJANGO_DEBUG=False
DJANGO_ALLOWED_HOSTS=${ALLOWED_HOSTS:-*}
CORS_ALLOWED_ORIGINS=${CORS_ORIGINS:-}
API_GATEWAY_SECRET=${API_GATEWAY_SECRET:-}
AWS_REGION=${AWS_REGION}
DB_NAME=${DB_NAME}
DB_USER=${DB_USER}
${DB_PASSWORD_LINE}
DB_HOST=${DB_HOST}
DB_PORT=5432
DB_SSLMODE=verify-full
DB_SSLROOTCERT=${APP_DIR}/rds-ca.pem
USE_S3=True
AWS_STORAGE_BUCKET_NAME=${S3_BUCKET}
FITLIFE_CAPACIDAD=30
EOF
chmod 600 "$APP_DIR/.env"
chown -R fitlife:www-data "$APP_DIR"

# --- 6. Migraciones en RDS, estáticos a S3 y datos demo -----------------------------
cd "$APP_DIR"
run() { sudo -u fitlife -H "$PY" manage.py "$@"; }
for i in $(seq 1 30); do  # RDS puede tardar en aceptar conexiones
  run migrate --noinput && break
  echo "Esperando RDS ($i)..."; sleep 20
done
run collectstatic --noinput
run seed_demo --password "$DEMO_PASSWORD"
sudo -u fitlife -H env DJANGO_SUPERUSER_PASSWORD="$ADMIN_PASSWORD" "$PY" manage.py createsuperuser \
  --noinput --username admin --email admin@fitlife.cl || echo "Superusuario ya existe"

# --- 7. Gunicorn (systemd) --------------------------------------------------------
cat > /etc/systemd/system/fitlife.service <<EOF
[Unit]
Description=FitLife Django REST Framework (gunicorn)
After=network-online.target
Wants=network-online.target

[Service]
User=fitlife
Group=www-data
WorkingDirectory=${APP_DIR}
ExecStart=${APP_DIR}/venv/bin/gunicorn config.wsgi:application --bind 127.0.0.1:8000 --workers 3 --timeout 60 --access-logfile -
Restart=always
RestartSec=3
NoNewPrivileges=true
PrivateTmp=true

[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
systemctl enable fitlife
systemctl restart fitlife

# --- 8. Nginx (proxy inverso; oculta versión) ----------------------------------------
cat > /etc/nginx/sites-available/fitlife <<'EOF'
server {
    listen 80 default_server;
    server_name _;
    server_tokens off;
    client_max_body_size 6M;

    add_header X-Content-Type-Options nosniff always;
    add_header Referrer-Policy same-origin always;

    location / {
        proxy_pass http://127.0.0.1:8000;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $http_x_forwarded_proto;
        proxy_read_timeout 60s;
    }
}
EOF
ln -sf /etc/nginx/sites-available/fitlife /etc/nginx/sites-enabled/fitlife
rm -f /etc/nginx/sites-enabled/default
nginx -t
systemctl enable nginx
systemctl restart nginx

# --- 9. Cron de mantenimiento ------------------------------------------------------
cat > /etc/cron.d/fitlife <<EOF
5 0 * * * fitlife cd ${APP_DIR} && ${PY} manage.py actualizar_membresias && ${PY} manage.py generar_sesiones --dias 7
@reboot fitlife sleep 60 && cd ${APP_DIR} && ${PY} manage.py actualizar_membresias && ${PY} manage.py generar_sesiones --dias 7
EOF
chmod 644 /etc/cron.d/fitlife

sleep 3
curl -fsS http://127.0.0.1/api/salud/ && echo
echo "==== Backend FitLife instalado: $(date) ===="
