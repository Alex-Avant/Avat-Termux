#!/usr/bin/env bash
set -Eeuo pipefail

AVT_STATE_FILE="${AVT_CONFIG_DIR}/installed.json"
AVT_STATE_TYPES=(pkg tur_pkg termux_bin npm_global)

avt_state_init() {
  local tmp_file

  mkdir -p "$AVT_CONFIG_DIR"
  if [[ ! -f "$AVT_STATE_FILE" ]]; then
    tmp_file="$(umask 077 && mktemp "${AVT_STATE_FILE}.XXXXXX")"
    jq -n '{version:1,packages:{pkg:[],tur_pkg:[],termux_bin:[],npm_global:[]}}' > "$tmp_file"
    chmod 600 "$tmp_file"
    mv "$tmp_file" "$AVT_STATE_FILE"
  fi
  chmod 600 "$AVT_STATE_FILE"
}

avt_state_validate() {
  avt_state_init
  if ! jq -e '
    type == "object" and .version == 1 and (.packages | type == "object") and
    ((.packages.pkg | type) == "array" and
     (.packages.tur_pkg | type) == "array" and
     (.packages.termux_bin | type) == "array" and
     (.packages.npm_global | type) == "array")
  ' "$AVT_STATE_FILE" >/dev/null 2>&1; then
    avt_err "El registro de paquetes Avant no es válido: ${AVT_STATE_FILE}"
    return 1
  fi
}

avt_state_write() {
  local filter="$1"
  local type="$2"
  local name="$3"
  local tmp_file

  avt_state_validate || return 1
  tmp_file="$(umask 077 && mktemp "${AVT_STATE_FILE}.XXXXXX")"
  jq --arg t "$type" --arg n "$name" "$filter" "$AVT_STATE_FILE" > "$tmp_file"
  chmod 600 "$tmp_file"
  mv "$tmp_file" "$AVT_STATE_FILE"
}

avt_state_add() {
  local type="$1"
  local name="$2"

  case "$type" in
    pkg|tur_pkg|termux_bin|npm_global) ;;
    *) avt_err "Tipo de paquete desconocido: ${type}"; return 2 ;;
  esac
  [[ -n "$name" ]] || return 2
  avt_state_write '.packages[$t] = ((.packages[$t] // []) + [$n] | unique)' "$type" "$name"
}

avt_state_remove() {
  local type="$1"
  local name="$2"

  case "$type" in
    pkg|tur_pkg|termux_bin|npm_global) ;;
    *) avt_err "Tipo de paquete desconocido: ${type}"; return 2 ;;
  esac
  avt_state_write '.packages[$t] = ((.packages[$t] // []) | map(select(. != $n)))' "$type" "$name"
}

avt_state_has() {
  local type="$1"
  local name="$2"

  avt_state_validate || return 1
  jq -e --arg t "$type" --arg n "$name" '((.packages[$t] // []) | index($n)) != null' "$AVT_STATE_FILE" >/dev/null
}

avt_state_entries() {
  local type="$1"

  avt_state_validate || return 1
  jq -r --arg t "$type" '(.packages[$t] // [])[]' "$AVT_STATE_FILE"
}

avt_state_find_type() {
  local name="$1"
  local type

  for type in "${AVT_STATE_TYPES[@]}"; do
    if avt_state_has "$type" "$name"; then
      printf '%s\n' "$type"
      return 0
    fi
  done
  return 1
}

avt_source_label() {
  case "$1" in
    pkg)        printf 'pkg\n' ;;
    tur_pkg)    printf 'TUR\n' ;;
    termux_bin) printf 'Termux\n' ;;
    npm_global) printf 'NPM\n' ;;
    *)          printf '%s\n' "$1" ;;
  esac
}

