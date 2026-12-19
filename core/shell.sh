#!/usr/bin/env bash
set -Eeuo pipefail

AVT_SHELL_BANNER_START="# >>> avt:shell-banner >>>"
AVT_SHELL_BANNER_END="# <<< avt:shell-banner <<<"
AVT_SHELL_THEME_START="# >>> avt:shell-theme >>>"
AVT_SHELL_THEME_END="# <<< avt:shell-theme <<<"
AVT_SHELL_P10K_START="# >>> avt:p10k-config >>>"
AVT_SHELL_P10K_END="# <<< avt:p10k-config <<<"

avt_shell_strip_managed_blocks() {
  local input_file="$1"
  local output_file="$2"

  if [[ ! -f "$input_file" ]]; then
    : > "$output_file"
    return 0
  fi

  awk \
    -v bs="$AVT_SHELL_BANNER_START" \
    -v be="$AVT_SHELL_BANNER_END" \
    -v ts="$AVT_SHELL_THEME_START" \
    -v te="$AVT_SHELL_THEME_END" \
    -v ps="$AVT_SHELL_P10K_START" \
    -v pe="$AVT_SHELL_P10K_END" '
    function is_start(line) { return line == bs || line == ts || line == ps }
    function is_end(line) { return line == be || line == te || line == pe }
    {
      if (is_start($0)) {
        if (skip) { failed = 1; exit 1 }
        skip = 1
        next
      }
      if (is_end($0)) {
        if (!skip) { failed = 1; exit 1 }
        skip = 0
        next
      }
      if (!skip) print
    }
    END { if (skip || failed) exit 1 }
  ' "$input_file" > "$output_file"
}

avt_shell_marker_counts() {
  local file="$1"
  local marker="$2"
  awk -v marker="$marker" '$0 == marker { count++ } END { print count + 0 }' "$file"
}

avt_shell_banner_rc_has_block() {
  local rc_file="$1"
  [[ -f "$rc_file" ]] && grep -Fq "$AVT_SHELL_BANNER_START" "$rc_file" && grep -Fq "$AVT_SHELL_BANNER_END" "$rc_file"
}

avt_shell_banner_in_use() {
  avt_shell_banner_rc_has_block "${HOME}/.zshrc" || avt_shell_banner_rc_has_block "${HOME}/.bashrc"
}

avt_shell_banner_rc_state() {
  local rc_file="$1"
  local dest="${AVT_CONFIG_DIR}/banner.zsh"
  local template="${AVT_ROOT}/core/banner.zsh"

  if ! avt_shell_banner_rc_has_block "$rc_file"; then
    printf 'missing\n'
    return 0
  fi
  if [[ -f "$dest" ]] && { [[ ! -f "$template" ]] || cmp -s "$template" "$dest"; }; then
    printf 'active\n'
  else
    printf 'outdated\n'
  fi
}

avt_shell_install_banner_file() {
  local template="${AVT_ROOT}/core/banner.zsh"
  local dest="${AVT_CONFIG_DIR}/banner.zsh"
  local tmp

  if [[ ! -f "$template" ]]; then
    avt_err "No se encontró la plantilla del banner: ${template}"
    return 1
  fi
  mkdir -p "$AVT_CONFIG_DIR"
  if [[ -e "$dest" && ! -f "$dest" ]]; then
    avt_err "${dest} existe pero no es un archivo regular."
    return 1
  fi
  if [[ -f "$dest" ]] && cmp -s "$template" "$dest"; then
    return 0
  fi
  if command -v zsh >/dev/null 2>&1 && ! zsh -n "$template"; then
    avt_err "La plantilla del banner no pasó la validación de sintaxis de Zsh."
    return 1
  fi
  if command -v bash >/dev/null 2>&1 && ! bash -n "$template"; then
    avt_err "La plantilla del banner no pasó la validación de sintaxis de Bash."
    return 1
  fi

  tmp="$(umask 077 && mktemp "${dest}.XXXXXX")"
  if ! cp "$template" "$tmp" || ! chmod 600 "$tmp" || ! mv "$tmp" "$dest"; then
    rm -f "$tmp"
    avt_err "No se pudo actualizar ${dest}."
    return 1
  fi
}

