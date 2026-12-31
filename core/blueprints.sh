#!/usr/bin/env bash
set -Eeuo pipefail

avt_blueprint_dir() {
  printf '%s\n' "${AVT_ROOT}/registry/blueprints"
}

avt_blueprint_entries_json() {
  local dir file id
  local -a items=()

  dir="$(avt_blueprint_dir)"
  if [[ -d "$dir" ]]; then
    for file in "$dir"/*.json; do
      [[ -f "$file" ]] || continue
      id="$(basename "$file" .json)"
      if ! jq -e . "$file" >/dev/null 2>&1; then
        avt_warn "Blueprint inválido omitido: ${file}" >&2
        continue
      fi
      items+=("$(jq -c --arg id "$id" '{
        id: $id,
        name: (.name // $id),
        description: (.description // ""),
        template: (.template // ""),
        groups: ((.groups // {}) | keys),
        settings: (.settings // {}),
        shell: (.shell // {})
      }' "$file")")
    done
  fi
  if (( ${#items[@]} == 0 )); then
    printf '[]\n'
  else
    printf '%s\n' "${items[@]}" | jq -s 'sort_by(.id)'
  fi
}

avt_blueprint_file() {
  local id="$1"
  local path

  if [[ ! "$id" =~ ^[a-z0-9][a-z0-9._-]*$ ]]; then
    avt_err "Identificador de blueprint no válido: ${id}"
    return 2
  fi
  path="$(avt_blueprint_dir)/${id}.json"
  if [[ ! -f "$path" ]]; then
    avt_err "No existe el blueprint: ${id}"
    avt_ui_hint "Disponibles: avt blueprint list"
    return 1
  fi
  printf '%s\n' "$path"
}

avt_blueprint_project_name() {
  local id="$1"
  local template="$2"
  local project="$3"
  local answer

  if [[ -n "$project" ]]; then
    printf '%s\n' "$project"
    return 0
  fi
  if [[ -n "$template" ]] && avt_has_tty; then
    if avt_has gum; then
      answer="$(gum input --placeholder "Nombre del proyecto (Enter para omitir; plantilla ${template})" || true)"
    else
      IFS= read -r -p "Nombre del proyecto (Enter para omitir; plantilla ${template}): " answer </dev/tty || true
    fi
    if [[ -n "$answer" ]]; then
      printf '%s\n' "$answer"
      return 0
    fi
  fi
  printf '%s\n' "${id}-app"
}

cmd_blueprint() {
  local action="${1:-list}"
  shift || true

  case "$action" in
    --help|-h)
      printf 'Uso: avt blueprint [list [--json]|show ID [--json]|apply ID [--dry-run] [--yes] [--project NOMBRE]]\n'
      return 0 ;;
    list|ls)
      local json="false" arg
      while (($#)); do
        arg="$1"; shift
        case "$arg" in
          --json) json="true" ;;
          --help|-h) printf 'Uso: avt blueprint list [--json]\n'; return 0 ;;
          *) avt_err "Opción desconocida para blueprint list: ${arg}"; return 2 ;;
        esac
      done
      local entries width id name description
      entries="$(avt_blueprint_entries_json)"
      if [[ "$json" == "true" ]]; then
        printf '%s\n' "$entries"
        return 0
      fi
      if jq -e 'length == 0' <<< "$entries" >/dev/null; then
        avt_info "No hay blueprints disponibles."
        return 0
      fi
      width="$(avt_ui_width)"
      avt_ui_section "Blueprints disponibles"
      printf '  %-12s %-16s %s\n' "ID" "NOMBRE" "DESCRIPCIÓN"
      while IFS=$'\t' read -r id name description; do
        [[ -n "$id" ]] || continue
        printf '  %-12s %-16s %s\n' "$id" "$(avt_truncate "$name" 16)" "$(avt_truncate "$description" $(( width - 34 )))"
      done < <(jq -r '.[] | [.id, .name, .description] | @tsv' <<< "$entries")
      avt_ui_hint "Detalle: avt blueprint show <id> · Aplicar: avt blueprint apply <id> --dry-run"
      ;;
    show)
      local json="false" id="" arg file
      while (($#)); do
        arg="$1"; shift
        case "$arg" in
          --json) json="true" ;;
          --help|-h) printf 'Uso: avt blueprint show ID [--json]\n'; return 0 ;;
          -*) avt_err "Opción desconocida para blueprint show: ${arg}"; return 2 ;;
          *)
            [[ -z "$id" ]] || { avt_err "Solo se admite un blueprint."; return 2; }
            id="$arg" ;;
        esac
      done
      [[ -n "$id" ]] || { avt_err "Uso: avt blueprint show ID [--json]"; return 2; }
      file="$(avt_blueprint_file "$id")" || return $?
      avt_profile_validate "$file" || return 1
      if [[ "$json" == "true" ]]; then
        jq --arg id "$id" '. + {id:$id}' "$file"
        return 0
      fi

      local plan action_label group type name template
      template="$(jq -r '.template // ""' "$file")"
      avt_ui_section "Blueprint: ${id}"
      avt_ui_kv "Nombre" "$(jq -r --arg id "$id" '.name // $id' "$file")"
      avt_ui_kv "Descripción" "$(jq -r '.description // ""' "$file")"
      if [[ -n "$template" ]]; then
        avt_ui_kv "Plantilla" "$template"
      fi
      avt_ui_kv "Shell" "setup=$(jq -r '.shell.setup // false' "$file") · fuente=$(jq -r '.shell.font // false' "$file")"
      avt_ui_kv "Ajustes" "modo UI=$(jq -r '.settings.ui_mode // "no definido"' "$file")"

      plan="$(avt_profile_plan "$file")" || return 1
      printf '  Herramientas:\n'
      while IFS=$'\t' read -r action_label group type name _; do
        [[ -n "$action_label" ]] || continue
        case "$action_label" in
          ok)      action_label="ya gestionada" ;;
          adopt)   action_label="se adoptaría" ;;
          install) action_label="se instalaría" ;;
          extra)   continue ;;
          *)       continue ;;
        esac
        printf '    [%s] %-24s %-6s %s\n' "$group" "$name" "$(avt_source_label "$type")" "$action_label"
      done <<< "$plan"
      avt_ui_hint "Simula: avt blueprint apply ${id} --dry-run"
      ;;
    apply)
      local dry_run="false" assume_yes="false" id="" project="" arg file template
      while (($#)); do
        arg="$1"; shift
        case "$arg" in
          --dry-run) dry_run="true" ;;
          --yes|-y) assume_yes="true" ;;
          --project|-p)
            [[ $# -ge 1 ]] || { avt_err "--project requiere un nombre"; return 2; }
            project="$1"; shift ;;
          --project=*) project="${arg#--project=}" ;;
          --help|-h)
            printf 'Uso: avt blueprint apply ID [--dry-run] [--yes] [--project NOMBRE]\n'
            return 0 ;;
          -*) avt_err "Opción desconocida para blueprint apply: ${arg}"; return 2 ;;
          *)
            [[ -z "$id" ]] || { avt_err "Solo se admite un blueprint."; return 2; }
            id="$arg" ;;
        esac
      done
      [[ -n "$id" ]] || { avt_err "Uso: avt blueprint apply ID [--dry-run] [--yes] [--project NOMBRE]"; return 2; }
      if [[ -n "$project" && ! "$project" =~ ^[a-z0-9][a-z0-9._-]*$ ]]; then
        avt_err "Nombre de proyecto inválido: '${project}'. Usa minúsculas, números, guiones o puntos."
        return 2
      fi
      file="$(avt_blueprint_file "$id")" || return $?
      avt_profile_validate "$file" || return 1
      template="$(jq -r '.template // ""' "$file")"

      if [[ "$dry_run" == "true" ]]; then
        avt_profile_apply "$file" "false" "true" || return $?
        if [[ -n "$template" ]]; then
          avt_ui_kv "Proyecto" "se crearía '${project:-${id}-app}' con la plantilla ${template}"
        fi
        return 0
      fi

      if [[ -n "$template" ]]; then
        project="$(avt_blueprint_project_name "$id" "$template" "$project")"
        if [[ ! "$project" =~ ^[a-z0-9][a-z0-9._-]*$ ]]; then
          avt_err "Nombre de proyecto inválido: '${project}'."
          return 2
        fi
      fi

      local rc=0
      avt_profile_apply "$file" "$assume_yes" "false" || rc=$?
      if (( rc == 3 )); then
        return 0
      fi
      if (( rc != 0 )); then
        return "$rc"
      fi

      if [[ -n "$template" && -n "$project" ]]; then
        if ! AVT_WORKSPACE_BLUEPRINT="$id" avt_init_run "$project" "$template"; then
          avt_history_add "blueprint:apply" fail "blueprint=${id}; no se pudo crear el proyecto ${project}" ""
          return 1
        fi
      fi
      avt_history_add "blueprint:apply" ok "blueprint=${id}${template:+; template=${template}; project=${project:-omitido}}" ""
      avt_ok "Blueprint '${id}' aplicado."
      ;;
    *)
      avt_err "Acción desconocida para blueprint: ${action}"
      return 2 ;;
  esac
}
