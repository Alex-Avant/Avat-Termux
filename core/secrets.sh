#!/usr/bin/env bash
set -Eeuo pipefail

export AVT_SECRETS_FILE="${AVT_CONFIG_DIR}/secrets.env"

avt_secrets_init() {
  mkdir -p "$AVT_CONFIG_DIR"
  if [[ ! -f "$AVT_SECRETS_FILE" ]]; then
    (umask 077 && touch "$AVT_SECRETS_FILE")
  else
    chmod 600 "$AVT_SECRETS_FILE"
  fi

  avt_env_inject "secrets" "[ -f \"${AVT_SECRETS_FILE}\" ] && source \"${AVT_SECRETS_FILE}\""
}

avt_secrets_set() {
  if (( $# > 1 )); then
    avt_err "Por seguridad, no pases el valor como argumento. Usa: avt secrets set [NOMBRE] y escribe el valor cuando se solicite."
    return 2
  fi

  local key_name="${1:-}"
  local key_val=""

  avt_secrets_init

  if [[ -z "$key_name" ]]; then
    if avt_has gum; then
      key_name="$(gum choose \
        "GEMINI_API_KEY" \
        "ANTHROPIC_API_KEY" \
        "OPENAI_API_KEY" \
        "OPENROUTER_API_KEY" \
        "DEEPSEEK_API_KEY" \
        "OTRA (escribir nombre)")"
      if [[ "$key_name" == OTRA* ]]; then
        key_name="$(gum input --placeholder "Ej: GROQ_API_KEY")"
      fi
    else
      read -rp "Nombre de variable (ej. GEMINI_API_KEY): " key_name
    fi
  fi

  if [[ ! "$key_name" =~ ^[A-Z_][A-Z0-9_]*$ ]]; then
    avt_err "Nombre de variable inválido: ${key_name} (usa MAYÚSCULAS y guiones bajos)."
    return 1
  fi

  if [[ -z "$key_val" ]]; then
    if [[ ! -t 0 ]]; then
      IFS= read -r key_val || true
    elif avt_has gum; then
      key_val="$(gum input --password --placeholder "Pega el valor de ${key_name}")"
    elif avt_has_tty; then
      IFS= read -r -s -p "Valor para ${key_name}: " key_val </dev/tty
      printf '\n' >/dev/tty
    else
      IFS= read -r key_val || true
    fi
  fi

  if [[ -z "$key_val" ]]; then
    avt_warn "Valor vacío; operación cancelada."
    return 1
  fi

  # Escapar comillas simples de forma segura para Bash/Zsh
  local escaped_val="${key_val//\'/\'\\\'\'}"
  local tmp_file
  tmp_file="$(umask 077 && mktemp "${AVT_SECRETS_FILE}.XXXXXX")"

  grep -vE "^export ${key_name}=" "$AVT_SECRETS_FILE" > "$tmp_file" || true
  printf "export %s='%s'\n" "$key_name" "$escaped_val" >> "$tmp_file"
  chmod 600 "$tmp_file"
  mv "$tmp_file" "$AVT_SECRETS_FILE"
  chmod 600 "$AVT_SECRETS_FILE"

  avt_ok "Variable ${key_name} guardada en ${AVT_SECRETS_FILE} (chmod 600)."
  avt_info "Ejecuta 'source $(avt_shell_rc)' o abre una nueva sesión para activarla."
}

avt_secrets_list() {
  avt_secrets_init
  if [[ ! -s "$AVT_SECRETS_FILE" ]]; then
    avt_warn "No hay API keys guardadas todavía. Usa: avt secrets set"
    return 0
  fi

  avt_info "Claves configuradas en ${AVT_SECRETS_FILE}:"
  local k
  while IFS= read -r line; do
    [[ "$line" =~ ^export\ ([A-Z0-9_]+)=\'(.*)\'$ ]] || continue
    k="${BASH_REMATCH[1]}"
    printf '  %-22s ****\n' "$k"
  done < "$AVT_SECRETS_FILE"
}

avt_secrets_remove() {
  local key_name="${1:-}"
  local tmp_file

  if [[ ! "$key_name" =~ ^[A-Z_][A-Z0-9_]*$ ]]; then
    avt_err "Uso: avt secrets remove NOMBRE (MAYÚSCULAS y guiones bajos)"
    return 2
  fi
  if [[ ! -f "$AVT_SECRETS_FILE" ]]; then
    avt_warn "No hay una bóveda de secretos configurada."
    return 0
  fi
  if ! grep -Eq "^export ${key_name}=" "$AVT_SECRETS_FILE"; then
    avt_warn "La clave ${key_name} no existe en la bóveda."
    return 1
  fi

  tmp_file="$(umask 077 && mktemp "${AVT_SECRETS_FILE}.XXXXXX")"
  grep -vE "^export ${key_name}=" "$AVT_SECRETS_FILE" > "$tmp_file" || true
  chmod 600 "$tmp_file"
  mv "$tmp_file" "$AVT_SECRETS_FILE"
  chmod 600 "$AVT_SECRETS_FILE"
  avt_ok "Variable ${key_name} eliminada de la bóveda."
}

# Verificación de solo lectura: nunca muestra valores.
avt_secrets_check() {
  local mode line bad=0 count=0
  local -a seen=()
  local k seen_key

  if [[ ! -f "$AVT_SECRETS_FILE" ]]; then
    avt_info "No hay bóveda de secretos configurada (opcional)."
    return 0
  fi
  mode="$(stat -c '%a' "$AVT_SECRETS_FILE" 2>/dev/null || printf 'desconocido')"
  if [[ "$mode" != "600" ]]; then
    avt_ui_error_box "Permisos inseguros en la bóveda de secretos" \
      "Permisos actuales: ${mode}" \
      "Ejecuta: chmod 600 ${AVT_SECRETS_FILE}"
    return 1
  fi

  while IFS= read -r line; do
    [[ -z "$line" ]] && continue
    if [[ ! "$line" =~ ^export\ ([A-Z_][A-Z0-9_]*)=\'.*\'$ ]]; then
      avt_warn "Línea con formato inválido en la bóveda (no se muestra su contenido)."
      bad=1
      continue
    fi
    k="${BASH_REMATCH[1]}"
    for seen_key in "${seen[@]}"; do
      if [[ "$seen_key" == "$k" ]]; then
        avt_warn "Clave duplicada en la bóveda: ${k}"
        bad=1
      fi
    done
    seen+=("$k")
    count=$((count + 1))
  done < "$AVT_SECRETS_FILE"

  if (( bad )); then
    return 1
  fi
  avt_ok "Bóveda de secretos válida: ${count} clave(s), permisos 600."
}

# Ejecuta una herramienta con las claves cargadas solo en el proceso hijo.
avt_run_with_secrets() {
  if (( $# == 0 )); then
    avt_err "Uso: avt run <herramienta> [argumentos...]"
    return 2
  fi
  if [[ -f "$AVT_SECRETS_FILE" ]]; then
    local mode
    mode="$(stat -c '%a' "$AVT_SECRETS_FILE" 2>/dev/null || printf 'desconocido')"
    if [[ "$mode" != "600" ]]; then
      avt_err "La bóveda de secretos tiene permisos ${mode}; se requiere 600."
      return 1
    fi
  fi
  (
    if [[ -f "$AVT_SECRETS_FILE" ]]; then
      set -a
      # shellcheck disable=SC1090 # La ruta de la bóveda es dinámica y verificada.
      source "$AVT_SECRETS_FILE"
      set +a
    fi
    exec "$@"
  )
}
