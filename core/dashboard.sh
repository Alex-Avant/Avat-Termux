#!/usr/bin/env bash
set -Eeuo pipefail

avt_mode_get() {
  local mode="${AVT_UI:-}"
  if [[ "$mode" != "guided" && "$mode" != "expert" ]]; then
    mode="$(avt_config_get "ui_mode" "guided" 2>/dev/null || printf 'guided')"
  fi
  case "$mode" in
    guided|expert) printf '%s\n' "$mode" ;;
    *)             printf 'guided\n' ;;
  esac
}

avt_mode_set() {
  local mode="$1"
  case "$mode" in
    guided|expert) ;;
    *) avt_err "Modo no válido: ${mode}. Usa: guided | expert"; return 2 ;;
  esac
  avt_config_set "ui_mode" "$mode"
  avt_ok "Modo de interfaz guardado: ${mode}"
}

cmd_mode() {
  local arg
  if (( $# == 0 )); then
    printf '%s\n' "$(avt_mode_get)"
    return 0
  fi
  arg="$1"
  shift || true
  case "$arg" in
    guided|expert)
      (($# == 0)) || { avt_err "Uso: avt mode [guided|expert]"; return 2; }
      avt_mode_set "$arg" ;;
    --help|-h)
      printf 'Uso: avt mode [guided|expert]\n'
      printf '  guided  Panel inicial orientado a tareas (predeterminado)\n'
      printf '  expert  Panel técnico con todas las herramientas\n' ;;
    *)
      avt_err "Uso: avt mode [guided|expert]"
      return 2 ;;
  esac
}

# shellcheck disable=SC2120 # cmd_status también recibe argumentos desde bin/avt.
cmd_status() {
  local json="false" arg
  while (($#)); do
    arg="$1"; shift
    case "$arg" in
      --json) json="true" ;;
      --help|-h) printf 'Uso: avt status [--json]\n'; return 0 ;;
      *) avt_err "Opción desconocida para status: ${arg}"; return 2 ;;
    esac
  done

  avt_state_validate || return 1
  local items_json base_json optional_json
  items_json="$(avt_inventory_json "" | jq '.items')" || return 1
  local tool available
  base_json='{}'
  for tool in git jq curl gum fzf tar sha256sum; do
    if avt_has "$tool"; then available=true; else available=false; fi
    base_json="$(jq --arg t "$tool" --argjson a "$available" '.[$t] = $a' <<< "$base_json")"
  done
  optional_json='{}'
  for tool in node pnpm npm python uv zsh grun proot; do
    if avt_has "$tool"; then available=true; else available=false; fi
    optional_json="$(jq --arg t "$tool" --argjson a "$available" '.[$t] = $a' <<< "$optional_json")"
  done

  local mode glibc_mode snap_count secrets_configured=false secrets_ok=false secrets_mode=""
  mode="$(avt_mode_get)"
  glibc_mode="$(avt_config_get "glibc_mode" "no configurado")"
  snap_count="$(avt_snapshot_count)"
  if [[ -f "$AVT_SECRETS_FILE" ]]; then
    secrets_configured=true
    secrets_mode="$(stat -c '%a' "$AVT_SECRETS_FILE" 2>/dev/null || printf 'desconocido')"
    [[ "$secrets_mode" == "600" ]] && secrets_ok=true
  fi

  if [[ "$json" == "true" ]]; then
    jq -n \
      --arg version "${AVT_VERSION:-}" \
      --arg mode "$mode" \
      --arg glibc_mode "$glibc_mode" \
      --argjson snapshots "$snap_count" \
      --argjson items "$items_json" \
      --argjson base "$base_json" \
      --argjson optional "$optional_json" \
      --argjson secrets_configured "$secrets_configured" \
      --argjson secrets_ok "$secrets_ok" \
      --arg secrets_mode "$secrets_mode" \
      '{
        version: $version,
        mode: $mode,
        glibc_mode: $glibc_mode,
        snapshots: $snapshots,
        counts: ($items | group_by(.status_code) | map({key: .[0].status_code, value: length}) | from_entries),
        managed: ($items | map(select(.status_code == "managed")) | length),
        total: ($items | length),
        base_tools: $base,
        optional_tools: $optional,
        secrets: {configured: $secrets_configured, permissions_ok: $secrets_ok, mode: $secrets_mode}
      }'
    return 0
  fi

  local managed_count external_count stale_count missing_count missing_base
  managed_count="$(jq '[.[] | select(.status_code == "managed")] | length' <<< "$items_json")"
  stale_count="$(jq '[.[] | select(.status_code == "stale")] | length' <<< "$items_json")"
  external_count="$(jq '[.[] | select(.status_code == "external")] | length' <<< "$items_json")"
  missing_count="$(jq '[.[] | select(.status_code == "missing")] | length' <<< "$items_json")"

  avt_ui_section "Estado de Avant Termux"
  avt_ui_kv "Versión" "v${AVT_VERSION:-} · modo ${mode}"
  avt_ui_kv "Herramientas" "${managed_count} gestionadas · ${external_count} externas · ${missing_count} ausentes · ${stale_count} sin detectar"
  avt_ui_kv "Time Machine" "${snap_count} snapshot(s) · historial: avt history"
  if [[ "$secrets_configured" == "true" ]]; then
    if [[ "$secrets_ok" == "true" ]]; then
      avt_ui_kv "Secretos" "bóveda activa (permisos 600)"
    else
      avt_ui_kv "Secretos" "bóveda con permisos ${secrets_mode:-desconocidos} (revisa: avt secrets check)"
    fi
  else
    avt_ui_kv "Secretos" "sin configurar (opcional: avt secrets set)"
  fi

  missing_base="$(jq -r 'to_entries | map(select(.value | not) | .key) | join(", ")' <<< "$base_json")"
  if [[ -n "$missing_base" ]]; then
    avt_warn "Faltan herramientas base: ${missing_base}"
    avt_ui_hint "Ejecuta: avt install dev"
  else
    avt_ok "Herramientas base disponibles"
  fi

  if (( missing_count > 0 )); then
    avt_ui_hint "Instala lo que falta con: avt install <grupo> · revisa con: avt list --wide"
  fi
  if (( stale_count > 0 )); then
    avt_ui_hint "Hay registros sin detectar; usa: avt reconcile"
  fi
  avt_ui_hint "Panel guiado: avt · Modo experto: avt mode expert"
}

