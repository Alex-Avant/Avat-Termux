#!/usr/bin/env bash
set -Eeuo pipefail

export AVT_CONFIG_FILE="${AVT_CONFIG_DIR}/config.json"

avt_config_set() {
  local key="$1"
  local val="$2"
  mkdir -p "$AVT_CONFIG_DIR"
  if [[ ! -f "$AVT_CONFIG_FILE" ]]; then
    (umask 077 && printf '{}\n' > "$AVT_CONFIG_FILE")
    chmod 600 "$AVT_CONFIG_FILE"
  fi

  local tmp_file
  tmp_file="$(umask 077 && mktemp "${AVT_CONFIG_FILE}.XXXXXX")"
  if ! jq --arg k "$key" --arg v "$val" '.[$k] = $v' "$AVT_CONFIG_FILE" > "$tmp_file"; then
    rm -f "$tmp_file"
    return 1
  fi
  chmod 600 "$tmp_file"
  mv "$tmp_file" "$AVT_CONFIG_FILE"
}

avt_config_get() {
  local key="$1"
  local fallback="${2:-}"
  if [[ -f "$AVT_CONFIG_FILE" ]]; then
    jq -r --arg k "$key" --arg fb "$fallback" '.[$k] // $fb' "$AVT_CONFIG_FILE"
  else
    printf '%s\n' "$fallback"
  fi
}

avt_glibc_ensure() {
  if avt_has grun && avt_has proot; then
    avt_ok "Capa glibc-runner y proot ya disponibles."
  else
    avt_info "Instalando repositorios y capa de compatibilidad glibc + proot..."
    pkg update -y
    pkg install -y glibc-repo proot
    pkg install -y glibc-runner
  fi

  avt_glibc_detect_mode
}

# Prueba si grun funciona nativo o si Android bloquea syscalls (SIGSYS)
avt_glibc_detect_mode() {
  local test_bin="${AVT_PREFIX}/glibc/bin/true"
  local mode="proot"

  if [[ -x "$test_bin" ]] && grun "$test_bin" >/dev/null 2>&1; then
    mode="native"
    avt_ok "Runtime glibc nativo verificado (máximo rendimiento)."
  elif [[ -x "$test_bin" ]] && proot -b /system:/system grun "$test_bin" >/dev/null 2>&1; then
    mode="proot"
    avt_warn "Kernel restringido: se usará fallback automático 'proot + grun'."
  else
    avt_warn "No se pudo validar binario glibc; se guarda modo seguro 'proot'."
  fi

  avt_config_set "glibc_mode" "$mode"
}

