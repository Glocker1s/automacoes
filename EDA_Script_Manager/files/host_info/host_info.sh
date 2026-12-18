#!/usr/bin/env bash
# Execução manual, somente leitura.
set -eu
printf 'Servidor: %s\n' "$(hostname -s)"
printf 'Kernel: %s\n' "$(uname -r)"
printf 'Uptime: %s\n' "$(uptime -p)"
printf 'Data: %s\n' "$(date '+%d/%m/%Y %H:%M:%S')"
