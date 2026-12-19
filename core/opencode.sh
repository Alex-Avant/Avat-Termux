#!/usr/bin/env bash
set -Eeuo pipefail

# Instalador genérico de binarios Termux verificados por manifiesto.
avt_binary_install_termux() {
  local manifest="$1"
  local binary_name="$2"
  local label="$binary_name"
  [[ "$binary_name" == "opencode" ]] && label="OpenCode"

  if [[ "$(uname -m)" != "aarch64" ]]; then
    avt_err "${label} empaquetado para Avant solo está disponible para aarch64."
    return 1
  fi

  local metadata version asset sha256 repo download_url binary_file
  if ! metadata="$(jq -cer --arg name "$binary_name" '.termux_bin[]? | select(.name == $name)' "$manifest")"; then
    avt_err "No existe metadata de ${label} en ${manifest}."
    return 1
  fi
  version="$(jq -r '.version // ""' <<< "$metadata")"
  asset="$(jq -r '.asset // ""' <<< "$metadata")"
  sha256="$(jq -r '.sha256 // ""' <<< "$metadata")"
  repo="$(jq -r '.repo // ""' <<< "$metadata")"
  binary_file="$(jq -r '.binary // ""' <<< "$metadata")"
  download_url="$(jq -r '.url // ""' <<< "$metadata")"

  if [[ -z "$binary_file" ]]; then
    binary_file="$binary_name"
  fi
  if [[ -z "$repo" && "$binary_name" == "opencode" ]]; then
    repo="anomalyco/opencode"
  fi
  if [[ ! "$version" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ \
    || ! "$asset" =~ ^[A-Za-z0-9][A-Za-z0-9._+-]*$ \
    || ! "$sha256" =~ ^[[:xdigit:]]{64}$ \
    || ! "$binary_file" =~ ^[A-Za-z0-9][A-Za-z0-9._+-]*$ ]]; then
    avt_err "Metadata de ${label} inválida; no se descargó nada."
    return 1
  fi
  if [[ -z "$download_url" ]]; then
    if [[ ! "$repo" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]]; then
      avt_err "Metadata de ${label} sin repositorio válido; no se descargó nada."
      return 1
    fi
    download_url="https://github.com/${repo}/releases/download/${version}/${asset}"
  fi
  if [[ ! "$download_url" =~ ^https://github\.com/[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+/releases/download/ ]]; then
    avt_err "URL de descarga no permitida para ${label}."
    return 1
  fi

  local wrapper="${AVT_PREFIX}/bin/${binary_name}"
  local wrapper_managed="false"
  if [[ -e "$wrapper" || -L "$wrapper" ]]; then
    if [[ -d "$wrapper" ]]; then
      avt_err "${wrapper} es un directorio; no se modificó."
      return 1
    fi
    if avt_is_managed_wrapper "$wrapper" "$binary_name"; then
      wrapper_managed="true"
    elif [[ -x "$wrapper" ]] && "$wrapper" --version >/dev/null 2>&1; then
      avt_ok "${label} ya funciona en ${wrapper}; se conservó la instalación existente."
      return 0
    fi
  fi

  local dependency
  for dependency in curl tar sha256sum; do
    if ! avt_has "$dependency"; then
      avt_err "Falta ${dependency}; ejecuta primero: avt install dev"
      return 1
    fi
  done
  if ! avt_has grun || ! avt_has proot; then
    avt_glibc_ensure
  fi

  local data_root install_dir binary_path marker_file marker_file_suffix backup_prefix
  if [[ "$binary_name" == "opencode" ]]; then
    data_root="${XDG_DATA_HOME:-${HOME}/.local/share}/avant/opencode"
    marker_file_suffix=".avt-opencode"
  else
    data_root="${XDG_DATA_HOME:-${HOME}/.local/share}/avant/binaries/${binary_name}"
    marker_file_suffix=".avt-binary"
  fi
  install_dir="${data_root}/${version}"
  binary_path="${install_dir}/${binary_file}"
  marker_file="${install_dir}/${marker_file_suffix}"
  backup_prefix="${binary_name}-wrapper"
  mkdir -p "$data_root"

  if [[ -e "$install_dir" ]]; then
    if [[ ! -f "$marker_file" || ! -f "$binary_path" || -L "$binary_path" ]] \
      || ! grep -Fqx "version=${version}" "$marker_file" \
      || ! grep -Fqx "sha256=${sha256}" "$marker_file"; then
      avt_err "${install_dir} existe pero no coincide con una instalación Avant verificada."
      return 1
    fi
    avt_info "${label} ${version} ya está descargado; verificando su wrapper."
  else
    local stage_dir archive extract_dir runtime_mode runtime_output
    stage_dir="$(umask 077 && mktemp -d "${data_root}/.install.XXXXXX")"
    archive="${stage_dir}/${asset}"
    extract_dir="${stage_dir}/extract"

    avt_info "Descargando el binario Linux ARM64 oficial de ${label} ${version}..."
    if ! curl -fsSL "$download_url" -o "$archive"; then
      rm -rf "$stage_dir"
      avt_err "No se pudo descargar ${asset}."
      return 1
    fi
    if ! printf '%s  %s\n' "$sha256" "$archive" | sha256sum -c - >/dev/null 2>&1; then
      rm -rf "$stage_dir"
      avt_err "El SHA-256 de ${label} no coincide; se rechazó el archivo."
      return 1
    fi

    mkdir -p "$extract_dir"
    if ! tar -xzf "$archive" -C "$extract_dir"; then
      rm -rf "$stage_dir"
      avt_err "No se pudo extraer el archivo de ${label}."
      return 1
    fi
    rm -f "$archive"
    if [[ ! -f "${extract_dir}/${binary_file}" || -L "${extract_dir}/${binary_file}" ]]; then
      rm -rf "$stage_dir"
      avt_err "El archivo de release no contiene el binario esperado (${binary_file})."
      return 1
    fi
    chmod 755 "${extract_dir}/${binary_file}"

    runtime_mode="$(avt_config_get "glibc_mode" "proot")"
    if [[ "$runtime_mode" == "native" ]]; then
      if ! runtime_output="$(grun "${extract_dir}/${binary_file}" --version 2>&1)"; then
        rm -rf "$stage_dir"
        avt_err "El binario ${label} no arranca con grun: ${runtime_output}"
        return 1
      fi
    else
      if ! runtime_output="$(proot -b /system:/system grun "${extract_dir}/${binary_file}" --version 2>&1)"; then
        rm -rf "$stage_dir"
        avt_err "El binario ${label} no arranca bajo proot: ${runtime_output}"
        return 1
      fi
    fi

    {
      printf 'name=%s\n' "$binary_name"
      printf 'version=%s\n' "$version"
      printf 'sha256=%s\n' "$sha256"
    } > "${extract_dir}/${marker_file_suffix}"
    chmod 600 "${extract_dir}/${marker_file_suffix}"
    if ! mv "$extract_dir" "$install_dir"; then
      rm -rf "$stage_dir"
      avt_err "No se pudo guardar ${label} en ${install_dir}."
      return 1
    fi
    rmdir "$stage_dir"
    avt_info "$runtime_output"
  fi

  mkdir -p "$(dirname "$wrapper")"
  if [[ -e "$wrapper" || -L "$wrapper" ]] && [[ "$wrapper_managed" != "true" ]]; then
    local backup_dir backup_file
    backup_dir="${AVT_CONFIG_DIR}/backups"
    mkdir -p "$backup_dir"
    backup_file="$(umask 077 && mktemp "${backup_dir}/${backup_prefix}.XXXXXX")"
    cp -a "$wrapper" "$backup_file"
    avt_warn "El comando previo se conservó en ${backup_file} antes de reemplazarlo."
  fi

  local wrapper_tmp binary_path_q config_path_q marker_line
  wrapper_tmp="$(umask 077 && mktemp "${wrapper}.XXXXXX")"
  printf -v binary_path_q '%q' "$binary_path"
  printf -v config_path_q '%q' "$AVT_CONFIG_FILE"
  marker_line="$(avt_binary_wrapper_marker "$binary_name")"
  {
    printf '#!/usr/bin/env bash\n'
    printf '%s\n' "$marker_line"
    cat <<EOF
set -Eeuo pipefail
unset LD_PRELOAD
runtime_mode="\$(jq -r '.glibc_mode // "proot"' ${config_path_q} 2>/dev/null || printf 'proot')"
if [[ "\$runtime_mode" == "native" ]]; then
  exec grun ${binary_path_q} "\$@"
fi
exec proot -b /system:/system grun ${binary_path_q} "\$@"
EOF
  } > "$wrapper_tmp"
  chmod 755 "$wrapper_tmp"
  if ! mv "$wrapper_tmp" "$wrapper"; then
    rm -f "$wrapper_tmp"
    avt_err "No se pudo instalar el wrapper ${wrapper}."
    return 1
  fi
  avt_ok "${label} ${version} instalado con ${runtime_mode:-grun/proot} en Termux."
}

# Compatibilidad con el nombre histórico del instalador de OpenCode.
avt_opencode_install_termux() {
  local manifest="$1"
  local binary_name="$2"
  if [[ "$binary_name" != "opencode" ]]; then
    avt_err "Binario Termux no soportado: ${binary_name}"
    return 2
  fi
  avt_binary_install_termux "$manifest" "$binary_name"
}
