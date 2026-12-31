#!/usr/bin/env bash
set -Eeuo pipefail

# --- Historial y logs ligeros ---
avt_log_line() {
  local action="$1"
  local details="${2:-}"
  local log_file="${AVT_LOG_DIR}/avt.log"

  mkdir -p "$AVT_LOG_DIR"
  chmod 700 "$AVT_LOG_DIR" 2>/dev/null || true
  printf '%s [%s] %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$action" "$details" >> "$log_file"
  chmod 600 "$log_file" 2>/dev/null || true
}

avt_history_add() {
  local action="$1"
  local status="${2:-ok}"
  local details="${3:-}"
  local snapshot="${4:-}"

  mkdir -p "$AVT_STATE_HOME"
  chmod 700 "$AVT_STATE_HOME" 2>/dev/null || true
  jq -cn \
    --arg ts "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    --arg action "$action" \
    --arg status "$status" \
    --arg details "$details" \
    --arg snapshot "$snapshot" \
    --arg avt_version "${AVT_VERSION:-}" \
    '{ts:$ts,action:$action,status:$status,details:$details,snapshot:$snapshot,avt_version:$avt_version}' \
    >> "$AVT_HISTORY_FILE"
  chmod 600 "$AVT_HISTORY_FILE" 2>/dev/null || true
  avt_log_line "$action/$status" "$details${snapshot:+ (snapshot ${snapshot})}"
}

# --- Time Machine: snapshots ligeros ---
avt_snapshot_tracked_pairs() {
  printf '%s\t%s\n' "state/installed.json" "${AVT_CONFIG_DIR}/installed.json"
  printf '%s\t%s\n' "config/config.json" "${AVT_CONFIG_DIR}/config.json"
  printf '%s\t%s\n' "config/banner.zsh" "${AVT_CONFIG_DIR}/banner.zsh"
  printf '%s\t%s\n' "config/zshrc-backup.path" "${AVT_CONFIG_DIR}/zshrc-backup.path"
  printf '%s\t%s\n' "config/font-backup.path" "${AVT_CONFIG_DIR}/font-backup.path"
  printf '%s\t%s\n' "home/.zshrc" "${HOME}/.zshrc"
  printf '%s\t%s\n' "home/.bashrc" "${HOME}/.bashrc"
  if [[ -n "${AVT_WORKSPACE_ROOT:-}" ]]; then
    printf '%s\t%s\n' "workspace/project.json" "${AVT_WORKSPACE_ROOT}/.avant/project.json"
    printf '%s\t%s\n' "workspace/AGENTS.md" "${AVT_WORKSPACE_ROOT}/AGENTS.md"
  fi
  # La fuente (2.5 MB) no se copia en cada snapshot: se respalda con
  # `avt shell font` y el snapshot conserva el puntero font-backup.path.
}

avt_snapshot_workspace_root() {
  local snap_dir="$1"
  jq -r '.workspace_root // empty' "${snap_dir}/metadata.json" 2>/dev/null || true
}

avt_snapshot_tracked_pairs_for() {
  local snap_dir="$1"
  local workspace_root
  workspace_root="$(avt_snapshot_workspace_root "$snap_dir")"
  if [[ -n "$workspace_root" ]]; then
    AVT_WORKSPACE_ROOT="$workspace_root" avt_snapshot_tracked_pairs
  else
    avt_snapshot_tracked_pairs
  fi
}