avt_registry_manifest_for() {
  local type="$1"
  local name="$2"
  local manifest

  for manifest in "${AVT_ROOT}"/registry/*.json; do
    [[ -f "$manifest" ]] || continue
    if jq -e --arg t "$type" --arg n "$name" \
      '((.[$t] // [])[]? | select(.name == $n))' "$manifest" >/dev/null 2>&1; then
      printf '%s\n' "$manifest"
      return 0
    fi
  done
  return 1
}

avt_registry_description() {
  local type="$1"
  local name="$2"
  local manifest

  manifest="$(avt_registry_manifest_for "$type" "$name" || true)"
  if [[ -n "$manifest" ]]; then
    jq -r --arg t "$type" --arg n "$name" \
      '((.[$t] // [])[]? | select(.name == $n) | .desc // "")' "$manifest"
  fi
}

avt_is_protected_package() {
  local candidate="$1"
  local protected

  for protected in git jq curl gum fzf; do
    [[ "$candidate" == "$protected" ]] && return 0
  done
  return 1
}

avt_package_is_installed() {
  local type="$1"
  local name="$2"
  local status

  case "$type" in
    pkg|tur_pkg)
      command -v dpkg-query >/dev/null 2>&1 || return 1
      status="$(dpkg-query -W -f='${db:Status-Status}' "$name" 2>/dev/null || true)"
      [[ "$status" == "installed" ]]
      ;;
    npm_global)
      command -v npm >/dev/null 2>&1 || return 1
      npm list -g --depth=0 "$name" >/dev/null 2>&1
      ;;
    termux_bin)
      local wrapper="${AVT_PREFIX}/bin/${name}"
      [[ -f "$wrapper" && ! -L "$wrapper" ]] && grep -Fq '# AVT_OPENCODE_WRAPPER' "$wrapper"
      ;;
    *)
      return 1
      ;;
  esac
}

avt_managed_entries() {
  local group="${1:-}"
  local type name manifest manifest_group desc

  avt_state_validate || return 1
  for type in "${AVT_STATE_TYPES[@]}"; do
    while IFS= read -r name; do
      [[ -n "$name" ]] || continue
      manifest="$(avt_registry_manifest_for "$type" "$name" || true)"
      if [[ -n "$manifest" ]]; then
        manifest_group="$(jq -r '.group // ""' "$manifest")"
        [[ -z "$group" || "$manifest_group" == "$group" ]] || continue
        desc="$(avt_registry_description "$type" "$name")"
      else
        desc="registrado sin descripción"
      fi
      printf '%s\t%s\t%s\n' "$type" "$name" "$desc"
    done < <(avt_state_entries "$type")
  done
}

avt_select_managed_items() {
  local label="$1"
  local assume_yes="${2:-false}"
  local group="${3:-}"
  local records_text record type name desc selected answer index entry
  local -a records=() entries=()

  records_text="$(avt_managed_entries "$group")"
  [[ -n "$records_text" ]] || return 0
  mapfile -t records <<< "$records_text"

  if [[ "$assume_yes" == "true" ]]; then
    for record in "${records[@]}"; do
      IFS=$'\t' read -r type name _ <<< "$record"
      printf '%s\t%s\n' "$type" "$name"
    done
    return 0
  fi

  if ! avt_has_tty; then
    avt_err "No hay selección interactiva disponible. Usa --yes o ejecútalo desde una terminal."
    return 1
  fi

  for record in "${records[@]}"; do
    IFS=$'\t' read -r type name desc <<< "$record"
    entries+=("${name} — ${desc} [$(avt_source_label "$type")]")
  done

  if ! avt_has gum; then
    index=0
    for entry in "${entries[@]}"; do
      if IFS= read -r -p "¿Seleccionar ${entry}? [y/N] " answer </dev/tty \
        && [[ "$answer" =~ ^[Yy]([Ee][Ss])?$ ]]; then
        IFS=$'\t' read -r type name _ <<< "${records[$index]}"
        printf '%s\t%s\n' "$type" "$name"
      fi
      index=$((index + 1))
    done
    return 0
  fi

  avt_info "${label} (Tab o Ctrl+Espacio para marcar; Enter para confirmar):" >&2
  selected="$(printf '%s\n' "${entries[@]}" | gum choose --no-limit || true)"
  index=0
  for entry in "${entries[@]}"; do
    if grep -Fqx -- "$entry" <<< "$selected"; then
      IFS=$'\t' read -r type name _ <<< "${records[$index]}"
      printf '%s\t%s\n' "$type" "$name"
    fi
    index=$((index + 1))
  done
}

avt_confirm() {
  local prompt="$1"
  local answer

  case "${AVT_ASSUME_YES:-0}" in
    1|true|yes) return 0 ;;
  esac
  if avt_has gum && avt_has_tty; then
    gum confirm "$prompt"
    return $?
  fi
  if ! avt_has_tty; then
    avt_err "Se requiere confirmación interactiva; usa --yes de forma explícita."
    return 2
  fi
  if IFS= read -r -p "${prompt} [y/N] " answer </dev/tty \
    && [[ "$answer" =~ ^[Yy]([Ee][Ss])?$ ]]; then
    return 0
  fi
  return 1
}

avt_list() {
  local group="${1:-}"
  local manifest manifest_group description type name selected registered installed status

  avt_state_validate || return 1
  if [[ -n "$group" && ! -f "${AVT_ROOT}/registry/${group}.json" ]]; then
    avt_err "No existe el grupo: ${group}"
    return 1
  fi

  avt_info "Inventario de Avant Termux"
  for manifest in "${AVT_ROOT}"/registry/*.json; do
    [[ -f "$manifest" ]] || continue
    manifest_group="$(jq -r '.group // ""' "$manifest")"
    [[ -z "$group" || "$manifest_group" == "$group" ]] || continue
    printf '\n[%s] %s\n' "$manifest_group" "$(jq -r '.description // ""' "$manifest")"

    for type in "${AVT_STATE_TYPES[@]}"; do
      while IFS=$'\t' read -r name description; do
        [[ -n "$name" ]] || continue
        if avt_state_has "$type" "$name"; then registered="gestionado"; else registered="externo"; fi
        if avt_package_is_installed "$type" "$name"; then installed="instalado"; else installed="no detectado"; fi
        if [[ "$registered" == "gestionado" ]]; then
          status="gestionado por Avant (${installed})"
        elif [[ "$installed" == "instalado" ]]; then
          status="detectado, no gestionado por Avant"
        else
          status="no instalado"
        fi
        printf '  %-24s %-8s %-40s %s\n' "$name" "$(avt_source_label "$type")" "$description" "$status"
      done < <(jq -r --arg t "$type" '((.[$t] // [])[]? | [.name, (.desc // "")] | @tsv)' "$manifest")
      unset name description
    done
  done
}
