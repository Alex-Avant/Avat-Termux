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
  local key_name="${1:-}"
  local key_val="${2:-}"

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
    if avt_has gum; then
      key_val="$(gum input --password --placeholder "Pega el valor de ${key_name}")"
    else
      read -rsp "Valor para ${key_name}: " key_val
      printf '\n'
    fi
  fi

  if [[ -z "$key_val" ]]; then
    avt_warn "Valor vacío; operación cancelada."
    return 1
  fi

  # Escapar comillas simples de forma segura para Bash/Zsh
  local escaped_val="${key_val//\'/\'\\\'\'}"
  local tmp_file
  tmp_file="$(umask 077 && mktemp)"

  grep -vE "^export ${key_name}=" "$AVT_SECRETS_FILE" > "$tmp_file" || true
  printf "export %s='%s'\n" "$key_name" "$escaped_val" >> "$tmp_file"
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
  while IFS= read -r line; do
    [[ "$line" =~ ^export\ ([A-Z0-9_]+)=\'(.*)\'$ ]] || continue
    local k="${BASH_REMATCH[1]}"
    local v="${BASH_REMATCH[2]}"
    local len="${#v}"
    if (( len > 8 )); then
      printf '  %-22s %s...%s\n' "$k" "${v:0:4}" "${v: -4}"
    else
      printf '  %-22s ****\n' "$k"
    fi
  done < "$AVT_SECRETS_FILE"
}