avt_shell_strip_banner_only() {
  local input_file="$1"
  local output_file="$2"

  if [[ ! -f "$input_file" ]]; then
    : > "$output_file"
    return 0
  fi
  awk -v bs="$AVT_SHELL_BANNER_START" -v be="$AVT_SHELL_BANNER_END" '
    $0 == bs { if (skip) { failed = 1; exit 1 } skip = 1; next }
    $0 == be { if (!skip) { failed = 1; exit 1 } skip = 0; next }
    !skip { print }
    END { if (skip || failed) exit 1 }
  ' "$input_file" > "$output_file"
}

avt_shell_apply_banner_rc() {
  local rc_file="$1"
  local banner_file="$2"
  local stripped output starts ends banner_path_q backup_dir backup_file

  if [[ -L "$rc_file" || ( -e "$rc_file" && ! -f "$rc_file" ) ]]; then
    avt_err "${rc_file} no es un archivo regular; no se modificó."
    return 1
  fi
  if [[ -f "$rc_file" ]]; then
    starts="$(avt_shell_marker_counts "$rc_file" "$AVT_SHELL_BANNER_START")"
    ends="$(avt_shell_marker_counts "$rc_file" "$AVT_SHELL_BANNER_END")"
    if [[ "$starts" != "$ends" || "$starts" -gt 1 ]]; then
      avt_err "Se detectó un bloque de banner Avant incompleto o duplicado en ${rc_file}; no se modificó."
      return 1
    fi
  fi

  stripped="$(mktemp)"
  output="$(mktemp "${rc_file}.avt.XXXXXX")"
  if ! avt_shell_strip_banner_only "$rc_file" "$stripped"; then
    rm -f "$stripped" "$output"
    avt_err "No se pudo interpretar el bloque de banner en ${rc_file}."
    return 1
  fi

  printf -v banner_path_q '%q' "$banner_file"
  {
    printf '%s\n' "$AVT_SHELL_BANNER_START"
    printf 'if [[ -t 1 && "$-" == *i* && -r %s ]]; then\n' "$banner_path_q"
    printf '  source %s\n' "$banner_path_q"
    printf 'fi\n'
    printf '\n%s\n' "$AVT_SHELL_BANNER_END"
    cat "$stripped"
  } > "$output"

  if [[ "${rc_file##*/}" == *zsh* ]] && command -v zsh >/dev/null 2>&1 && ! zsh -n "$output"; then
    rm -f "$stripped" "$output"
    avt_err "La configuración generada de ${rc_file} no pasó la validación de sintaxis de Zsh."
    return 1
  fi
  if [[ "${rc_file##*/}" == *bash* ]] && command -v bash >/dev/null 2>&1 && ! bash -n "$output"; then
    rm -f "$stripped" "$output"
    avt_err "La configuración generada de ${rc_file} no pasó la validación de sintaxis de Bash."
    return 1
  fi

  if [[ -f "$rc_file" ]] && cmp -s "$output" "$rc_file"; then
    rm -f "$stripped" "$output"
    return 0
  fi

  if [[ -f "$rc_file" ]]; then
    backup_dir="${AVT_CONFIG_DIR}/backups"
    mkdir -p "$backup_dir"
    backup_file="$(umask 077 && mktemp "${backup_dir}/${rc_file##*/}.XXXXXX")"
    cp -p "$rc_file" "$backup_file"
    chmod "$(stat -c '%a' "$rc_file")" "$output"
  else
    chmod 600 "$output"
  fi
  mv "$output" "$rc_file"
  rm -f "$stripped"
}

avt_shell_legacy_banner_lines() {
  local rc_file="$1"
  [[ -f "$rc_file" ]] || return 0
  awk '/^[[:space:]]*#/ { next } /core-termux/ && /banner/ { print NR ":" $0 }' "$rc_file"
}

avt_shell_disable_legacy_banner() {
  local rc_file="$1"
  local lines backup_dir backup_file tmp

  if [[ ! -f "$rc_file" ]]; then
    avt_info "No existe ${rc_file}; nada que cambiar."
    return 0
  fi
  if [[ -L "$rc_file" ]]; then
    avt_err "${rc_file} es un enlace simbólico; no se modificó."
    return 1
  fi
  lines="$(avt_shell_legacy_banner_lines "$rc_file")"
  if [[ -z "$lines" ]]; then
    avt_info "No se detectó banner legado de Core-Termux en ${rc_file}."
    return 0
  fi

  backup_dir="${AVT_CONFIG_DIR}/backups"
  mkdir -p "$backup_dir"
  backup_file="$(umask 077 && mktemp "${backup_dir}/legacy-banner.XXXXXX")"
  cp -p "$rc_file" "$backup_file"
  tmp="$(mktemp "${rc_file}.avt.XXXXXX")"
  awk '
    /^[[:space:]]*#/ { print; next }
    /core-termux/ && /banner/ { print "# [avt legacy-disabled] " $0; next }
    { print }
  ' "$rc_file" > "$tmp"
  if [[ "${rc_file##*/}" == *zsh* ]] && command -v zsh >/dev/null 2>&1 && ! zsh -n "$tmp"; then
    rm -f "$tmp"
    avt_err "La modificación de ${rc_file} no pasó la validación de sintaxis de Zsh."
    return 1
  fi
  if [[ "${rc_file##*/}" == *bash* ]] && command -v bash >/dev/null 2>&1 && ! bash -n "$tmp"; then
    rm -f "$tmp"
    avt_err "La modificación de ${rc_file} no pasó la validación de sintaxis de Bash."
    return 1
  fi
  chmod "$(stat -c '%a' "$rc_file")" "$tmp"
  mv "$tmp" "$rc_file"
  avt_ok "Banner legado de Core-Termux comentado en ${rc_file} (copia: ${backup_file})."
}

avt_shell_maybe_disable_legacy_banner() {
  local rc_file="$1"
  local lines line

  lines="$(avt_shell_legacy_banner_lines "$rc_file")"
  [[ -n "$lines" ]] || return 0
  avt_warn "Se detectó un banner legado de Core-Termux en ${rc_file}:"
  while IFS= read -r line; do
    printf '  %s\n' "$line"
  done <<< "$lines"

  if avt_has_tty; then
    if AVT_ASSUME_YES="${AVT_ASSUME_YES:-false}" avt_confirm "¿Comentar el banner legado de Core-Termux en ${rc_file}? Se guardará copia."; then
      avt_shell_disable_legacy_banner "$rc_file"
    else
      avt_info "Se conservó el banner legado. Puedes comentarlo con: avt shell legacy disable"
    fi
  else
    avt_info "Puedes comentarlo con: avt shell legacy disable"
  fi
}

avt_shell_banner_status() {
  local active_rc rc_file state legacy lines
  active_rc="$(avt_shell_rc)"
  avt_info "Shell activo: ${SHELL:-no detectado} · rc activo: ${active_rc}"
  avt_info "Banner del dashboard: disponible siempre al ejecutar avt"

  for rc_file in "${HOME}/.zshrc" "${HOME}/.bashrc"; do
    state="$(avt_shell_banner_rc_state "$rc_file")"
    lines="$(avt_shell_legacy_banner_lines "$rc_file")"
    if [[ "$rc_file" != "$active_rc" && "$state" == "missing" ]]; then
      if [[ -n "$lines" ]]; then
        while IFS= read -r legacy; do
          avt_warn "Banner legado de Core-Termux en ${rc_file}: ${legacy}"
        done <<< "$lines"
      fi
      continue
    fi
    case "$state" in
      active)   avt_ok "Banner de shell activo en ${rc_file}" ;;
      outdated) avt_warn "Banner de shell desactualizado en ${rc_file}; ejecuta: avt shell setup o avt shell banner install" ;;
      missing)  avt_warn "Banner de shell no instalado en ${rc_file}; ejecuta: avt shell setup o avt shell banner install" ;;
    esac
    if [[ -n "$lines" ]]; then
      while IFS= read -r legacy; do
        avt_warn "Banner legado de Core-Termux en ${rc_file}: ${legacy}"
      done <<< "$lines"
    fi
  done
}