avt_guided_setup() {
  if ! avt_ui_rich; then
    avt_info "Flujo guiado disponible en una terminal interactiva con gum."
    avt_ui_hint "Comandos directos: avt install dev · avt install shell · avt install ai · avt install python"
    return 0
  fi
  local choice
  avt_ui_section "Preparar mi entorno"
  printf '  Elige un bloque; podrás revisar cada herramienta antes de instalar.\n'
  choice="$(gum choose \
    "dev      — Entorno base: Node.js, pnpm, Neovim, git, gh, tmux" \
    "shell    — Dependencias para Zsh + Powerlevel10k (luego: avt shell setup)" \
    "ai       — Agentes IA: OpenCode (glibc verificado), Gemini CLI, Claude Code" \
    "python   — Python del sistema + uv" \
    "terminal — Utilidades CLI: eza, Starship, lazygit, direnv" \
    "volver   — Volver al panel")" || return 0
  case "$choice" in
    dev*)      cmd_install dev; avt_ui_hint "Siguiente paso: avt shell setup" ;;
    shell*)    cmd_install shell; avt_ui_hint "Siguiente paso: avt shell setup" ;;
    ai*)       cmd_install ai ;;
    python*)   cmd_install python ;;
    terminal*) cmd_install terminal ;;
    *)         return 0 ;;
  esac
}

