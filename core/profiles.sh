#!/usr/bin/env bash
set -Eeuo pipefail

avt_profile_names_json() {
  if (( $# == 0 )); then
    printf '[]\n'
  else
    printf '%s\n' "$@" | jq -R . | jq -s .
  fi
}

avt_profile_export_json() {
  local manifest group type name
  local groups='{}'
  local shell_setup="false" font_installed="false"
  local ui_mode node_heap
  local -a names=()
  local json_array

  avt_state_validate || return 1
  ui_mode="$(avt_config_get "ui_mode" "guided")"
  if [[ "$ui_mode" != "guided" && "$ui_mode" != "expert" ]]; then
    ui_mode="guided"
  fi
  node_heap="$(avt_calc_node_ram_mb)"

  if [[ -f "${HOME}/.zshrc" ]] && grep -Fq '# >>> avt:shell-theme >>>' "${HOME}/.zshrc"; then
    shell_setup="true"
  fi
  if [[ -f "${HOME}/.termux/font.ttf" ]]; then
    font_installed="true"
  fi

  for manifest in "${AVT_ROOT}"/registry/*.json; do
    [[ -f "$manifest" ]] || continue
    group="$(jq -r '.group // ""' "$manifest")"
    if [[ -z "$group" ]]; then
      group="$(basename "$manifest" .json)"
    fi
    local group_total=0
    local pkg_json='[]' tur_json='[]' bin_json='[]' npm_json='[]'
    for type in "${AVT_STATE_TYPES[@]}"; do
      names=()
      while IFS= read -r name; do
        [[ -n "$name" ]] || continue
        if jq -e --arg t "$type" --arg n "$name" \
          '((.[$t] // [])[]? | select(.name == $n))' "$manifest" >/dev/null 2>&1; then
          names+=("$name")
        fi
      done < <(avt_state_entries "$type")
      json_array="$(avt_profile_names_json "${names[@]}")"
      case "$type" in
        pkg)        pkg_json="$json_array" ;;
        tur_pkg)    tur_json="$json_array" ;;
        termux_bin) bin_json="$json_array" ;;
        npm_global) npm_json="$json_array" ;;
      esac
      group_total=$((group_total + ${#names[@]}))
    done
    if (( group_total > 0 )); then
      groups="$(jq \
        --arg g "$group" \
        --argjson pkg "$pkg_json" \
        --argjson tur "$tur_json" \
        --argjson bin "$bin_json" \
        --argjson npm "$npm_json" \
        '.[$g] = {pkg:$pkg, tur_pkg:$tur, termux_bin:$bin, npm_global:$npm}' <<< "$groups")"
    fi
  done

  jq -n \
    --arg ts "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    --arg version "${AVT_VERSION:-}" \
    --arg ui_mode "$ui_mode" \
    --argjson node_heap "$node_heap" \
    --argjson shell_setup "$shell_setup" \
    --argjson font_installed "$font_installed" \
    --argjson groups "$groups" \
    '{
      schema: "avant-profile",
      version: 1,
      created_at: $ts,
      avt_version: $version,
      settings: {ui_mode: $ui_mode, node_heap_mb: $node_heap},
      shell: {setup: $shell_setup, font: $font_installed},
      groups: $groups
    }'
}

avt_profile_validate() {
  local file="$1"
  if [[ ! -f "$file" ]]; then
    avt_err "No existe el perfil: ${file}"
    return 1
  fi
  if ! jq -e '
    type == "object" and .schema == "avant-profile" and .version == 1 and
    (.groups | type == "object") and
    (.groups | to_entries | all(
      .value | type == "object" and
      ((.pkg // []) | type == "array") and
      ((.tur_pkg // []) | type == "array") and
      ((.termux_bin // []) | type == "array") and
      ((.npm_global // []) | type == "array") and
      (([(.pkg // [])[], (.tur_pkg // [])[], (.termux_bin // [])[], (.npm_global // [])[]])
        | all(type == "string" and test("^[A-Za-z0-9@._+/-]+$")))
    ))
  ' "$file" >/dev/null 2>&1; then
    avt_ui_error_box "Perfil Avant inválido" "Archivo: ${file}" "Usa un perfil generado con: avt export"
    return 1
  fi
}

# Devuelve líneas TSV: acción, grupo, tipo, nombre, descripción.
avt_profile_plan() {
  local file="$1"
  local group type name desc manifest action
  local -a names=()

  avt_profile_validate "$file" || return 1
  avt_state_validate || return 1

  while IFS= read -r group; do
    [[ -n "$group" ]] || continue
    manifest="${AVT_ROOT}/registry/${group}.json"
    for type in "${AVT_STATE_TYPES[@]}"; do
      mapfile -t names < <(jq -r --arg g "$group" --arg t "$type" '.groups[$g][$t] // [] | .[]' "$file")
      for name in "${names[@]}"; do
        [[ -n "$name" ]] || continue
        if [[ ! -f "$manifest" ]] || ! jq -e --arg t "$type" --arg n "$name" \
          '((.[$t] // [])[]? | select(.name == $n))' "$manifest" >/dev/null 2>&1; then
          printf 'unknown\t%s\t%s\t%s\t%s\n' "$group" "$type" "$name" "no existe en los manifiestos"
          continue
        fi
        desc="$(jq -r --arg t "$type" --arg n "$name" \
          '((.[$t] // [])[]? | select(.name == $n) | .desc // "")' "$manifest")"
        if avt_state_has "$type" "$name"; then
          if avt_package_is_installed "$type" "$name"; then
            action="ok"
          else
            action="install"
          fi
        elif avt_package_is_installed "$type" "$name"; then
          action="adopt"
        else
          action="install"
        fi
        printf '%s\t%s\t%s\t%s\t%s\n' "$action" "$group" "$type" "$name" "$desc"
      done
    done
  done < <(jq -r '.groups | keys[]' "$file")

  # Herramientas gestionadas actualmente que no forman parte del perfil.
  local mtype mname mgroup mdesc mmanifest in_profile
  while IFS=$'\t' read -r mtype mname mdesc; do
    [[ -n "$mtype" ]] || continue
    mmanifest="$(avt_registry_manifest_for "$mtype" "$mname" || true)"
    if [[ -n "$mmanifest" ]]; then
      mgroup="$(jq -r '.group // ""' "$mmanifest")"
    else
      mgroup=""
    fi
    in_profile="$(jq -r --arg g "$mgroup" --arg t "$mtype" --arg n "$mname" \
      '[.groups[$g][$t] // [] | .[] | select(. == $n)] | length' "$file")"
    if [[ "$in_profile" == "0" ]]; then
      printf 'extra\t%s\t%s\t%s\t%s\n' "$mgroup" "$mtype" "$mname" "$mdesc"
    fi
  done < <(avt_managed_entries)
}

avt_profile_apply() {
  local file="$1"
  local assume_yes="${2:-false}"
  local dry_run="${3:-false}"
  local plan action group type name desc
  local -a unknown_lines=() adopt_lines=() install_lines=() ok_lines=() extra_lines=()
  local status=0 snapshot_id="" tmp_root=""

  plan="$(avt_profile_plan "$file")" || return 1
  if [[ -n "$plan" ]]; then
    while IFS=$'\t' read -r action group type name desc; do
      [[ -n "$action" ]] || continue
      case "$action" in
        unknown) unknown_lines+=("${group}"$'\t'"${type}"$'\t'"${name}") ;;
        adopt)   adopt_lines+=("${group}"$'\t'"${type}"$'\t'"${name}") ;;
        install) install_lines+=("${group}"$'\t'"${type}"$'\t'"${name}") ;;
        ok)      ok_lines+=("${group}"$'\t'"${type}"$'\t'"${name}") ;;
        extra)   extra_lines+=("${group}"$'\t'"${type}"$'\t'"${name}") ;;
      esac
    done <<< "$plan"
  fi

  avt_ui_section "Perfil Avant → ${file}"
  if (( ${#unknown_lines[@]} > 0 )); then
    avt_err "El perfil contiene herramientas que no existen en los manifiestos actuales:"
    local u_group u_type u_name
    for action in "${unknown_lines[@]}"; do
      IFS=$'\t' read -r u_group u_type u_name <<< "$action"
      printf '  %s [%s/%s]\n' "$u_name" "$u_group" "$u_type"
    done
    return 1
  fi

  printf '  Ya gestionadas : %d\n' "${#ok_lines[@]}"
  printf '  Por adoptar    : %d\n' "${#adopt_lines[@]}"
  printf '  Por instalar   : %d\n' "${#install_lines[@]}"
  printf '  Extras actuales: %d (se conservan)\n' "${#extra_lines[@]}"

  local line l_type l_name l_group
  if (( ${#adopt_lines[@]} > 0 )); then
    printf '  Adoptar (ya instaladas):\n'
    for line in "${adopt_lines[@]}"; do
      IFS=$'\t' read -r l_group l_type l_name <<< "$line"
      printf '    %-24s %s\n' "$l_name" "$(avt_source_label "$l_type")"
    done
  fi
  if (( ${#install_lines[@]} > 0 )); then
    printf '  Instalar:\n'
    for line in "${install_lines[@]}"; do
      IFS=$'\t' read -r l_group l_type l_name <<< "$line"
      printf '    %-24s %s [%s]\n' "$l_name" "$(avt_source_label "$l_type")" "$l_group"
    done
  fi

  local desired_ui desired_heap shell_setup shell_font
  desired_ui="$(jq -r '.settings.ui_mode // ""' "$file")"
  desired_heap="$(jq -r '.settings.node_heap_mb // ""' "$file")"
  shell_setup="$(jq -r '.shell.setup // false' "$file")"
  shell_font="$(jq -r '.shell.font // false' "$file")"
  if [[ "$desired_ui" == "guided" || "$desired_ui" == "expert" ]]; then
    printf '  Ajustes        : modo UI=%s' "$desired_ui"
  else
    printf '  Ajustes        :'
  fi
  if [[ "$desired_heap" =~ ^[0-9]+$ ]]; then
    printf ' · heap Node=%s MB' "$desired_heap"
  fi
  if [[ "$shell_setup" == "true" || "$shell_font" == "true" ]]; then
    printf ' · shell=%s · fuente=%s' "$shell_setup" "$shell_font"
  fi
  printf '\n'

  if [[ "$dry_run" == "true" ]]; then
    avt_info "Simulación completada; no se modificó nada."
    return 0
  fi

  local confirmed=0
  if ! AVT_ASSUME_YES="$assume_yes" avt_confirm "¿Aplicar este perfil?"; then
    confirmed=$?
    if (( confirmed == 2 )); then return 2; fi
    avt_info "Aplicación cancelada."
    return 0
  fi

  snapshot_id="$(avt_snapshot_auto "apply:$(basename "$file")")"

  for line in "${adopt_lines[@]}"; do
    IFS=$'\t' read -r l_group l_type l_name <<< "$line"
    if ! avt_state_add "$l_type" "$l_name" "" true; then
      avt_history_add "apply" fail "profile=${file}; adopt ${l_name}" "${snapshot_id:-}"
      return 1
    fi
    avt_ok "Adoptada: ${l_name}"
  done

  if [[ "$desired_ui" == "guided" || "$desired_ui" == "expert" ]]; then
    avt_config_set "ui_mode" "$desired_ui"
  fi
  if [[ "$desired_heap" =~ ^[0-9]+$ ]] && (( desired_heap >= 512 && desired_heap <= 2048 )); then
    avt_env_inject "runtime" "export NODE_OPTIONS=\"--max-old-space-size=${desired_heap}\""
  fi

  if [[ "$shell_setup" == "true" || "$shell_font" == "true" ]]; then
    if [[ "$shell_setup" == "true" ]]; then
      if avt_has zsh && avt_has git; then
        if ! avt_shell_setup; then
          status=1
        fi
      else
        avt_warn "Perfil pide Zsh, pero faltan zsh/git; ejecuta: avt install shell"
      fi
    fi
    if [[ "$shell_font" == "true" && ! -f "${HOME}/.termux/font.ttf" ]]; then
      if [[ -f "${AVT_ROOT}/assets/fonts/MesloLGS NF Regular.ttf" ]]; then
        if ! avt_shell_font_install; then
          status=1
        fi
      fi
    fi
  fi

  tmp_root="$(mktemp -d)"
  mkdir -p "${tmp_root}/registry"
  local install_group pkg_json tur_json bin_json npm_json
  while IFS= read -r install_group; do
    [[ -n "$install_group" ]] || continue
    local manifest="${AVT_ROOT}/registry/${install_group}.json"
    local pkg_names=() tur_names=() bin_names=() npm_names=()
    while IFS=$'\t' read -r group type name; do
      [[ -n "$group" ]] || continue
      [[ "$group" == "$install_group" ]] || continue
      case "$type" in
        pkg)        pkg_names+=("$name") ;;
        tur_pkg)    tur_names+=("$name") ;;
        termux_bin) bin_names+=("$name") ;;
        npm_global) npm_names+=("$name") ;;
      esac
    done < <(printf '%s\n' "${install_lines[@]}")
    pkg_json="$(avt_profile_names_json "${pkg_names[@]}")"
    tur_json="$(avt_profile_names_json "${tur_names[@]}")"
    bin_json="$(avt_profile_names_json "${bin_names[@]}")"
    npm_json="$(avt_profile_names_json "${npm_names[@]}")"
    jq --argjson pkg "$pkg_json" \
       --argjson tur "$tur_json" \
       --argjson bin "$bin_json" \
       --argjson npm "$npm_json" '
      {
        group: .group,
        description: (.description // ""),
        requires_glibc: (.requires_glibc // false),
        pkg: ((.pkg // []) | map(select(.name as $n | $pkg | index($n)))),
        tur_pkg: ((.tur_pkg // []) | map(select(.name as $n | $tur | index($n)))),
        termux_bin: ((.termux_bin // []) | map(select(.name as $n | $bin | index($n)))),
        npm_global: ((.npm_global // []) | map(select(.name as $n | $npm | index($n))))
      }
    ' "$manifest" > "${tmp_root}/registry/${install_group}.json"
    if ! AVT_ROOT="$tmp_root" cmd_install --yes "$install_group"; then
      status=1
      break
    fi
  done < <(printf '%s\n' "${install_lines[@]}" | awk -F'\t' 'NF >= 3 {print $1}' | sort -u)
  rm -rf "$tmp_root"

  if (( status != 0 )); then
    avt_history_add "apply" fail "profile=${file}; instalación incompleta" "${snapshot_id:-}"
    avt_err "El perfil se aplicó parcialmente. Revisa el error e inténtalo de nuevo."
    return 1
  fi

  avt_history_add "apply" ok "profile=${file}; adopt=${#adopt_lines[@]} install=${#install_lines[@]}" "${snapshot_id:-}"
  avt_ok "Perfil aplicado correctamente."
  avt_ui_hint "Revisa el estado con: avt status · avt list --wide"
}
