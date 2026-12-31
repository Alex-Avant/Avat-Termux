#!/usr/bin/env bash
set -Eeuo pipefail

# --- Workspaces reproducibles ---
avt_workspace_abs_dir() {
  local dir="${1:-$PWD}"
  [[ -d "$dir" ]] || {
    avt_err "No existe el directorio del workspace: ${dir}"
    return 1
  }
  (cd "$dir" && pwd -P)
}

avt_workspace_manifest_path() {
  printf '%s/.avant/project.json\n' "$1"
}

avt_workspace_find_root() {
  local dir parent
  local quiet="${2:-false}"
  dir="$(avt_workspace_abs_dir "${1:-$PWD}")" || return 1
  while true; do
    if [[ -f "${dir}/.avant/project.json" ]]; then
      printf '%s\n' "$dir"
      return 0
    fi
    [[ "$dir" == "/" ]] && break
    parent="${dir%/*}"
    [[ -n "$parent" ]] || parent="/"
    [[ "$parent" != "$dir" ]] || break
    dir="$parent"
  done
  if [[ "$quiet" != "true" ]]; then
    avt_err "No se encontró un workspace desde: ${1:-$PWD}"
    avt_ui_hint "Inicializa este proyecto con: avt workspace init"
  fi
  return 1
}

avt_workspace_detect_stack() {
  local root="$1"
  if [[ -f "${root}/package.json" ]]; then
    if jq -e '(.dependencies.next // .devDependencies.next // null) != null' \
      "${root}/package.json" >/dev/null 2>&1; then
      printf 'next-web\n'
    elif jq -e '(.dependencies.hono // .devDependencies.hono // null) != null' \
      "${root}/package.json" >/dev/null 2>&1; then
      printf 'node-api\n'
    else
      printf 'node-ts\n'
    fi
  elif [[ -f "${root}/pyproject.toml" ]]; then
    printf 'py-cli\n'
  else
    printf 'unknown\n'
  fi
}

avt_workspace_stack_label() {
  case "$1" in
    py-cli)   printf 'Python de Termux + uv (aplicación sin empaquetar)\n' ;;
    node-api) printf 'Node.js + TypeScript + Hono API (pure-JS, pnpm)\n' ;;
    next-web) printf 'Next.js + TypeScript + Tailwind (pnpm, dev --webpack)\n' ;;
    node-ts)  printf 'Node.js + TypeScript (ESM, pnpm, tsx)\n' ;;
    *)        printf 'Proyecto existente en Termux\n' ;;
  esac
}

avt_workspace_tools_for_stack() {
  case "$1" in
    py-cli)
      jq -n '{pkg:["python","uv"],tur_pkg:[],termux_bin:[],npm_global:[]}' ;;
    node-ts|node-api|next-web)
      jq -n '{pkg:["nodejs-lts","git"],tur_pkg:[],termux_bin:[],npm_global:["pnpm"]}' ;;
    *)
      jq -n '{pkg:[],tur_pkg:[],termux_bin:[],npm_global:[]}' ;;
  esac
}