avt_guided_manage() {
  local choice
  while true; do
    choice="$(gum choose \
      "list     — Ver inventario de herramientas" \
      "adopt    — Adoptar herramientas ya instaladas" \
      "reconcile — Revisar registros obsoletos" \
      "upgrade  — Actualizar herramientas gestionadas" \
      "uninstall — Retirar herramientas gestionadas" \
      "volver   — Volver")" || return 0
    case "$choice" in
      list*)      cmd_list --wide ;;
      adopt*)     cmd_adopt ;;
      reconcile*) cmd_reconcile ;;
      upgrade*)   cmd_upgrade --system ;;
      uninstall*) cmd_uninstall ;;
      *)          return 0 ;;
    esac
    gum confirm "¿Volver al menú de gestión?" || return 0
  done
}

avt_guided_health() {
  local choice
  while true; do
    choice="$(gum choose \
      "status     — Resumen del entorno" \
      "doctor     — Diagnóstico de Termux, RAM y runtime" \
      "self-check — Verificación de solo lectura" \
      "volver     — Volver")" || return 0
    case "$choice" in
      status*)     cmd_status ;;
      doctor*)     cmd_doctor ;;
      self-check*) avt_self_check ;;
      *)           return 0 ;;
    esac
    gum confirm "¿Volver al menú de salud?" || return 0
  done
}

avt_guided_time_machine() {
  local choice
  while true; do
    choice="$(gum choose \
      "list    — Ver snapshots disponibles" \
      "create  — Crear snapshot manual" \
      "show    — Ver el último snapshot" \
      "rollback — Restaurar el último snapshot (con vista previa)" \
      "history — Ver historial de acciones" \
      "logs    — Ver logs recientes" \
      "volver  — Volver")" || return 0
    case "$choice" in
      list*)     cmd_snapshot list ;;
      create*)   cmd_snapshot create ;;
      show*)     cmd_snapshot show ;;
      rollback*) cmd_rollback ;;
      history*)  cmd_history ;;
      logs*)     cmd_logs ;;
      *)         return 0 ;;
    esac
    gum confirm "¿Volver a Time Machine?" || return 0
  done
}

avt_guided_profiles() {
  local choice file
  while true; do
    choice="$(gum choose \
      "export — Exportar perfil del dispositivo" \
      "apply  — Aplicar un perfil (con simulación previa)" \
      "volver — Volver")" || return 0
    case "$choice" in
      export*)
        file="$(gum input --placeholder "Archivo de salida (avant.profile.json)" || true)"
        cmd_export --output "${file:-avant.profile.json}" ;;
      apply*)
        file="$(gum input --placeholder "Perfil a aplicar (avant.profile.json)" || true)"
        cmd_apply --dry-run "${file:-avant.profile.json}"
        if gum confirm "¿Aplicar ahora el perfil?"; then
          cmd_apply --yes "${file:-avant.profile.json}"
        fi ;;
      *) return 0 ;;
    esac
    gum confirm "¿Volver a Perfiles?" || return 0
  done
}

avt_guided_search() {
  local choice query name
  while true; do
    choice="$(gum choose \
      "buscar — Buscar herramientas por texto" \
      "ver    — Ver ficha de una herramienta" \
      "list   — Inventario extendido" \
      "volver — Volver")" || return 0
    case "$choice" in
      buscar*)
        query="$(gum input --placeholder "Texto a buscar (ej: python, git, terminal)" || true)"
        if [[ -n "$query" ]]; then
          # shellcheck disable=SC2086 # El usuario introduce términos separados por espacios.
          cmd_search $query
        fi ;;
      ver*)
        name="$(gum input --placeholder "Nombre exacto de la herramienta (ej: eza)" || true)"
        if [[ -n "$name" ]]; then
          cmd_show "$name"
        fi ;;
      list*) cmd_list --wide ;;
      *) return 0 ;;
    esac
    gum confirm "¿Volver al catálogo?" || return 0
  done
}

