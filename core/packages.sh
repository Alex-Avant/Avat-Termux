#!/usr/bin/env bash
set -Eeuo pipefail

AVT_STATE_FILE="${AVT_CONFIG_DIR}/installed.json"
AVT_STATE_TYPES=(pkg tur_pkg termux_bin npm_global)
declare -A AVT_NPM_BATCH=()
AVT_NPM_BATCH_MODE="none"

avt_npm_batch_reset() {
  AVT_NPM_BATCH_MODE="none"
  AVT_NPM_BATCH=()
}

avt_npm_batch_load() {
  local out pkg

  avt_npm_batch_reset
  command -v npm >/dev/null 2>&1 || return 0
  if out="$(npm list -g --depth=0 --json 2>/dev/null)" \
    && [[ -n "$out" ]] \
    && jq -e '.dependencies | type == "object"' <<< "$out" >/dev/null 2>&1; then
    AVT_NPM_BATCH_MODE="batch"
    while IFS= read -r pkg; do
      [[ -n "$pkg" ]] && AVT_NPM_BATCH["$pkg"]=1
    done < <(jq -r '.dependencies // {} | keys[]' <<< "$out")
  else
    AVT_NPM_BATCH_MODE="fallback"
  fi
}

avt_npm_installed() {
  local name="$1"
  case "$AVT_NPM_BATCH_MODE" in
    batch)
      [[ -n "${AVT_NPM_BATCH[$name]:-}" ]]
      ;;
    *)
      command -v npm >/dev/null 2>&1 && npm list -g --depth=0 "$name" >/dev/null 2>&1
      ;;
  esac
}

avt_state_now() {
  date -u +%Y-%m-%dT%H:%M:%SZ
}