avt_shell_banner_install() {
  local target_kind="${1:-auto}"
  local active_rc rc_file snapshot_id=""
  shift || true
  if (( $# > 0 )); then
    avt_err "Uso: avt shell banner install [auto|bash|zsh]"
    return 2
  fi

  if [[ "$target_kind" == "auto" ]]; then
    active_rc="$(avt_shell_rc)"
    case "${active_rc##*/}" in
      .zshrc) target_kind="zsh" ;;
      *)      target_kind="bash" ;;
    esac
  fi
  case "$target_kind" in
    bash) rc_file="${HOME}/.bashrc" ;;
    zsh)  rc_file="${HOME}/.zshrc" ;;
    *)    avt_err "Shell no válida: ${target_kind}. Usa: auto | bash | zsh"; return 2 ;;
  esac

  if declare -F avt_snapshot_auto >/dev/null 2>&1; then
    snapshot_id="$(avt_snapshot_auto "shell:banner")"
  fi
  avt_shell_install_banner_file || return 1
  if declare -F avt_shell_maybe_disable_legacy_banner >/dev/null 2>&1; then
    avt_shell_maybe_disable_legacy_banner "$rc_file"
  fi
  avt_shell_apply_banner_rc "$rc_file" "${AVT_CONFIG_DIR}/banner.zsh" || return 1
  if declare -F avt_history_add >/dev/null 2>&1; then
    avt_history_add "shell:banner" ok "banner en ${rc_file}" "${snapshot_id:-}"
  fi
  avt_ok "Banner Avant instalado o actualizado en ${rc_file}."
  avt_ui_hint "Abre una nueva terminal o ejecuta: source ${rc_file}"
}

