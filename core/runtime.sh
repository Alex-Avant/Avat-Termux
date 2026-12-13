#!/usr/bin/env bash
set -Eeuo pipefail

AVT_VERSION="0.0.0-dev"
if [[ -n "${AVT_ROOT:-}" && -f "${AVT_ROOT}/VERSION" ]]; then
  IFS= read -r AVT_VERSION < "${AVT_ROOT}/VERSION"
fi
export AVT_VERSION
export AVT_CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/avant"
export AVT_PREFIX="${PREFIX:-/data/data/com.termux/files/usr}"

# --- Logging con soporte para gum y fallback ANSI ---
avt_has() {
  [[ "${AVT_DISABLE_GUM:-0}" == "1" && "$1" == "gum" ]] && return 1
  command -v "$1" >/dev/null 2>&1
}

avt_has_tty() {
  [[ -t 0 || -t 1 || -t 2 ]] && return 0
  local tty_fd
  if { exec {tty_fd}<>/dev/tty; } 2>/dev/null; then
    exec {tty_fd}>&-
    return 0
  fi
  return 1
}

avt_info() {
  if avt_has gum; then
    gum style --foreground 39 "▸ $*"
  else
    printf '\033[1;34m▸ %s\033[0m\n' "$*"
  fi
}

avt_ok() {
  if avt_has gum; then
    gum style --foreground 42 "✔ $*"
  else
    printf '\033[1;32m✔ %s\033[0m\n' "$*"
  fi
}

avt_warn() {
  if avt_has gum; then
    gum style --foreground 214 "▲ $*"
  else
    printf '\033[1;33m▲ %s\033[0m\n' "$*"
  fi
}

avt_err() {
  if avt_has gum; then
    gum style --foreground 196 "✖ $*" >&2
  else
    printf '\033[1;31m✖ %s\033[0m\n' "$*" >&2
  fi
}

# --- Detección de shell y perfil activo ---
avt_shell_rc() {
  local shell_name="${SHELL:-}"
  case "${shell_name##*/}" in
    zsh) printf '%s\n' "$HOME/.zshrc" ;;
    bash) printf '%s\n' "$HOME/.bashrc" ;;
    *)
      if [[ -f "$HOME/.zshrc" && ! -f "$HOME/.bashrc" ]]; then
        printf '%s\n' "$HOME/.zshrc"
      else
        printf '%s\n' "$HOME/.bashrc"
      fi
      ;;
  esac
}

# --- Inyección idempotente por bloques delimitados ---
avt_env_inject() {
  local block_id="$1"
  local content="$2"
  local rc_file
  rc_file="$(avt_shell_rc)"
  local start_mark="# >>> avt:${block_id} >>>"
  local end_mark="# <<< avt:${block_id} <<<"

  touch "$rc_file"

  if grep -qF "$start_mark" "$rc_file"; then
    local tmp_file
    tmp_file="$(mktemp)"
    awk -v s="$start_mark" -v e="$end_mark" '
      $0 == s { skip = 1; next }
      $0 == e { skip = 0; next }
      !skip { print }
    ' "$rc_file" > "$tmp_file"
    mv "$tmp_file" "$rc_file"
  fi

  {
    printf '\n%s\n' "$start_mark"
    printf '%s\n' "$content"
    printf '%s\n' "$end_mark"
  } >> "$rc_file"
}

# --- Cálculo seguro de heap para Node.js según RAM del teléfono ---
avt_calc_node_ram_mb() {
  local total_kb
  if ! total_kb="$(awk '/^MemTotal:/ {print $2; found=1} END {if (!found) exit 1}' /proc/meminfo 2>/dev/null)" || [[ ! "$total_kb" =~ ^[0-9]+$ ]]; then
    total_kb=4194304
  fi
  local target_mb=$(( (total_kb / 1024) * 35 / 100 ))
  (( target_mb < 512 )) && target_mb=512
  (( target_mb > 2048 )) && target_mb=2048
  printf '%d\n' "$target_mb"
}

# --- Diagnóstico de entorno Termux ---
avt_doctor() {
  local arch release ram_mb node_heap
  arch="$(uname -m)"
  release="${TERMUX_APK_RELEASE:-no detectado}"
  ram_mb="$(awk '/^MemTotal:/ {printf "%d", $2/1024}' /proc/meminfo 2>/dev/null || echo 0)"
  node_heap="$(avt_calc_node_ram_mb)"

  avt_info "Avant Termux (avt) v${AVT_VERSION} — Diagnóstico"
  printf '  Arquitectura : %s\n' "$arch"
  printf '  Build Termux : %s\n' "$release"
  printf '  Prefix       : %s\n' "$AVT_PREFIX"
  printf '  RAM total    : %s MB (Node heap sugerido: %s MB)\n' "$ram_mb" "$node_heap"

  if [[ "$arch" == "aarch64" ]]; then
    avt_ok "Arquitectura aarch64 compatible"
  else
    avt_warn "Arquitectura no aarch64: algunos binarios glibc pueden fallar"
  fi
  [[ "$release" == "GOOGLE_PLAY_STORE" ]] && avt_warn "Usas build de Google Play; se recomienda F-Droid o GitHub Releases"
  if [[ -d "$HOME/storage" ]]; then
    avt_ok "Almacenamiento compartido habilitado"
  else
    avt_warn "Ejecuta 'termux-setup-storage' para acceder a archivos de Android"
  fi

  local tool
  for tool in git jq gum fzf zsh nvim node pnpm gh; do
    if avt_has "$tool"; then
      avt_ok "$tool disponible"
    else
      avt_warn "$tool no instalado"
    fi
  done

  for tool in python uv; do
    if avt_has "$tool"; then
      avt_ok "$tool disponible (perfil Python opcional)"
    else
      avt_info "$tool no instalado (opcional: avt install python)"
    fi
  done
}
