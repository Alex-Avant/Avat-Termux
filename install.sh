#!/usr/bin/env bash
set -Eeuo pipefail

PREFIX_DIR="${PREFIX:-/data/data/com.termux/files/usr}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if [[ ! -d "$PREFIX_DIR" ]]; then
  printf '✖ Este instalador está diseñado para ejecutarse dentro de Termux.\n' >&2
  exit 1
fi

printf '▸ Instalando dependencias base del motor avt...\n'
pkg update -y
pkg install -y git jq curl gum fzf

chmod +x "${SCRIPT_DIR}/bin/avt" "${SCRIPT_DIR}/core/runtime.sh"
mkdir -p "${HOME}/.config/avant"
ln -sf "${SCRIPT_DIR}/bin/avt" "${PREFIX_DIR}/bin/avt"

printf '✔ Avant Termux instalado. Ejecuta: avt doctor\n'