avt_workspace_manifest_valid() {
  jq -e '
    type == "object" and
    .schema == "avant-workspace" and
    .version == 1 and
    (.name | type == "string" and length > 0) and
    (.stack | type == "string" and length > 0) and
    (.tools | type == "object") and
    ((.tools.pkg // []) | type == "array") and
    ((.tools.tur_pkg // []) | type == "array") and
    ((.tools.termux_bin // []) | type == "array") and
    ((.tools.npm_global // []) | type == "array") and
    ([.tools.pkg[], .tools.tur_pkg[], .tools.termux_bin[], .tools.npm_global[]]
      | all(type == "string" and test("^[A-Za-z0-9@._+/-]+$")))
  ' "$1" >/dev/null 2>&1
}

avt_workspace_write_manifest() {
  local root="$1"
  local blueprint="${2:-${AVT_WORKSPACE_BLUEPRINT:-}}"
  local template="${3:-}"
  local manifest="${root}/.avant/project.json"
  local stack name now tools tmp

  [[ -d "$root" ]] || {
    avt_err "No existe el workspace: ${root}"
    return 1
  }
  mkdir -p "${root}/.avant"
  chmod 700 "${root}/.avant" 2>/dev/null || true

  stack="${template:-$(avt_workspace_detect_stack "$root")}"
  [[ "$stack" != "unknown" ]] || {
    avt_err "No se pudo detectar el stack en ${root}. Usa --template node-ts|node-api|next-web|py-cli."
    return 1
  }
  case "$stack" in
    node-ts|node-api|next-web|py-cli) ;;
    *) avt_err "Stack de workspace no válido: ${stack}"; return 2 ;;
  esac

  name="$(basename "$root")"
  now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  tools="$(avt_workspace_tools_for_stack "$stack")"
  tmp="$(umask 077 && mktemp "${manifest}.XXXXXX")"
  if [[ -f "$manifest" ]] && avt_workspace_manifest_valid "$manifest"; then
    if [[ -z "$blueprint" ]]; then
      blueprint="$(jq -r '.blueprint // ""' "$manifest")"
    fi
    jq \
      --arg name "$name" \
      --arg blueprint "$blueprint" \
      --arg template "$stack" \
      --arg now "$now" \
      --argjson tools "$tools" \
      '.name=$name
       | .blueprint=$blueprint
       | .template=$template
       | .stack=$template
       | .updated_at=$now
       | .tools=$tools' \
      "$manifest" > "$tmp"
  else
    jq -n \
      --arg name "$name" \
      --arg blueprint "$blueprint" \
      --arg template "$stack" \
      --arg version "${AVT_VERSION:-}" \
      --arg now "$now" \
      --argjson tools "$tools" \
      '{
        schema:"avant-workspace",
        version:1,
        name:$name,
        blueprint:$blueprint,
        template:$template,
        stack:$template,
        avt_version:$version,
        created_at:$now,
        updated_at:$now,
        tools:$tools
      }' > "$tmp"
  fi
  chmod 600 "$tmp"
  mv "$tmp" "$manifest"
}

avt_workspace_agents_sync() {
  local root="$1"
  local dry_run="${2:-false}"
  local manifest="${root}/.avant/project.json"
  local target="${root}/AGENTS.md"
  local stack project_name label template content tmp line found=0 skip=0 changed=0
  local start='# >>> avt:workspace-agents >>>'
  local end='# <<< avt:workspace-agents <<<'

  stack="$(jq -r '.stack // .template // empty' "$manifest" 2>/dev/null || true)"
  [[ -n "$stack" ]] || return 1
  project_name="$(jq -r '.name // empty' "$manifest")"
  label="$(avt_workspace_stack_label "$stack")"
  if [[ "$stack" == "py-cli" ]]; then
    template="${AVT_ROOT}/prompts/AGENTS.python.base.md"
  else
    template="${AVT_ROOT}/prompts/AGENTS.base.md"
  fi
  content="$(avt_render_agents_content "$project_name" "$label" "$template")" || return 1
  tmp="$(umask 077 && mktemp "${root}/.avant/agents.XXXXXX")"

  if [[ -f "$target" ]]; then
    while IFS= read -r line || [[ -n "$line" ]]; do
      if [[ "$line" == "$start" ]]; then
        if (( found == 0 )); then
          printf '%s\n%s\n%s\n' "$start" "$content" "$end" >> "$tmp"
          found=1
        fi
        skip=1
        continue
      fi
      if [[ "$skip" == "1" ]]; then
        if [[ "$line" == "$end" ]]; then
          skip=0
        fi
        continue
      fi
      printf '%s\n' "$line" >> "$tmp"
    done < "$target"
  fi

  if (( found == 0 )); then
    [[ ! -s "$tmp" ]] || printf '\n' >> "$tmp"
    printf '%s\n%s\n%s\n' "$start" "$content" "$end" >> "$tmp"
  fi

  if [[ ! -f "$target" ]] || ! cmp -s "$tmp" "$target"; then
    changed=1
    if [[ "$dry_run" != "true" ]]; then
      chmod 600 "$tmp"
      mv "$tmp" "$target"
    fi
  fi
  [[ "$dry_run" == "true" || "$changed" == "0" ]] && rm -f "$tmp"
  printf '%s\n' "$changed"
}

avt_workspace_required_command() {
  local source="$1"
  local name="$2"
  case "${source}:${name}" in
    pkg:nodejs-lts|pkg:nodejs) printf 'node\n' ;;
    pkg:python) printf 'python\n' ;;
    pkg:neovim) printf 'nvim\n' ;;
    pkg:ripgrep) printf 'rg\n' ;;
    pkg:openssh) printf 'ssh\n' ;;
    npm_global:@google/gemini-cli) printf 'gemini\n' ;;
    npm_global:@anthropic-ai/claude-code) printf 'claude\n' ;;
    npm_global:pnpm) printf 'pnpm\n' ;;
    *) printf '%s\n' "$name" ;;
  esac
}