avt_snapshot_state_summary() {
  local state_file="$1"
  if [[ -f "$state_file" ]] && jq -e '.version == 2 and (.packages | type == "object")' "$state_file" >/dev/null 2>&1; then
    jq -c '
      {
        pkg: ((.packages.pkg // {}) | keys),
        tur_pkg: ((.packages.tur_pkg // {}) | keys),
        termux_bin: ((.packages.termux_bin // {}) | keys),
        npm_global: ((.packages.npm_global // {}) | keys)
      }
    ' "$state_file"
  else
    printf '{"pkg":[],"tur_pkg":[],"termux_bin":[],"npm_global":[]}\n'
  fi
}

avt_snapshot_prune() {
  local protect="${1:-}"
  local max_auto="${AVT_SNAPSHOT_KEEP_AUTO:-10}"
  local max_manual="${AVT_SNAPSHOT_KEEP_MANUAL:-20}"
  local id kind dir abs_dir to_delete
  local -a ids=()
  local -a autos=()
  local -a manuals=()

  [[ -d "$AVT_SNAPSHOTS_DIR" ]] || return 0
  while IFS= read -r id; do
    [[ -n "$id" && -d "${AVT_SNAPSHOTS_DIR}/${id}" ]] && ids+=("$id")
  done < <(
    for abs_dir in "$AVT_SNAPSHOTS_DIR"/*; do
      [[ -d "$abs_dir" ]] || continue
      printf '%s\n' "${abs_dir##*/}"
    done | sort
  )

  for id in "${ids[@]}"; do
    dir="${AVT_SNAPSHOTS_DIR}/${id}"
    kind="$(jq -r '.kind // "manual"' "$dir/metadata.json" 2>/dev/null || printf 'manual')"
    if [[ "$kind" == "auto" ]]; then
      autos+=("$id")
    else
      manuals+=("$id")
    fi
  done

  local count
  count=${#autos[@]}
  if (( count > max_auto )); then
    to_delete=$((count - max_auto))
    for id in "${autos[@]}"; do
      (( to_delete > 0 )) || break
      [[ "$id" == "$protect" ]] && continue
      rm -rf "${AVT_SNAPSHOTS_DIR:?}/${id}"
      to_delete=$((to_delete - 1))
    done
  fi
  count=${#manuals[@]}
  if (( count > max_manual )); then
    to_delete=$((count - max_manual))
    for id in "${manuals[@]}"; do
      (( to_delete > 0 )) || break
      [[ "$id" == "$protect" ]] && continue
      rm -rf "${AVT_SNAPSHOTS_DIR:?}/${id}"
      to_delete=$((to_delete - 1))
    done
  fi
}

avt_snapshot_create() {
  local name="${1:-manual}"
  local kind="${2:-manual}"
  local protect="${3:-}"
  local base id n=1 dir stage final manifest rel target present
  local metadata packages_json

  # No exige un registro válido: así un snapshot previo a `avt repair`
  # conserva también estados corruptos o ausentes.
  mkdir -p "$AVT_SNAPSHOTS_DIR"
  chmod 700 "$AVT_SNAPSHOTS_DIR" 2>/dev/null || true

  base="$(date -u +%Y%m%dT%H%M%SZ)"
  id="$base"
  while [[ -e "${AVT_SNAPSHOTS_DIR}/${id}" ]]; do
    n=$((n + 1))
    id="${base}-${n}"
  done
  dir="${AVT_SNAPSHOTS_DIR}/${id}"
  stage="$(umask 077 && mktemp -d "${AVT_SNAPSHOTS_DIR}/.tmp.XXXXXX")"
  chmod 700 "$stage"

  manifest='{"files":{}}'
  while IFS=$'\t' read -r rel target; do
    if [[ -f "$target" && ! -L "$target" ]]; then
      mkdir -p "${stage}/$(dirname "$rel")"
      cp -p "$target" "${stage}/${rel}"
      present=true
    else
      present=false
    fi
    manifest="$(jq --arg p "$rel" --argjson b "$present" '.files[$p] = $b' <<< "$manifest")"
  done < <(avt_snapshot_tracked_pairs)

  packages_json="$(avt_snapshot_state_summary "${stage}/state/installed.json")"
  metadata="$(jq -n \
    --arg id "$id" \
    --arg name "$name" \
    --arg kind "$kind" \
    --arg ts "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    --arg version "${AVT_VERSION:-}" \
    --arg workspace_root "${AVT_WORKSPACE_ROOT:-}" \
    --argjson files "$(jq -c '.files' <<< "$manifest")" \
    --argjson packages "$packages_json" \
    '{id:$id,name:$name,kind:$kind,created_at:$ts,avt_version:$version,workspace_root:$workspace_root,files:$files,packages:$packages}')"
  printf '%s\n' "$metadata" > "${stage}/metadata.json"
  chmod 600 "${stage}/metadata.json"

  final="${dir}"
  mv "$stage" "$final"
  avt_snapshot_prune "$protect"
  printf '%s\n' "$id"
}

avt_snapshot_auto() {
  local action="${1:-auto}"
  local protect="${2:-}"
  local id
  if id="$(avt_snapshot_create "$action" auto "$protect" 2>/dev/null)"; then
    printf '%s\n' "$id"
    return 0
  fi
  avt_warn "No se pudo crear un snapshot automático antes de continuar." >&2
  return 0
}

avt_snapshot_resolve() {
  local ref="$1"
  local id dir name
  local -a matches=()

  [[ -d "$AVT_SNAPSHOTS_DIR" ]] || { avt_err "No hay snapshots disponibles."; return 1; }
  if [[ -d "${AVT_SNAPSHOTS_DIR}/${ref}" ]]; then
    printf '%s\n' "$ref"
    return 0
  fi
  for dir in "$AVT_SNAPSHOTS_DIR"/*; do
    [[ -d "$dir" ]] || continue
    id="${dir##*/}"
    if [[ "$id" == "$ref"* ]]; then
      matches+=("$id")
    else
      name="$(jq -r '.name // ""' "${dir}/metadata.json" 2>/dev/null || true)"
      if [[ -n "$name" && "$name" == "$ref" ]]; then
        matches+=("$id")
      fi
    fi
  done
  if (( ${#matches[@]} == 0 )); then
    avt_err "No se encontró el snapshot: ${ref}"
    return 1
  fi
  if (( ${#matches[@]} > 1 )); then
    avt_err "La referencia '${ref}' coincide con varios snapshots: ${matches[*]}"
    return 2
  fi
  printf '%s\n' "${matches[0]}"
}

avt_snapshot_latest() {
  local abs_dir id last=""
  [[ -d "$AVT_SNAPSHOTS_DIR" ]] || return 1
  while IFS= read -r id; do
    [[ -n "$id" ]] && last="$id"
  done < <(
    for abs_dir in "$AVT_SNAPSHOTS_DIR"/*; do
      [[ -d "$abs_dir" ]] || continue
      printf '%s\n' "${abs_dir##*/}"
    done | sort
  )
  [[ -n "$last" ]] || return 1
  printf '%s\n' "$last"
}

avt_snapshot_count() {
  local count=0 dir
  if [[ -d "$AVT_SNAPSHOTS_DIR" ]]; then
    for dir in "$AVT_SNAPSHOTS_DIR"/*; do
      [[ -d "$dir" && "${dir##*/}" != .* ]] && count=$((count + 1))
    done
  fi
  printf '%d\n' "$count"
}

avt_snapshot_pkg_diff() {
  local snap_dir="$1"
  local current_json snap_json
  current_json="$(avt_state_summary_json)" || return 1
  snap_json="$(avt_snapshot_state_summary "${snap_dir}/state/installed.json")"
  jq -nr --argjson cur "$current_json" --argjson snap "$snap_json" '
    ["pkg", "tur_pkg", "termux_bin", "npm_global"][] as $t |
    (
      ((($cur[$t] // []) - ($snap[$t] // []))[] | "added\t\($t)\t\(.)"),
      ((($snap[$t] // []) - ($cur[$t] // []))[] | "missing\t\($t)\t\(.)")
    )
  '
}

avt_snapshot_file_diff() {
  local snap_dir="$1"
  local rel target snap_present cur_present cur_equal
  while IFS=$'\t' read -r rel target; do
    snap_present="$(jq -r --arg p "$rel" '.files[$p] // false' "${snap_dir}/metadata.json" 2>/dev/null || printf 'false')"
    cur_present=false
    cur_equal=false
    if [[ -f "$target" && ! -L "$target" ]]; then
      cur_present=true
      if [[ "$snap_present" == "true" ]] && cmp -s "${snap_dir}/${rel}" "$target"; then
        cur_equal=true
      fi
    fi
    if [[ "$snap_present" == "true" && "$cur_equal" != "true" ]]; then
      printf 'restore\t%s\n' "$rel"
    elif [[ "$snap_present" == "false" && "$cur_present" == "true" ]]; then
      printf 'remove\t%s\n' "$rel"
    fi
  done < <(avt_snapshot_tracked_pairs_for "$snap_dir")
}

avt_snapshot_uninstall_tool() {
  local type="$1"
  local name="$2"
  local wrapper

  case "$type" in
    pkg|tur_pkg)
      if avt_is_protected_package "$name"; then
        avt_warn "${name} es una herramienta base protegida; se omitió."
        return 0
      fi
      if ! avt_has pkg; then
        avt_err "No se encontró pkg para retirar ${name}."
        return 1
      fi
      if ! pkg uninstall -y "$name"; then
        avt_err "No se pudo desinstalar: ${name}"
        return 1
      fi
      ;;
    npm_global)
      if ! avt_has npm; then
        avt_err "No se encontró npm para retirar ${name}."
        return 1
      fi
      if ! npm uninstall -g "$name"; then
        avt_err "No se pudo desinstalar el paquete NPM: ${name}"
        return 1
      fi
      ;;
    termux_bin)
      wrapper="${AVT_PREFIX}/bin/${name}"
      if avt_is_managed_wrapper "$wrapper" "$name"; then
        rm -f "$wrapper"
        avt_ok "Wrapper Avant eliminado: ${wrapper}"
      else
        avt_warn "No se encontró un wrapper Avant para ${name}; se conservó el archivo."
      fi
      ;;
    *)
      avt_err "Tipo de paquete desconocido: ${type}"
      return 2
      ;;
  esac
}

cmd_snapshot() {
  local action="${1:-list}"
  shift || true
  local arg id snap_dir metadata

  case "$action" in
    --help|-h)
      printf 'Uso: avt snapshot [list [--json]|create [NOMBRE]|show [ID]|delete [--yes] ID]\n'
      return 0 ;;
    list|ls)
      local json="false"
      while (($#)); do
        arg="$1"; shift
        case "$arg" in
          --json) json="true" ;;
          --help|-h) printf 'Uso: avt snapshot [list [--json]|create [NOMBRE]|show [ID]|delete [--yes] ID]\n'; return 0 ;;
          *) avt_err "Opción desconocida para snapshot list: ${arg}"; return 2 ;;
        esac
      done
      local dir tmp_file
      tmp_file="$(mktemp)"
      : > "$tmp_file"
      if [[ -d "$AVT_SNAPSHOTS_DIR" ]]; then
        for dir in "$AVT_SNAPSHOTS_DIR"/*; do
          [[ -d "$dir" ]] || continue
          if [[ -f "${dir}/metadata.json" ]] && jq -e . "${dir}/metadata.json" >/dev/null 2>&1; then
            jq -c . "${dir}/metadata.json" >> "$tmp_file"
          fi
        done
      fi
      if [[ "$json" == "true" ]]; then
        jq -s 'sort_by(.id)' "$tmp_file"
        rm -f "$tmp_file"
        return 0
      fi
      if [[ ! -s "$tmp_file" ]]; then
        rm -f "$tmp_file"
        avt_info "No hay snapshots todavía. Crea uno con: avt snapshot create"
        return 0
      fi
      avt_ui_section "Snapshots de Avant"
      printf '  %-22s %-6s %-20s %s\n' "ID" "TIPO" "FECHA" "NOMBRE"
      while IFS= read -r metadata; do
        printf '  %-22s %-6s %-20s %s\n' \
          "$(jq -r '.id' <<< "$metadata")" \
          "$(jq -r '.kind' <<< "$metadata")" \
          "$(jq -r '.created_at' <<< "$metadata")" \
          "$(jq -r '.name' <<< "$metadata")"
      done < <(jq -c 'sort_by(.id)[]' -s "$tmp_file")
      rm -f "$tmp_file"
      avt_ui_hint "Usa: avt snapshot show <ID> · avt rollback <ID>"
      ;;
    create)
      local name="manual"
      while (($#)); do
        arg="$1"; shift
        case "$arg" in
          --name)
            [[ $# -ge 1 ]] || { avt_err "--name requiere un valor"; return 2; }
            name="$1"; shift ;;
          --name=*) name="${arg#--name=}" ;;
          --help|-h) printf 'Uso: avt snapshot create [NOMBRE]\n'; return 0 ;;
          -*) avt_err "Opción desconocida para snapshot create: ${arg}"; return 2 ;;
          *) name="$arg" ;;
        esac
      done
      avt_state_validate || return 1
      id="$(avt_snapshot_create "$name" manual)" || return 1
      avt_history_add "snapshot:create" ok "name=${name}" "$id"
      avt_ok "Snapshot creado: ${id}"
      avt_ui_hint "Restaura con: avt rollback ${id}"
      ;;
    show)
      local ref=""
      while (($#)); do
        arg="$1"; shift
        case "$arg" in
          --help|-h) printf 'Uso: avt snapshot show [ID]\n'; return 0 ;;
          -*) avt_err "Opción desconocida para snapshot show: ${arg}"; return 2 ;;
          *) ref="$arg" ;;
        esac
      done
      if [[ -z "$ref" ]]; then
        ref="$(avt_snapshot_latest)" || { avt_err "No hay snapshots disponibles."; return 1; }
      else
        ref="$(avt_snapshot_resolve "$ref")" || return $?
      fi
      snap_dir="${AVT_SNAPSHOTS_DIR}/${ref}"
      metadata="${snap_dir}/metadata.json"
      [[ -f "$metadata" ]] || { avt_err "Snapshot incompleto: ${ref}"; return 1; }
      avt_ui_section "Snapshot ${ref}"
      jq -r '"  Nombre      : " + (.name // "") +
             "\n  Tipo        : " + (.kind // "") +
             "\n  Creado      : " + (.created_at // "") +
             "\n  Versión avt : " + (.avt_version // "")' "$metadata"
      avt_ui_section "Cambios frente al estado actual"
      local file_status rel pkg_kind ptype pname
      while IFS=$'\t' read -r file_status rel; do
        [[ -n "$file_status" ]] || continue
        case "$file_status" in
          restore) printf '  restaurar archivo : %s\n' "$rel" ;;
          remove)  printf '  eliminar archivo  : %s\n' "$rel" ;;
        esac
      done < <(avt_snapshot_file_diff "$snap_dir")
      while IFS=$'\t' read -r pkg_kind ptype pname; do
        [[ -n "$pkg_kind" ]] || continue
        if [[ "$pkg_kind" == "added" ]]; then
          printf '  añadido después   : %s [%s]\n' "$pname" "$ptype"
        elif [[ "$pkg_kind" == "missing" ]]; then
          printf '  ausente del perfil: %s [%s]\n' "$pname" "$ptype"
        fi
      done < <(avt_snapshot_pkg_diff "$snap_dir")
      ;;
    delete|rm)
      local assume_yes="false" ref=""
      while (($#)); do
        arg="$1"; shift
        case "$arg" in
          --yes|-y) assume_yes="true" ;;
          --help|-h) printf 'Uso: avt snapshot delete [--yes] ID\n'; return 0 ;;
          -*) avt_err "Opción desconocida para snapshot delete: ${arg}"; return 2 ;;
          *) ref="$arg" ;;
        esac
      done
      [[ -n "$ref" ]] || { avt_err "Uso: avt snapshot delete [--yes] ID"; return 2; }
      local resolved
      resolved="$(avt_snapshot_resolve "$ref")" || return $?
      ref="$resolved"
      local confirmed=0
      if ! AVT_ASSUME_YES="$assume_yes" avt_confirm "¿Eliminar el snapshot ${ref}?"; then
        confirmed=$?
        if (( confirmed == 2 )); then return 2; fi
        avt_info "Eliminación cancelada."
        return 0
      fi
      rm -rf "${AVT_SNAPSHOTS_DIR:?}/${ref}"
      avt_history_add "snapshot:delete" ok "id=${ref}" ""
      avt_ok "Snapshot eliminado: ${ref}"
      ;;
    *)
      avt_err "Acción desconocida para snapshot: ${action}"
      return 2
      ;;
  esac
}

cmd_history() {
  local json="false" limit=20 arg
  while (($#)); do
    arg="$1"; shift
    case "$arg" in
      --json) json="true" ;;
      --limit|-n)
        [[ $# -ge 1 && "$1" =~ ^[0-9]+$ ]] || { avt_err "--limit requiere un número"; return 2; }
        limit="$1"; shift ;;
      --help|-h)
        printf 'Uso: avt history [--json] [N]\n'
        return 0 ;;
      -*) avt_err "Opción desconocida para history: ${arg}"; return 2 ;;
      *)
        [[ "$arg" =~ ^[0-9]+$ ]] || { avt_err "Valor no válido para history: ${arg}"; return 2; }
        limit="$arg" ;;
    esac
  done

  if [[ ! -s "$AVT_HISTORY_FILE" ]]; then
    if [[ "$json" == "true" ]]; then
      printf '[]\n'
    else
      avt_info "Todavía no hay historial de acciones."
    fi
    return 0
  fi
  if [[ "$json" == "true" ]]; then
    tail -n "$limit" "$AVT_HISTORY_FILE" | jq -s '.'
  else
    avt_ui_section "Historial reciente"
    tail -n "$limit" "$AVT_HISTORY_FILE" | jq -r '
      "  " + .ts + "  " + .action + "  [" + .status + "]" +
      (if (.details // "") != "" then " — " + .details else "" end)
    '
  fi
}

cmd_logs() {
  local arg lines=40 log_file="${AVT_LOG_DIR}/avt.log"
  while (($#)); do
    arg="$1"; shift
    case "$arg" in
      --path) printf '%s\n' "$log_file"; return 0 ;;
      --help|-h) printf 'Uso: avt logs [N]\n'; return 0 ;;
      -*) avt_err "Opción desconocida para logs: ${arg}"; return 2 ;;
      *) [[ "$arg" =~ ^[0-9]+$ ]] || { avt_err "Número no válido: ${arg}"; return 2; }; lines="$arg" ;;
    esac
  done
  if [[ ! -f "$log_file" ]]; then
    avt_info "Todavía no hay logs de operaciones."
    return 0
  fi
  tail -n "$lines" "$log_file"
}

cmd_rollback() {
  local assume_yes="false" dry_run="false" packages="false" ref="" arg
  local id snap_dir metadata

  while (($#)); do
    arg="$1"; shift
    case "$arg" in
      --yes|-y) assume_yes="true" ;;
      --dry-run) dry_run="true" ;;
      --packages) packages="true" ;;
      --help|-h)
        printf 'Uso: avt rollback [--dry-run] [--packages] [--yes] [ID]\n'
        return 0 ;;
      -*) avt_err "Opción desconocida para rollback: ${arg}"; return 2 ;;
      *)
        [[ -z "$ref" ]] || { avt_err "Solo se admite un snapshot."; return 2; }
        ref="$arg" ;;
    esac
  done

  if [[ -z "$ref" ]]; then
    ref="$(avt_snapshot_latest)" || { avt_err "No hay snapshots disponibles para restaurar."; return 1; }
  else
    ref="$(avt_snapshot_resolve "$ref")" || return $?
  fi
  snap_dir="${AVT_SNAPSHOTS_DIR}/${ref}"
  metadata="${snap_dir}/metadata.json"
  [[ -f "$metadata" ]] && jq -e '.id and (.files | type == "object")' "$metadata" >/dev/null 2>&1 \
    || { avt_err "Snapshot inválido o incompleto: ${ref}"; return 1; }

  avt_ui_section "Time Machine → snapshot ${ref}"
  jq -r '"  Nombre : " + (.name // "") + "  ·  " + (.created_at // "")' "$metadata"

  local -a added_lines=()
  local -a missing_lines=()
  local -a file_lines=()
  local kind ptype name file_status rel line
  while IFS=$'\t' read -r kind ptype name; do
    [[ -n "$kind" ]] || continue
    if [[ "$kind" == "added" ]]; then
      added_lines+=("${ptype}"$'\t'"${name}")
    elif [[ "$kind" == "missing" ]]; then
      missing_lines+=("${ptype}"$'\t'"${name}")
    fi
  done < <(avt_snapshot_pkg_diff "$snap_dir")
  while IFS=$'\t' read -r file_status rel; do
    [[ -n "$file_status" ]] || continue
    file_lines+=("${file_status}"$'\t'"${rel}")
  done < <(avt_snapshot_file_diff "$snap_dir")

  if (( ${#file_lines[@]} == 0 && ${#added_lines[@]} == 0 && ${#missing_lines[@]} == 0 )); then
    avt_info "El entorno ya coincide con este snapshot."
  fi
  if (( ${#file_lines[@]} > 0 )); then
    printf '  Archivos/configuración:\n'
    for line in "${file_lines[@]}"; do
      file_status="${line%%$'\t'*}"
      rel="${line#*$'\t'}"
      if [[ "$file_status" == "restore" ]]; then
        printf '    restaurar  %s\n' "$rel"
      else
        printf '    eliminar   %s\n' "$rel"
      fi
    done
  fi
  if (( ${#added_lines[@]} > 0 )); then
    printf '  Herramientas añadidas después del snapshot:\n'
    for line in "${added_lines[@]}"; do
      ptype="${line%%$'\t'*}"
      name="${line#*$'\t'}"
      if [[ "$packages" == "true" ]]; then
        printf '    retirar    %s [%s]\n' "$name" "$(avt_source_label "$ptype")"
      else
        printf '    %s [%s] (se conserva; usa --packages para retirarla)\n' "$name" "$(avt_source_label "$ptype")"
      fi
    done
  fi
  if (( ${#missing_lines[@]} > 0 )); then
    printf '  Herramientas del snapshot que hoy no están registradas:\n'
    for line in "${missing_lines[@]}"; do
      ptype="${line%%$'\t'*}"
      name="${line#*$'\t'}"
      printf '    volver al registro  %s [%s] (no se reinstala)\n' "$name" "$(avt_source_label "$ptype")"
    done
  fi
  avt_ui_hint "Rollback = configuración y registro. No baja versiones de paquetes Termux ni toca secrets.env."

  if [[ "$dry_run" == "true" ]]; then
    avt_info "Simulación completada; no se modificó nada."
    return 0
  fi

  local confirmed=0
  if ! AVT_ASSUME_YES="$assume_yes" avt_confirm "¿Restaurar el snapshot ${ref}?"; then
    confirmed=$?
    if (( confirmed == 2 )); then return 2; fi
    avt_info "Rollback cancelado."
    return 0
  fi

  local safety_id workspace_root
  workspace_root="$(avt_snapshot_workspace_root "$snap_dir")"
  if [[ -n "$workspace_root" ]]; then
    safety_id="$(AVT_WORKSPACE_ROOT="$workspace_root" avt_snapshot_auto "pre-rollback-${ref}" "$ref")"
  else
    safety_id="$(avt_snapshot_auto "pre-rollback-${ref}" "$ref")"
  fi

  if [[ "$packages" == "true" ]]; then
    local failed=0
    for line in "${added_lines[@]}"; do
      ptype="${line%%$'\t'*}"
      name="${line#*$'\t'}"
      if ! avt_snapshot_uninstall_tool "$ptype" "$name"; then
        failed=1
      fi
    done
    if (( failed )); then
      avt_history_add "rollback" fail "snapshot=${ref}; no se pudieron retirar todos los paquetes" "${safety_id:-}"
      avt_err "Rollback interrumpido: quedaron herramientas sin retirar. Snapshot de seguridad: ${safety_id:-ninguno}"
      return 1
    fi
  fi

  local target snap_present tmp_target parent
  while IFS=$'\t' read -r rel target; do
    snap_present="$(jq -r --arg p "$rel" '.files[$p] // false' "$metadata")"
    if [[ "$snap_present" == "true" ]]; then
      parent="$(dirname "$target")"
      mkdir -p "$parent"
      tmp_target="$(umask 077 && mktemp "${parent}/.avt-rollback.XXXXXX")"
      if ! cp -p "${snap_dir}/${rel}" "$tmp_target" || ! mv "$tmp_target" "$target"; then
        rm -f "$tmp_target"
        avt_history_add "rollback" fail "snapshot=${ref}; error al restaurar ${rel}" "${safety_id:-}"
        avt_err "No se pudo restaurar ${target}."
        return 1
      fi
    else
      if [[ -d "$target" && ! -L "$target" ]]; then
        avt_warn "${target} es un directorio; no se eliminó."
      elif [[ -e "$target" || -L "$target" ]]; then
        rm -f "$target"
      fi
    fi
  done < <(avt_snapshot_tracked_pairs_for "$snap_dir")

  local rollback_detail="snapshot=${ref}"
  if [[ "$packages" == "true" ]]; then
    rollback_detail="${rollback_detail}; packages=true"
  fi
  avt_history_add "rollback" ok "$rollback_detail" "${safety_id:-}"
  avt_ok "Entorno restaurado al snapshot ${ref}."
  if [[ -n "$safety_id" ]]; then
    avt_ui_hint "Puedes deshacer este rollback con: avt rollback ${safety_id}"
  fi
}