avt_guided_blueprints() {
  local entries choice id
  entries="$(avt_blueprint_entries_json)"
  if jq -e 'length == 0' <<< "$entries" >/dev/null; then
    avt_info "No hay blueprints disponibles."
    return 0
  fi
  choice="$(jq -r '.[] | "\(.id) — \(.name): \(.description)"' <<< "$entries" | gum choose)" || return 0
  id="${choice%% *}"
  [[ -n "$id" ]] || return 0
  cmd_blueprint show "$id"
  cmd_blueprint apply "$id" --dry-run
  if gum confirm "¿Aplicar el blueprint ${id}?"; then
    cmd_blueprint apply "$id" --yes
  fi
}

avt_guided_repair() {
  local choice
  while true; do
    choice="$(gum choose \
      "plan   — Ver qué se puede reparar (simulación)" \
      "fix    — Aplicar reparaciones seguras" \
      "doctor — Diagnóstico completo" \
      "volver — Volver")" || return 0
    case "$choice" in
      plan*)   cmd_repair --dry-run ;;
      fix*)    cmd_repair ;;
      doctor*) cmd_doctor ;;
      *)       return 0 ;;
    esac
    gum confirm "¿Volver a reparación?" || return 0
  done
}

avt_guided_workspaces() {
  local choice
  while true; do
    choice="$(gum choose \
      "list   — Ver workspaces registrados" \
      "show   — Ver el workspace actual" \
      "doctor — Diagnosticar el workspace actual" \
      "sync   — Sincronizar archivos gestionados" \
      "volver — Volver")" || return 0
    case "$choice" in
      list*)   cmd_workspace list ;;
      show*)   cmd_workspace show ;;
      doctor*) cmd_workspace doctor ;;
      sync*)   cmd_workspace sync ;;
      *)       return 0 ;;
    esac
    gum confirm "¿Volver a workspaces?" || return 0
  done
}

avt_guided_secrets() {
  local choice
  while true; do
    choice="$(gum choose \
      "set    — Guardar o actualizar una API key" \
      "list   — Ver nombres de claves (enmascaradas)" \
      "check  — Verificar permisos y formato" \
      "run    — Ejecutar comando con claves solo en ese proceso" \
      "volver — Volver")" || return 0
    case "$choice" in
      set*)   cmd_secrets set ;;
      list*)  cmd_secrets list ;;
      check*) cmd_secrets check ;;
      run*)
        local cmd_line
        cmd_line="$(gum input --placeholder "Comando a ejecutar (ej: opencode --version)" || true)"
        if [[ -n "$cmd_line" ]]; then
          # shellcheck disable=SC2086 # El usuario introduce argumentos separados por espacios.
          avt_run_with_secrets $cmd_line
        fi ;;
      *) return 0 ;;
    esac
    gum confirm "¿Volver a Secretos?" || return 0
  done
}

