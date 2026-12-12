#!/usr/bin/env bash
set -Eeuo pipefail

PREFIX_DIR="${PREFIX:-/data/data/com.termux/files/usr}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if [[ ! -d "$PREFIX_DIR" ]]; then
  printf '✖ Este instalador está diseñado para ejecutarse dentro de Termux.\n' >&2
  exit 1
fi

# Bootstrap support for the documented curl | bash installation flow.
if [[ ! -f "${SCRIPT_DIR}/bin/avt" ]]; then
  if [[ ! "${AVT_REPO_URL:-}" =~ ^https://github\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+(\.git)?/?$ ]]; then
    printf '✖ Define AVT_REPO_URL con la URL HTTPS del repositorio GitHub de Avant Termux.\n' >&2
    exit 1
  fi

  INSTALL_DIR="${AVT_INSTALL_DIR:-${HOME}/.local/share/avant-termux}"
  if [[ -e "$INSTALL_DIR" ]]; then
    if [[ ! -f "${INSTALL_DIR}/install.sh" || ! -f "${INSTALL_DIR}/bin/avt" ]]; then
      printf '✖ La ruta de instalación existe pero no parece un checkout de Avant Termux: %s\n' "$INSTALL_DIR" >&2
      exit 1
    fi
  else
    pkg update -y
    pkg install -y git
    mkdir -p "$(dirname "$INSTALL_DIR")"
    git clone --depth 1 "$AVT_REPO_URL" "$INSTALL_DIR"
  fi

  exec "${INSTALL_DIR}/install.sh" "$@"
fi

printf '▸ Instalando dependencias base del motor avt...\n'
pkg update -y
pkg install -y git jq curl gum fzf

chmod +x "${SCRIPT_DIR}/bin/avt"
mkdir -p "${HOME}/.config/avant"
ln -sf "${SCRIPT_DIR}/bin/avt" "${PREFIX_DIR}/bin/avt"

printf '✔ Avant Termux instalado. Ejecuta: avt doctor\n'
