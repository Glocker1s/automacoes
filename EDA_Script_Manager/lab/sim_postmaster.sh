#!/usr/bin/env bash
# Simula o arquivo de execucao do coletor DBA; nao instala nem roda PostgreSQL.
set -euo pipefail
LOG_FILE="${LOG_FILE:-/var/log/pg_postmaster_cpu/postmaster_prod_03b.log}"
INTERVALO="${SIM_INTERVALO:-10}"
MODE="${1:-loop}"
mkdir -p "$(dirname "$LOG_FILE")"

emit_cpu() {
  local inst="$1" cpu="$2" pid="$3"
  [[ "$inst" =~ ^[A-Za-z0-9_.-]+$ ]] || { echo 'Instancia invalida' >&2; exit 2; }
  [[ "$cpu" =~ ^[0-9]+$ ]] && (( cpu <= 999 )) || { echo 'CPU invalida' >&2; exit 2; }
  printf '[%s] [INFO] %s CPU=%s%% PID=%s\n' "$(date '+%F %T')" "$inst" "$cpu" "$pid" >> "$LOG_FILE"
  echo "SIMULADO: $inst CPU=$cpu% -> $LOG_FILE"
}

case "$MODE" in
  once)
    # Exemplos: sim_postmaster.sh once 85 valemobi_master
    emit_cpu "${3:-valemobi_master}" "${2:?Informe CPU (0-999)}" 989297
    ;;
  loop)
    # Ciclo sem uso REAL de CPU: normal -> limiar -> alerta -> critico -> normal.
    a=(12 35 79 80 85 94 26 8)
    b=(0 1 5 8 10 15 91 0)
    i=0
    echo "SIMULADOR: escrevendo a cada ${INTERVALO}s; Ctrl+C para parar"
    while true; do
      n=$((i % ${#a[@]}))
      emit_cpu valemobi_master "${a[$n]}" 989297
      emit_cpu corepaqueta_replica_1 "${b[$n]}" 273095
      if ((i % 6 == 0)); then
        printf '[%s] [INFO] valemobi_master: enviando 57 metricas para telegraf_valemobi_master\n' "$(date '+%F %T')" >> "$LOG_FILE"
        printf '[%s] [OK] valemobi_master: 57 metricas aceitas - HTTP 204\n' "$(date '+%F %T')" >> "$LOG_FILE"
      fi
      i=$((i + 1))
      sleep "$INTERVALO"
    done
    ;;
  *) echo 'Uso: sim_postmaster.sh [loop | once CPU [INSTANCIA]]' >&2; exit 2 ;;
esac