avt_workspace_checks_add() {
  local checks="$1"
  local id="$2"
  local status="$3"
  local detail="$4"
  local fixable="${5:-false}"
  jq --arg id "$id" --arg status "$status" --arg detail "$detail" \
    --argjson fixable "$fixable" \
    '. + [{id:$id,status:$status,detail:$detail,fixable:$fixable}]' <<< "$checks"
}

avt_workspace_checks_json() {
  local root="$1"
  local manifest="${root}/.avant/project.json"
  local checks='[]'
  local stack="" source name command
  local package_file="${root}/package.json"
  local pyproject_file="${root}/pyproject.toml"
  local lock_file=""
  local ignored="false"

  if [[ ! -f "$manifest" ]]; then
    checks="$(avt_workspace_checks_add "$checks" manifest error "Falta .avant/project.json; ejecuta avt workspace init" true)"
  elif ! avt_workspace_manifest_valid "$manifest"; then
    checks="$(avt_workspace_checks_add "$checks" manifest error "El manifiesto .avant/project.json no es válido" true)"
  else
    checks="$(avt_workspace_checks_add "$checks" manifest ok "Manifiesto válido" false)"
    stack="$(jq -r '.stack // .template' "$manifest")"
  fi
  [[ -n "$stack" ]] || stack="$(avt_workspace_detect_stack "$root")"

  case "$stack" in
    py-cli)
      if [[ -f "$pyproject_file" ]]; then
        checks="$(avt_workspace_checks_add "$checks" project-file ok "pyproject.toml presente" false)"
      else
        checks="$(avt_workspace_checks_add "$checks" project-file error "Falta pyproject.toml" false)"
      fi
      lock_file="${root}/uv.lock"
      ;;
    node-ts|node-api|next-web)
      if [[ -f "$package_file" ]]; then
        checks="$(avt_workspace_checks_add "$checks" project-file ok "package.json presente" false)"
      else
        checks="$(avt_workspace_checks_add "$checks" project-file error "Falta package.json" false)"
      fi
      lock_file="${root}/pnpm-lock.yaml"
      if [[ "$stack" == "next-web" ]] && jq -e \
        '.scripts.dev | strings | contains("next dev") and (contains("--webpack") | not)' \
        "$package_file" >/dev/null 2>&1; then
        checks="$(avt_workspace_checks_add "$checks" termux-next warning "Next.js no usa --webpack; puede fallar por binarios nativos en Android" true)"
      fi
      ;;
    *)
      checks="$(avt_workspace_checks_add "$checks" stack warning "No se pudo detectar un stack soportado" false)"
      ;;
  esac

  if [[ -n "$lock_file" && -f "$lock_file" ]]; then
    checks="$(avt_workspace_checks_add "$checks" lock ok "$(basename "$lock_file") presente" false)"
  elif [[ -n "$lock_file" ]]; then
    checks="$(avt_workspace_checks_add "$checks" lock warning "Falta $(basename "$lock_file"); no se generará automáticamente" false)"
  fi

  if [[ -f "${root}/AGENTS.md" ]] && grep -Fq '# >>> avt:workspace-agents >>>' "${root}/AGENTS.md" \
    && grep -Fq '# <<< avt:workspace-agents <<<' "${root}/AGENTS.md"; then
    checks="$(avt_workspace_checks_add "$checks" agents ok "Bloque AGENTS.md gestionado por Avant presente" false)"
  else
    checks="$(avt_workspace_checks_add "$checks" agents warning "Falta el bloque gestionado de AGENTS.md" true)"
  fi

  if [[ -d "${root}/.git" ]] && git -C "$root" check-ignore -q -- .avant/project.json 2>/dev/null; then
    ignored="true"
  fi
  if [[ "$ignored" == "true" ]]; then
    checks="$(avt_workspace_checks_add "$checks" gitignore warning ".avant/project.json está ignorado por Git" false)"
  else
    checks="$(avt_workspace_checks_add "$checks" gitignore ok "El manifiesto no está ignorado por Git" false)"
  fi

  if [[ -f "$manifest" ]] && avt_workspace_manifest_valid "$manifest"; then
    while IFS=$'\t' read -r source name; do
      [[ -n "$source" && -n "$name" ]] || continue
      command="$(avt_workspace_required_command "$source" "$name")"
      if avt_has "$command"; then
        checks="$(avt_workspace_checks_add "$checks" "tool:${source}:${name}" ok "${command} disponible" false)"
      else
        checks="$(avt_workspace_checks_add "$checks" "tool:${source}:${name}" warning "${command} no está disponible" false)"
      fi
    done < <(jq -r '.tools // {} | to_entries[] | .key as $source | .value[]? | [$source,.] | @tsv' "$manifest")
  else
    while IFS= read -r command; do
      [[ -n "$command" ]] || continue
      if avt_has "$command"; then
        checks="$(avt_workspace_checks_add "$checks" "tool:${command}" ok "${command} disponible" false)"
      else
        checks="$(avt_workspace_checks_add "$checks" "tool:${command}" warning "${command} no está disponible" false)"
      fi
    done < <(
      case "$stack" in
        py-cli) printf '%s\n' python uv ;;
        node-ts|node-api|next-web) printf '%s\n' node pnpm ;;
      esac
    )
  fi
  printf '%s\n' "$checks"
}