avt_shell_sync_banner_after_update() {
  local template="${AVT_ROOT}/core/banner.zsh"
  local dest="${AVT_CONFIG_DIR}/banner.zsh"

  [[ -f "$template" ]] || return 1
  if [[ ! -f "$dest" ]] && ! avt_shell_banner_in_use; then
    return 1
  fi
  if [[ -f "$dest" ]] && cmp -s "$template" "$dest"; then
    return 1
  fi
  avt_shell_install_banner_file || return 1
  return 0
}

avt_shell_validate_rc() {
  local rc_file="$1"

  if [[ -L "$rc_file" ]]; then
    avt_err "${rc_file} es un enlace simbólico; no se modificó."
    return 1
  fi
  if [[ -e "$rc_file" && ! -f "$rc_file" ]]; then
    avt_err "${rc_file} no es un archivo regular; no se modificó."
    return 1
  fi

  if [[ -f "$rc_file" ]]; then
    local marker starts ends
    for marker in "$AVT_SHELL_BANNER_START|$AVT_SHELL_BANNER_END" \
      "$AVT_SHELL_THEME_START|$AVT_SHELL_THEME_END" \
      "$AVT_SHELL_P10K_START|$AVT_SHELL_P10K_END"; do
      starts="$(avt_shell_marker_counts "$rc_file" "${marker%%|*}")"
      ends="$(avt_shell_marker_counts "$rc_file" "${marker#*|}")"
      if [[ "$starts" != "$ends" || "$starts" -gt 1 ]]; then
        avt_err "Se detectó un bloque avt incompleto o duplicado en ${rc_file}; no se modificó."
        return 1
      fi
    done

    if awk '/^[[:space:]]*(export[[:space:]]+)?ZSH_CUSTOM[[:space:]]*=/ { found++ } END { exit(found == 0 ? 0 : 1) }' "$rc_file"; then
      :
    else
      avt_err "${rc_file} define ZSH_CUSTOM manualmente. Conserva esa ruta y configúrala antes de activar Powerlevel10k."
      return 1
    fi
  fi
}

avt_shell_backup_rc() {
  local rc_file="$1"
  local backup_dir="${AVT_CONFIG_DIR}/backups"
  local backup_value marker_tmp

  mkdir -p "$backup_dir"
  if [[ -f "$rc_file" ]]; then
    backup_value="$(umask 077 && mktemp "${backup_dir}/zshrc.XXXXXX")"
    cp -p "$rc_file" "$backup_value"
  else
    backup_value="__AVT_ABSENT__"
  fi

  marker_tmp="$(umask 077 && mktemp "${AVT_CONFIG_DIR}/zshrc-backup.path.XXXXXX")"
  printf '%s\n' "$backup_value" > "$marker_tmp"
  chmod 600 "$marker_tmp"
  mv "$marker_tmp" "${AVT_CONFIG_DIR}/zshrc-backup.path"
}

avt_shell_apply_zshrc() {
  local rc_file="$1"
  local omz_dir="$2"
  local banner_file="$3"

  avt_shell_validate_rc "$rc_file" || return 1

  local stripped_file themed_file output_file theme_source_count plugin_count
  local zsh_path_q banner_path_q
  stripped_file="$(mktemp)"
  themed_file="$(mktemp)"
  output_file="$(mktemp "${HOME}/.zshrc.avt.XXXXXX")"

  if ! avt_shell_strip_managed_blocks "$rc_file" "$stripped_file"; then
    avt_err "No se pudo interpretar la configuración actual de Zsh."
    rm -f "$stripped_file" "$themed_file" "$output_file"
    return 1
  fi

  theme_source_count="$(awk '/^[[:space:]]*(source|\.)[[:space:]]+.*oh-my-zsh\.sh/ { count++ } END { print count + 0 }' "$stripped_file")"
  if (( theme_source_count > 1 )); then
    avt_err "${rc_file} carga Oh My Zsh más de una vez; no se modificó."
    rm -f "$stripped_file" "$themed_file" "$output_file"
    return 1
  fi
  if (( theme_source_count == 1 )); then
    local source_line
    source_line="$(awk '/^[[:space:]]*(source|\.)[[:space:]]+.*oh-my-zsh\.sh/ { print; exit }' "$stripped_file")"
    if [[ "$source_line" != *'$ZSH'* && "$source_line" != *'${ZSH}'* ]]; then
      avt_err "La carga de Oh My Zsh usa una ruta personalizada; no se alteró."
      rm -f "$stripped_file" "$themed_file" "$output_file"
      return 1
    fi
  fi

  printf -v zsh_path_q '%q' "$omz_dir"
  if (( theme_source_count == 1 )); then
    awk \
      -v start="$AVT_SHELL_THEME_START" \
      -v end="$AVT_SHELL_THEME_END" \
      -v zsh_path="$zsh_path_q" '
      !inserted && /^[[:space:]]*(source|\.)[[:space:]]+.*oh-my-zsh\.sh/ {
        print start
        print "export ZSH=" zsh_path
        print "ZSH_THEME=\"powerlevel10k/powerlevel10k\""
        print end
        inserted = 1
      }
      { print }
      END { if (!inserted) exit 1 }
    ' "$stripped_file" > "$themed_file" || {
      avt_err "No se pudo insertar la configuración de Powerlevel10k."
      rm -f "$stripped_file" "$themed_file" "$output_file"
      return 1
    }
  else
    cp "$stripped_file" "$themed_file"
    plugin_count="$(awk '/^[[:space:]]*plugins[[:space:]]*=/ { count++ } END { print count + 0 }' "$stripped_file")"
    {
      printf '\n%s\n' "$AVT_SHELL_THEME_START"
      printf 'export ZSH=%s\n' "$zsh_path_q"
      printf 'ZSH_THEME="powerlevel10k/powerlevel10k"\n'
      if (( plugin_count == 0 )); then
        printf 'plugins=(git)\n'
      fi
      printf 'source "$ZSH/oh-my-zsh.sh"\n'
      printf '%s\n' "$AVT_SHELL_THEME_END"
    } >> "$themed_file"
  fi

  if ! grep -Eq '^[[:space:]]*[^#].*source .*p10k\.zsh' "$themed_file"; then
    {
      printf '\n%s\n' "$AVT_SHELL_P10K_START"
      printf '[[ ! -f "$HOME/.p10k.zsh" ]] || source "$HOME/.p10k.zsh"\n'
      printf '%s\n' "$AVT_SHELL_P10K_END"
    } >> "$themed_file"
  fi

  printf -v banner_path_q '%q' "$banner_file"
  {
    printf '%s\n' "$AVT_SHELL_BANNER_START"
    printf 'if [[ -o interactive && -t 1 && -r %s ]]; then\n' "$banner_path_q"
    printf '  source %s\n' "$banner_path_q"
    printf 'fi\n'
    printf '\n%s\n' "$AVT_SHELL_BANNER_END"
    cat "$themed_file"
  } > "$output_file"

  if ! zsh -n "$output_file" || ! zsh -n "$banner_file"; then
    avt_err "La configuración generada no pasó la validación de sintaxis de Zsh."
    rm -f "$stripped_file" "$themed_file" "$output_file"
    return 1
  fi

  if [[ -f "$rc_file" ]] && cmp -s "$output_file" "$rc_file"; then
    avt_ok "Zsh ya tiene la configuración Avant aplicada."
    rm -f "$stripped_file" "$themed_file" "$output_file"
    return 0
  fi

  avt_shell_backup_rc "$rc_file"
  if [[ -f "$rc_file" ]]; then
    chmod "$(stat -c '%a' "$rc_file")" "$output_file"
  else
    chmod 600 "$output_file"
  fi
  mv "$output_file" "$rc_file"
  rm -f "$stripped_file" "$themed_file"
  avt_ok "Zsh configurado con Powerlevel10k y banner Avant. Copia previa registrada en ${AVT_CONFIG_DIR}/zshrc-backup.path."
}