# shellcheck disable=SC2120 # avt_onboarding_run también recibe argumentos desde bin/avt.
avt_onboarding_run() {
  local arg
  while (($#)); do
    arg="$1"; shift
    case "$arg" in
      --skip)
        avt_config_set "onboarding_done" "true"
        avt_info "Onboarding omitido. Puedes repetirlo con: avt onboarding"
        return 0 ;;
      --help|-h)
        printf 'Uso: avt onboarding [--skip]\n'
        return 0 ;;
      *) avt_err "Opción desconocida para onboarding: ${arg}"; return 2 ;;
    esac
  done

  avt_ui_banner
  avt_ui_section "Bienvenido a Avant Termux"
  if [[ "${AVT_PLAIN:-0}" == "1" || "${AVT_JSON:-0}" == "1" ]]; then
    printf '  Panel guiado: avt  ·  Subcomandos directos: avt install dev, avt list...\n'
    printf '  Time Machine: avt snapshot / avt rollback / avt history\n'
  elif avt_ui_color_enabled; then
    printf '  %s: escribe %s y elige una tarea.\n' "$(avt_ui_paint bold "Panel guiado")" "$(avt_ui_paint cyan "avt")"
    printf '  %s: cualquier subcomando (%s, %s) funciona directo.\n' "$(avt_ui_paint bold "Modo experto")" "$(avt_ui_paint cyan "avt install dev")" "$(avt_ui_paint cyan "avt list")"
    printf '  %s: cada cambio crea un snapshot; deshaz con %s.\n' "$(avt_ui_paint bold "Time Machine")" "$(avt_ui_paint cyan "avt rollback")"
  else
    printf '  Panel guiado: escribe avt y elige una tarea.\n'
    printf '  Modo experto: cualquier subcomando (avt install dev, avt list) funciona directo.\n'
    printf '  Time Machine: cada cambio crea un snapshot; deshaz con avt rollback.\n'
  fi
  avt_ui_hint "Entornos recomendados: avt blueprint list · Catálogo: avt search <texto>"

  if avt_ui_rich; then
    if gum confirm "¿Quieres preparar tu entorno ahora con el asistente?"; then
      avt_guided_setup
    else
      avt_ui_hint "Puedes empezar cuando quieras con: avt"
    fi
  fi
  avt_config_set "onboarding_done" "true"
}