avt_state_migrate_v1() {
  local tmp_file ts
  ts="$(avt_state_now)"
  tmp_file="$(umask 077 && mktemp "${AVT_STATE_FILE}.XXXXXX")"
  if ! jq --arg ts "$ts" '
    .version = 2
    | .updated_at = $ts
    | .packages = ((.packages // {})
        | with_entries(
            .key as $type
            | .value = (reduce ((.value // [])[]) as $name ({};
                .[$name] = {
                  installed_at: $ts,
                  updated_at: $ts,
                  source: $type,
                  version: "",
                  group: "",
                  adopted: false,
                  migrated: true
                }))
          ))
    | .packages = ({pkg: {}, tur_pkg: {}, termux_bin: {}, npm_global: {}} + .packages)
    | .packages |= with_entries(select(.key == "pkg" or .key == "tur_pkg" or .key == "termux_bin" or .key == "npm_global"))
  ' "$AVT_STATE_FILE" > "$tmp_file"; then
    rm -f "$tmp_file"
    return 1
  fi
  chmod 600 "$tmp_file"
  mv "$tmp_file" "$AVT_STATE_FILE"
}

avt_state_init() {
  local tmp_file version

  mkdir -p "$AVT_CONFIG_DIR"
  if [[ ! -f "$AVT_STATE_FILE" ]]; then
    tmp_file="$(umask 077 && mktemp "${AVT_STATE_FILE}.XXXXXX")"
    jq -n --arg ts "$(avt_state_now)" \
      '{version:2,updated_at:$ts,packages:{pkg:{},tur_pkg:{},termux_bin:{},npm_global:{}}}' > "$tmp_file"
    chmod 600 "$tmp_file"
    mv "$tmp_file" "$AVT_STATE_FILE"
    return 0
  fi

  chmod 600 "$AVT_STATE_FILE" 2>/dev/null || true
  version="$(jq -r '.version // empty' "$AVT_STATE_FILE" 2>/dev/null || true)"
  if [[ "$version" == "1" ]]; then
    avt_state_migrate_v1
  fi
}

avt_state_validate() {
  avt_state_init
  if ! jq -e '
    def validmap: type == "object" and (to_entries | all(.value | type == "object"));
    type == "object" and .version == 2 and (.packages | type == "object") and
    ((.packages.pkg | validmap) and
     (.packages.tur_pkg | validmap) and
     (.packages.termux_bin | validmap) and
     (.packages.npm_global | validmap))
  ' "$AVT_STATE_FILE" >/dev/null 2>&1; then
    avt_err "El registro de paquetes Avant no es válido: ${AVT_STATE_FILE}"
    return 1
  fi
}

avt_state_write() {
  local filter="$1"
  local type="$2"
  local name="$3"
  local extra="${4:-}"
  local tmp_file ts

  [[ -n "$extra" ]] || extra='{}'

  avt_state_validate || return 1
  ts="$(avt_state_now)"
  tmp_file="$(umask 077 && mktemp "${AVT_STATE_FILE}.XXXXXX")"
  if ! jq --arg t "$type" --arg n "$name" --arg ts "$ts" --argjson extra "$extra" "$filter" "$AVT_STATE_FILE" > "$tmp_file"; then
    rm -f "$tmp_file"
    return 1
  fi
  chmod 600 "$tmp_file"
  mv "$tmp_file" "$AVT_STATE_FILE"
}

avt_state_add() {
  local type="$1"
  local name="$2"
  local version="${3:-}"
  local adopted="${4:-false}"
  local group="" manifest

  case "$type" in
    pkg|tur_pkg|termux_bin|npm_global) ;;
    *) avt_err "Tipo de paquete desconocido: ${type}"; return 2 ;;
  esac
  [[ -n "$name" ]] || return 2
  [[ "$adopted" == "true" ]] || adopted="false"

  manifest="$(avt_registry_manifest_for "$type" "$name" || true)"
  if [[ -n "$manifest" ]]; then
    group="$(jq -r '.group // ""' "$manifest" 2>/dev/null || true)"
  fi

  avt_state_write '
    .packages[$t][$n] = (
      ((.packages[$t][$n] // {}) + {
        source: $t,
        version: $extra.version,
        group: $extra.group,
        adopted: $extra.adopted,
        updated_at: $ts
      })
      | .installed_at = (if (.installed_at // "") == "" then $ts else .installed_at end)
    )
    | .updated_at = $ts
  ' "$type" "$name" \
    "$(jq -cn --arg version "$version" --arg group "$group" --argjson adopted "$adopted" \
      '{version:$version,group:$group,adopted:$adopted}')"
}

avt_state_remove() {
  local type="$1"
  local name="$2"

  case "$type" in
    pkg|tur_pkg|termux_bin|npm_global) ;;
    *) avt_err "Tipo de paquete desconocido: ${type}"; return 2 ;;
  esac
  avt_state_write '
    .packages[$t] = ((.packages[$t] // {}) | del(.[$n]))
    | .updated_at = $ts
  ' "$type" "$name"
}

avt_state_has() {
  local type="$1"
  local name="$2"

  avt_state_validate || return 1
  jq -e --arg t "$type" --arg n "$name" '((.packages[$t] // {}) | has($n))' "$AVT_STATE_FILE" >/dev/null
}

avt_state_entries() {
  local type="$1"

  avt_state_validate || return 1
  jq -r --arg t "$type" '(.packages[$t] // {}) | keys[]' "$AVT_STATE_FILE"
}

avt_state_summary_json() {
  avt_state_validate || return 1
  jq -c '
    {
      pkg: ((.packages.pkg // {}) | keys),
      tur_pkg: ((.packages.tur_pkg // {}) | keys),
      termux_bin: ((.packages.termux_bin // {}) | keys),
      npm_global: ((.packages.npm_global // {}) | keys)
    }
  ' "$AVT_STATE_FILE"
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

avt_binary_wrapper_marker() {
  local name="$1"
  if [[ "$name" == "opencode" ]]; then
    printf '# AVT_OPENCODE_WRAPPER\n'
  else
    printf '# AVT_BINARY_WRAPPER: %s\n' "$name"
  fi
}

avt_is_managed_wrapper() {
  local wrapper="$1"
  local name="${2:-}"
  [[ -f "$wrapper" && ! -L "$wrapper" ]] || return 1
  if [[ -n "$name" ]]; then
    grep -Fqx "$(avt_binary_wrapper_marker "$name")" "$wrapper"
  else
    grep -Eq '^# AVT_(OPENCODE_WRAPPER|BINARY_WRAPPER: .+)$' "$wrapper"
  fi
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
      avt_npm_installed "$name"
      ;;
    termux_bin)
      local wrapper="${AVT_PREFIX}/bin/${name}"
      avt_is_managed_wrapper "$wrapper" "$name"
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
        [[ -z "$group" ]] || continue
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

avt_display_width() {
  local width=""

  if avt_has tput && avt_has_tty; then
    width="$(tput cols 2>/dev/null || true)"
  fi
  [[ "$width" =~ ^[0-9]+$ ]] || width="${COLUMNS:-80}"
  [[ "$width" =~ ^[0-9]+$ ]] || width=80
  (( width < 36 )) && width=36
  (( width > 120 )) && width=120
  printf '%d\n' "$width"
}

avt_truncate() {
  local text="${1//$'\t'/ }"
  local max="$2"

  (( max < 4 )) && max=4
  if (( ${#text} > max )); then
    printf '%s..' "${text:0:max - 2}"
  else
    printf '%s' "$text"
  fi
}

avt_status_code() {
  local type="$1"
  local name="$2"

  if avt_state_has "$type" "$name"; then
    if avt_package_is_installed "$type" "$name"; then printf 'Avant\n'; else printf 'Avant*\n'; fi
  elif avt_package_is_installed "$type" "$name"; then
    printf 'Externo\n'
  else
    printf 'Falta\n'
  fi
}

avt_status_code_machine() {
  case "$1" in
    Avant)   printf 'managed\n' ;;
    'Avant*') printf 'stale\n' ;;
    Externo) printf 'external\n' ;;
    Falta)   printf 'missing\n' ;;
    *)       printf '%s\n' "$1" ;;
  esac
}

avt_status_description() {
  local type="$1"
  local name="$2"

  if avt_state_has "$type" "$name"; then
    if avt_package_is_installed "$type" "$name"; then
      printf 'gestionado por Avant (instalado)\n'
    else
      printf 'registrado por Avant, no detectado\n'
    fi
  elif avt_package_is_installed "$type" "$name"; then
    printf 'detectado, no gestionado por Avant\n'
  else
    printf 'no instalado\n'
  fi
}

avt_registry_type_for() {
  local name="$1"
  local group="${2:-}"
  local type manifest manifest_group

  for type in "${AVT_STATE_TYPES[@]}"; do
    manifest="$(avt_registry_manifest_for "$type" "$name" || true)"
    [[ -n "$manifest" ]] || continue
    manifest_group="$(jq -r '.group // ""' "$manifest")"
    [[ -z "$group" || "$manifest_group" == "$group" ]] || continue
    printf '%s\n' "$type"
    return 0
  done
  return 1
}

avt_candidate_entries() {
  local group="${1:-}"
  local manifest manifest_group type name description

  avt_state_validate || return 1
  for manifest in "${AVT_ROOT}"/registry/*.json; do
    [[ -f "$manifest" ]] || continue
    manifest_group="$(jq -r '.group // ""' "$manifest")"
    [[ -z "$group" || "$manifest_group" == "$group" ]] || continue
    for type in "${AVT_STATE_TYPES[@]}"; do
      while IFS=$'\t' read -r name description; do
        [[ -n "$name" ]] || continue
        avt_state_has "$type" "$name" && continue
        avt_package_is_installed "$type" "$name" || continue
        printf '%s\t%s\t%s\n' "$type" "$name" "$description"
      done < <(jq -r --arg t "$type" '((.[$t] // [])[]? | [.name, (.desc // "")] | @tsv)' "$manifest")
    done
  done
}

avt_reconcile_entries() {
  local group="${1:-}"
  local type name manifest manifest_group description

  avt_state_validate || return 1
  for type in "${AVT_STATE_TYPES[@]}"; do
    while IFS= read -r name; do
      [[ -n "$name" ]] || continue
      manifest="$(avt_registry_manifest_for "$type" "$name" || true)"
      [[ -n "$manifest" ]] || continue
      manifest_group="$(jq -r '.group // ""' "$manifest")"
      [[ -z "$group" || "$manifest_group" == "$group" ]] || continue
      if ! avt_package_is_installed "$type" "$name"; then
        description="$(avt_registry_description "$type" "$name")"
        printf '%s\t%s\t%s\n' "$type" "$name" "$description"
      fi
    done < <(avt_state_entries "$type")
  done
}

avt_select_records() {
  local label="$1"
  local assume_yes="${2:-false}"
  local records_text="$3"
  local record type name description entry selected answer index
  local -a records=() entries=()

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
    IFS=$'\t' read -r type name description <<< "$record"
    entries+=("${name} — ${description} [$(avt_source_label "$type")]")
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

avt_list() {
  local group="${1:-}"
  local wide="${2:-false}"
  local manifest manifest_group description type name listed_name source status managed installed
  local width name_width description_width

  avt_state_validate || return 1
  if [[ -n "$group" && ! -f "${AVT_ROOT}/registry/${group}.json" ]]; then
    avt_err "No existe el grupo: ${group}"
    return 1
  fi
  avt_npm_batch_load

  width="$(avt_display_width)"
  name_width=24
  description_width=0
  if (( width < 60 )); then
    name_width=$((width - 20))
    (( name_width < 12 )) && name_width=12
  elif [[ "$wide" == "true" ]]; then
    description_width=$((width - 42))
    (( description_width < 12 )) && description_width=12
    (( name_width > width / 4 )) && name_width=$((width / 4))
  fi

  avt_info "Inventario de Avant Termux"
  if (( width < 60 )); then
    printf '  Avant*=registrado; no detectado\n'
  fi

  for manifest in "${AVT_ROOT}"/registry/*.json; do
    [[ -f "$manifest" ]] || continue
    manifest_group="$(jq -r '.group // ""' "$manifest")"
    [[ -z "$group" || "$manifest_group" == "$group" ]] || continue
    if [[ "$wide" == "true" ]]; then
      printf '\n[%s] %s\n' "$manifest_group" "$(avt_truncate "$(jq -r '.description // ""' "$manifest")" "$width")"
    else
      printf '\n[%s]\n' "$manifest_group"
    fi

    for type in "${AVT_STATE_TYPES[@]}"; do
      while IFS=$'\t' read -r listed_name description; do
        [[ -n "$listed_name" ]] || continue
        name="$(avt_truncate "$listed_name" "$name_width")"
        source="$(avt_truncate "$(avt_source_label "$type")" 8)"
        managed=false
        if avt_state_has "$type" "$listed_name"; then managed=true; fi
        installed=false
        if [[ "$type" == "npm_global" ]]; then
          if avt_npm_installed "$listed_name"; then installed=true; fi
        elif avt_package_is_installed "$type" "$listed_name"; then
          installed=true
        fi
        if [[ "$wide" == "true" ]]; then
          if [[ "$managed" == "true" && "$installed" == "true" ]]; then
            status="gestionado por Avant (instalado)"
          elif [[ "$managed" == "true" ]]; then
            status="registrado por Avant, no detectado"
          elif [[ "$installed" == "true" ]]; then
            status="detectado, no gestionado por Avant"
          else
            status="no instalado"
          fi
          printf '  %-*s %-*s %s\n' "$name_width" "$name" 8 "$source" "$(avt_truncate "$description" "$description_width")"
          printf '    %s\n' "$status"
        else
          if [[ "$managed" == "true" && "$installed" == "true" ]]; then
            status="Avant"
          elif [[ "$managed" == "true" ]]; then
            status="Avant*"
          elif [[ "$installed" == "true" ]]; then
            status="Externo"
          else
            status="Falta"
          fi
          printf '  %-*s %-*s %s\n' "$name_width" "$name" 8 "$source" "$status"
        fi
      done < <(jq -r --arg t "$type" '((.[$t] // [])[]? | [.name, (.desc // "")] | @tsv)' "$manifest")
    done
  done
  avt_npm_batch_reset
}

avt_inventory_json() {
  local group="${1:-}"
  local manifest manifest_group description type listed_name item_desc source status status_code managed installed
  local -a items=()

  avt_state_validate || return 1
  if [[ -n "$group" && ! -f "${AVT_ROOT}/registry/${group}.json" ]]; then
    avt_err "No existe el grupo: ${group}"
    return 1
  fi
  avt_npm_batch_load

  for manifest in "${AVT_ROOT}"/registry/*.json; do
    [[ -f "$manifest" ]] || continue
    manifest_group="$(jq -r '.group // ""' "$manifest")"
    [[ -z "$group" || "$manifest_group" == "$group" ]] || continue
    description="$(jq -r '.description // ""' "$manifest")"
    for type in "${AVT_STATE_TYPES[@]}"; do
      while IFS=$'\t' read -r listed_name item_desc; do
        [[ -n "$listed_name" ]] || continue
        managed=false
        if avt_state_has "$type" "$listed_name"; then managed=true; fi
        installed=false
        if [[ "$type" == "npm_global" ]]; then
          if avt_npm_installed "$listed_name"; then installed=true; fi
        elif avt_package_is_installed "$type" "$listed_name"; then
          installed=true
        fi
        if [[ "$managed" == "true" && "$installed" == "true" ]]; then
          status="Avant"; status_code="managed"
        elif [[ "$managed" == "true" ]]; then
          status="Avant*"; status_code="stale"
        elif [[ "$installed" == "true" ]]; then
          status="Externo"; status_code="external"
        else
          status="Falta"; status_code="missing"
        fi
        items+=("$(jq -cn \
          --arg group "$manifest_group" \
          --arg group_description "$description" \
          --arg type "$type" \
          --arg name "$listed_name" \
          --arg desc "$item_desc" \
          --arg source "$(avt_source_label "$type")" \
          --arg status "$status" \
          --arg status_code "$status_code" \
          --argjson managed "$managed" \
          --argjson installed "$installed" \
          '{group:$group, group_description:$group_description, type:$type, name:$name, desc:$desc, source:$source, status:$status, status_code:$status_code, managed:$managed, installed:$installed}')")
      done < <(jq -r --arg t "$type" '((.[$t] // [])[]? | [.name, (.desc // "")] | @tsv)' "$manifest")
    done
  done
  avt_npm_batch_reset

  if (( ${#items[@]} == 0 )); then
    jq -n --arg version "$AVT_VERSION" '{version:$version, items:[]}'
  else
    printf '%s\n' "${items[@]}" | jq -s --arg version "$AVT_VERSION" '{version:$version, items:.}'
  fi
}
