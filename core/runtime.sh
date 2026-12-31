#!/usr/bin/env bash
set -Eeuo pipefail

AVT_VERSION="0.0.0-dev"
if [[ -n "${AVT_ROOT:-}" && -f "${AVT_ROOT}/VERSION" ]]; then
  IFS= read -r AVT_VERSION < "${AVT_ROOT}/VERSION"
fi
export AVT_VERSION
export AVT_CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/avant"
export AVT_PREFIX="${PREFIX:-/data/data/com.termux/files/usr}"

# --- Capa de interfaz compartida ---
_AVT_RUNTIME_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=ui.sh
source "${_AVT_RUNTIME_DIR}/ui.sh"
unset _AVT_RUNTIME_DIR

export AVT_DATA_DIR="${XDG_DATA_HOME:-${HOME}/.local/share}/avant"
export AVT_STATE_HOME="${XDG_STATE_HOME:-${HOME}/.local/state}/avant"
export AVT_LOG_DIR="${AVT_STATE_HOME}/logs"
export AVT_HISTORY_FILE="${AVT_STATE_HOME}/history.jsonl"
export AVT_SNAPSHOTS_DIR="${AVT_DATA_DIR}/snapshots"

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
  avt_ui_msg info "$*"
}

avt_ok() {
  avt_ui_msg ok "$*"
}

avt_warn() {
  avt_ui_msg warn "$*"
}

avt_err() {
  avt_ui_msg err "$*"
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

avt_shell_banner_snapshot_state() {
  local rc_file state="missing" dest="${AVT_CONFIG_DIR}/banner.zsh" template="${AVT_ROOT:-}/core/banner.zsh"

  for rc_file in "${HOME}/.zshrc" "${HOME}/.bashrc"; do
    [[ -f "$rc_file" ]] || continue
    if grep -Fq '# >>> avt:shell-banner >>>' "$rc_file" && grep -Fq '# <<< avt:shell-banner <<<' "$rc_file"; then
      if [[ -f "$dest" ]] && { [[ ! -f "$template" ]] || cmp -s "$dest" "$template"; }; then
        printf 'active\n'
        return 0
      fi
      state="outdated"
    fi
  done
  printf '%s\n' "$state"
}

avt_shell_legacy_banner_rcs() {
  local rc_file
  for rc_file in "${HOME}/.zshrc" "${HOME}/.bashrc"; do
    [[ -f "$rc_file" ]] || continue
    if awk '/^[[:space:]]*#/ { next } /core-termux/ && /banner/ { found = 1 } END { exit(found ? 0 : 1) }' "$rc_file"; then
      printf '%s\n' "$rc_file"
    fi
  done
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

  local banner_state legacy_rc
  banner_state="$(avt_shell_banner_snapshot_state)"
  case "$banner_state" in
    active)   avt_ok "Banner de shell activo y actualizado" ;;
    outdated) avt_warn "Banner de shell desactualizado; ejecuta: avt shell setup o avt shell banner install" ;;
    missing)  avt_info "Banner de shell no instalado; ejecuta: avt shell setup o avt shell banner install" ;;
  esac
  while IFS= read -r legacy_rc; do
    [[ -n "$legacy_rc" ]] || continue
    avt_warn "Banner legado de Core-Termux detectado en ${legacy_rc}"
  done < <(avt_shell_legacy_banner_rcs)
}