avt_workspace_status_from_checks() {
  jq -r 'if any(.[]; .status == "error") then "error"
         elif any(.[]; .status == "warning") then "warning"
         else "ok" end' <<< "$1"
}

avt_workspace_show_json() {
  local root="$1"
  local manifest="${root}/.avant/project.json"
  if [[ -f "$manifest" ]]; then
    jq --arg path "$root" '. + {path:$path}' "$manifest"
  else
    jq -n --arg path "$root" --arg status "uninitialized" \
      '{path:$path,status:$status}'
  fi
}

avt_workspace_show() {
  local root="$1"
  local json="${2:-false}"
  local manifest="${root}/.avant/project.json"
  local checks stack
  [[ -f "$manifest" ]] || {
    avt_err "No existe el manifiesto del workspace: ${manifest}"
    return 1
  }
  avt_workspace_manifest_valid "$manifest" || {
    avt_err "Manifiesto inválido: ${manifest}"
    return 1
  }
  if [[ "$json" == "true" ]]; then
    avt_workspace_show_json "$root"
    return 0
  fi
  stack="$(jq -r '.stack // .template' "$manifest")"
  avt_ui_section "Workspace: $(basename "$root")"
  avt_ui_kv "Ruta" "$root"
  avt_ui_kv "Stack" "$stack"
  avt_ui_kv "Blueprint" "$(jq -r '.blueprint // "manual"' "$manifest")"
  avt_ui_kv "Plantilla" "$(jq -r '.template // ""' "$manifest")"
  avt_ui_kv "Creado" "$(jq -r '.created_at // ""' "$manifest")"
  avt_ui_kv "Actualizado" "$(jq -r '.updated_at // ""' "$manifest")"
  checks="$(avt_workspace_checks_json "$root")"
  avt_ui_kv "Estado" "$(avt_workspace_status_from_checks "$checks")"
  avt_ui_hint "Diagnóstico: avt workspace doctor ${root}"
}

