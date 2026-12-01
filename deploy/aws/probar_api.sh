#!/bin/bash
# Evidencias de la API vía API Gateway: JWT, JSON, CRUD y códigos HTTP.
#   bash deploy/aws/probar_api.sh [usuario] [clave]
# (usuario por defecto: recepcion / FitLife2026!). Espera 1 s entre llamadas para no
# activar el throttling de API Gateway.
set -euo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=/dev/null
[ -f "$DIR/estado.env" ] && source "$DIR/estado.env"
API="${API_URL:-http://localhost:8000}/api"
U="${1:-recepcion}"; C="${2:-FitLife2026!}"
paso() { printf '\n\033[1;36m### %s\033[0m\n' "$*"; sleep 1; }
json() { python3 -m json.tool 2>/dev/null || cat; }

paso "1. Sin token -> 401"
curl -s -w "\nHTTP %{http_code}\n" "$API/planes/"

paso "2. Login JWT (POST /api/token/)"
TOK=$(curl -s -X POST "$API/token/" -H 'Content-Type: application/json' -d "{\"username\":\"$U\",\"password\":\"$C\"}")
echo "$TOK" | python3 -c 'import json,sys; d=json.load(sys.stdin); print("access:", d["access"][:40]+"…"); print("refresh:", d["refresh"][:40]+"…")'
ACCESS=$(echo "$TOK" | python3 -c 'import json,sys; print(json.load(sys.stdin)["access"])')
AUTH="Authorization: Bearer $ACCESS"

paso "3. GET /api/planes/ con Bearer token -> 200"
curl -s -H "$AUTH" "$API/planes/" | json | head -25

paso "4. POST /api/planes/ datos inválidos -> 400 (validación)"
curl -s -w "\nHTTP %{http_code}\n" -X POST -H "$AUTH" -H 'Content-Type: application/json' "$API/planes/" -d '{"nombre":"","precio":-5}'

paso "5. POST /api/planes/ -> 201"
NUEVO=$(curl -s -X POST -H "$AUTH" -H 'Content-Type: application/json' "$API/planes/" \
  -d '{"nombre":"Plan prueba curl","precio":9990,"duracion_dias":7}')
echo "$NUEVO" | json
ID=$(echo "$NUEVO" | python3 -c 'import json,sys; print(json.load(sys.stdin)["id"])')

paso "6. PUT /api/planes/$ID/ -> 200"
curl -s -X PUT -H "$AUTH" -H 'Content-Type: application/json' "$API/planes/$ID/" \
  -d '{"nombre":"Plan prueba curl (editado)","precio":12990,"duracion_dias":7,"activo":true}' | json

paso "7. PATCH /api/planes/$ID/ -> 200"
curl -s -X PATCH -H "$AUTH" -H 'Content-Type: application/json' "$API/planes/$ID/" -d '{"activo":false}' | json

paso "8. DELETE /api/planes/$ID/ -> 204"
curl -s -o /dev/null -w "HTTP %{http_code}\n" -X DELETE -H "$AUTH" "$API/planes/$ID/"

paso "9. Token alterado -> 401"
curl -s -w "\nHTTP %{http_code}\n" -H "Authorization: Bearer ${ACCESS%???}xyz" "$API/me/"

paso "10. Socio intentando ver pagos -> 403 (autorización por rol)"
TS=$(curl -s -X POST "$API/token/" -H 'Content-Type: application/json' -d "{\"username\":\"ana\",\"password\":\"$C\"}" \
  | python3 -c 'import json,sys; print(json.load(sys.stdin)["access"])')
curl -s -w "\nHTTP %{http_code}\n" -H "Authorization: Bearer $TS" "$API/pagos/"