avt_shell_setup() {
  if ! command -v zsh >/dev/null 2>&1 || ! command -v git >/dev/null 2>&1; then
    avt_err "Instala primero los requisitos con: avt install shell"
    return 1
  fi

  avt_shell_validate_rc "${HOME}/.zshrc" || return 1

  local omz_dir="${AVT_ZSH_DIR:-${HOME}/.oh-my-zsh}"
  local theme_dir="${omz_dir}/custom/themes/powerlevel10k"
  local banner_file="${AVT_CONFIG_DIR}/banner.zsh"
  local active_rc snapshot_id=""
  if declare -F avt_snapshot_auto >/dev/null 2>&1; then
    snapshot_id="$(avt_snapshot_auto "shell:setup")"
  fi

  active_rc="$(avt_shell_rc)"
  avt_shell_maybe_disable_legacy_banner "${HOME}/.zshrc"
  if [[ "${active_rc##*/}" == ".bashrc" ]]; then
    avt_shell_maybe_disable_legacy_banner "$active_rc"
  fi

  if [[ -e "$omz_dir" ]]; then
    if [[ ! -f "${omz_dir}/oh-my-zsh.sh" ]]; then
      avt_err "${omz_dir} existe pero no parece una instalación de Oh My Zsh; no se sobrescribió."
      return 1
    fi
  else
    avt_info "Instalando Oh My Zsh en ${omz_dir}..."
    if ! git clone --depth 1 https://github.com/ohmyzsh/ohmyzsh.git "$omz_dir"; then
      avt_err "No se pudo instalar Oh My Zsh."
      return 1
    fi
  fi

  if [[ -e "$theme_dir" ]]; then
    if [[ ! -f "${theme_dir}/powerlevel10k.zsh-theme" ]]; then
      avt_err "${theme_dir} existe pero no parece Powerlevel10k; no se sobrescribió."
      return 1
    fi
  else
    mkdir -p "$(dirname "$theme_dir")"
    avt_info "Instalando Powerlevel10k en ${theme_dir}..."
    if ! git clone --depth 1 https://github.com/romkatv/powerlevel10k.git "$theme_dir"; then
      avt_err "No se pudo instalar Powerlevel10k."
      return 1
    fi
  fi

  mkdir -p "$AVT_CONFIG_DIR"
  avt_shell_install_banner_file || return 1

  avt_shell_apply_zshrc "${HOME}/.zshrc" "$omz_dir" "$banner_file" || return 1
  if [[ "${active_rc##*/}" == ".bashrc" ]]; then
    avt_shell_apply_banner_rc "$active_rc" "$banner_file" || return 1
  fi
  if [[ "${SHELL##*/}" != "zsh" ]]; then
    avt_warn "Tu shell predeterminada no es Zsh. El banner se aplicó en ${active_rc}; abre una sesión Zsh para el prompt completo."
  fi
  if [[ ! -f "${HOME}/.p10k.zsh" ]]; then
    avt_info "Tras aplicar una Nerd Font, ejecuta 'p10k configure' para crear ~/.p10k.zsh."
  fi
  if declare -F avt_history_add >/dev/null 2>&1; then
    avt_history_add "shell:setup" ok "Zsh + Powerlevel10k + banner" "${snapshot_id:-}"
  fi
}

