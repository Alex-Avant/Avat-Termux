#!/usr/bin/env bash
set -Eeuo pipefail

# --- Reparación segura y reversible ---
avt_repair_state_valid_v2() {
  jq -e '
    def validmap: type == "object" and (to_entries | all(.value | type == "object"));
    type == "object" and .version == 2 and (.packages | type == "object") and
    ((.packages.pkg | validmap) and
     (.packages.tur_pkg | validmap) and
     (.packages.termux_bin | validmap) and
     (.packages.npm_global | validmap))
  ' "$1" >/dev/null 2>&1
}

avt_repair_history_valid() {
  local file="$1"
  local line
  while IFS= read -r line; do
    [[ -z "$line" ]] && continue
    if ! jq -e . >/dev/null 2>&1 <<< "$line"; then
      return 1
    fi
  done < "$file"
  return 0
}

avt_repair_check_chmod() {
  local path="$1"
  local desired="$2"
  local label="$3"
  local current

  [[ -e "$path" || -L "$path" ]] || return 0
  current="$(stat -c '%a' "$path" 2>/dev/null || true)"
  [[ "$current" == "$desired" ]] && return 0
  printf 'fix\037chmod\037%s\037%s\037%s (permisos %s -> %s)\n' "$path" "$desired" "$label" "${current:-desconocido}" "$desired"
}

avt_repair_plan() {
  local rc active_rc template_dest blocks_exist=false need_file=false
  local version legacy_lines termux_count name wrapper

  avt_repair_check_chmod "$AVT_CONFIG_DIR" 700 "directorio de configuración Avant"
  avt_repair_check_chmod "$AVT_STATE_FILE" 600 "registro de paquetes"
  avt_repair_check_chmod "$AVT_CONFIG_FILE" 600 "configuración Avant"
  avt_repair_check_chmod "$AVT_HISTORY_FILE" 600 "historial de acciones"
  avt_repair_check_chmod "$AVT_SECRETS_FILE" 600 "bóveda de secretos"
  avt_repair_check_chmod "$AVT_SNAPSHOTS_DIR" 700 "directorio de snapshots"
  avt_repair_check_chmod "$AVT_LOG_DIR" 700 "directorio de logs"
  avt_repair_check_chmod "${AVT_LOG_DIR}/avt.log" 600 "log de operaciones"

  # Registro de paquetes
  if [[ ! -f "$AVT_STATE_FILE" ]]; then
    printf 'fix\037state-init\037%s\037\037Registro installed.json ausente; se inicializará\n' "$AVT_STATE_FILE"
  elif ! jq -e . "$AVT_STATE_FILE" >/dev/null 2>&1; then
    printf 'fix\037state-reset\037%s\037\037Registro installed.json corrupto; se respaldará y reinicializará\n' "$AVT_STATE_FILE"
  else
    version="$(jq -r '.version // empty' "$AVT_STATE_FILE" 2>/dev/null || true)"
    if [[ "$version" == "1" ]]; then
      printf 'fix\037state-migrate\037%s\037\037Registro v1 pendiente de migrar a v2\n' "$AVT_STATE_FILE"
    elif ! avt_repair_state_valid_v2 "$AVT_STATE_FILE"; then
      printf 'fix\037state-reset\037%s\037\037Registro con estructura inválida; se respaldará y reinicializará\n' "$AVT_STATE_FILE"
    fi
  fi

  # Configuración
  if [[ -f "$AVT_CONFIG_FILE" ]] && ! jq -e 'type == "object"' "$AVT_CONFIG_FILE" >/dev/null 2>&1; then
    printf 'fix\037json-reset\037%s\037\037config.json corrupto; se respaldará y reiniciará\n' "$AVT_CONFIG_FILE"
  fi

  # Historial
  if [[ -f "$AVT_HISTORY_FILE" ]] && ! avt_repair_history_valid "$AVT_HISTORY_FILE"; then
    printf 'fix\037history-clean\037%s\037\037Historial con líneas inválidas; se conservarán las válidas\n' "$AVT_HISTORY_FILE"
  fi

  # Banner de shell
  active_rc="$(avt_shell_rc)"
  for rc in "${HOME}/.zshrc" "${HOME}/.bashrc"; do
    [[ -f "$rc" ]] || continue
    if avt_shell_banner_rc_has_block "$rc"; then
      blocks_exist=true
    fi
  done
  if ! avt_shell_banner_rc_has_block "$active_rc"; then
    need_file=true
  fi
  if [[ "$blocks_exist" == "true" ]]; then
    need_file=true
  fi
  template_dest="${AVT_CONFIG_DIR}/banner.zsh"
  if [[ "$need_file" == "true" ]] && { [[ ! -f "$template_dest" ]] || ! cmp -s "${AVT_ROOT}/core/banner.zsh" "$template_dest"; }; then
    printf 'fix\037banner-file\037%s\037\037Banner de shell desactualizado o ausente; se sincronizará con el framework\n' "$template_dest"
  fi
  for rc in "${HOME}/.zshrc" "${HOME}/.bashrc"; do
    [[ -f "$rc" ]] || continue
    legacy_lines="$(avt_shell_legacy_banner_lines "$rc")"
    if [[ -n "$legacy_lines" ]]; then
      printf 'fix\037legacy-banner\037%s\037\037Banner legado de Core-Termux en %s; se comentará con copia\n' "$rc" "$rc"
    fi
  done
  if ! avt_shell_banner_rc_has_block "$active_rc"; then
    printf 'fix\037banner-rc\037%s\037\037Banner de shell ausente en %s; se instalará\n' "$active_rc" "$active_rc"
  fi

  # Wrappers de binarios Termux gestionados
  if [[ -f "$AVT_STATE_FILE" ]] && avt_repair_state_valid_v2 "$AVT_STATE_FILE"; then
    termux_count="$(jq -r '.packages.termux_bin // {} | keys | length' "$AVT_STATE_FILE" 2>/dev/null || printf '0')"
    if (( termux_count > 0 )); then
      while IFS= read -r name; do
        [[ -n "$name" ]] || continue
        wrapper="${AVT_PREFIX}/bin/${name}"
        if [[ -f "$wrapper" && ! -L "$wrapper" ]]; then
          if ! avt_is_managed_wrapper "$wrapper" "$name"; then
            if avt_is_managed_wrapper "$wrapper"; then
              printf 'fix\037wrapper-marker\037%s\037%s\037Marcador de wrapper inconsistente para %s; se corregirá\n' "$name" "$wrapper" "$name"
            else
              printf 'manual\037manual\037%s\037\037Wrapper de %s no gestionado por Avant; revisa: avt upgrade %s\n' "$wrapper" "$name" "$name"
            fi
          fi
        elif [[ ! -e "$wrapper" ]]; then
          printf 'manual\037manual\037%s\037\037Wrapper ausente para %s; reinstala con: avt upgrade %s\n' "$wrapper" "$name" "$name"
        fi
      done < <(jq -r '.packages.termux_bin // {} | keys[]' "$AVT_STATE_FILE")
    fi
  fi
}

