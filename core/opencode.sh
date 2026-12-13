#!/usr/bin/env bash
set -Eeuo pipefail

avt_opencode_install_termux() {
  local manifest="$1"
  local binary_name="$2"
  if [[ "$binary_name" != "opencode" ]]; then
    avt_err "Binario Termux no soportado: ${binary_name}"
    return 2
  fi

  if [[ "$(uname -m)" != "aarch64" ]]; then
    avt_err "OpenCode empaquetado para Avant solo está disponible para aarch64."
    return 1
  fi

  local metadata version asset sha256
  if ! metadata="$(jq -cer --arg name "$binary_name" '.termux_bin[]? | select(.name == $name)' "$manifest")"; then
    avt_err "No existe metadata de OpenCode en ${manifest}."
    return 1
  fi
  version="$(jq -r '.version' <<< "$metadata")"
  asset="$(jq -r '.asset' <<< "$metadata")"
  sha256="$(jq -r '.sha256' <<< "$metadata")"
  if [[ ! "$version" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ || "$asset" != "opencode-linux-arm64.tar.gz" || ! "$sha256" =~ ^[[:xdigit:]]{64}$ ]]; then
    avt_err "Metadata de OpenCode inválida; no se descargó nada."
    return 1
  fi

  local wrapper="${AVT_PREFIX}/bin/opencode"
  local wrapper_managed="false"
  if [[ -e "$wrapper" || -L "$wrapper" ]]; then
    if [[ -d "$wrapper" ]]; then
      avt_err "${wrapper} es un directorio; no se modificó."
      return 1
    fi
    if [[ -f "$wrapper" ]] && grep -Fq '# AVT_OPENCODE_WRAPPER' "$wrapper"; then
      wrapper_managed="true"
    elif [[ -x "$wrapper" ]] && "$wrapper" --version >/dev/null 2>&1; then
      avt_ok "OpenCode ya funciona en ${wrapper}; se conservó la instalación existente."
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

  local data_root="${XDG_DATA_HOME:-${HOME}/.local/share}/avant/opencode"
  local install_dir="${data_root}/${version}"
  local binary_path="${install_dir}/opencode"
  local marker_file="${install_dir}/.avt-opencode"
  mkdir -p "$data_root"

  if [[ -e "$install_dir" ]]; then
    if [[ ! -f "$marker_file" || ! -f "$binary_path" || -L "$binary_path" ]] \
      || ! grep -Fqx "version=${version}" "$marker_file" \
      || ! grep -Fqx "sha256=${sha256}" "$marker_file"; then
      avt_err "${install_dir} existe pero no coincide con una instalación Avant verificada."
      return 1
    fi
    avt_info "OpenCode ${version} ya está descargado; verificando su wrapper."
  else
    local stage_dir archive extract_dir download_url runtime_mode runtime_output
    stage_dir="$(umask 077 && mktemp -d "${data_root}/.install.XXXXXX")"
    archive="${stage_dir}/${asset}"
    extract_dir="${stage_dir}/extract"
    download_url="https://github.com/anomalyco/opencode/releases/download/${version}/${asset}"

    avt_info "Descargando el binario Linux ARM64 oficial de OpenCode ${version}..."
    if ! curl -fsSL "$download_url" -o "$archive"; then
      rm -rf "$stage_dir"
      avt_err "No se pudo descargar ${asset}."
      return 1
    fi
    if ! printf '%s  %s\n' "$sha256" "$archive" | sha256sum -c - >/dev/null 2>&1; then
      rm -rf "$stage_dir"
      avt_err "El SHA-256 de OpenCode no coincide; se rechazó el archivo."
      return 1
    fi

    mkdir -p "$extract_dir"
    if ! tar -xzf "$archive" -C "$extract_dir"; then
      rm -rf "$stage_dir"
      avt_err "No se pudo extraer el archivo de OpenCode."
      return 1
    fi
    rm -f "$archive"
    if [[ ! -f "${extract_dir}/opencode" || -L "${extract_dir}/opencode" ]]; then
      rm -rf "$stage_dir"
      avt_err "El archivo de release no contiene el binario esperado."
      return 1
    fi
    chmod 755 "${extract_dir}/opencode"

    runtime_mode="$(avt_config_get "glibc_mode" "proot")"
    if [[ "$runtime_mode" == "native" ]]; then
      if ! runtime_output="$(grun "${extract_dir}/opencode" --version 2>&1)"; then
        rm -rf "$stage_dir"
        avt_err "El binario OpenCode no arranca con grun: ${runtime_output}"
        return 1
      fi
    else
      if ! runtime_output="$(proot -b /system:/system grun "${extract_dir}/opencode" --version 2>&1)"; then
        rm -rf "$stage_dir"
        avt_err "El binario OpenCode no arranca bajo proot: ${runtime_output}"
        return 1
      fi
    fi

    printf 'version=%s\nsha256=%s\n' "$version" "$sha256" > "${extract_dir}/.avt-opencode"
    chmod 600 "${extract_dir}/.avt-opencode"
    if ! mv "$extract_dir" "$install_dir"; then
      rm -rf "$stage_dir"
      avt_err "No se pudo guardar OpenCode en ${install_dir}."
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
    backup_file="$(umask 077 && mktemp "${backup_dir}/opencode-wrapper.XXXXXX")"
    cp -a "$wrapper" "$backup_file"
    avt_warn "El comando previo se conservó en ${backup_file} antes de reemplazarlo."
  fi

  local wrapper_tmp binary_path_q config_path_q
  wrapper_tmp="$(umask 077 && mktemp "${wrapper}.XXXXXX")"
  printf -v binary_path_q '%q' "$binary_path"
  printf -v config_path_q '%q' "$AVT_CONFIG_FILE"
  cat > "$wrapper_tmp" <<EOF
#!/usr/bin/env bash
# AVT_OPENCODE_WRAPPER
set -Eeuo pipefail
unset LD_PRELOAD
runtime_mode="\$(jq -r '.glibc_mode // "proot"' ${config_path_q} 2>/dev/null || printf 'proot')"
if [[ "\$runtime_mode" == "native" ]]; then
  exec grun ${binary_path_q} "\$@"
fi
exec proot -b /system:/system grun ${binary_path_q} "\$@"
EOF
  chmod 755 "$wrapper_tmp"
  if ! mv "$wrapper_tmp" "$wrapper"; then
    rm -f "$wrapper_tmp"
    avt_err "No se pudo instalar el wrapper ${wrapper}."
    return 1
  fi
  avt_ok "OpenCode ${version} instalado con ${runtime_mode:-grun/proot} en Termux."
}
