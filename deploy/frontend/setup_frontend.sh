#!/bin/bash
# =============================================================================
# FitLife - EC2 FRONTEND (Ubuntu 24.04): React + Tailwind compilado y servido por Nginx
#
# Variables: REPO_URL, REPO_BRANCH, API_URL (URL de API Gateway, sin "/" final)
# Log: /var/log/fitlife-frontend.log
# =============================================================================
set -euo pipefail
exec > >(tee -a /var/log/fitlife-frontend.log) 2>&1
echo "==== Inicio instalación frontend FitLife: $(date) ===="

: "${REPO_URL:?Defina REPO_URL}" "${API_URL:?Defina API_URL}"
REPO_BRANCH="${REPO_BRANCH:-main}"
SRC="/opt/fitlife-src"
WEB="/var/www/fitlife"
export DEBIAN_FRONTEND=noninteractive
export HOME="${HOME:-/root}"

apt-get update -y
apt-get install -y nginx git nodejs npm

if [ -d "$SRC/.git" ]; then
  git -c safe.directory="$SRC" -C "$SRC" fetch origin "$REPO_BRANCH"
  git -c safe.directory="$SRC" -C "$SRC" checkout -B "$REPO_BRANCH" "origin/$REPO_BRANCH"
else
  git clone --branch "$REPO_BRANCH" "$REPO_URL" "$SRC"
fi

cd "$SRC/frontend"
npm ci --no-audit --no-fund
VITE_API_URL="$API_URL" npm run build
mkdir -p "$WEB"
rm -rf "${WEB:?}"/*
cp -r dist/* "$WEB/"

# Cabeceras de seguridad. CSP: el JS solo puede conectarse a sí mismo y a API Gateway.
cat > /etc/nginx/sites-available/fitlife-frontend <<EOF
server {
    listen 80 default_server;
    server_name _;
    server_tokens off;
    root ${WEB};
    index index.html;

    add_header Content-Security-Policy "default-src 'self'; connect-src 'self' ${API_URL} https://*.amazonaws.com; img-src 'self' data:; style-src 'self'; script-src 'self'; frame-ancestors 'none'; base-uri 'self'; form-action 'self'" always;
    add_header X-Frame-Options DENY always;
    add_header X-Content-Type-Options nosniff always;
    add_header Referrer-Policy strict-origin-when-cross-origin always;
    add_header Permissions-Policy "camera=(), microphone=(), geolocation=()" always;

    location /assets/ { expires 7d; try_files \$uri =404; }
    location / { try_files \$uri /index.html; }
}
EOF
ln -sf /etc/nginx/sites-available/fitlife-frontend /etc/nginx/sites-enabled/fitlife-frontend
rm -f /etc/nginx/sites-enabled/default
nginx -t
systemctl enable nginx
systemctl restart nginx
echo "==== Frontend FitLife publicado (API: $API_URL): $(date) ===="