avt_repair_backup_file() {
  local path="$1"
  local label="$2"
  local backup_dir="${AVT_CONFIG_DIR}/backups"
  local backup_file

  mkdir -p "$backup_dir"
  backup_file="$(umask 077 && mktemp "${backup_dir}/${label}.XXXXXX")"
  cp -p "$path" "$backup_file" || return 1
  printf '%s\n' "$backup_file"
}

avt_repair_apply_entry() {
  local action="$1"
  local target="$2"
  local arg="$3"
  local backup_file tmp line

  case "$action" in
    chmod)
      chmod "$arg" "$target"
      ;;
    state-init|state-migrate)
      avt_state_init
      ;;
    state-reset)
      if [[ -f "$target" ]]; then
        backup_file="$(avt_repair_backup_file "$target" "installed.json.corrupt")" || return 1
        avt_warn "Registro corrupto respaldado en ${backup_file}"
      fi
      rm -f "$AVT_STATE_FILE"
      avt_state_init
      ;;
    json-reset)
      if [[ -f "$target" ]]; then
        backup_file="$(avt_repair_backup_file "$target" "config.json.corrupt")" || return 1
        avt_warn "Configuración corrupta respaldada en ${backup_file}"
      fi
      tmp="$(umask 077 && mktemp "${AVT_CONFIG_DIR}/config.json.XXXXXX")"
      printf '{}\n' > "$tmp"
      chmod 600 "$tmp"
      mv "$tmp" "$AVT_CONFIG_FILE"
      ;;
    history-clean)
      backup_file="$(avt_repair_backup_file "$target" "history.jsonl.bak")" || return 1
      avt_warn "Historial previo respaldado en ${backup_file}"
      tmp="$(umask 077 && mktemp "${AVT_HISTORY_FILE}.XXXXXX")"
      while IFS= read -r line; do
        [[ -z "$line" ]] && continue
        if jq -e . >/dev/null 2>&1 <<< "$line"; then
          jq -c . <<< "$line" >> "$tmp"
        fi
      done < "$target"
      chmod 600 "$tmp"
      mv "$tmp" "$target"
      ;;
    banner-file)
      avt_shell_install_banner_file
      ;;
    banner-rc)
      avt_shell_install_banner_file || return 1
      avt_shell_apply_banner_rc "$target" "${AVT_CONFIG_DIR}/banner.zsh"
      ;;
    legacy-banner)
      avt_shell_disable_legacy_banner "$target"
      ;;
    wrapper-marker)
      tmp="$(umask 077 && mktemp "${arg}.XXXXXX")"
      if ! awk -v marker="$(avt_binary_wrapper_marker "$target")" '
        !done && /^# AVT_(OPENCODE_WRAPPER|BINARY_WRAPPER: .+)$/ { print marker; done = 1; next }
        { print }
      ' "$arg" > "$tmp"; then
        rm -f "$tmp"
        return 1
      fi
      if ! bash -n "$tmp"; then
        rm -f "$tmp"
        avt_err "El wrapper ${arg} corregido no pasa bash -n; no se modificó."
        return 1
      fi
      backup_file="$(avt_repair_backup_file "$arg" "wrapper-${target}")" || { rm -f "$tmp"; return 1; }
      chmod "$(stat -c '%a' "$arg")" "$tmp"
      mv "$tmp" "$arg"
      ;;
    *)
      return 1
      ;;
  esac
}

