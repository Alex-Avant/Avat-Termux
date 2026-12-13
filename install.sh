#!/usr/bin/env bash
set -Eeuo pipefail

PREFIX_DIR="${PREFIX:-/data/data/com.termux/files/usr}"
INSTALLER_SOURCE="${BASH_SOURCE[0]:-}"
if [[ -n "$INSTALLER_SOURCE" ]]; then
  SCRIPT_DIR="$(cd "$(dirname "$INSTALLER_SOURCE")" && pwd)"
else
  SCRIPT_DIR="$PWD"
fi
CONFIG_DIR="${XDG_CONFIG_HOME:-${HOME}/.config}/avant"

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
  if [[ ! "${AVT_REF:-}" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    printf '✖ Define AVT_REF con un tag estable, por ejemplo v0.2.0.\n' >&2
    exit 1
  fi

  INSTALL_DIR="${AVT_INSTALL_DIR:-${HOME}/.local/share/avant-termux}"
  MARKER_FILE="${CONFIG_DIR}/managed-install"
  if [[ -e "$INSTALL_DIR" ]]; then
    if [[ ! -f "${INSTALL_DIR}/install.sh" || ! -f "${INSTALL_DIR}/bin/avt" ]]; then
      printf '✖ La ruta de instalación existe pero no parece un checkout de Avant Termux: %s\n' "$INSTALL_DIR" >&2
      exit 1
    fi
    printf '▸ Ya existe un checkout en %s; no se actualizará automáticamente.\n' "$INSTALL_DIR"
    printf '  Si es una instalación administrada, ejecuta: avt update\n'
  else
    pkg update -y
    pkg install -y git
    mkdir -p "$(dirname "$INSTALL_DIR")"
    git clone --depth 1 --branch "$AVT_REF" "$AVT_REPO_URL" "$INSTALL_DIR"

    if [[ ! -f "${INSTALL_DIR}/VERSION" || "$(<"${INSTALL_DIR}/VERSION")" != "${AVT_REF#v}" ]]; then
      printf '✖ El tag %s no coincide con VERSION dentro del repositorio.\n' "$AVT_REF" >&2
      exit 1
    fi

    mkdir -p "$CONFIG_DIR"
    local_marker_tmp="$(umask 077 && mktemp "${MARKER_FILE}.XXXXXX")"
    printf '%s\n%s\n' "$(readlink -f "$INSTALL_DIR")" "$AVT_REPO_URL" > "$local_marker_tmp"
    mv "$local_marker_tmp" "$MARKER_FILE"
  fi

  exec bash "${INSTALL_DIR}/install.sh" "$@"
fi

printf '▸ Instalando dependencias base del motor avt...\n'
pkg update -y
pkg install -y git jq curl gum fzf

chmod +x "${SCRIPT_DIR}/bin/avt"
mkdir -p "$CONFIG_DIR"
ln -sf "${SCRIPT_DIR}/bin/avt" "${PREFIX_DIR}/bin/avt"

printf '✔ Avant Termux instalado. Ejecuta: avt doctor\n'