avt_dashboard_run() {
  if ! avt_ui_rich; then
    cmd_status
    printf '\n'
    cmd_help
    return 0
  fi

  if [[ "$(avt_config_get "onboarding_done" "false")" != "true" ]]; then
    avt_onboarding_run
  fi

  local action mode managed_count snap_count
  while true; do
    mode="$(avt_mode_get)"
    managed_count="$(avt_inventory_json "" 2>/dev/null | jq '[.items[] | select(.status_code == "managed")] | length' 2>/dev/null || printf '0')"
    snap_count="$(avt_snapshot_count)"
    avt_ui_banner
    gum style --foreground 39 "  Modo: ${mode} · Gestionadas: ${managed_count} · Snapshots: ${snap_count}"
    printf '\n'
    if [[ "$mode" == "guided" ]] && (( managed_count == 0 )); then
      avt_ui_hint "Entorno vacío: elige 'blueprints' y aplica 'esencial' para empezar."
    fi

    if [[ "$mode" == "guided" ]]; then
      action="$(gum choose \
        "setup      — Preparar mi entorno (instalar bloques recomendados)" \
        "blueprints — Aplicar un entorno recomendado (blueprint)" \
        "init       — Crear un proyecto nuevo" \
        "search     — Explorar herramientas del catálogo" \
        "workspace  — Revisar proyectos registrados" \
        "manage     — Gestionar herramientas instaladas" \
        "health     — Salud y diagnóstico" \
        "repair     — Reparar entorno (permisos, estado, banner)" \
        "time       — Time Machine: snapshots, rollback e historial" \
        "profiles   — Exportar o aplicar un perfil" \
        "secrets    — API keys y ejecución segura de agentes" \
        "expert     — Cambiar a modo experto" \
        "help       — Ver ayuda y comandos" \
        "salir      — Salir")" || return 0
      case "$action" in
        setup*)      avt_guided_setup ;;
        blueprints*) avt_guided_blueprints ;;
        init*)       avt_init_run ;;
        search*)     avt_guided_search ;;
        workspace*)  avt_guided_workspaces ;;
        manage*)     avt_guided_manage ;;
        health*)     avt_guided_health ;;
        repair*)     avt_guided_repair ;;
        time*)       avt_guided_time_machine ;;
        profiles*)   avt_guided_profiles ;;
        secrets*)    avt_guided_secrets ;;
        expert*)     avt_mode_set expert ;;
        help*)       cmd_help ;;
        salir*)      return 0 ;;
      esac
    else
      action="$(gum choose \
        "install    — Instalar grupo (dev|ai|python|shell|terminal)" \
        "blueprint  — Listar, mostrar o aplicar un blueprint" \
        "init       — Crear proyecto o inyectar AGENTS.md" \
        "search     — Buscar en el catálogo (--json, --group)" \
        "show       — Ficha de una herramienta" \
        "workspace  — Gestionar workspaces reproducibles" \
        "list       — Inventario (--wide, --json)" \
        "status     — Resumen del entorno" \
        "doctor     — Diagnóstico Termux/RAM/glibc" \
        "self-check — Verificación de solo lectura (--json)" \
        "repair     — Reparar permisos/estado/banner (--dry-run)" \
        "adopt      — Adoptar herramientas detectadas" \
        "reconcile  — Revisar registros obsoletos" \
        "upgrade    — Actualizar Termux o herramientas gestionadas" \
        "uninstall  — Retirar herramientas gestionadas" \
        "snapshot   — Crear o listar snapshots" \
        "rollback   — Restaurar snapshot con vista previa" \
        "history    — Historial de acciones" \
        "logs       — Logs recientes" \
        "export     — Exportar perfil reproducible" \
        "apply      — Aplicar perfil reproducible" \
        "secrets    — Gestionar API keys" \
        "run        — Ejecutar herramienta con secretos efímeros" \
        "shell      — Configurar Zsh/Powerlevel10k/fuente" \
        "update     — Actualizar framework (instalación administrada)" \
        "guided     — Cambiar a modo guiado" \
        "help       — Ayuda" \
        "salir      — Salir")" || return 0
      case "$action" in
        install*)   printf 'Grupo (dev/ai/python/shell/terminal): '
                    local group; IFS= read -r group; cmd_install "$group" ;;
        blueprint*) cmd_blueprint list ;;
        init*)      avt_init_run ;;
        search*)    local query
                    printf 'Texto a buscar: '
                    IFS= read -r query
                    if [[ -n "$query" ]]; then
                      # shellcheck disable=SC2086
                      cmd_search $query
                    fi ;;
        show*)      local tool
                    printf 'Herramienta: '
                    IFS= read -r tool
                    if [[ -n "$tool" ]]; then
                      cmd_show "$tool"
                    fi ;;
        workspace*) cmd_workspace list ;;
        list*)      cmd_list --wide ;;
        status*)    cmd_status ;;
        doctor*)    cmd_doctor ;;
        self-check*) avt_self_check ;;
        repair*)    cmd_repair --dry-run ;;
        adopt*)     cmd_adopt ;;
        reconcile*) cmd_reconcile ;;
        upgrade*)   cmd_upgrade --system ;;
        uninstall*) cmd_uninstall ;;
        snapshot*)  cmd_snapshot list ;;
        rollback*)  cmd_rollback ;;
        history*)   cmd_history ;;
        logs*)      cmd_logs ;;
        export*)    cmd_export --output avant.profile.json ;;
        apply*)     cmd_apply --dry-run avant.profile.json ;;
        secrets*)   cmd_secrets ;;
        run*)
          local run_line
          run_line="$(gum input --placeholder "Comando a ejecutar (ej: opencode)" || true)"
          if [[ -n "$run_line" ]]; then
            # shellcheck disable=SC2086
            avt_run_with_secrets $run_line
          fi ;;
        shell*)     cmd_shell status ;;
        update*)    avt_update_self ;;
        guided*)    avt_mode_set guided ;;
        help*)      cmd_help ;;
        salir*)     return 0 ;;
      esac
    fi
    if avt_ui_rich; then
      gum confirm "¿Volver al panel principal?" || return 0
    fi
  done
}

cmd_completions() {
  local shell_name="${1:-}"
  shift || true
  case "$shell_name" in
    bash)
      cat "${AVT_ROOT}/completions/avt.bash" ;;
    zsh)
      cat "${AVT_ROOT}/completions/_avt" ;;
    --help|-h|"")
      printf 'Uso: avt completions bash|zsh\n' ;;
    *)
      avt_err "Shell no soportada: ${shell_name}. Usa: bash | zsh"
      return 2 ;;
  esac
}