avt_self_check_json() {
  local marker_file="${AVT_CONFIG_DIR}/managed-install"
  local expected_version="no disponible" root="${AVT_ROOT:-}" tool available
  local manifest manifest_count manifest_errors
  local blueprint blueprint_count blueprint_errors
  local base_json='{}' optional_json='{}' secrets_configured=false secrets_ok=false secrets_mode=""
  local shell_banner legacy_json glibc_mode wrapper_mode="missing" wrapper
  local snapshots_count=0 snapshots_ok=false snapshots_latest=""
  local state_valid=false state_present=false config_valid=false
  local history_present=false history_ok=false history_mode="log"
  local workspace_json='{"present":false,"path":"","status":"none","checks":[]}' workspace_root workspace_checks

  if [[ -n "$root" && -f "${root}/VERSION" ]]; then
    IFS= read -r expected_version < "${root}/VERSION"
    expected_version="${expected_version//[[:space:]]/}"
  fi
  for tool in git jq curl gum fzf tar sha256sum; do
    if avt_has "$tool"; then available=true; else available=false; fi
    base_json="$(jq --arg t "$tool" --argjson a "$available" '.[$t] = $a' <<< "$base_json")"
  done
  for tool in node pnpm npm python uv zsh grun proot; do
    if avt_has "$tool"; then available=true; else available=false; fi
    optional_json="$(jq --arg t "$tool" --argjson a "$available" '.[$t] = $a' <<< "$optional_json")"
  done

  manifest_count=0
  manifest_errors=0
  for manifest in "${root:-}/"registry/*.json; do
    [[ -f "$manifest" ]] || continue
    manifest_count=$((manifest_count + 1))
    if ! jq -e . "$manifest" >/dev/null 2>&1; then
      manifest_errors=$((manifest_errors + 1))
    fi
  done
  blueprint_count=0
  blueprint_errors=0
  for blueprint in "${root:-}/"registry/blueprints/*.json; do
    [[ -f "$blueprint" ]] || continue
    blueprint_count=$((blueprint_count + 1))
    if ! jq -e . "$blueprint" >/dev/null 2>&1; then
      blueprint_errors=$((blueprint_errors + 1))
    fi
  done

  shell_banner="$(avt_shell_banner_snapshot_state)"
  legacy_json="$(avt_shell_legacy_banner_rcs | jq -R . | jq -s .)"
  glibc_mode="$(avt_config_get "glibc_mode" "no configurado")"

  if [[ -f "$AVT_SECRETS_FILE" ]]; then
    secrets_configured=true
    secrets_mode="$(stat -c '%a' "$AVT_SECRETS_FILE" 2>/dev/null || printf 'desconocido')"
    [[ "$secrets_mode" == "600" ]] && secrets_ok=true
  fi

  wrapper="${AVT_PREFIX}/bin/opencode"
  if [[ -x "$wrapper" ]]; then
    if declare -F avt_is_managed_wrapper >/dev/null 2>&1 && avt_is_managed_wrapper "$wrapper" "opencode"; then
      wrapper_mode="managed"
    else
      wrapper_mode="system"
    fi
  fi

  if [[ -d "$AVT_SNAPSHOTS_DIR" ]]; then
    local snapshots_mode
    snapshots_mode="$(stat -c '%a' "$AVT_SNAPSHOTS_DIR" 2>/dev/null || printf 'desconocido')"
    case "$snapshots_mode" in
      700|750|755) snapshots_ok=true ;;
      *) snapshots_ok=false ;;
    esac
    if declare -F avt_snapshot_count >/dev/null 2>&1; then
      snapshots_count="$(avt_snapshot_count 2>/dev/null || printf '0')"
    fi
    if declare -F avt_snapshot_latest >/dev/null 2>&1; then
      snapshots_latest="$(avt_snapshot_latest 2>/dev/null || true)"
    fi
  fi

  if [[ -f "$AVT_STATE_FILE" ]]; then
    state_present=true
    if declare -F avt_repair_state_valid_v2 >/dev/null 2>&1 && avt_repair_state_valid_v2 "$AVT_STATE_FILE"; then
      state_valid=true
    fi
  fi
  if [[ -f "$AVT_CONFIG_FILE" ]] && jq -e 'type == "object"' "$AVT_CONFIG_FILE" >/dev/null 2>&1; then
    config_valid=true
  fi
  if [[ -f "$AVT_HISTORY_FILE" ]]; then
    history_present=true
    history_mode="$(stat -c '%a' "$AVT_HISTORY_FILE" 2>/dev/null || printf 'desconocido')"
    [[ "$history_mode" == "600" ]] && history_ok=true
  fi
  if declare -F avt_workspace_find_root >/dev/null 2>&1 \
    && workspace_root="$(avt_workspace_find_root "$PWD" true 2>/dev/null || true)" \
    && [[ -n "$workspace_root" ]]; then
    workspace_checks="$(avt_workspace_checks_json "$workspace_root")"
    workspace_json="$(jq -n --arg path "$workspace_root" \
      --arg status "$(avt_workspace_status_from_checks "$workspace_checks")" \
      --argjson checks "$workspace_checks" \
      '{present:true,path:$path,status:$status,checks:$checks}')"
  fi

  jq -n \
    --arg version "${AVT_VERSION:-}" \
    --arg expected_version "$expected_version" \
    --arg root "$root" \
    --argjson managed_install "$([[ -f "$marker_file" ]] && printf true || printf false)" \
    --argjson base_tools "$base_json" \
    --argjson optional_tools "$optional_json" \
    --argjson manifest_count "$manifest_count" \
    --argjson manifest_errors "$manifest_errors" \
    --argjson blueprint_count "$blueprint_count" \
    --argjson blueprint_errors "$blueprint_errors" \
    --arg shell_banner "$shell_banner" \
    --argjson legacy_banner_rcs "$legacy_json" \
    --arg glibc_mode "$glibc_mode" \
    --arg opencode "$wrapper_mode" \
    --argjson secrets_configured "$secrets_configured" \
    --argjson secrets_ok "$secrets_ok" \
    --arg secrets_mode "$secrets_mode" \
    --argjson snapshots_count "$snapshots_count" \
    --argjson snapshots_ok "$snapshots_ok" \
    --arg snapshots_latest "$snapshots_latest" \
    --argjson state_present "$state_present" \
    --argjson state_valid "$state_valid" \
    --argjson config_valid "$config_valid" \
    --argjson history_present "$history_present" \
    --argjson history_ok "$history_ok" \
    --arg history_mode "$history_mode" \
    --argjson workspace "$workspace_json" \
    '{
      version: $version,
      expected_version: $expected_version,
      version_matches: ($version == $expected_version),
      root: $root,
      managed_install: $managed_install,
      base_tools: $base_tools,
      optional_tools: $optional_tools,
      manifests: {count: $manifest_count, errors: $manifest_errors},
      blueprints: {count: $blueprint_count, errors: $blueprint_errors},
      shell_banner: $shell_banner,
      legacy_banner_rcs: $legacy_banner_rcs,
      secrets: {configured: $secrets_configured, permissions_ok: $secrets_ok, mode: $secrets_mode},
      glibc_mode: $glibc_mode,
      opencode: $opencode,
      snapshots: {count: $snapshots_count, permissions_ok: $snapshots_ok, latest: $snapshots_latest},
      state: {registry_present: $state_present, registry_valid: $state_valid, config_valid: $config_valid},
       history: {present: $history_present, permissions_ok: $history_ok, mode: $history_mode},
       workspace: $workspace
    }'
}

# --- Verificación local de solo lectura ---
avt_self_check() {
  local json="false" arg
  while (($#)); do
    arg="$1"; shift
    case "$arg" in
      --json) json="true" ;;
      --help|-h)
        printf 'Uso: avt self-check [--json]\n'
        return 0 ;;
      *) avt_err "Opción desconocida para self-check: ${arg}"; return 2 ;;
    esac
  done
  if [[ "$json" == "true" ]]; then
    avt_self_check_json
    return $?
  fi

  local marker_file="${AVT_CONFIG_DIR}/managed-install"
  local expected_version="no disponible"
  local tool manifest manifest_count manifest_errors glibc_mode secrets_mode
  local omz_dir theme_dir wrapper blueprint blueprint_count blueprint_errors

  avt_info "Avant Termux self-check v${AVT_VERSION}"
  printf '  Root         : %s\n' "${AVT_ROOT:-no detectado}"

  if [[ -n "${AVT_ROOT:-}" && -f "${AVT_ROOT}/VERSION" ]]; then
    IFS= read -r expected_version < "${AVT_ROOT}/VERSION"
    expected_version="${expected_version//[[:space:]]/}"
  fi
  if [[ "$expected_version" == "$AVT_VERSION" ]]; then
    avt_ok "Versión coherente con VERSION (${AVT_VERSION})"
  else
    avt_warn "La CLI indica ${AVT_VERSION} pero VERSION indica ${expected_version}"
  fi

  if [[ -f "$marker_file" ]]; then
    avt_ok "Instalación administrada registrada"
  else
    avt_info "Instalación local o no administrada; avt update no se aplicará"
  fi

  for tool in git jq curl gum fzf tar sha256sum; do
    if avt_has "$tool"; then
      avt_ok "Herramienta base ${tool} disponible"
    else
      avt_warn "Falta la herramienta base ${tool}"
    fi
  done

  for tool in node pnpm npm python uv zsh grun proot; do
    if avt_has "$tool"; then
      avt_ok "Componente opcional ${tool} disponible"
    else
      avt_info "Componente opcional ${tool} no instalado"
    fi
  done

  if avt_has jq; then
    manifest_count=0
    manifest_errors=0
    for manifest in "${AVT_ROOT:-}"/registry/*.json; do
      [[ -f "$manifest" ]] || continue
      manifest_count=$((manifest_count + 1))
      if ! jq -e . "$manifest" >/dev/null 2>&1; then
        avt_warn "Manifiesto inválido: ${manifest}"
        manifest_errors=$((manifest_errors + 1))
      fi
    done
    if (( manifest_count > 0 && manifest_errors == 0 )); then
      avt_ok "${manifest_count} manifiestos JSON válidos"
    elif (( manifest_count == 0 )); then
      avt_warn "No se encontraron manifiestos JSON"
    fi

    blueprint_count=0
    blueprint_errors=0
    for blueprint in "${AVT_ROOT:-}/"registry/blueprints/*.json; do
      [[ -f "$blueprint" ]] || continue
      blueprint_count=$((blueprint_count + 1))
      if ! jq -e . "$blueprint" >/dev/null 2>&1; then
        avt_warn "Blueprint inválido: ${blueprint}"
        blueprint_errors=$((blueprint_errors + 1))
      fi
    done
    if (( blueprint_count > 0 && blueprint_errors == 0 )); then
      avt_ok "${blueprint_count} blueprints JSON válidos"
    fi
  else
    avt_warn "No se pudieron validar los manifiestos sin jq"
  fi

  if [[ -f "${HOME}/.zshrc" ]]; then
    avt_ok "Zsh configuration file presente"
    if grep -Eq '^[[:space:]]*ZSH_THEME[[:space:]]*=' "${HOME}/.zshrc"; then
      avt_ok "Tema Zsh declarado"
    else
      avt_info "No hay una asignación ZSH_THEME en .zshrc"
    fi
  else
    avt_info "No hay archivo .zshrc; ejecuta avt shell setup si procede"
  fi

  omz_dir="${AVT_ZSH_DIR:-${HOME}/.oh-my-zsh}"
  theme_dir="${omz_dir}/custom/themes/powerlevel10k"
  if [[ -f "${omz_dir}/oh-my-zsh.sh" ]]; then
    avt_ok "Oh My Zsh disponible"
  else
    avt_info "Oh My Zsh no detectado"
  fi
  if [[ -f "${theme_dir}/powerlevel10k.zsh-theme" ]]; then
    avt_ok "Powerlevel10k disponible"
  else
    avt_info "Powerlevel10k no detectado"
  fi
  if [[ -f "${HOME}/.termux/font.ttf" ]]; then
    avt_ok "Fuente Termux configurada"
  else
    avt_info "No hay fuente personalizada en ~/.termux/font.ttf"
  fi

  local shell_banner_state legacy_rc
  shell_banner_state="$(avt_shell_banner_snapshot_state)"
  case "$shell_banner_state" in
    active)   avt_ok "Banner de shell activo y sincronizado con el framework" ;;
    outdated) avt_warn "Banner de shell desactualizado; ejecuta: avt shell setup o avt shell banner install" ;;
    missing)  avt_warn "Banner de shell no instalado; ejecuta: avt shell setup o avt shell banner install" ;;
  esac
  while IFS= read -r legacy_rc; do
    [[ -n "$legacy_rc" ]] || continue
    avt_warn "Banner legado de Core-Termux detectado en ${legacy_rc}; usa: avt shell legacy disable ${legacy_rc}"
  done < <(avt_shell_legacy_banner_rcs)

  if [[ -f "$AVT_SECRETS_FILE" ]]; then
    secrets_mode="$(stat -c '%a' "$AVT_SECRETS_FILE" 2>/dev/null || printf 'desconocido')"
    if [[ "$secrets_mode" == "600" ]]; then
      avt_ok "Bóveda de secretos con permisos 600"
    else
      avt_warn "La bóveda de secretos tiene permisos ${secrets_mode}; se recomienda 600"
    fi
  else
    avt_info "No hay bóveda de secretos configurada"
  fi

  glibc_mode="$(avt_config_get "glibc_mode" "no configurado")"
  printf '  glibc        : %s\n' "$glibc_mode"

  wrapper="${AVT_PREFIX}/bin/opencode"
  if [[ -x "$wrapper" ]]; then
    if declare -F avt_is_managed_wrapper >/dev/null 2>&1 && avt_is_managed_wrapper "$wrapper" "opencode"; then
      avt_ok "OpenCode administrado por Avant"
    else
      avt_ok "OpenCode disponible en el sistema"
    fi
  else
    avt_info "OpenCode no detectado en ${wrapper}"
  fi

  if [[ -d "$AVT_SNAPSHOTS_DIR" ]]; then
    local snapshots_mode snapshots_count last_snapshot
    snapshots_mode="$(stat -c '%a' "$AVT_SNAPSHOTS_DIR" 2>/dev/null || printf 'desconocido')"
    if declare -F avt_snapshot_count >/dev/null 2>&1; then
      snapshots_count="$(avt_snapshot_count 2>/dev/null || printf '0')"
    else
      snapshots_count="0"
    fi
    if [[ "$snapshots_mode" == "700" || "$snapshots_mode" == "750" || "$snapshots_mode" == "755" ]]; then
      avt_ok "Time Machine disponible: ${snapshots_count} snapshot(s), permisos ${snapshots_mode}"
    else
      avt_warn "Directorio de snapshots con permisos ${snapshots_mode}; se recomienda 700"
    fi
    if declare -F avt_snapshot_latest >/dev/null 2>&1 && last_snapshot="$(avt_snapshot_latest 2>/dev/null)"; then
      avt_info "Último snapshot: ${last_snapshot}"
    fi
  else
    avt_info "Sin snapshots todavía; se crearán automáticamente al modificar el entorno"
  fi

  if [[ -f "$AVT_HISTORY_FILE" ]]; then
    local history_mode
    history_mode="$(stat -c '%a' "$AVT_HISTORY_FILE" 2>/dev/null || printf 'desconocido')"
    if [[ "$history_mode" == "600" ]]; then
      avt_ok "Historial de acciones con permisos 600"
    else
      avt_warn "El historial de acciones tiene permisos ${history_mode}; se recomienda 600"
    fi
  fi

  if declare -F avt_workspace_find_root >/dev/null 2>&1; then
    local workspace_root workspace_checks workspace_status
    workspace_root="$(avt_workspace_find_root "$PWD" true 2>/dev/null || true)"
    if [[ -n "$workspace_root" ]]; then
      workspace_checks="$(avt_workspace_checks_json "$workspace_root")"
      workspace_status="$(avt_workspace_status_from_checks "$workspace_checks")"
      case "$workspace_status" in
        ok)      avt_ok "Workspace actual saludable" ;;
        warning) avt_warn "Workspace actual con avisos; ejecuta avt workspace doctor" ;;
        *)       avt_warn "Workspace actual incompleto; ejecuta avt workspace doctor" ;;
      esac
    else
      avt_info "No hay workspace Avant en el directorio actual"
    fi
  fi

  avt_ok "Self-check completado; no se instaló ni modificó nada"
}
