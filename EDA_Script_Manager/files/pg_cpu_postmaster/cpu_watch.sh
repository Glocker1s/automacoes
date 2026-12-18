#!/usr/bin/env bash
# PostgreSQL Postmaster: le novas linhas do log de execucao e envia eventos ao EDA.
# Mantem a logica original (um evento para cada linha com CPU acima do limite).
set -euo pipefail

ENV_FILE="${ENV_FILE:-/etc/pg_cpu_watch/cpu_watch.env}"
[[ -r "$ENV_FILE" ]] || { echo "ERRO: arquivo ENV nao encontrado: $ENV_FILE" >&2; exit 1; }
# shellcheck disable=SC1090
source "$ENV_FILE"

LOG_DIR="${LOG_DIR:-/var/log/pg_postmaster_cpu}"
LIMITE="${LIMITE:-80}"
EDA_URL="${EDA_URL:?Configure EDA_URL}"
EDA_TOKEN="${EDA_TOKEN:?Configure EDA_TOKEN}"
STATE="${STATE:-/var/lib/pg_cpu_watch/cpu_watch.state}"
FILE="${LOG_FILE:-$LOG_DIR/postmaster_cpu_$(date +%F).log}"
HOST="${HOST_OVERRIDE:-$(hostname -s)}"

[[ -r "$FILE" ]] || { echo "ERRO: Log nao encontrado: $FILE" >&2; exit 1; }
mkdir -p "$(dirname "$STATE")"
exec 9>"$STATE.lock"; flock -n 9 || exit 0

TOTAL=$(wc -l < "$FILE")
if [[ ! -f "$STATE" ]]; then
  printf '%s %s\n' "$FILE" "$TOTAL" > "$STATE"
  echo "INFO: Primeiro uso: estado inicializado no fim ($TOTAL linhas)."
  exit 0
fi

read -r PFILE PLINES < "$STATE"
[[ "$PFILE" == "$FILE" ]] || PLINES=0
(( TOTAL >= PLINES )) || PLINES=0

# Somente [INFO] com CPU=N%; as mensagens de InfluxDB sao ignoradas.
awk -v ini="$PLINES" -v fim="$TOTAL" -v lim="$LIMITE" '
  NR <= ini { next }
  NR > fim  { exit }
  $3 == "[INFO]" && $5 ~ /^CPU=[0-9]+([.][0-9]+)?%$/ {
    cpu = substr($5, 5); sub(/%$/, "", cpu)
    if (cpu + 0 > lim) print substr($1,2) " " substr($2,1,length($2)-1) "|" $4 "|" cpu + 0
  }' "$FILE" |
while IFS='|' read -r TS INST CPU; do
  echo "INFO: evento host=$HOST instancia=$INST CPU=$CPU% horario=$TS"
  # LAB_TLS_INSECURE=1 foi usado no CRC; NUNCA habilitar em producao.
  CURL_TLS=()
  [[ "${LAB_TLS_INSECURE:-0}" == 1 ]] && CURL_TLS=(-k)
  curl "${CURL_TLS[@]}" -fsS --connect-timeout 5 --max-time 15 -o /dev/null \
    -X POST "$EDA_URL" \
    -H "Authorization: Bearer $EDA_TOKEN" \
    -H 'Content-Type: application/json' \
    -d "{\"host\":\"$HOST\",\"instance\":\"$INST\",\"cpu\":$CPU,\"timestamp\":\"$TS\"}"
  echo "OK: evento enviado ao Event Stream"
done

printf '%s %s\n' "$FILE" "$TOTAL" > "$STATE"
