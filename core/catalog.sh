#!/usr/bin/env bash
set -Eeuo pipefail

# --- Catálogo de herramientas: búsqueda y ficha ---
avt_catalog_matches_json() {
  local query="$1"
  local group="${2:-}"
  local inventory

  inventory="$(avt_inventory_json "$group")" || return 1
  jq --arg q "$query" '
    ($q | ascii_downcase | split(" ") | map(select(length > 0))) as $terms
    | .items
    | map(select(
        ((.name + " " + .desc + " " + .group + " " + .source + " " + .status_code) | ascii_downcase) as $haystack
        | all($terms[]; . as $term | $haystack | contains($term))
      ))
  ' <<< "$inventory"
}

avt_catalog_meta_json() {
  local type="$1"
  local name="$2"
  local manifest

  if manifest="$(avt_registry_manifest_for "$type" "$name" 2>/dev/null)"; then
    jq -c --arg t "$type" --arg n "$name" '
      ((.[$t] // [])[]? | select(.name == $n))
      | if $t == "termux_bin" then
          {version: (.version // ""), asset: (.asset // ""), sha256: (.sha256 // ""), repo: (.repo // ""), url: (.url // "")}
        else {} end
    ' "$manifest" 2>/dev/null || printf '{}\n'
  else
    printf '{}\n'
  fi
}

cmd_search() {
  local json="false" group="" arg
  local -a terms=()

  while (($#)); do
    arg="$1"; shift
    case "$arg" in
      --json) json="true" ;;
      --group|-g)
        [[ $# -ge 1 ]] || { avt_err "--group requiere un valor"; return 2; }
        group="$1"; shift ;;
      --group=*) group="${arg#--group=}" ;;
      --help|-h)
        printf 'Uso: avt search [--json] [--group GRUPO] TEXTO...\n'
        return 0 ;;
      -*) avt_err "Opción desconocida para search: ${arg}"; return 2 ;;
      *) terms+=("$arg") ;;
    esac
  done

  if (( ${#terms[@]} == 0 )); then
    avt_err "Uso: avt search [--json] [--group GRUPO] TEXTO..."
    return 2
  fi
  if [[ -n "$group" && ! -f "${AVT_ROOT}/registry/${group}.json" ]]; then
    avt_err "No existe el grupo: ${group}"
    return 1
  fi

  local query="${terms[*]}"
  local matches count width
  matches="$(avt_catalog_matches_json "$query" "$group")" || return 1
  count="$(jq 'length' <<< "$matches")"

  if [[ "$json" == "true" ]]; then
    jq -n --arg version "${AVT_VERSION:-}" --arg query "$query" --arg group "$group" --argjson items "$matches" \
      '{version:$version, query:$query, group:$group, items:$items}'
    return 0
  fi

  if (( count == 0 )); then
    avt_info "Sin resultados para '${query}'."
    avt_ui_hint "Prueba con otro término o revisa: avt list --wide"
    return 0
  fi

  width="$(avt_ui_width)"
  local name truncated_name desc desc_width
  desc_width=$(( width - 30 ))
  (( desc_width < 12 )) && desc_width=12
  avt_ui_section "Catálogo: ${query} (${count} resultado(s))"
  while IFS=$'\t' read -r name _ source status desc; do
    [[ -n "$name" ]] || continue
    truncated_name="$(avt_truncate "$name" 22)"
    printf '  %-*s %-8s %-8s %s\n' 22 "$truncated_name" "$source" "$status" "$(avt_truncate "$desc" "$desc_width")"
  done < <(jq -r '.[] | [.name, .group, .source, .status, .desc] | @tsv' <<< "$matches")
  avt_ui_hint "Detalle: avt show <nombre> · Instalar: avt install <grupo>"
}

cmd_show() {
  local json="false"
  local name=""
  local arg

  while (($#)); do
    arg="$1"; shift
    case "$arg" in
      --json) json="true" ;;
      --help|-h)
        printf 'Uso: avt show [--json] NOMBRE\n'
        return 0 ;;
      -*) avt_err "Opción desconocida para show: ${arg}"; return 2 ;;
      *)
        if [[ -n "$name" ]]; then
          avt_err "Solo se puede mostrar una herramienta por ejecución."
          return 2
        fi
        name="$arg" ;;
    esac
  done

  if [[ -z "$name" ]]; then
    avt_err "Uso: avt show [--json] NOMBRE"
    return 2
  fi

  local inventory item_json type group managed installed command meta
  inventory="$(avt_inventory_json "")" || return 1
  item_json="$(jq -c --arg n "$name" '.items | map(select(.name == $n)) | .[0] // empty' <<< "$inventory")"
  if [[ -z "$item_json" ]]; then
    avt_err "No se encontró '${name}' en el catálogo Avant."
    avt_ui_hint "Búscalo con: avt search ${name}"
    return 1
  fi

  type="$(jq -r '.type' <<< "$item_json")"
  group="$(jq -r '.group' <<< "$item_json")"
  managed="$(jq -r '.managed' <<< "$item_json")"
  installed="$(jq -r '.installed' <<< "$item_json")"
  meta="$(avt_catalog_meta_json "$type" "$name")"

  if [[ "$installed" == "true" && "$managed" == "true" ]]; then
    command="avt list --wide"
  elif [[ "$installed" == "true" ]]; then
    command="avt adopt ${group} ${name}"
  elif [[ "$type" == "termux_bin" || "$type" == "npm_global" ]]; then
    command="avt install ${group}"
  else
    command="avt install ${group}"
  fi

  if [[ "$json" == "true" ]]; then
    jq -n --argjson item "$item_json" --argjson meta "$meta" --arg command "$command" \
      '$item + {meta:$meta, command:$command}'
    return 0
  fi

  avt_ui_section "Herramienta: ${name}"
  avt_ui_kv "Grupo" "$(jq -r '.group' <<< "$item_json") — $(jq -r '.group_description' <<< "$item_json")"
  avt_ui_kv "Descripción" "$(jq -r '.desc' <<< "$item_json")"
  avt_ui_kv "Fuente" "$(jq -r '.source' <<< "$item_json") (${type})"
  avt_ui_kv "Estado" "$(jq -r '.status' <<< "$item_json") · $(jq -r '.status_code' <<< "$item_json")"
  local meta_version
  meta_version="$(jq -r '.version // ""' <<< "$meta")"
  if [[ -n "$meta_version" ]]; then
    avt_ui_kv "Versión" "$meta_version"
  fi
  avt_ui_kv "Comando" "$command"
  if [[ "$type" == "termux_bin" ]]; then
    local meta_sha
    meta_sha="$(jq -r '.sha256 // ""' <<< "$meta")"
    if [[ -n "$meta_sha" ]]; then
      avt_ui_hint "SHA-256 fijado en el manifiesto: ${meta_sha:0:16}…"
    fi
  fi
}