avt_shell_status() {
  local omz_dir="${AVT_ZSH_DIR:-${HOME}/.oh-my-zsh}"
  local theme_dir="${omz_dir}/custom/themes/powerlevel10k"
  local theme="no configurado"

  avt_shell_banner_status
  if command -v zsh >/dev/null 2>&1; then avt_ok "zsh disponible"; else avt_warn "zsh no instalado (usa: avt install shell)"; fi
  if [[ -f "${omz_dir}/oh-my-zsh.sh" ]]; then avt_ok "Oh My Zsh disponible"; else avt_warn "Oh My Zsh no instalado"; fi
  if [[ -f "${theme_dir}/powerlevel10k.zsh-theme" ]]; then avt_ok "Powerlevel10k disponible"; else avt_warn "Powerlevel10k no instalado"; fi
  if [[ -f "${HOME}/.p10k.zsh" ]]; then avt_ok "Configuración ~/.p10k.zsh presente"; else avt_info "Falta ~/.p10k.zsh; se crea con p10k configure"; fi
  if [[ -f "${HOME}/.zshrc" ]]; then
    theme="$(awk '/^[[:space:]]*ZSH_THEME[[:space:]]*=/ { value=$0 } END { if (value) print value }' "${HOME}/.zshrc")"
    [[ -n "$theme" ]] || theme="sin asignación ZSH_THEME"
  else
    theme="${HOME}/.zshrc no existe"
  fi
  printf '  Tema en .zshrc: %s\n' "$theme"
  if [[ -f "${HOME}/.termux/font.ttf" ]]; then
    avt_info "Fuente Termux configurada; su compatibilidad Nerd Font debe comprobarse visualmente."
  else
    avt_warn "No hay una fuente personalizada en ~/.termux/font.ttf."
  fi
}

