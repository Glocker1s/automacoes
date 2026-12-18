#!/usr/bin/env bash
# Exemplo de leitura local. O cron registra a saída no log operacional.
set -eu
if systemctl is-active --quiet crond; then
  echo "$(date -Is) crond ativo"
else
  echo "$(date -Is) crond inativo" >&2
  exit 1
fi