avt_repair_plan_lines_to_json() {
  local plan="$1"
  jq -R -s '
    split("\n")
    | map(select(length > 0))
    | map(split("\u001f") | {scope: .[0], action: .[1], target: .[2], arg: (.[3] // ""), detail: (.[4] // "")})
  ' <<< "$plan"
}

avt_repair_show_plan() {
  local plan="$1"
  local scope action target arg detail

  while IFS=$'\x1f' read -r scope action target arg detail; do
    [[ -n "$scope" ]] || continue
    if [[ "$scope" == "fix" ]]; then
      printf '  reparar  %s\n' "$detail"
    else
      printf '  aviso    %s\n' "$detail"
    fi
  done <<< "$plan"
}

avt_repair_run() {
  local assume_yes="${1:-false}"
  local dry_run="${2:-false}"
  local json="${3:-false}"
  local plan fix_count manual_count applied=0 scope action target arg detail rc=0 snapshot_id=""

  plan="$(avt_repair_plan)"
  fix_count="$(awk -F $'\037' '$1 == "fix" { count++ } END { print count + 0 }' <<< "$plan")"
  manual_count="$(awk -F $'\037' '$1 == "manual" { count++ } END { print count + 0 }' <<< "$plan")"

  if [[ "$dry_run" == "true" ]]; then
    if [[ "$json" == "true" ]]; then
      jq -n --argjson plan "$(avt_repair_plan_lines_to_json "$plan")" \
        '{mode: "dry-run", fixes: ($plan | map(select(.scope == "fix"))), notices: ($plan | map(select(.scope != "fix")))}'
    else
      avt_ui_section "Reparación segura (simulación)"
      if (( fix_count == 0 && manual_count == 0 )); then
        avt_ok "No se detectaron problemas reparables."
      else
        avt_repair_show_plan "$plan"
        avt_info "Simulación: usa --fix/avt repair sin --dry-run para aplicar estas reparaciones."
      fi
    fi
    return 0
  fi

  if (( fix_count == 0 )); then
    if [[ "$json" == "true" ]]; then
      jq -n --argjson plan "$(avt_repair_plan_lines_to_json "$plan")" \
        '{fixed: 0, repairs: [], notices: ($plan | map(select(.scope != "fix")))}'
    else
      if (( manual_count > 0 )); then
        avt_repair_show_plan "$plan"
      fi
      avt_ok "No hay reparaciones automáticas pendientes."
    fi
    return 0
  fi

  if [[ "$json" != "true" ]]; then
    avt_ui_section "Reparación segura"
    avt_repair_show_plan "$plan"
  fi

  local confirmed=0
  if ! AVT_ASSUME_YES="$assume_yes" avt_confirm "¿Aplicar ${fix_count} reparación(es) segura(s)?"; then
    confirmed=$?
    if (( confirmed == 2 )); then return 2; fi
    avt_info "Reparación cancelada."
    return 0
  fi

  snapshot_id="$(avt_snapshot_auto "repair")"
  while IFS=$'\x1f' read -r scope action target arg detail; do
    [[ "$scope" == "fix" ]] || continue
    if ! avt_repair_apply_entry "$action" "$target" "$arg"; then
      avt_err "No se pudo aplicar: ${detail}"
      avt_history_add "repair" fail "${detail}" "${snapshot_id:-}"
      return 1
    fi
    applied=$((applied + 1))
  done <<< "$plan"

  avt_history_add "repair" ok "${applied} reparación(es) aplicada(s)" "${snapshot_id:-}"
  if [[ "$json" == "true" ]]; then
    jq -n --argjson plan "$(avt_repair_plan_lines_to_json "$plan")" --argjson fixed "$applied" \
      '{fixed: $fixed, repairs: ($plan | map(select(.scope == "fix"))), notices: ($plan | map(select(.scope != "fix")))}'
  else
    avt_ok "Reparación completada: ${applied} cambio(s)."
    avt_ui_hint "Puedes deshacer con: avt rollback${snapshot_id:+ ${snapshot_id}}"
  fi
}

cmd_repair() {
  local dry_run="false" assume_yes="false" json="false" arg

  while (($#)); do
    arg="$1"; shift
    case "$arg" in
      --dry-run) dry_run="true" ;;
      --yes|-y) assume_yes="true" ;;
      --json) json="true" ;;
      --help|-h)
        printf 'Uso: avt repair [--dry-run] [--yes] [--json]\n'
        return 0 ;;
      *) avt_err "Opción desconocida para repair: ${arg}"; return 2 ;;
    esac
  done
  avt_repair_run "$assume_yes" "$dry_run" "$json"
}