avt_shell_restore() {
  local marker_file="${AVT_CONFIG_DIR}/zshrc-backup.path"
  local rc_file="${HOME}/.zshrc"
  if [[ ! -f "$marker_file" ]]; then
    avt_err "No existe una copia Avant de .zshrc para restaurar."
    return 1
  fi
  if [[ -L "$rc_file" || ( -e "$rc_file" && ! -f "$rc_file" ) ]]; then
    avt_err "${rc_file} no es un archivo regular; no se modificó."
    return 1
  fi

  local snapshot_id=""
  if declare -F avt_snapshot_auto >/dev/null 2>&1; then
    snapshot_id="$(avt_snapshot_auto "shell:restore")"
  fi

  local backup_path
  IFS= read -r backup_path < "$marker_file"
  if [[ "$backup_path" == "__AVT_ABSENT__" ]]; then
    if [[ -f "$rc_file" ]]; then
      local stripped_file
      stripped_file="$(mktemp)"
      if ! avt_shell_strip_managed_blocks "$rc_file" "$stripped_file"; then
        rm -f "$stripped_file"
        avt_err "No se pudo retirar el bloque Avant de ${rc_file}."
        return 1
      fi
      if [[ ! -s "$stripped_file" ]]; then
        rm -f "$rc_file"
      else
        mv "$stripped_file" "$rc_file"
      fi
    fi
  else
    if [[ "$backup_path" != "${AVT_CONFIG_DIR}/backups/zshrc."* || ! -f "$backup_path" ]]; then
      avt_err "La copia de seguridad registrada no existe o no es válida."
      return 1
    fi
    if [[ -f "$rc_file" ]]; then
      local safety_copy
      safety_copy="$(umask 077 && mktemp "${AVT_CONFIG_DIR}/backups/zshrc-before-restore.XXXXXX")"
      cp -p "$rc_file" "$safety_copy"
      avt_info "Configuración actual respaldada en ${safety_copy}"
    fi
    cp -p "$backup_path" "$rc_file"
  fi

  rm -f "$marker_file"
  if declare -F avt_history_add >/dev/null 2>&1; then
    avt_history_add "shell:restore" ok "configuración previa de .zshrc" "${snapshot_id:-}"
  fi
  avt_ok "Configuración Zsh restaurada. Oh My Zsh, Powerlevel10k y la fuente se mantienen instalados."
}