avt_workspace_list() {
  local json="${1:-false}"
  local candidate root manifest item
  local -a candidates=("$PWD")
  local -a configured=()
  local -A seen=()
  local -a items=()
  local paths="${AVT_WORKSPACE_PATHS:-}"

  if [[ -n "$paths" ]]; then
    IFS=: read -ra configured <<< "$paths"
    candidates+=("${configured[@]}")
  fi
  for candidate in "${candidates[@]}"; do
    [[ -n "$candidate" && -d "$candidate" ]] || continue
    root="$(avt_workspace_find_root "$candidate" true 2>/dev/null || true)"
    [[ -n "$root" && -z "${seen[$root]:-}" ]] || continue
    manifest="$(avt_workspace_manifest_path "$root")"
    [[ -f "$manifest" ]] || continue
    seen["$root"]=1
    item="$(avt_workspace_show_json "$root")"
    items+=("$item")
  done

  if [[ "$json" == "true" ]]; then
    if (( ${#items[@]} == 0 )); then
      printf '[]\n'
    else
      printf '%s\n' "${items[@]}" | jq -s 'sort_by(.path)'
    fi
    return 0
  fi
  if (( ${#items[@]} == 0 )); then
    avt_info "No hay workspaces registrados."
    avt_ui_hint "Inicializa uno con: avt workspace init"
    return 0
  fi
  avt_ui_section "Workspaces"
  printf '%s\n' "${items[@]}" | jq -r '. | "  \(.name // "(sin nombre)")  \(.stack // "")  \(.path)"'
}

avt_workspace_init() {
  local root="$1"
  local template="${2:-}"
  local blueprint="${3:-}"
  local force="${4:-false}"
  local json="${5:-false}"
  local manifest existing snapshot_id

  root="$(avt_workspace_abs_dir "$root")" || return 1
  manifest="$(avt_workspace_manifest_path "$root")"
  existing="false"
  [[ -f "$manifest" ]] && existing="true"
  if [[ "$existing" == "true" && "$force" != "true" ]]; then
    avt_err "Ya existe ${manifest}; usa --force para actualizarlo con snapshot."
    return 1
  fi
  if [[ "$existing" == "true" ]]; then
    snapshot_id="$(AVT_WORKSPACE_ROOT="$root" avt_snapshot_auto "workspace:init")"
  fi
  avt_workspace_write_manifest "$root" "$blueprint" "$template" || return 1
  avt_history_add "workspace:init" ok "path=${root}; stack=$(jq -r '.stack' "$manifest")" "${snapshot_id:-}"
  if [[ "$json" == "true" ]]; then
    avt_workspace_show_json "$root"
    return 0
  fi
  if [[ -n "$snapshot_id" ]]; then
    avt_ui_hint "Puedes deshacerlo con: avt rollback ${snapshot_id}"
  fi
  avt_ok "Workspace registrado: ${root}"
  avt_workspace_show "$root"
}

avt_workspace_sync_run() {
  local root="$1"
  local dry_run="${2:-false}"
  local assume_yes="${3:-false}"
  local json="${4:-false}"
  local manifest tmp_manifest stack now agents_changed manifest_changed
  local changes='[]' snapshot_id="" confirmed=0

  root="$(avt_workspace_find_root "$root")" || return 1
  manifest="${root}/.avant/project.json"
  avt_workspace_manifest_valid "$manifest" || {
    avt_err "Manifiesto inválido; ejecuta: avt workspace init --force"
    return 1
  }
  stack="$(jq -r '.stack // .template' "$manifest")"
  now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  tmp_manifest="$(umask 077 && mktemp "${manifest}.XXXXXX")"
  jq --arg now "$now" --arg stack "$stack" --arg version "${AVT_VERSION:-}" \
    '.stack=$stack | .template=($stack) | .updated_at=$now | .avt_version=$version' \
    "$manifest" > "$tmp_manifest"
  if cmp -s "$tmp_manifest" "$manifest"; then
    manifest_changed=0
    rm -f "$tmp_manifest"
  else
    manifest_changed=1
  fi
  agents_changed="$(avt_workspace_agents_sync "$root" true)"
  if (( manifest_changed )); then
    changes="$(avt_workspace_checks_add "$changes" manifest update "Actualizar metadatos del manifiesto" true)"
  fi
  if (( agents_changed )); then
    changes="$(avt_workspace_checks_add "$changes" agents update "Sincronizar bloque gestionado de AGENTS.md" true)"
  fi

  if [[ "$dry_run" == "true" ]]; then
    rm -f "$tmp_manifest"
    if [[ "$json" == "true" ]]; then
      jq -n --arg mode "dry-run" --arg path "$root" --argjson changes "$changes" \
        '{mode:$mode,path:$path,changes:$changes}'
    else
      avt_ui_section "Workspace sync (simulación)"
      if jq -e 'length == 0' <<< "$changes" >/dev/null; then
        avt_ok "El workspace ya está sincronizado."
      else
        jq -r '.[] | "  actualizar  " + .detail' <<< "$changes"
      fi
    fi
    return 0
  fi
  if jq -e 'length == 0' <<< "$changes" >/dev/null; then
    rm -f "$tmp_manifest"
    [[ "$json" == "true" ]] && jq -n --arg path "$root" '{updated:false,path:$path,changes:[]}' \
      || avt_ok "El workspace ya está sincronizado."
    return 0
  fi

  if [[ "$json" != "true" ]]; then
    avt_ui_section "Sincronizar workspace"
    jq -r '.[] | "  actualizar  " + .detail' <<< "$changes"
  fi
  if ! AVT_ASSUME_YES="$assume_yes" avt_confirm "¿Aplicar cambios gestionados al workspace?"; then
    confirmed=$?
    rm -f "$tmp_manifest"
    if (( confirmed == 2 )); then return 2; fi
    [[ "$json" == "true" ]] || avt_info "Sincronización cancelada."
    return 0
  fi

  snapshot_id="$(AVT_WORKSPACE_ROOT="$root" avt_snapshot_auto "workspace:sync")"
  if (( manifest_changed )); then
    chmod 600 "$tmp_manifest"
    mv "$tmp_manifest" "$manifest"
  else
    rm -f "$tmp_manifest"
  fi
  avt_workspace_agents_sync "$root" false >/dev/null
  avt_history_add "workspace:sync" ok "path=${root}" "${snapshot_id:-}"
  if [[ "$json" == "true" ]]; then
    jq -n --arg path "$root" --arg snapshot "$snapshot_id" --argjson changes "$changes" \
      '{updated:true,path:$path,snapshot:$snapshot,changes:$changes}'
  else
    avt_ok "Workspace sincronizado."
    [[ -n "$snapshot_id" ]] && avt_ui_hint "Rollback: avt rollback ${snapshot_id}"
  fi
}

avt_workspace_doctor_run() {
  local root="$1"
  local dry_run="${2:-false}"
  local fix="${3:-false}"
  local json="${4:-false}"
  local checks status

  root="$(avt_workspace_abs_dir "$root")" || return 1
  checks="$(avt_workspace_checks_json "$root")"
  status="$(avt_workspace_status_from_checks "$checks")"
  if [[ "$fix" == "true" ]]; then
    if [[ "$status" == "error" ]]; then
      [[ "$json" == "true" ]] || avt_warn "Hay errores que requieren: avt workspace init --force"
    else
      avt_workspace_sync_run "$root" "$dry_run" "true" "$json" >/dev/null || return $?
      [[ "$dry_run" == "true" ]] || checks="$(avt_workspace_checks_json "$root")"
      status="$(avt_workspace_status_from_checks "$checks")"
    fi
  fi
  if [[ "$json" == "true" ]]; then
    local fix_json=false dry_json=false
    [[ "$fix" == "true" ]] && fix_json=true
    [[ "$dry_run" == "true" ]] && dry_json=true
    jq -n --arg path "$root" --arg status "$status" --argjson checks "$checks" \
      --argjson fix_requested "$fix_json" --argjson dry_run "$dry_json" \
      '{path:$path,status:$status,checks:$checks,fix_requested:$fix_requested,dry_run:$dry_run}'
    return 0
  fi
  avt_ui_section "Workspace doctor: $(basename "$root")"
  jq -r '.[] | "  " + (if .status=="ok" then "✓" elif .status=="error" then "✗" else "!" end) + "  " + .detail' <<< "$checks"
  case "$status" in
    ok)      avt_ok "Workspace saludable." ;;
    warning) avt_warn "Workspace con avisos; no todo es reparable automáticamente." ;;
    *)       avt_err "Workspace incompleto o inválido." ;;
  esac
}

avt_workspace_export_run() {
  local root="$1"
  local output="${2:-}"
  local stdout="${3:-false}"
  local manifest export_json tmp

  root="$(avt_workspace_find_root "$root")" || return 1
  manifest="${root}/.avant/project.json"
  avt_workspace_manifest_valid "$manifest" || {
    avt_err "Manifiesto inválido: ${manifest}"
    return 1
  }
  export_json="$(jq --arg exported "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    --arg path "$root" \
    '{schema:"avant-workspace-export",version:1,exported_at:$exported,path:$path,workspace:.}' \
    "$manifest")"
  if [[ "$stdout" == "true" || -z "$output" ]]; then
    if [[ -n "$output" && "$stdout" != "true" ]]; then
      :
    else
      printf '%s\n' "$export_json"
      return 0
    fi
  fi
  tmp="$(umask 077 && mktemp "${output}.XXXXXX")"
  printf '%s\n' "$export_json" > "$tmp"
  chmod 600 "$tmp"
  mv "$tmp" "$output"
  avt_ok "Workspace exportado a ${output}"
}

cmd_workspace() {
  local action="${1:-list}"
  shift || true
  case "$action" in
    --help|-h)
      printf 'Uso: avt workspace [init|list|show|doctor|sync|export] ...\n'
      ;;
    init)
      local template="" blueprint="" force="false" json="false" dir="$PWD" arg
      while (($#)); do
        arg="$1"; shift
        case "$arg" in
          --template|-t) [[ $# -ge 1 ]] || { avt_err "--template requiere un valor"; return 2; }; template="$1"; shift ;;
          --template=*) template="${arg#--template=}" ;;
          --blueprint|-b) [[ $# -ge 1 ]] || { avt_err "--blueprint requiere un valor"; return 2; }; blueprint="$1"; shift ;;
          --blueprint=*) blueprint="${arg#--blueprint=}" ;;
          --force|-f) force="true" ;;
          --json) json="true" ;;
          --help|-h) printf 'Uso: avt workspace init [DIR] [--template T] [--blueprint B] [--force] [--json]\n'; return 0 ;;
          -*) avt_err "Opción desconocida para workspace init: ${arg}"; return 2 ;;
          *) dir="$arg" ;;
        esac
      done
      avt_workspace_init "$dir" "$template" "$blueprint" "$force" "$json"
      ;;
    list|ls)
      local json="false" arg
      while (($#)); do
        arg="$1"; shift
        case "$arg" in
          --json) json="true" ;;
          --help|-h) printf 'Uso: avt workspace list [--json]\n'; return 0 ;;
          *) avt_err "Opción desconocida para workspace list: ${arg}"; return 2 ;;
        esac
      done
      avt_workspace_list "$json"
      ;;
    show)
      local json="false" dir="$PWD" arg root
      while (($#)); do
        arg="$1"; shift
        case "$arg" in
          --json) json="true" ;;
          --help|-h) printf 'Uso: avt workspace show [DIR] [--json]\n'; return 0 ;;
          -*) avt_err "Opción desconocida para workspace show: ${arg}"; return 2 ;;
          *) dir="$arg" ;;
        esac
      done
      root="$(avt_workspace_find_root "$dir")" || return 1
      avt_workspace_show "$root" "$json"
      ;;
    doctor)
      local json="false" fix="false" dry_run="false" dir="$PWD" arg
      while (($#)); do
        arg="$1"; shift
        case "$arg" in
          --json) json="true" ;;
          --fix) fix="true" ;;
          --dry-run) dry_run="true" ;;
          --help|-h) printf 'Uso: avt workspace doctor [DIR] [--json] [--fix] [--dry-run]\n'; return 0 ;;
          -*) avt_err "Opción desconocida para workspace doctor: ${arg}"; return 2 ;;
          *) dir="$arg" ;;
        esac
      done
      avt_workspace_doctor_run "$dir" "$dry_run" "$fix" "$json"
      ;;
    sync)
      local json="false" yes="false" dry_run="false" dir="$PWD" arg
      while (($#)); do
        arg="$1"; shift
        case "$arg" in
          --json) json="true" ;;
          --yes|-y) yes="true" ;;
          --dry-run) dry_run="true" ;;
          --help|-h) printf 'Uso: avt workspace sync [DIR] [--dry-run] [--yes] [--json]\n'; return 0 ;;
          -*) avt_err "Opción desconocida para workspace sync: ${arg}"; return 2 ;;
          *) dir="$arg" ;;
        esac
      done
      avt_workspace_sync_run "$dir" "$dry_run" "$yes" "$json"
      ;;
    export)
      local output="" stdout="false" dir="$PWD" arg
      while (($#)); do
        arg="$1"; shift
        case "$arg" in
          --stdout) stdout="true" ;;
          --output|-o) [[ $# -ge 1 ]] || { avt_err "--output requiere un archivo"; return 2; }; output="$1"; shift ;;
          --output=*) output="${arg#--output=}" ;;
          --help|-h) printf 'Uso: avt workspace export [DIR] [--output ARCHIVO|--stdout]\n'; return 0 ;;
          -*) avt_err "Opción desconocida para workspace export: ${arg}"; return 2 ;;
          *) dir="$arg" ;;
        esac
      done
      [[ -n "$output" || "$stdout" == "true" ]] || output="${dir%/}/avant.workspace.json"
      avt_workspace_export_run "$dir" "$output" "$stdout"
      ;;
    *)
      [[ "$action" == "list" ]] || { avt_err "Acción desconocida para workspace: ${action}"; return 2; }
      avt_workspace_list false
      ;;
  esac
}
