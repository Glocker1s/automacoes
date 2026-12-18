#!/usr/bin/env bash
# Exemplo de LAB. Envia uma leitura por execução se / estiver acima de 90%.
set -euo pipefail
source "${ENV_FILE:?Informe ENV_FILE}"
used=$(LC_ALL=C df -P / | awk 'NR==2 {sub(/%$/, "", $5); print $5}')
[[ "$used" =~ ^[0-9]+$ && "$HOST_OVERRIDE" =~ ^[a-zA-Z0-9_.-]+$ ]] || exit 1
echo "$(date -Is) host=$HOST_OVERRIDE disco=/ uso=$used%"
(( used > 90 )) || exit 0
tls=()
[[ "${LAB_TLS_INSECURE:-0}" == 1 ]] && tls=(-k)
printf -v payload '{"type":"disk_usage","host":"%s","mount":"/","used_percent":%d}' "$HOST_OVERRIDE" "$used"
# Envia o cabeçalho pela entrada padrão para não expor o token nos argumentos.
printf 'Authorization: Bearer %s\n' "$EDA_TOKEN" |
  curl "${tls[@]}" -fsS --connect-timeout 5 --max-time 15 -o /dev/null \
    -H @- -H 'Content-Type: application/json' --data-binary "$payload" "$EDA_URL"
echo "OK: evento de disco enviado"
