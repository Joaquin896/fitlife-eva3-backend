#!/bin/bash
# Envía una ráfaga de solicitudes a API Gateway y muestra cuántas reciben 200 y cuántas 429.
#   bash deploy/aws/probar_rate_limit.sh [cantidad] [ruta]
# Con rate=2 req/s y burst=5 se espera que solo ~5-7 de 30 pasen y el resto reciba 429.
set -uo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=/dev/null
[ -f "$DIR/estado.env" ] && source "$DIR/estado.env"
N="${1:-30}"; RUTA="${2:-/api/salud/}"
URL="${API_URL:?Ejecute antes deploy/aws/desplegar.sh (falta API_URL)}${RUTA}"
echo "Ráfaga de $N solicitudes simultáneas a $URL  ($(date '+%H:%M:%S'))"
TMP=$(mktemp)
for i in $(seq 1 "$N"); do
  curl -s -o /dev/null -w "%{http_code}\n" "$URL" >> "$TMP" &
done
wait
echo "Resultado:"; sort "$TMP" | uniq -c | awk '{printf "   HTTP %s -> %s solicitudes\n", $2, $1}'
echo; echo "Ejemplo de respuesta 429 del Gateway:"
for i in $(seq 1 15); do curl -s -i "$URL" & done 2>/dev/null | grep -m1 -A6 "HTTP/2 429" ; wait
echo; echo "Después de 3 s (el bucket de tokens se recarga):"; sleep 3
curl -s -o /dev/null -w "   HTTP %{http_code}\n" "$URL"

echo; echo "Acceso DIRECTO a la EC2 sin pasar por el Gateway (debe ser 403):"
[ -n "${EIP_BACK:-}" ] && curl -s -w "   HTTP %{http_code}\n" "http://${EIP_BACK}/api/planes/"
rm -f "$TMP"
