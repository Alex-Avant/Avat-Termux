#!/usr/bin/env bash
set -Eeuo pipefail

avt_update_self() {
  local marker_file="${AVT_CONFIG_DIR}/managed-install"
  if [[ ! -f "$marker_file" ]]; then
    avt_err "Esta copia no fue instalada por el bootstrap administrado. Actualiza el checkout manualmente con Git."
    return 1
  fi

  local -a install_metadata=()
  mapfile -t install_metadata < "$marker_file"
  if (( ${#install_metadata[@]} < 2 )); then
    avt_err "El registro de instalación está incompleto: ${marker_file}"
    return 1
  fi

  local registered_root active_root expected_remote actual_remote dirty remote_tags latest_tag current_tag highest_tag
  registered_root="$(readlink -f "${install_metadata[0]}")"
  active_root="$(readlink -f "$AVT_ROOT")"
  if [[ -z "$registered_root" || "$registered_root" != "$active_root" ]]; then
    avt_err "Ejecuta avt update desde la instalación administrada registrada en ${marker_file}."
    return 1
  fi

  expected_remote="${install_metadata[1]}"
  if [[ ! "$expected_remote" =~ ^https://github\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+(\.git)?/?$ ]]; then
    avt_err "La URL registrada no es un remoto GitHub HTTPS válido."
    return 1
  fi

  if ! actual_remote="$(git -C "$AVT_ROOT" config --get remote.origin.url 2>/dev/null)"; then
    avt_err "No se pudo leer el remoto origin de la instalación."
    return 1
  fi
  if [[ "$actual_remote" != "$expected_remote" ]]; then
    avt_err "El remoto origin cambió desde la instalación; se rechazó la actualización."
    return 1
  fi

  dirty="$(git -C "$AVT_ROOT" status --porcelain --untracked-files=all)"
  if [[ -n "$dirty" ]]; then
    avt_err "La instalación contiene cambios locales. Respáldalos o restáuralos antes de actualizar."
    return 1
  fi

  if ! remote_tags="$(git -C "$AVT_ROOT" ls-remote --tags --refs origin 'refs/tags/v*')"; then
    avt_err "No se pudieron consultar los tags del remoto."
    return 1
  fi

  latest_tag="$(printf '%s\n' "$remote_tags" | awk '{tag=$2; sub(/^refs\/tags\//, "", tag); if (tag ~ /^v[0-9]+\.[0-9]+\.[0-9]+$/) print tag}' | sort -V | tail -n 1)"
  if [[ -z "$latest_tag" ]]; then
    avt_err "El remoto aún no publica tags estables vMAJOR.MINOR.PATCH."
    return 1
  fi

  if ! current_tag="$(git -C "$AVT_ROOT" describe --tags --exact-match HEAD 2>/dev/null)"; then
    avt_err "La instalación no está fijada a un tag estable; no se actualizará automáticamente."
    return 1
  fi
  if [[ ! "$current_tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    avt_err "El tag instalado no es una versión estable reconocida."
    return 1
  fi

  highest_tag="$(printf '%s\n%s\n' "$current_tag" "$latest_tag" | sort -V | tail -n 1)"
  if [[ "$current_tag" == "$latest_tag" ]]; then
    avt_ok "Avant Termux ya está en la versión estable más reciente (${current_tag})."
    return 0
  fi
  if [[ "$highest_tag" == "$current_tag" ]]; then
    avt_warn "La instalación (${current_tag}) es más nueva que el tag estable remoto (${latest_tag}); no se degradará."
    return 0
  fi

  local snapshot_id=""
  if declare -F avt_snapshot_auto >/dev/null 2>&1; then
    snapshot_id="$(avt_snapshot_auto "framework:update")"
  fi
  avt_info "Actualizando Avant Termux de ${current_tag} a ${latest_tag}..."
  if ! git -C "$AVT_ROOT" fetch --quiet --depth 1 origin "refs/tags/${latest_tag}:refs/tags/${latest_tag}"; then
    avt_err "No se pudo descargar ${latest_tag}."
    if declare -F avt_history_add >/dev/null 2>&1; then
      avt_history_add "framework:update" fail "fetch ${latest_tag}" "${snapshot_id:-}"
    fi
    return 1
  fi
  if ! git -C "$AVT_ROOT" checkout --quiet --detach "$latest_tag"; then
    avt_err "No se pudo cambiar al tag ${latest_tag}."
    if declare -F avt_history_add >/dev/null 2>&1; then
      avt_history_add "framework:update" fail "checkout ${latest_tag}" "${snapshot_id:-}"
    fi
    return 1
  fi

  local banner_updated="false"
  if declare -F avt_shell_sync_banner_after_update >/dev/null 2>&1; then
    if avt_shell_sync_banner_after_update; then
      banner_updated="true"
    fi
  fi
  if declare -F avt_history_add >/dev/null 2>&1; then
    avt_history_add "framework:update" ok "${current_tag} -> ${latest_tag}" "${snapshot_id:-}"
  fi
  avt_ok "Framework actualizado a ${latest_tag}. Reinicia la sesión de avt para cargar la nueva versión."
  if [[ "$banner_updated" == "true" ]]; then
    avt_info "Banner de shell actualizado; abre una nueva terminal o ejecuta: source $(avt_shell_rc)"
  fi
}