avt_shell_font_set() {
  local source_file="${1:-}"
  if [[ -z "$source_file" || ! -f "$source_file" ]]; then
    avt_err "Uso: avt shell font set /ruta/a/una-fuente-Nerd.ttf"
    return 2
  fi
  if [[ ! "$source_file" =~ \.(ttf|otf)$ ]]; then
    avt_err "La fuente debe tener extensión .ttf u .otf."
    return 2
  fi

  local termux_dir="${HOME}/.termux"
  local target_file="${termux_dir}/font.ttf"
  local marker_file="${AVT_CONFIG_DIR}/font-backup.path"
  mkdir -p "$termux_dir" "${AVT_CONFIG_DIR}"

  if [[ -L "$target_file" || ( -e "$target_file" && ! -f "$target_file" ) ]]; then
    avt_err "${target_file} no es un archivo regular; no se modificó."
    return 1
  fi

  if [[ "$(readlink -f "$source_file")" == "$(readlink -f "$target_file" 2>/dev/null || true)" ]]; then
    avt_warn "La fuente ya está instalada en ${target_file}."
    return 0
  fi

  local snapshot_id=""
  if declare -F avt_snapshot_auto >/dev/null 2>&1; then
    snapshot_id="$(avt_snapshot_auto "shell:font")"
  fi

  local backup_value marker_tmp
  if [[ -e "$target_file" ]]; then
    local backup_dir="${AVT_CONFIG_DIR}/backups"
    mkdir -p "$backup_dir"
    backup_value="$(umask 077 && mktemp "${backup_dir}/font.XXXXXX")"
    cp -p "$target_file" "$backup_value"
  else
    backup_value="__AVT_FONT_ABSENT__"
  fi
  marker_tmp="$(umask 077 && mktemp "${marker_file}.XXXXXX")"
  printf '%s\n' "$backup_value" > "$marker_tmp"
  chmod 600 "$marker_tmp"
  mv "$marker_tmp" "$marker_file"

  cp "$source_file" "$target_file"
  chmod 644 "$target_file"
  if declare -F avt_history_add >/dev/null 2>&1; then
    avt_history_add "shell:font" ok "fuente instalada en ${target_file}" "${snapshot_id:-}"
  fi
  avt_ok "Fuente instalada en ${target_file}; reinicia Termux para aplicarla."
}

avt_shell_font_install() {
  if (( $# > 1 )); then
    avt_err "Uso: avt shell font install [archivo.ttf]"
    return 2
  fi

  local source_file="${1:-${AVT_ROOT}/assets/fonts/MesloLGS NF Regular.ttf}"
  avt_shell_font_set "$source_file"
}

avt_shell_font_restore() {
  local marker_file="${AVT_CONFIG_DIR}/font-backup.path"
  local target_file="${HOME}/.termux/font.ttf"
  if [[ ! -f "$marker_file" ]]; then
    avt_err "No hay una fuente Avant que restaurar."
    return 1
  fi
  if [[ -L "$target_file" || ( -e "$target_file" && ! -f "$target_file" ) ]]; then
    avt_err "${target_file} no es un archivo regular; no se modificó."
    return 1
  fi

  local snapshot_id=""
  if declare -F avt_snapshot_auto >/dev/null 2>&1; then
    snapshot_id="$(avt_snapshot_auto "shell:font-restore")"
  fi

  local backup_path
  IFS= read -r backup_path < "$marker_file"
  if [[ -f "$target_file" ]]; then
    local safety_copy
    safety_copy="$(umask 077 && mktemp "${AVT_CONFIG_DIR}/backups/font-before-restore.XXXXXX")"
    cp -p "$target_file" "$safety_copy"
    avt_info "Fuente actual respaldada en ${safety_copy}"
  fi
  if [[ "$backup_path" == "__AVT_FONT_ABSENT__" ]]; then
    rm -f "$target_file"
  else
    if [[ "$backup_path" != "${AVT_CONFIG_DIR}/backups/font."* || ! -f "$backup_path" ]]; then
      avt_err "La copia de seguridad de la fuente no existe o no es válida."
      return 1
    fi
    cp -p "$backup_path" "$target_file"
    chmod 644 "$target_file"
  fi

  rm -f "$marker_file"
  if declare -F avt_history_add >/dev/null 2>&1; then
    avt_history_add "shell:font-restore" ok "fuente anterior restaurada" "${snapshot_id:-}"
  fi
  avt_ok "Fuente anterior restaurada. Reinicia Termux para aplicarla."
}
