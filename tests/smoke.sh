#!/usr/bin/env bash
set -Eeuo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TEMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TEMP_DIR"' EXIT

export HOME="${TEMP_DIR}/home"
export XDG_CONFIG_HOME="${HOME}/.config"
export SHELL=/bin/bash
mkdir -p "$HOME"

fail() {
  printf 'FAIL: %s\n' "$*" >&2
  exit 1
}

pass() {
  printf 'PASS: %s\n' "$*"
}

for script in "${ROOT_DIR}/install.sh" "${ROOT_DIR}/bin/avt" "${ROOT_DIR}"/core/*.sh; do
  bash -n "$script" || fail "bash -n $script"
done
pass "bash syntax checks"

jq -e . "${ROOT_DIR}/registry/dev.json" >/dev/null
jq -e . "${ROOT_DIR}/registry/ai.json" >/dev/null
jq -e . "${ROOT_DIR}/registry/python.json" >/dev/null
jq -e . "${ROOT_DIR}/registry/shell.json" >/dev/null
jq -e . "${ROOT_DIR}/registry/terminal.json" >/dev/null
if jq -e '.tur_pkg[]? | select(.name == "ollama")' "${ROOT_DIR}/registry/ai.json" >/dev/null; then
  fail "Ollama should not be in the AI registry yet"
fi
jq -e '.pkg | any(.name == "python") and any(.name == "uv")' "${ROOT_DIR}/registry/python.json" >/dev/null || fail "Python profile should contain python and uv"
jq -e '.pkg | any(.name == "zsh") and any(.name == "git")' "${ROOT_DIR}/registry/shell.json" >/dev/null || fail "shell profile should contain zsh and git"
jq -e '.termux_bin | any(.name == "opencode")' "${ROOT_DIR}/registry/ai.json" >/dev/null || fail "OpenCode should use the Termux binary installer"
if jq -e '.npm_global[]? | select(.name == "opencode-ai")' "${ROOT_DIR}/registry/ai.json" >/dev/null; then
  fail "OpenCode should not use the unsupported Android npm package"
fi
jq -e '.pkg | any(.name == "eza") and any(.name == "starship") and any(.name == "lazygit") and any(.name == "direnv")' "${ROOT_DIR}/registry/terminal.json" >/dev/null || fail "terminal profile is incomplete"
for blueprint_name in esencial ai-dev python-cli web-mobile; do
  blueprint_file="${ROOT_DIR}/registry/blueprints/${blueprint_name}.json"
  [[ -f "$blueprint_file" ]] || fail "missing blueprint: ${blueprint_name}"
  jq -e '.schema == "avant-profile" and .version == 1 and (.name | type == "string") and (.description | type == "string") and (.groups | type == "object") and (.groups | to_entries | all(.value | ((.pkg // []) | type == "array") and ((.tur_pkg // []) | type == "array") and ((.termux_bin // []) | type == "array") and ((.npm_global // []) | type == "array")))' "$blueprint_file" >/dev/null || fail "invalid blueprint: ${blueprint_file}"
done
jq -e '.template == "py-cli" and (.groups.python.pkg | index("uv") != null)' "${ROOT_DIR}/registry/blueprints/python-cli.json" >/dev/null || fail "python-cli blueprint is incomplete"
jq -e '.template == "node-ts" and (.groups.dev.npm_global | index("pnpm") != null)' "${ROOT_DIR}/registry/blueprints/web-mobile.json" >/dev/null || fail "web-mobile blueprint is incomplete"
if jq -e '.. | strings | test("secret|token|api_key"; "i")' "${ROOT_DIR}"/registry/blueprints/*.json >/dev/null 2>&1; then
  fail "blueprints must not contain secrets"
fi
grep -Fq 'Tab o Ctrl+Espacio para marcar' "${ROOT_DIR}/bin/avt" || fail "Gum multi-select instructions should match its keys"
pass "registry JSON, blueprints, optional profiles, and Ollama exclusion"

version="$(tr -d '[:space:]' < "${ROOT_DIR}/VERSION")"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "VERSION is not stable SemVer"
[[ "$(bash "${ROOT_DIR}/bin/avt" version)" == "avt v${version}" ]] || fail "CLI version does not match VERSION"
pass "CLI version matches VERSION"

git -C "$ROOT_DIR" check-ignore -q --no-index .env.production || fail "root ignore misses .env.production"
git -C "$ROOT_DIR" check-ignore -q --no-index .npmrc || fail "root ignore misses .npmrc"
if git -C "$ROOT_DIR" check-ignore -q --no-index .env.example; then
  fail "root ignore should allow .env.example"
fi
pass "root gitignore protects local environment files and allows examples"

# Load the functions without running the CLI entry point.
source "${ROOT_DIR}/core/runtime.sh"
source "${ROOT_DIR}/core/secrets.sh"
source "${ROOT_DIR}/core/glibc.sh"
source "${ROOT_DIR}/core/init.sh"
source "${ROOT_DIR}/bin/avt"

touch "${HOME}/.zshrc" "${HOME}/.bashrc"
[[ "$(avt_shell_rc)" == "${HOME}/.bashrc" ]] || fail "bash shell rc selection"
unset SHELL
[[ "$(avt_shell_rc)" == "${HOME}/.bashrc" ]] || fail "unset shell rc fallback"
export SHELL=/bin/bash
pass "shell rc follows the active shell"

heap="$(avt_calc_node_ram_mb)"
(( heap >= 512 && heap <= 2048 )) || fail "Node heap out of bounds: ${heap}"
pass "Node heap stays within safe bounds"

doctor_output="$(AVT_DISABLE_GUM=1 bash "${ROOT_DIR}/bin/avt" doctor)"
[[ "$doctor_output" == *'Build Termux : no detectado'* ]] || fail "doctor should label unavailable Termux build metadata clearly"
pass "doctor handles missing Termux build metadata"

printf "quoted'value-and-secret-123456\n" | AVT_DISABLE_GUM=1 avt_secrets_set TEST_TOKEN >/dev/null
secret_file="${XDG_CONFIG_HOME}/avant/secrets.env"
[[ "$(stat -c '%a' "$secret_file")" == "600" ]] || fail "secret vault permissions"
# shellcheck disable=SC1090 # The generated vault lives in an isolated temporary HOME.
source "$secret_file"
[[ "$TEST_TOKEN" == "quoted'value-and-secret-123456" ]] || fail "secret round trip with shell quote"
avt_secrets_list > "${TEMP_DIR}/secret-list.out"
grep -q 'TEST_TOKEN' "${TEMP_DIR}/secret-list.out" || fail "secret name missing from list"
if grep -q 'quoted\|123456' "${TEMP_DIR}/secret-list.out"; then
  fail "secret value leaked in list output"
fi
pass "secret storage, quoting, permissions, and masking"

selfcheck_before="$(stat -c '%Y %s %a' "$secret_file")"
selfcheck_output="$(AVT_DISABLE_GUM=1 bash "${ROOT_DIR}/bin/avt" self-check)"
selfcheck_after="$(stat -c '%Y %s %a' "$secret_file")"
[[ "$selfcheck_output" == *"Versión coherente con VERSION"* ]] || fail "self-check did not report version consistency"
[[ "$selfcheck_output" == *"Self-check completado"* ]] || fail "self-check did not finish"
[[ "$selfcheck_output" == *"Bóveda de secretos con permisos 600"* ]] || fail "self-check did not verify the secret vault"
if grep -q 'quoted\|123456' <<< "$selfcheck_output"; then
  fail "self-check leaked a secret value"
fi
[[ "$selfcheck_before" == "$selfcheck_after" ]] || fail "self-check modified the secret vault"
selfcheck_json_no_workspace="$(AVT_DISABLE_GUM=1 bash "${ROOT_DIR}/bin/avt" self-check --json)"
jq -e '.workspace.present == false and .workspace.path == ""' <<< "$selfcheck_json_no_workspace" >/dev/null || fail "self-check misidentified a workspace outside a project"
pass "self-check is read-only and never exposes secret values"

state_file="${XDG_CONFIG_HOME}/avant/installed.json"
avt_state_validate || fail "managed package registry was not initialized"
[[ "$(stat -c '%a' "$state_file")" == "600" ]] || fail "managed package registry permissions"
avt_state_add pkg eza
avt_state_add pkg eza
avt_state_add npm_global pnpm
avt_state_has pkg eza || fail "package was not recorded after installation"
[[ "$(avt_state_entries pkg | wc -l)" == "1" ]] || fail "duplicate package state entry"
avt_state_remove pkg eza
if avt_state_has pkg eza; then fail "package state was not removed"; fi
pass "managed package registry records and removes entries safely"

avt_state_add pkg eza
registry_list_output="$(
  dpkg-query() {
    local queried="${*: -1}"
    if [[ "$queried" == "eza" || "$queried" == "starship" ]]; then printf 'installed\n'; else printf 'deinstall\n'; fi
  }
  npm() { return 1; }
  avt_list terminal
)"
grep -q 'eza' <<< "$registry_list_output" || fail "avt list omitted a registered package"
grep -q 'Avant$' <<< "$registry_list_output" || fail "avt list did not report Avant-managed status"
grep -q 'Externo$' <<< "$registry_list_output" || fail "avt list did not distinguish external packages"
grep -q 'Falta$' <<< "$registry_list_output" || fail "avt list did not report missing packages"
pass "avt list distinguishes managed, external, and missing tools"

narrow_output="$(
  avt_has_tty() { return 1; }
  dpkg-query() { printf 'installed\n'; }
  npm() { return 1; }
  COLUMNS=45 AVT_DISABLE_GUM=1 cmd_list terminal
)"
narrow_max="$(awk '{ if (length($0) > max) max = length($0) } END { print max + 0 }' <<< "$narrow_output")"
(( narrow_max <= 45 )) || fail "compact inventory exceeded the simulated screen width: ${narrow_max}"
grep -q 'Avant\*=registrado' <<< "$narrow_output" || fail "compact inventory did not explain Avant marker"
pass "compact inventory fits narrow Termux screens"

wide_output="$(
  avt_has_tty() { return 1; }
  dpkg-query() { printf 'installed\n'; }
  npm() { return 1; }
  COLUMNS=90 AVT_DISABLE_GUM=1 cmd_list --wide terminal
)"
grep -q 'gestionado por Avant (instalado)' <<< "$wide_output" || fail "wide inventory lost the detailed status"
grep -q 'Listados de archivos' <<< "$wide_output" || fail "wide inventory lost descriptions"
wide_max="$(awk '{ if (length($0) > max) max = length($0) } END { print max + 0 }' <<< "$wide_output")"
(( wide_max <= 90 )) || fail "wide inventory exceeded the simulated screen width: ${wide_max}"
pass "wide inventory keeps details without horizontal overflow"

avt_state_remove pkg eza
(
  pkg() { fail "adopt must not install packages"; }
  npm() {
    if [[ "${1:-}" == "list" ]]; then return 0; fi
    fail "adopt must not run npm install or uninstall"
  }
  dpkg-query() { printf 'installed\n'; }
  cmd_adopt --yes terminal eza >/dev/null
) || fail "adopting a detected package failed"
avt_state_has pkg eza || fail "adopted package was not registered"

(
  dpkg-query() { printf 'installed\n'; }
  if cmd_adopt --yes terminal missing-tool >"${TEMP_DIR}/adopt-unknown.out" 2>&1; then
    fail "unknown package was adopted"
  fi
  grep -q 'no aparece' "${TEMP_DIR}/adopt-unknown.out" || fail "adoption rejection missing"
) || fail "unknown adoption fixture failed"

(
  dpkg-query() { printf 'deinstall\n'; }
  if cmd_adopt --yes terminal lazygit >"${TEMP_DIR}/adopt-missing.out" 2>&1; then
    fail "undetected package was adopted"
  fi
  grep -q 'no está instalado' "${TEMP_DIR}/adopt-missing.out" || fail "undetected adoption rejection missing"
) || fail "undetected adoption fixture failed"
if avt_state_has pkg lazygit; then fail "undetected package entered the registry"; fi
pass "adoption verifies real installations and never runs package managers"

avt_state_add pkg lazygit
reconcile_before="$(sha256sum "$state_file" | awk '{print $1}')"
(
  pkg() { fail "reconcile must not change packages"; }
  dpkg-query() {
    local queried="${*: -1}"
    if [[ "$queried" == "lazygit" ]]; then printf 'deinstall\n'; else printf 'installed\n'; fi
  }
  local_dry_output="$(cmd_reconcile terminal)"
  grep -q 'lazygit' <<< "$local_dry_output" || fail "reconcile did not list stale entry"
) || fail "reconcile dry run failed"
reconcile_after="$(sha256sum "$state_file" | awk '{print $1}')"
[[ "$reconcile_before" == "$reconcile_after" ]] || fail "reconcile dry run modified the registry"

(
  pkg() { fail "reconcile --apply must not uninstall packages"; }
  dpkg-query() {
    local queried="${*: -1}"
    if [[ "$queried" == "lazygit" ]]; then printf 'deinstall\n'; else printf 'installed\n'; fi
  }
  cmd_reconcile --apply --yes terminal >/dev/null
) || fail "reconcile apply failed"
if avt_state_has pkg lazygit; then fail "stale registry entry was not removed"; fi
pass "reconcile is read-only by default and only prunes stale registry entries"

avt_state_add pkg gum
export AVT_TEST_PKG_LOG="${TEMP_DIR}/pkg-manage.log"
(
  pkg() {
    printf '%s\n' "$*" >> "$AVT_TEST_PKG_LOG"
    return 0
  }
  if cmd_uninstall --yes gum >"${TEMP_DIR}/protected-uninstall.out" 2>&1; then
    fail "protected package was accepted for uninstall"
  fi
  grep -q 'protegida' "${TEMP_DIR}/protected-uninstall.out" || fail "protected package warning missing"
) || fail "protected package fixture failed"
avt_state_has pkg gum || fail "protected package state was changed"

(
  pkg() {
    printf '%s\n' "$*" >> "$AVT_TEST_PKG_LOG"
    return 0
  }
  cmd_uninstall --yes terminal eza >/dev/null
) || fail "managed uninstall failed"
grep -q '^uninstall -y eza$' "$AVT_TEST_PKG_LOG" || fail "pkg uninstall was not invoked"
if avt_state_has pkg eza; then fail "uninstalled package remained registered"; fi
pass "avt uninstall protects base tools and removes only managed entries"

avt_state_add pkg uv
(
  pkg() {
    if [[ "${1:-}" == "uninstall" ]]; then return 1; fi
    return 0
  }
  if cmd_uninstall --yes python uv >"${TEMP_DIR}/pkg-uninstall-fail.out" 2>&1; then
    fail "failed uninstall was reported as success"
  fi
  grep -q 'No se pudo desinstalar' "${TEMP_DIR}/pkg-uninstall-fail.out" || fail "uninstall failure message missing"
) || fail "uninstall failure fixture failed"
avt_state_has pkg uv || fail "state changed after a failed uninstall"

avt_state_add pkg eza
(
  avt_has_tty() { return 1; }
  if cmd_uninstall >"${TEMP_DIR}/uninstall-no-tty.out" 2>&1; then
    fail "uninstall proceeded without confirmation"
  fi
  grep -q 'No hay selección interactiva' "${TEMP_DIR}/uninstall-no-tty.out" || fail "non-interactive refusal missing"
) || fail "non-interactive uninstall fixture failed"
avt_state_has pkg eza || fail "state changed after refused uninstall"
pass "failed and unconfirmed uninstalls leave state unchanged"

export AVT_TEST_UPGRADE_LOG="${TEMP_DIR}/upgrade.log"
(
  pkg() {
    printf '%s\n' "$*" >> "$AVT_TEST_UPGRADE_LOG"
    return 0
  }
  cmd_upgrade --system --yes >/dev/null
) || fail "system upgrade failed"
grep -q '^update -y$' "$AVT_TEST_UPGRADE_LOG" || fail "upgrade did not refresh repositories"
grep -q '^upgrade -y$' "$AVT_TEST_UPGRADE_LOG" || fail "full Termux upgrade was not invoked"

export AVT_TEST_NPM_LOG="${TEMP_DIR}/npm-upgrade.log"
(
  npm() {
    printf '%s\n' "$*" >> "$AVT_TEST_NPM_LOG"
    return 0
  }
  cmd_upgrade --yes pnpm >/dev/null
) || fail "npm upgrade failed"
grep -q '^install -g pnpm$' "$AVT_TEST_NPM_LOG" || fail "npm global upgrade was not invoked"

(
  if cmd_upgrade --yes eza >"${TEMP_DIR}/partial-upgrade.out" 2>&1; then
    fail "partial Termux upgrade was accepted"
  fi
  grep -q -- '--system' "${TEMP_DIR}/partial-upgrade.out" || fail "partial upgrade did not explain full upgrade requirement"
) || fail "partial upgrade fixture failed"
pass "avt upgrade performs full Termux upgrades and selective NPM upgrades"

managed_prefix="${TEMP_DIR}/managed-prefix"
managed_wrapper="${managed_prefix}/bin/opencode"
mkdir -p "$(dirname "$managed_wrapper")"
printf '#!/usr/bin/env bash\n# AVT_OPENCODE_WRAPPER\n' > "$managed_wrapper"
avt_state_add termux_bin opencode
(
  export AVT_PREFIX="$managed_prefix"
  cmd_uninstall --yes ai opencode >/dev/null
) || fail "managed OpenCode uninstall failed"
[[ ! -e "$managed_wrapper" ]] || fail "Avant OpenCode wrapper was not removed"
if avt_state_has termux_bin opencode; then fail "OpenCode state was not removed"; fi
pass "OpenCode uninstall removes only the Avant wrapper"

avt_state_remove pkg uv
avt_state_remove pkg gum
avt_state_remove pkg eza
avt_state_remove npm_global pnpm

project_dir="${TEMP_DIR}/project"
mkdir -p "$project_dir"
printf 'keep-this-ignore\n' > "${project_dir}/.gitignore"
printf 'custom-workspace: true\n' > "${project_dir}/pnpm-workspace.yaml"
avt_write_common_files "$project_dir"
[[ "$(<"${project_dir}/.gitignore")" == 'keep-this-ignore' ]] || fail "existing .gitignore overwritten"
[[ "$(<"${project_dir}/pnpm-workspace.yaml")" == 'custom-workspace: true' ]] || fail "existing pnpm config overwritten"
[[ ! -e "${project_dir}/.npmrc" ]] || fail "unexpected generated .npmrc"
new_project="${TEMP_DIR}/new-project"
mkdir -p "$new_project"
avt_write_common_files "$new_project"
grep -q '^networkConcurrency: 4$' "${new_project}/pnpm-workspace.yaml" || fail "pnpm network concurrency missing"
grep -q '^childConcurrency: 2$' "${new_project}/pnpm-workspace.yaml" || fail "pnpm child concurrency missing"
git -C "$new_project" init -q
git -C "$new_project" check-ignore -q --no-index .env.production || fail "generated ignore misses .env.production"
git -C "$new_project" check-ignore -q --no-index .npmrc || fail "generated ignore misses .npmrc"
if git -C "$new_project" check-ignore -q --no-index .env.example; then
  fail "generated ignore should allow .env.example"
fi
pass "project defaults preserve existing config and configure pnpm 11 correctly"

python_project="${TEMP_DIR}/sample-python"
(
  cd "$TEMP_DIR"
  avt_has() {
    case "$1" in
      python|uv|git) return 0 ;;
      node|pnpm) return 1 ;;
      *) command -v "$1" >/dev/null 2>&1 ;;
    esac
  }
  uv() {
    if [[ "$1" != "sync" ]]; then
      touch "${TEMP_DIR}/unexpected-uv-command"
      return 1
    fi
    [[ "$*" == *"--offline"* && "$*" == *"--python"* ]] || return 1
    touch uv.lock
  }
  avt_init_run sample-python py-cli
) >/dev/null
[[ -f "${python_project}/pyproject.toml" ]] || fail "py-cli did not generate pyproject.toml"
grep -q '^package = false$' "${python_project}/pyproject.toml" || fail "py-cli project should not require packaging"
grep -q '^python-downloads = "never"$' "${python_project}/pyproject.toml" || fail "py-cli should prevent managed Python downloads"
[[ -f "${python_project}/uv.lock" ]] || fail "py-cli did not create its lockfile"
[[ -f "${python_project}/main.py" && -f "${python_project}/AGENTS.md" ]] || fail "py-cli project files are missing"
[[ -f "${python_project}/.avant/project.json" ]] || fail "py-cli workspace manifest is missing"
jq -e '.schema == "avant-workspace" and .stack == "py-cli"' "${python_project}/.avant/project.json" >/dev/null || fail "py-cli workspace manifest is invalid"
[[ ! -e "${TEMP_DIR}/unexpected-uv-command" ]] || fail "README content was executed during project generation"
grep -q 'uv run main.py' "${python_project}/README.md" || fail "py-cli README command is missing"
grep -q 'Python de Termux + uv' "${python_project}/AGENTS.md" || fail "py-cli should use the Python agent instructions"
[[ ! -e "${python_project}/pnpm-workspace.yaml" ]] || fail "py-cli should not generate pnpm configuration"
if command -v python >/dev/null 2>&1 && python -c 'import tomllib' >/dev/null 2>&1; then
  python -m py_compile "${python_project}/main.py"
  python -c 'import pathlib, sys, tomllib; p = tomllib.loads(pathlib.Path(sys.argv[1]).read_text()); assert p["project"]["name"] == "sample-python"; assert p["tool"]["uv"]["python-downloads"] == "never"' "${python_project}/pyproject.toml"
fi
pass "py-cli uses system Python, uv, and Python-specific agent instructions without Node/pnpm"

if AVT_DISABLE_GUM=1 avt_update_self >"${TEMP_DIR}/update-unmanaged.out" 2>&1; then
  fail "self-update should reject a local checkout without managed-install metadata"
fi
grep -q 'no fue instalada por el bootstrap' "${TEMP_DIR}/update-unmanaged.out" || fail "local checkout update refusal is unclear"

update_origin="${TEMP_DIR}/update-origin.git"
update_source="${TEMP_DIR}/update-source"
managed_install="${TEMP_DIR}/managed-install"
expected_remote="https://github.com/Alex-Avant/Avat-Termux.git"
git init --bare -q "$update_origin"
git init -q -b main "$update_source"
printf '0.2.0\n' > "${update_source}/VERSION"
printf 'old release\n' > "${update_source}/release.txt"
git -C "$update_source" add VERSION release.txt
git -C "$update_source" -c user.name='Smoke Test' -c user.email='smoke@example.invalid' commit -q -m 'release v0.2.0'
git -C "$update_source" -c user.name='Smoke Test' -c user.email='smoke@example.invalid' tag -a v0.2.0 -m 'v0.2.0'
git -C "$update_source" remote add origin "$update_origin"
git -C "$update_source" push -q origin main --tags
printf '0.2.1\n' > "${update_source}/VERSION"
printf 'new release\n' > "${update_source}/release.txt"
git -C "$update_source" add VERSION release.txt
git -C "$update_source" -c user.name='Smoke Test' -c user.email='smoke@example.invalid' commit -q -m 'release v0.2.1'
git -C "$update_source" -c user.name='Smoke Test' -c user.email='smoke@example.invalid' tag -a v0.2.1 -m 'v0.2.1'
git -C "$update_source" push -q origin main --tags
git clone -q --depth 1 --branch v0.2.0 "file://${update_origin}" "$managed_install" 2>/dev/null || fail "could not clone tagged managed-install fixture"
git -C "$managed_install" config remote.origin.url "$expected_remote"
git -C "$managed_install" config --add "url.file://${update_origin}.insteadOf" "$expected_remote"
mkdir -p "${AVT_CONFIG_DIR}"
printf '%s\n%s\n' "$(readlink -f "$managed_install")" "$expected_remote" > "${AVT_CONFIG_DIR}/managed-install"
previous_root="$AVT_ROOT"
AVT_ROOT="$managed_install"
printf 'local edit\n' > "${managed_install}/local-change.txt"
if AVT_DISABLE_GUM=1 avt_update_self >"${TEMP_DIR}/update-dirty.out" 2>&1; then
  fail "self-update should refuse dirty managed installations"
fi
grep -q 'cambios locales' "${TEMP_DIR}/update-dirty.out" || fail "dirty update refusal is unclear"
[[ "$(<"${managed_install}/VERSION")" == '0.2.0' ]] || fail "dirty update changed the installed version"
rm "${managed_install}/local-change.txt"
AVT_DISABLE_GUM=1 avt_update_self > "${TEMP_DIR}/update-managed.out" 2>&1 || fail "managed self-update failed"
AVT_ROOT="$previous_root"
[[ "$(<"${managed_install}/VERSION")" == '0.2.1' ]] || fail "self-update did not check out the latest stable tag"
grep -q 'v0.2.0 a v0.2.1' "${TEMP_DIR}/update-managed.out" || fail "self-update version report is missing"
pass "self-update checks managed clean installs and updates to the latest stable tag"

if command -v zsh >/dev/null 2>&1; then
  shell_rc="${HOME}/.zshrc"
  banner_file="${AVT_CONFIG_DIR}/banner.zsh"
  omz_dir="${HOME}/.oh-my-zsh"
  theme_dir="${omz_dir}/custom/themes/powerlevel10k"
  mkdir -p "${theme_dir}"
  printf '# Fake Oh My Zsh for an isolated test\n' > "${omz_dir}/oh-my-zsh.sh"
  printf '# Fake P10k theme for an isolated test\n' > "${theme_dir}/powerlevel10k.zsh-theme"
  cat > "$shell_rc" <<'EOF'
# Enable Powerlevel10k instant prompt.
export ZSH="$HOME/.oh-my-zsh"
ZSH_THEME="robbyrussell"
plugins=(git)
source "$ZSH/oh-my-zsh.sh"
[[ ! -f ~/.p10k.zsh ]] || source ~/.p10k.zsh
EOF
  cp "$shell_rc" "${TEMP_DIR}/zshrc-original"
  avt_shell_setup >/dev/null 2>&1 || fail "shell setup failed in isolated HOME"
  zsh -n "$shell_rc" || fail "generated .zshrc has invalid Zsh syntax"
  bash -n "${HOME}/.bashrc" || fail "generated .bashrc has invalid Bash syntax"
  zsh -n "$banner_file" || fail "Avant banner has invalid Zsh syntax"
  bash -n "$banner_file" || fail "Avant banner has invalid Bash syntax"
  cmp -s "$banner_file" "${ROOT_DIR}/core/banner.zsh" || fail "banner copy does not match framework template"
  grep -q 'ZSH_THEME="powerlevel10k/powerlevel10k"' "$shell_rc" || fail "shell setup did not select Powerlevel10k"
  grep -q 'AVANT TERMUX' "$banner_file" || fail "custom banner was not generated"
  grep -q '# >>> avt:shell-banner >>>' "${HOME}/.bashrc" || fail "shell setup did not add the banner to active Bash rc"
  [[ "$(awk '/avt:shell-banner >>>/ {print NR; exit}' "$shell_rc")" -lt "$(awk '/Enable Powerlevel10k instant prompt/ {print NR; exit}' "$shell_rc")" ]] || fail "banner should run before the P10k instant-prompt block"
  cp "$shell_rc" "${TEMP_DIR}/zshrc-after-shell-setup"
  avt_shell_setup >/dev/null 2>&1 || fail "repeated shell setup was not idempotent"
  [[ "$(awk '/avt:shell-banner >>>/ {count++} END {print count+0}' "$shell_rc")" == "1" ]] || fail "shell setup duplicated the banner block"
  cmp -s "$shell_rc" "${TEMP_DIR}/zshrc-after-shell-setup" || fail "repeated shell setup changed .zshrc"
  printf '# old banner placeholder\n' > "$banner_file"
  avt_shell_setup >/dev/null 2>&1 || fail "shell setup did not refresh a stale banner"
  cmp -s "$banner_file" "${ROOT_DIR}/core/banner.zsh" || fail "shell setup did not restore the current banner"
  printf '# stale again\n' > "$banner_file"
  avt_shell_sync_banner_after_update || fail "post-update banner sync did not detect a stale banner"
  cmp -s "$banner_file" "${ROOT_DIR}/core/banner.zsh" || fail "post-update banner sync did not refresh the banner"
  if avt_shell_sync_banner_after_update; then fail "post-update banner sync reported an update when already current"; fi
  avt_shell_restore >/dev/null || fail "shell restore failed"
  if ! cmp -s "$shell_rc" "${TEMP_DIR}/zshrc-original"; then
    diff -u "${TEMP_DIR}/zshrc-original" "$shell_rc" >&2 || true
    fail "shell restore did not restore the original .zshrc"
  fi

  mkdir -p "${HOME}/.termux"
  printf 'old-font-fixture\n' > "${HOME}/.termux/font.ttf"
  cmd_shell font install >/dev/null
  cmp -s "${HOME}/.termux/font.ttf" "${ROOT_DIR}/assets/fonts/MesloLGS NF Regular.ttf" || fail "bundled font was not installed"
  avt_shell_font_restore >/dev/null || fail "font restore failed"
  [[ "$(<"${HOME}/.termux/font.ttf")" == 'old-font-fixture' ]] || fail "font restore did not recover the previous file"
  pass "Zsh setup, banner, Powerlevel10k, backup/restore, and font management"
else
  pass "Zsh integration checks skipped because zsh is not installed"
fi

[[ -s "${ROOT_DIR}/assets/fonts/MesloLGS NF Regular.ttf" ]] || fail "bundled Nerd Font is missing"
[[ -f "${ROOT_DIR}/assets/fonts/LICENSE.txt" ]] || fail "bundled font license is missing"
grep -q 'Apache License, Version 2.0' "${ROOT_DIR}/assets/fonts/LICENSE.txt" || fail "bundled font license does not identify Apache-2.0"
if command -v python >/dev/null 2>&1; then
  python -c 'from pathlib import Path; import sys; data = Path(sys.argv[1]).read_bytes()[:4]; assert data in (b"\x00\x01\x00\x00", b"OTTO", b"ttcf")' "${ROOT_DIR}/assets/fonts/MesloLGS NF Regular.ttf"
fi
pass "bundled Meslo font has a recognized TrueType/OpenType signature"

opencode_source="${TEMP_DIR}/fake-opencode-source"
mkdir -p "$opencode_source"
printf '#!/usr/bin/env bash\nprintf "fake opencode binary\\n"\n' > "${opencode_source}/opencode"
chmod +x "${opencode_source}/opencode"
tar -czf "${TEMP_DIR}/opencode-linux-arm64.tar.gz" -C "$opencode_source" opencode
opencode_sha="$(sha256sum "${TEMP_DIR}/opencode-linux-arm64.tar.gz" | awk '{print $1}')"
jq -n --arg hash "$opencode_sha" '{termux_bin:[{name:"opencode",version:"v1.19.6",asset:"opencode-linux-arm64.tar.gz",sha256:$hash}]}' > "${TEMP_DIR}/opencode-fixture.json"
(
  export AVT_PREFIX="${TEMP_DIR}/opencode-prefix"
  export AVT_CONFIG_DIR="${TEMP_DIR}/opencode-config"
  export AVT_CONFIG_FILE="${AVT_CONFIG_DIR}/config.json"
  export XDG_DATA_HOME="${TEMP_DIR}/opencode-data"
  export AVT_TEST_ARCHIVE="${TEMP_DIR}/opencode-linux-arm64.tar.gz"
  mkdir -p "${AVT_PREFIX}/bin" "$AVT_CONFIG_DIR"
  avt_glibc_ensure() { return 0; }
  avt_config_get() { printf 'native\n'; }
  uname() { if [[ "${1:-}" == "-m" ]]; then printf 'aarch64\n'; else command uname "$@"; fi; }
  grun() { printf 'opencode v1.19.6\n'; }
  curl() {
    local output_file=""
    while (($#)); do
      if [[ "$1" == "-o" && $# -ge 2 ]]; then output_file="$2"; shift 2; else shift; fi
    done
    [[ -n "$output_file" ]] || return 2
    cp "$AVT_TEST_ARCHIVE" "$output_file"
  }
  avt_opencode_install_termux "${TEMP_DIR}/opencode-fixture.json" opencode
  [[ -f "${XDG_DATA_HOME}/avant/opencode/v1.19.6/opencode" ]] || fail "OpenCode binary was not staged"
  [[ -f "${AVT_PREFIX}/bin/opencode" ]] || fail "OpenCode wrapper was not installed"
  grep -Fq '# AVT_OPENCODE_WRAPPER' "${AVT_PREFIX}/bin/opencode" || fail "OpenCode wrapper marker missing"
  printf '#!/usr/bin/env bash\nexit 1\n' > "${AVT_PREFIX}/bin/opencode"
  chmod +x "${AVT_PREFIX}/bin/opencode"
  avt_opencode_install_termux "${TEMP_DIR}/opencode-fixture.json" opencode
  compgen -G "${AVT_CONFIG_DIR}/backups/opencode-wrapper.*" >/dev/null || fail "existing OpenCode wrapper was not backed up"
  grep -Fq '# AVT_OPENCODE_WRAPPER' "${AVT_PREFIX}/bin/opencode" || fail "OpenCode wrapper was not restored after backup"
) >/dev/null 2>&1 || fail "Termux OpenCode installer fixture failed"
pass "OpenCode install uses a verified Linux ARM64 archive and preserves an existing wrapper"

bad_hash="$(printf '%064d' 0)"
jq -n --arg hash "$bad_hash" '{termux_bin:[{name:"opencode",version:"v1.19.6",asset:"opencode-linux-arm64.tar.gz",sha256:$hash}]}' > "${TEMP_DIR}/opencode-bad-fixture.json"
(
  export AVT_PREFIX="${TEMP_DIR}/opencode-bad-prefix"
  export AVT_CONFIG_DIR="${TEMP_DIR}/opencode-bad-config"
  export AVT_CONFIG_FILE="${AVT_CONFIG_DIR}/config.json"
  export XDG_DATA_HOME="${TEMP_DIR}/opencode-bad-data"
  export AVT_TEST_ARCHIVE="${TEMP_DIR}/opencode-linux-arm64.tar.gz"
  mkdir -p "${AVT_PREFIX}/bin" "$AVT_CONFIG_DIR"
  avt_glibc_ensure() { return 0; }
  avt_config_get() { printf 'native\n'; }
  uname() { if [[ "${1:-}" == "-m" ]]; then printf 'aarch64\n'; else command uname "$@"; fi; }
  grun() { printf 'opencode v1.19.6\n'; }
  curl() {
    local output_file=""
    while (($#)); do
      if [[ "$1" == "-o" && $# -ge 2 ]]; then output_file="$2"; shift 2; else shift; fi
    done
    [[ -n "$output_file" ]] || return 2
    cp "$AVT_TEST_ARCHIVE" "$output_file"
  }
  if avt_opencode_install_termux "${TEMP_DIR}/opencode-bad-fixture.json" opencode >/dev/null 2>&1; then
    fail "OpenCode installer accepted a bad checksum"
  fi
  [[ ! -f "${XDG_DATA_HOME}/avant/opencode/v1.19.6/opencode" ]] || fail "OpenCode binary was staged despite a bad checksum"
) || fail "bad-checksum fixture failed"
pass "OpenCode installer rejects a checksum mismatch"

bootstrap_source="${TEMP_DIR}/bootstrap-source"
bootstrap_origin="${TEMP_DIR}/bootstrap-origin.git"
bootstrap_home="${TEMP_DIR}/bootstrap-home"
bootstrap_xdg="${TEMP_DIR}/bootstrap-xdg"
bootstrap_prefix="${TEMP_DIR}/bootstrap-prefix"
bootstrap_url="https://github.com/AvantSmoke/AvantSmoke.git"
bootstrap_install="${bootstrap_home}/.local/share/avant-termux"
mkdir -p "${bootstrap_source}/bin" "${bootstrap_prefix}/bin" "$bootstrap_home"
git init --bare -q "$bootstrap_origin"
git init -q -b main "$bootstrap_source"
cp "${ROOT_DIR}/install.sh" "${bootstrap_source}/install.sh"
printf '0.2.0\n' > "${bootstrap_source}/VERSION"
printf '#!/usr/bin/env bash\nexit 0\n' > "${bootstrap_source}/bin/avt"
git -C "$bootstrap_source" add install.sh VERSION bin/avt
git -C "$bootstrap_source" -c user.name='Smoke Test' -c user.email='smoke@example.invalid' commit -q -m 'installer fixture'
git -C "$bootstrap_source" -c user.name='Smoke Test' -c user.email='smoke@example.invalid' tag -a v0.2.0 -m 'v0.2.0'
git -C "$bootstrap_source" remote add origin "$bootstrap_origin"
git -C "$bootstrap_source" push -q origin main --tags
(
  cd "$TEMP_DIR"
  export TEMP_DIR
  pkg() { printf '%s\n' "$*" >> "${TEMP_DIR}/bootstrap-pkg.log"; }
  export -f pkg
  export HOME="$bootstrap_home"
  export XDG_CONFIG_HOME="$bootstrap_xdg"
  export PREFIX="$bootstrap_prefix"
  export AVT_REPO_URL="$bootstrap_url"
  export AVT_REF=v0.2.0
  export AVT_INSTALL_DIR="$bootstrap_install"
  export GIT_CONFIG_COUNT=1
  export GIT_CONFIG_KEY_0="url.file://${bootstrap_origin}.insteadOf"
  export GIT_CONFIG_VALUE_0="$bootstrap_url"
  bash -s < "${ROOT_DIR}/install.sh"
) >"${TEMP_DIR}/bootstrap.out" 2>&1 || {
  while IFS= read -r line; do printf '  %s\n' "$line" >&2; done < "${TEMP_DIR}/bootstrap.out"
  fail "pinned curl-style installer bootstrap failed"
}
[[ -L "${bootstrap_prefix}/bin/avt" ]] || fail "bootstrap did not link the CLI"
[[ "$(git -C "$bootstrap_install" describe --tags --exact-match HEAD)" == "v0.2.0" ]] || fail "bootstrap did not clone the requested tag"
mapfile -t bootstrap_metadata < "${bootstrap_xdg}/avant/managed-install"
[[ "${bootstrap_metadata[0]}" == "$(readlink -f "$bootstrap_install")" ]] || fail "bootstrap managed-install marker has the wrong path"
[[ "${bootstrap_metadata[1]}" == "$bootstrap_url" ]] || fail "bootstrap managed-install marker has the wrong origin"
[[ "$(stat -c '%a' "${bootstrap_xdg}/avant/managed-install")" == "600" ]] || fail "bootstrap marker permissions"
pass "curl-style bootstrap installs the requested tag and records managed metadata"

agents_project="${TEMP_DIR}/agents-project"
mkdir -p "$agents_project"
printf 'user instructions\n' > "${agents_project}/AGENTS.md"
if (cd "$agents_project" && avt_init_run --agents-only) >/dev/null 2>&1; then
  fail "agents-only overwrote an existing AGENTS.md without --force"
fi
[[ "$(<"${agents_project}/AGENTS.md")" == 'user instructions' ]] || fail "existing AGENTS.md changed without --force"
(cd "$agents_project" && avt_init_run --agents-only --force) >/dev/null
backup_count="$(printf '%s\n' "${agents_project}"/AGENTS.md.bak.* | wc -l)"
[[ "$backup_count" == "1" ]] || fail "existing AGENTS.md backup missing"
grep -q '^# AGENTS.md — agents-project$' "${agents_project}/AGENTS.md" || fail "AGENTS.md was not regenerated"
grep -q '^user instructions$' "${agents_project}"/AGENTS.md.bak.* || fail "AGENTS.md backup did not preserve original"
pass "agents-only protects existing project instructions and supports explicit backup/overwrite"

avt_has_tty() { return 1; }
pkg() { fail "package manager called before explicit selection"; }
if AVT_DISABLE_GUM=1 cmd_install dev >"${TEMP_DIR}/install.out" 2>&1; then
  fail "non-interactive selection unexpectedly succeeded without --yes"
fi
grep -q -- '--yes' "${TEMP_DIR}/install.out" || fail "safe selection refusal did not explain --yes"
selection="$(avt_select_items "${ROOT_DIR}/registry/ai.json" npm_global ai true)"
[[ "$(printf '%s\n' "$selection" | wc -l)" == "2" ]] || fail "explicit selection did not include all npm AI CLIs"
opencode_selection="$(avt_select_items "${ROOT_DIR}/registry/ai.json" termux_bin ai true)"
[[ "$opencode_selection" == "opencode" ]] || fail "OpenCode should be routed through the Termux binary installer"
unified_selection="$(avt_select_group_items "${ROOT_DIR}/registry/ai.json" "Herramientas IA" true)"
[[ "$(printf '%s\n' "$unified_selection" | wc -l)" == "3" ]] || fail "AI tools should appear in one unified selection"
grep -Fq $'termux_bin\topencode' <<< "$unified_selection" || fail "OpenCode lost its Termux binary type"
grep -Fq $'npm_global\t@anthropic-ai/claude-code' <<< "$unified_selection" || fail "Claude Code lost its NPM type"
pass "non-interactive selection requires explicit --yes and unifies AI tools"

avt_glibc_ensure() { fail "glibc was prepared although nothing was selected"; }
empty_registry_root="${TEMP_DIR}/empty-registry-root"
mkdir -p "${empty_registry_root}/registry"
jq -n '{description:"empty selection fixture",requires_glibc:true,pkg:[],tur_pkg:[],termux_bin:[],npm_global:[]}' > "${empty_registry_root}/registry/empty.json"
previous_avt_root="$AVT_ROOT"
AVT_ROOT="$empty_registry_root"
if ! AVT_DISABLE_GUM=1 cmd_install empty >"${TEMP_DIR}/empty-install.out" 2>&1; then
  fail "an empty selection should finish without installing anything"
fi
AVT_ROOT="$previous_avt_root"
grep -q 'no se instaló nada' "${TEMP_DIR}/empty-install.out" || fail "empty install should explain that nothing was installed"
if grep -q 'finalizada' "${TEMP_DIR}/empty-install.out"; then
  fail "empty install should not claim a successful package installation"
fi
pass "empty selections do not trigger glibc or package installation"

pkg_failure_root="${TEMP_DIR}/pkg-failure-root"
mkdir -p "${pkg_failure_root}/registry"
jq -n '{description:"pkg failure fixture",pkg:[{name:"example-pkg",desc:".example"}],tur_pkg:[],termux_bin:[],npm_global:[]}' > "${pkg_failure_root}/registry/failure.json"
(
  export AVT_ROOT="$pkg_failure_root"
  pkg() {
    if [[ "${1:-}" == "update" ]]; then return 1; fi
    printf 'unexpected package install\n'
    return 1
  }
  if AVT_DISABLE_GUM=1 cmd_install --yes failure >"${TEMP_DIR}/pkg-update-fail.out" 2>&1; then
    fail "install continued after pkg update failed"
  fi
  grep -q 'termux-change-repo' "${TEMP_DIR}/pkg-update-fail.out" || fail "pkg failure did not explain how to change mirrors"
  if grep -q 'Instalando vía pkg' "${TEMP_DIR}/pkg-update-fail.out"; then
    fail "pkg install was attempted after update failed"
  fi
  if grep -q 'finalizada' "${TEMP_DIR}/pkg-update-fail.out"; then
    fail "failed pkg update reported success"
  fi
) || fail "pkg update failure fixture failed"
pass "pkg update failure stops installation with actionable mirror guidance"

pkg_failure_install_root="${TEMP_DIR}/pkg-install-failure-root"
mkdir -p "${pkg_failure_install_root}/registry"
cp "${pkg_failure_root}/registry/failure.json" "${pkg_failure_install_root}/registry/failure.json"
(
  export AVT_ROOT="$pkg_failure_install_root"
  pkg() {
    if [[ "${1:-}" == "update" ]]; then return 0; fi
    return 1
  }
  if AVT_DISABLE_GUM=1 cmd_install --yes failure >"${TEMP_DIR}/pkg-install-fail.out" 2>&1; then
    fail "pkg install failure was reported as success"
  fi
  grep -q 'Falló la instalación de paquetes' "${TEMP_DIR}/pkg-install-fail.out" || fail "pkg install failure message missing"
  if grep -q 'finalizada' "${TEMP_DIR}/pkg-install-fail.out"; then
    fail "failed pkg install reported success"
  fi
) || fail "pkg install failure fixture failed"

pkg_refresh_root="${TEMP_DIR}/pkg-refresh-root"
mkdir -p "${pkg_refresh_root}/registry"
jq -n '{description:"pkg refresh fixture",pkg:[{name:"first-pkg",desc:"first"},{name:"second-pkg",desc:"second"}],tur_pkg:[],termux_bin:[],npm_global:[]}' > "${pkg_refresh_root}/registry/refresh.json"
export AVT_TEST_PKG_LOG="${TEMP_DIR}/pkg-refresh.log"
(
  export AVT_ROOT="$pkg_refresh_root"
  pkg() {
    printf '%s\n' "$*" >> "$AVT_TEST_PKG_LOG"
    return 0
  }
  AVT_DISABLE_GUM=1 cmd_install --yes refresh >/dev/null 2>&1
) || fail "pkg refresh fixture failed"
refresh_count="$(awk '$0 == "update -y" {count++} END {print count+0}' "$AVT_TEST_PKG_LOG")"
[[ "$refresh_count" == "1" ]] || fail "pkg repositories were refreshed more than once"
pass "pkg install failures are explicit and repositories are refreshed once"

if AVT_DISABLE_GUM=1 avt_secrets_set TEST_TOKEN should-not-be-accepted >/dev/null 2>&1; then
  fail "secret value accepted as a command argument"
fi
pass "secret values cannot be supplied as positional arguments"

# --- v1.0.0: state v2, UI, Time Machine, perfiles, secretos y dry-run ---
BASH_BIN="$(command -v bash)"
nf_home="${TEMP_DIR}/nf-home"
nf_cfg="${TEMP_DIR}/nf-config"
nf_data="${TEMP_DIR}/nf-data"
nf_state="${TEMP_DIR}/nf-state"
nf_bin="${TEMP_DIR}/nf-bin"
nf_pkg_log="${TEMP_DIR}/nf-pkg.log"
nf_npm_log="${TEMP_DIR}/nf-npm.log"
mkdir -p "$nf_home" "$nf_cfg" "$nf_data" "$nf_state" "$nf_bin"
cat > "${nf_bin}/dpkg-query" <<EOF
#!${BASH_BIN}
name="\${*: -1}"
for installed in \${AVT_TEST_INSTALLED_PKGS:-}; do
  if [[ "\$installed" == "\$name" ]]; then printf 'installed\n'; exit 0; fi
done
printf 'deinstall\n'
EOF
cat > "${nf_bin}/pkg" <<EOF
#!${BASH_BIN}
printf '%s\n' "\$*" >> "\${AVT_TEST_PKG_LOG:?}"
exit 0
EOF
cat > "${nf_bin}/npm" <<EOF
#!${BASH_BIN}
if [[ "\${1:-}" == "list" ]]; then
  queried="\${*: -1}"
  for installed in \${AVT_TEST_INSTALLED_NPM:-}; do
    if [[ "\$installed" == "\$queried" ]]; then exit 0; fi
  done
  exit 1
fi
printf '%s\n' "\$*" >> "\${AVT_TEST_NPM_LOG:?}"
exit 0
EOF
chmod +x "${nf_bin}/dpkg-query" "${nf_bin}/pkg" "${nf_bin}/npm"
nf_installed=""
nf_installed_npm=""
nf_run() {
  env HOME="$nf_home" XDG_CONFIG_HOME="$nf_cfg" XDG_DATA_HOME="$nf_data" \
    XDG_STATE_HOME="$nf_state" PATH="${nf_bin}:${PATH}" SHELL=/bin/bash \
    AVT_DISABLE_GUM=1 AVT_TEST_PKG_LOG="$nf_pkg_log" AVT_TEST_NPM_LOG="$nf_npm_log" \
    AVT_TEST_INSTALLED_PKGS="${nf_installed}" AVT_TEST_INSTALLED_NPM="${nf_installed_npm}" \
    bash "${ROOT_DIR}/bin/avt" "$@"
}

mkdir -p "${nf_cfg}/avant"
printf '{"version":1,"packages":{"pkg":["eza"],"tur_pkg":[],"termux_bin":[],"npm_global":[]}}\n' > "${nf_cfg}/avant/installed.json"
nf_installed="eza starship"
nf_run list --json > "${TEMP_DIR}/nf-list.json"
jq -e --arg v "$version" '.version == $v and (.items | map(select(.name == "eza" and .status_code == "managed")) | length == 1)' "${TEMP_DIR}/nf-list.json" >/dev/null || fail "v2 JSON inventory failed"
jq -e '.version == 2 and (.packages.pkg.eza != null)' "${nf_cfg}/avant/installed.json" >/dev/null || fail "v1 registry did not migrate to v2"
nf_run adopt --yes terminal starship >/dev/null || fail "adopt failed in isolated environment"
jq -e '.packages.pkg.starship.group == "terminal" and .packages.pkg.starship.adopted == true' "${nf_cfg}/avant/installed.json" >/dev/null || fail "v2 metadata was not recorded"
nf_run status --json | jq -e '.counts.managed == 2 and .mode == "guided"' >/dev/null || fail "status --json does not report counts"
nf_run doctor --json | jq -e '.arch and .base_tools' >/dev/null || fail "doctor --json is invalid"
pass "registry v2 migration, adoption metadata, and JSON status outputs"

before_dry_hash="$(sha256sum "${nf_cfg}/avant/installed.json" | awk '{print $1}')"
: > "$nf_pkg_log"
nf_run install --yes --dry-run terminal >/dev/null || fail "install --dry-run failed"
nf_run upgrade --system --yes --dry-run >/dev/null || fail "upgrade --dry-run failed"
nf_run uninstall --yes --dry-run terminal eza >/dev/null || fail "uninstall --dry-run failed"
nf_installed="eza starship lazygit"
nf_run adopt --yes --dry-run terminal lazygit >/dev/null || fail "adopt --dry-run failed"
nf_installed="eza starship"
[[ ! -s "$nf_pkg_log" ]] || fail "dry-run invoked pkg"
after_dry_hash="$(sha256sum "${nf_cfg}/avant/installed.json" | awk '{print $1}')"
[[ "$before_dry_hash" == "$after_dry_hash" ]] || fail "dry-run modified the state registry"
pass "dry-run simulations do not modify state or call package managers"

printf 'secret-before\n' > "${nf_cfg}/avant/secrets.env"
chmod 600 "${nf_cfg}/avant/secrets.env"
printf 'zsh-before\n' > "${nf_home}/.zshrc"
nf_run snapshot create base >/dev/null || fail "snapshot create failed"
snap_id="$(nf_run snapshot list --json | jq -r '.[-1].id')"
[[ -n "$snap_id" && "$snap_id" != "null" ]] || fail "snapshot list did not return an id"
nf_run snapshot show "$snap_id" >/dev/null || fail "snapshot show failed"
nf_installed="eza starship lazygit direnv"
: > "$nf_pkg_log"
nf_run install --yes terminal >/dev/null || fail "terminal install fixture failed"
printf 'secret-after\n' > "${nf_cfg}/avant/secrets.env"
chmod 600 "${nf_cfg}/avant/secrets.env"
printf 'zsh-after\n' > "${nf_home}/.zshrc"
rollback_preview="$(nf_run rollback --dry-run --packages "$snap_id")"
grep -q 'direnv' <<< "$rollback_preview" || fail "rollback preview did not list added package"
grep -q 'retirar    direnv' <<< "$rollback_preview" || fail "rollback --packages preview did not mark removal"
nf_run rollback --yes --packages "$snap_id" >/dev/null || fail "rollback --packages failed"
grep -q '^uninstall -y direnv$' "$nf_pkg_log" || fail "rollback did not remove added package"
jq -e '.packages.pkg.starship != null and .packages.pkg.direnv == null' "${nf_cfg}/avant/installed.json" >/dev/null || fail "rollback did not restore registry"
[[ "$(<"${nf_home}/.zshrc")" == "zsh-before" ]] || fail "rollback did not restore .zshrc"
[[ "$(<"${nf_cfg}/avant/secrets.env")" == "secret-after" ]] || fail "rollback modified secrets.env"
nf_run history --json | jq -e 'length >= 1' >/dev/null || fail "history --json is empty"
[[ -f "${nf_state}/avant/logs/avt.log" ]] || fail "operation log was not created"
nf_run logs >/dev/null || fail "logs command failed"
nf_run snapshot delete --yes "$snap_id" >/dev/null || fail "snapshot delete failed"
if nf_run snapshot list --json | jq -e --arg id "$snap_id" 'map(select(.id == $id)) | length > 0' >/dev/null; then
  fail "deleted snapshot still appears in list"
fi
nf_installed_npm="pnpm"
nf_run adopt --yes dev pnpm >/dev/null || fail "npm adoption fixture failed"
: > "$nf_npm_log"
nf_run upgrade --all --yes >/dev/null || fail "upgrade --all failed"
grep -q '^install -g pnpm$' "$nf_npm_log" || fail "upgrade --all did not update managed npm package"
nf_installed_npm=""
pass "Time Machine snapshots, rollback preview/restore, history, logs, delete, and upgrade --all"

nf_home_profile="${TEMP_DIR}/nf-profile-home"
nf_cfg_profile="${TEMP_DIR}/nf-profile-config"
nf_data_profile="${TEMP_DIR}/nf-profile-data"
nf_state_profile="${TEMP_DIR}/nf-profile-state"
mkdir -p "$nf_home_profile" "$nf_cfg_profile" "$nf_data_profile" "$nf_state_profile"
nf_run_profile() {
  env HOME="$nf_home_profile" XDG_CONFIG_HOME="$nf_cfg_profile" XDG_DATA_HOME="$nf_data_profile" \
    XDG_STATE_HOME="$nf_state_profile" PATH="${nf_bin}:${PATH}" SHELL=/bin/bash \
    AVT_DISABLE_GUM=1 AVT_TEST_PKG_LOG="$nf_pkg_log" AVT_TEST_NPM_LOG="$nf_npm_log" \
    AVT_TEST_INSTALLED_PKGS="" AVT_TEST_INSTALLED_NPM="" \
    bash "${ROOT_DIR}/bin/avt" "$@"
}
printf 'secret-value-should-not-leak\n' > "${nf_cfg_profile}/avant-profile-secret.marker"
mkdir -p "${nf_cfg_profile}/avant"
printf "export PROFILE_SECRET='secret-value-should-not-leak'\n" > "${nf_cfg_profile}/avant/secrets.env"
chmod 600 "${nf_cfg_profile}/avant/secrets.env"
cat > "${TEMP_DIR}/profile-fixture.json" <<'EOF'
{"schema":"avant-profile","version":1,"settings":{"ui_mode":"expert","node_heap_mb":768},"shell":{"setup":false,"font":false},"groups":{"terminal":{"pkg":["direnv"],"tur_pkg":[],"termux_bin":[],"npm_global":[]}}}
EOF
: > "$nf_pkg_log"
nf_run_profile apply --dry-run "${TEMP_DIR}/profile-fixture.json" >/dev/null || fail "apply --dry-run failed"
[[ ! -s "$nf_pkg_log" ]] || fail "apply --dry-run invoked pkg"
nf_run_profile apply --yes "${TEMP_DIR}/profile-fixture.json" >/dev/null || fail "apply --yes failed"
grep -q '^install -y direnv$' "$nf_pkg_log" || fail "apply did not install profile package"
jq -e '.packages.pkg.direnv != null' "${nf_cfg_profile}/avant/installed.json" >/dev/null || fail "apply did not register package"
grep -q 'ui_mode.*expert\|"ui_mode": "expert"' "${nf_cfg_profile}/avant/config.json" || fail "apply did not set UI mode"
grep -q -- '--max-old-space-size=768' "${nf_home_profile}/.bashrc" || fail "apply did not set Node heap"
nf_run_profile export --stdout > "${TEMP_DIR}/profile-export.json"
jq -e '.schema == "avant-profile" and (.groups.terminal.pkg | index("direnv") != null)' "${TEMP_DIR}/profile-export.json" >/dev/null || fail "export omitted managed tools"
if grep -q 'secret-value-should-not-leak\|PROFILE_SECRET' "${TEMP_DIR}/profile-export.json"; then
  fail "export leaked secrets"
fi
printf '{"schema":"wrong"}\n' > "${TEMP_DIR}/bad-profile.json"
if nf_run_profile apply --dry-run "${TEMP_DIR}/bad-profile.json" >/dev/null 2>&1; then
  fail "invalid profile was accepted"
fi
pass "profile export/apply, dry-run simulation, and secrets exclusion"

ws_root="${TEMP_DIR}/workspace-python"
mkdir -p "$ws_root"
cat > "${ws_root}/pyproject.toml" <<'EOF'
[project]
name = "workspace-python"
version = "0.1.0"
EOF
touch "${ws_root}/uv.lock"
nf_run_profile workspace init "$ws_root" --template py-cli --json > "${TEMP_DIR}/workspace-init.json" || fail "workspace init failed"
jq -e --arg path "$ws_root" '.schema == "avant-workspace" and .stack == "py-cli" and .path == $path' \
  "${TEMP_DIR}/workspace-init.json" >/dev/null || fail "workspace manifest is incomplete"
nf_run_profile workspace doctor "$ws_root" --json > "${TEMP_DIR}/workspace-doctor.json" || fail "workspace doctor failed"
jq -e --arg path "$ws_root" '.path == $path and (.checks | map(select(.id == "project-file" and .status == "ok")) | length == 1)' \
  "${TEMP_DIR}/workspace-doctor.json" >/dev/null || fail "workspace doctor did not validate Python project"
nf_run_profile workspace sync "$ws_root" --dry-run --json | jq -e '.mode == "dry-run" and (.changes | length >= 1)' \
  >/dev/null || fail "workspace sync dry-run did not detect missing managed block"
workspace_sync_json="$(nf_run_profile workspace sync "$ws_root" --yes --json)"
workspace_snapshot="$(jq -r '.snapshot' <<< "$workspace_sync_json")"
[[ -n "$workspace_snapshot" && "$workspace_snapshot" != "null" ]] || fail "workspace sync did not create a snapshot"
grep -q '# >>> avt:workspace-agents >>>' "${ws_root}/AGENTS.md" || fail "workspace sync did not install AGENTS block"
printf 'workspace mutation\n' >> "${ws_root}/AGENTS.md"
nf_run_profile rollback --yes "$workspace_snapshot" >/dev/null || fail "workspace rollback failed"
if [[ -f "${ws_root}/AGENTS.md" ]] && grep -q 'workspace mutation' "${ws_root}/AGENTS.md"; then
  fail "workspace rollback did not restore AGENTS.md"
fi
nf_run_profile workspace export "$ws_root" --stdout | jq -e '.schema == "avant-workspace-export" and .workspace.stack == "py-cli"' \
  >/dev/null || fail "workspace export was incomplete"
pass "workspace init/doctor/sync/export and workspace-scoped rollback"

printf 'scoped-secret-value\n' | nf_run_profile secrets set NF_SCOPED_TOKEN >/dev/null
nf_run_profile secrets check >/dev/null || fail "secrets check failed on valid vault"
nf_run_profile run bash -c 'test "$NF_SCOPED_TOKEN" = "scoped-secret-value"' || fail "avt run did not inject secret into child"
nf_run_profile secrets remove NF_SCOPED_TOKEN >/dev/null || fail "secrets remove failed"
if grep -q 'NF_SCOPED_TOKEN' "${nf_cfg_profile}/avant/secrets.env"; then
  fail "secrets remove left the key behind"
fi
chmod 644 "${nf_cfg_profile}/avant/secrets.env"
if nf_run_profile secrets check >/dev/null 2>&1; then
  fail "secrets check accepted insecure permissions"
fi
chmod 600 "${nf_cfg_profile}/avant/secrets.env"
nf_run_profile onboarding --skip >/dev/null || fail "onboarding --skip failed"
grep -q '"onboarding_done": "true"' "${nf_cfg_profile}/avant/config.json" || fail "onboarding flag was not saved"
nf_run_profile mode guided >/dev/null || fail "mode change failed"
[[ "$(nf_run_profile mode)" == "guided" ]] || fail "mode is not persisted"
bash_completions="$(nf_run_profile completions bash)"
zsh_completions="$(nf_run_profile completions zsh)"
grep -q 'Bash completion' <<< "$bash_completions" || fail "bash completion output missing"
grep -q 'compdef' <<< "$zsh_completions" || fail "zsh completion output missing"
plain_dashboard="$(nf_run_profile --plain)"
grep -q 'Estado de Avant Termux' <<< "$plain_dashboard" || fail "plain dashboard lacks status"
grep -q 'Time Machine' <<< "$plain_dashboard" || fail "plain help lacks Time Machine commands"
pass "scoped secrets, secrets check/remove, modes, onboarding, completions, and plain dashboard"

# Banner: legacy detection, Bash install, refresh, stale status, and legacy disable
printf 'source "$HOME/.local/share/core-termux/core/utils/banner.sh"\n' > "${nf_home_profile}/.zshrc"
nf_run_profile doctor --json > "${TEMP_DIR}/banner-doctor-before.json"
jq -e '.shell_banner == "missing" and (.legacy_banner_rcs | length >= 1)' "${TEMP_DIR}/banner-doctor-before.json" >/dev/null || fail "doctor did not report missing/legacy banner"
banner_status_before="$(nf_run_profile shell banner status)"
grep -q 'no instalado' <<< "$banner_status_before" || fail "shell banner status did not report missing banner"
grep -q 'Core-Termux' <<< "$banner_status_before" || fail "shell banner status did not report legacy banner"
: > "$nf_pkg_log"
nf_run_profile shell banner install bash >/dev/null || fail "shell banner install bash failed"
[[ ! -s "$nf_pkg_log" ]] || fail "shell banner install invoked pkg"
grep -q '# >>> avt:shell-banner >>>' "${nf_home_profile}/.bashrc" || fail "banner block was not injected into .bashrc"
grep -q 'AVANT TERMUX' "${nf_cfg_profile}/avant/banner.zsh" || fail "banner file missing after install"
cmp -s "${nf_cfg_profile}/avant/banner.zsh" "${ROOT_DIR}/core/banner.zsh" || fail "installed banner differs from template"
nf_run_profile doctor --json | jq -e '.shell_banner == "active"' >/dev/null || fail "doctor did not detect active banner"
selfcheck_banner="$(nf_run_profile self-check)"
grep -q 'Banner de shell activo y sincronizado' <<< "$selfcheck_banner" || fail "self-check did not report active banner"
printf '# stale banner\n' > "${nf_cfg_profile}/avant/banner.zsh"
banner_status_stale="$(nf_run_profile shell banner status)"
grep -q 'desactualizado' <<< "$banner_status_stale" || fail "shell banner status did not report stale banner"
nf_run_profile shell banner install bash >/dev/null || fail "banner refresh failed"
cmp -s "${nf_cfg_profile}/avant/banner.zsh" "${ROOT_DIR}/core/banner.zsh" || fail "banner refresh did not restore current template"
nf_run_profile shell legacy disable "${nf_home_profile}/.zshrc" >/dev/null || fail "legacy banner disable failed"
grep -q '^# \[avt legacy-disabled\]' "${nf_home_profile}/.zshrc" || fail "legacy banner was not commented"
nf_run_profile doctor --json | jq -e '.legacy_banner_rcs | length == 0' >/dev/null || fail "legacy banner still reported after disable"
pass "banner diagnostics, Bash install/refresh, stale detection, legacy disable, doctor and self-check"

rich_output="$(
  export PATH="${nf_bin}:${PATH}"
  avt_ui_rich() { return 0; }
  avt_has_tty() { return 0; }
  gum() {
    case "${1:-}" in
      choose) printf 'salir\n' ;;
      confirm) return 0 ;;
      style)
        shift
        local last_arg=""
        for last_arg in "$@"; do :; done
        printf '%s\n' "$last_arg" ;;
      *) return 0 ;;
    esac
  }
  avt_config_set "onboarding_done" "true"
  cmd_tui
)"
grep -q 'AVANT TERMUX' <<< "$rich_output" || fail "rich dashboard did not render banner"
grep -q 'Modo: guided' <<< "$rich_output" || fail "rich dashboard did not render mode summary"
narrow_help="$(COLUMNS=45 AVT_PLAIN=1 cmd_help)"
narrow_help_max="$(awk '{ if (length($0) > max) max = length($0) } END { print max + 0 }' <<< "$narrow_help")"
(( narrow_help_max <= 45 )) || fail "help exceeded narrow screen width: ${narrow_help_max}"
pass "rich dashboard renders with simulated TTY and help fits narrow screens"

generic_bin_root="${TEMP_DIR}/generic-bin-root"
mkdir -p "${generic_bin_root}"
cp "${TEMP_DIR}/opencode-linux-arm64.tar.gz" "${TEMP_DIR}/generic-agent.tar.gz"
generic_sha="$(sha256sum "${TEMP_DIR}/generic-agent.tar.gz" | awk '{print $1}')"
jq -n --arg hash "$generic_sha" '{termux_bin:[{name:"demo-agent",version:"v1.0.0",repo:"example/demo",binary:"opencode",asset:"generic-agent.tar.gz",sha256:$hash}]}' > "${generic_bin_root}/manifest.json"
(
  export AVT_PREFIX="${TEMP_DIR}/generic-prefix"
  export AVT_CONFIG_DIR="${TEMP_DIR}/generic-config"
  export AVT_CONFIG_FILE="${AVT_CONFIG_DIR}/config.json"
  export XDG_DATA_HOME="${TEMP_DIR}/generic-data"
  export AVT_TEST_ARCHIVE="${TEMP_DIR}/generic-agent.tar.gz"
  mkdir -p "${AVT_PREFIX}/bin" "$AVT_CONFIG_DIR"
  avt_glibc_ensure() { return 0; }
  avt_config_get() { printf 'native\n'; }
  uname() { if [[ "${1:-}" == "-m" ]]; then printf 'aarch64\n'; else command uname "$@"; fi; }
  grun() { printf 'demo-agent v1.0.0\n'; }
  curl() {
    local output_file=""
    while (($#)); do
      if [[ "$1" == "-o" && $# -ge 2 ]]; then output_file="$2"; shift 2; else shift; fi
    done
    [[ -n "$output_file" ]] || return 2
    cp "$AVT_TEST_ARCHIVE" "$output_file"
  }
  avt_binary_install_termux "${generic_bin_root}/manifest.json" demo-agent
  [[ -f "${XDG_DATA_HOME}/avant/binaries/demo-agent/v1.0.0/opencode" ]] || fail "generic binary was not staged"
  grep -Fqx '# AVT_BINARY_WRAPPER: demo-agent' "${AVT_PREFIX}/bin/demo-agent" || fail "generic wrapper marker missing"
  avt_is_managed_wrapper "${AVT_PREFIX}/bin/demo-agent" "demo-agent" || fail "generic wrapper was not recognized"
) >/dev/null 2>&1 || fail "generic termux_bin installer fixture failed"
pass "generic manifest-driven termux_bin installer and wrapper marker"

# --- v1.2.0: catálogo, blueprints, reparación y self-check JSON ---
nf_installed="eza starship"
nf_run search --json eza > "${TEMP_DIR}/search-eza.json" || fail "search --json failed"
jq -e '.items | map(.name) | index("eza") != null' "${TEMP_DIR}/search-eza.json" >/dev/null || fail "search did not find eza"
jq -e '.items | map(.name) | index("starship") == null' "${TEMP_DIR}/search-eza.json" >/dev/null || fail "search returned unrelated items"
nf_run search --json --group terminal eza | jq -e '.group == "terminal" and (.items | length >= 1)' >/dev/null || fail "search --group failed"
search_human="$(nf_run search eza)"
grep -q 'eza' <<< "$search_human" || fail "human search output omitted eza"
if nf_run search >/dev/null 2>&1; then
  fail "search without terms should fail"
fi
show_json="$(nf_run show --json eza)"
jq -e '.name == "eza" and .group == "terminal" and .source == "pkg" and .status_code == "managed" and (.command | length > 0)' <<< "$show_json" >/dev/null || fail "show --json for eza is incomplete"
show_human="$(nf_run show eza)"
grep -q 'Comando' <<< "$show_human" || fail "human show output lacks suggested command"
nf_run show --json opencode | jq -e '.meta.version == "v1.19.6" and .meta.sha256 != ""' >/dev/null || fail "show --json did not include termux_bin metadata"
if nf_run show nonexistent-tool >/dev/null 2>&1; then
  fail "show accepted an unknown tool"
fi
pass "search and show expose catalog entries with status, metadata and --json"

nf_run blueprint list --json > "${TEMP_DIR}/blueprints.json" || fail "blueprint list --json failed"
jq -e 'map(.id) | sort == ["ai-dev", "esencial", "python-cli", "web-mobile"]' "${TEMP_DIR}/blueprints.json" >/dev/null || fail "blueprint list returned unexpected ids"
blueprint_list_human="$(nf_run blueprint list)"
grep -q 'esencial' <<< "$blueprint_list_human" || fail "human blueprint list omitted esencial"
nf_run blueprint show --json python-cli | jq -e '.id == "python-cli" and .template == "py-cli" and .schema == "avant-profile"' >/dev/null || fail "blueprint show --json is incomplete"
blueprint_show_human="$(nf_run blueprint show python-cli)"
grep -q 'py-cli' <<< "$blueprint_show_human" || fail "human blueprint show omitted template"
bp_before_hash="$(sha256sum "${nf_cfg}/avant/installed.json" | awk '{print $1}')"
: > "$nf_pkg_log"
nf_run blueprint apply python-cli --dry-run >/dev/null || fail "blueprint dry-run failed"
[[ ! -s "$nf_pkg_log" ]] || fail "blueprint dry-run invoked pkg"
bp_after_hash="$(sha256sum "${nf_cfg}/avant/installed.json" | awk '{print $1}')"
[[ "$bp_before_hash" == "$bp_after_hash" ]] || fail "blueprint dry-run modified the registry"

bp_root="${TEMP_DIR}/bp-root"
mkdir -p "${bp_root}/registry/blueprints"
cp "${ROOT_DIR}/registry/terminal.json" "${bp_root}/registry/terminal.json"
cp -r "${ROOT_DIR}/prompts" "${bp_root}/prompts"
cat > "${bp_root}/registry/blueprints/fixture.json" <<'EOF'
{"schema":"avant-profile","version":1,"name":"Fixture","description":"fixture de prueba","template":"","settings":{"ui_mode":"guided"},"shell":{"setup":false,"font":false},"groups":{"terminal":{"pkg":["direnv"],"tur_pkg":[],"termux_bin":[],"npm_global":[]}}}
EOF
cat > "${bp_root}/registry/blueprints/pyfixture.json" <<'EOF'
{"schema":"avant-profile","version":1,"name":"PyFixture","description":"fixture con plantilla","template":"py-cli","settings":{},"shell":{"setup":false,"font":false},"groups":{}}
EOF
bp_home="${TEMP_DIR}/bp-home"
bp_cfg="${TEMP_DIR}/bp-config"
bp_data="${TEMP_DIR}/bp-data"
bp_state="${TEMP_DIR}/bp-state"
bp_pkg_log="${TEMP_DIR}/bp-pkg.log"
bp_npm_log="${TEMP_DIR}/bp-npm.log"
bp_workspace="${TEMP_DIR}/bp-workspace"
mkdir -p "$bp_home" "$bp_cfg" "$bp_data" "$bp_state" "$bp_workspace"
: > "$bp_pkg_log"
(
  export HOME="$bp_home" XDG_CONFIG_HOME="$bp_cfg" XDG_DATA_HOME="$bp_data" XDG_STATE_HOME="$bp_state"
  export PATH="${nf_bin}:${PATH}" SHELL=/bin/bash AVT_DISABLE_GUM=1
  export AVT_TEST_PKG_LOG="$bp_pkg_log" AVT_TEST_NPM_LOG="$bp_npm_log"
  export AVT_TEST_INSTALLED_PKGS="" AVT_TEST_INSTALLED_NPM=""
  source "${ROOT_DIR}/core/runtime.sh"
  source "${ROOT_DIR}/core/secrets.sh"
  source "${ROOT_DIR}/core/glibc.sh"
  source "${ROOT_DIR}/core/init.sh"
  source "${ROOT_DIR}/core/update.sh"
  source "${ROOT_DIR}/core/shell.sh"
  source "${ROOT_DIR}/core/opencode.sh"
  source "${ROOT_DIR}/core/packages.sh"
  source "${ROOT_DIR}/core/snapshots.sh"
  source "${ROOT_DIR}/core/profiles.sh"
  source "${ROOT_DIR}/core/catalog.sh"
  source "${ROOT_DIR}/core/blueprints.sh"
  source "${ROOT_DIR}/core/repair.sh"
  source "${ROOT_DIR}/core/dashboard.sh"
  source "${ROOT_DIR}/bin/avt"
  unset -f pkg
  AVT_ROOT="$bp_root"
  cmd_blueprint apply fixture --yes >/dev/null
) || fail "blueprint apply fixture failed"
grep -q '^install -y direnv$' "$bp_pkg_log" || fail "blueprint apply did not install direnv"
jq -e '.packages.pkg.direnv != null' "${bp_cfg}/avant/installed.json" >/dev/null || fail "blueprint apply did not register direnv"
jq -e '.action == "blueprint:apply" and .status == "ok"' "${bp_state}/avant/history.jsonl" >/dev/null || fail "blueprint apply did not record history"

(
  cd "$bp_workspace"
  export HOME="$bp_home" XDG_CONFIG_HOME="$bp_cfg" XDG_DATA_HOME="$bp_data" XDG_STATE_HOME="$bp_state"
  export PATH="${nf_bin}:${PATH}" SHELL=/bin/bash AVT_DISABLE_GUM=1
  export AVT_TEST_PKG_LOG="$bp_pkg_log" AVT_TEST_NPM_LOG="$bp_npm_log"
  export AVT_TEST_INSTALLED_PKGS="" AVT_TEST_INSTALLED_NPM=""
  source "${ROOT_DIR}/core/runtime.sh"
  source "${ROOT_DIR}/core/secrets.sh"
  source "${ROOT_DIR}/core/glibc.sh"
  source "${ROOT_DIR}/core/init.sh"
  source "${ROOT_DIR}/core/update.sh"
  source "${ROOT_DIR}/core/shell.sh"
  source "${ROOT_DIR}/core/opencode.sh"
  source "${ROOT_DIR}/core/packages.sh"
  source "${ROOT_DIR}/core/snapshots.sh"
  source "${ROOT_DIR}/core/profiles.sh"
  source "${ROOT_DIR}/core/catalog.sh"
  source "${ROOT_DIR}/core/blueprints.sh"
  source "${ROOT_DIR}/core/repair.sh"
  source "${ROOT_DIR}/core/dashboard.sh"
  source "${ROOT_DIR}/bin/avt"
  unset -f pkg
  AVT_ROOT="$bp_root"
  avt_has() {
    case "$1" in
      python|uv|git) return 0 ;;
      node|pnpm) return 1 ;;
      *) command -v "$1" >/dev/null 2>&1 ;;
    esac
  }
  uv() {
    if [[ "$1" != "sync" ]]; then return 1; fi
    touch uv.lock
  }
  cmd_blueprint apply pyfixture --yes --project blue-app >/dev/null
) || fail "blueprint apply with template failed"
[[ -f "${bp_workspace}/blue-app/pyproject.toml" && -f "${bp_workspace}/blue-app/AGENTS.md" ]] || fail "blueprint did not create the template project"
pass "blueprint list/show/apply, dry-run isolation, fixture install and template project creation"

rp_home="${TEMP_DIR}/rp-home"
rp_cfg="${TEMP_DIR}/rp-config"
rp_data="${TEMP_DIR}/rp-data"
rp_state="${TEMP_DIR}/rp-state"
rp_prefix="${TEMP_DIR}/rp-prefix"
mkdir -p "${rp_home}" "${rp_cfg}/avant" "${rp_data}" "${rp_state}" "${rp_prefix}/bin"
nf_run_rp() {
  env HOME="$rp_home" XDG_CONFIG_HOME="$rp_cfg" XDG_DATA_HOME="$rp_data" XDG_STATE_HOME="$rp_state" \
    PREFIX="$rp_prefix" PATH="${nf_bin}:${PATH}" SHELL=/bin/bash AVT_DISABLE_GUM=1 \
    AVT_TEST_PKG_LOG="$nf_pkg_log" AVT_TEST_NPM_LOG="$nf_npm_log" \
    AVT_TEST_INSTALLED_PKGS="eza" AVT_TEST_INSTALLED_NPM="" \
    bash "${ROOT_DIR}/bin/avt" "$@"
}
printf 'not-json\n' > "${rp_cfg}/avant/installed.json"
printf '{bad-json\n' > "${rp_cfg}/avant/config.json"
printf "export RP_SECRET='value'\n" > "${rp_cfg}/avant/secrets.env"
chmod 644 "${rp_cfg}/avant/secrets.env"
printf 'source "/data/data/com.termux/files/home/.local/share/core-termux/core/utils/banner.sh"\n' > "${rp_home}/.zshrc"
printf 'export FOO=1\n' > "${rp_home}/.bashrc"
chmod 755 "${rp_cfg}/avant"

repair_dry="$(nf_run_rp repair --dry-run)"
grep -q 'Registro installed.json corrupto' <<< "$repair_dry" || fail "repair dry-run did not detect corrupt registry"
grep -q 'config.json corrupto' <<< "$repair_dry" || fail "repair dry-run did not detect corrupt config"
grep -q 'Banner de shell ausente' <<< "$repair_dry" || fail "repair dry-run did not detect missing banner"
grep -q 'Banner legado' <<< "$repair_dry" || fail "repair dry-run did not detect legacy banner"
[[ "$(stat -c '%a' "${rp_cfg}/avant/secrets.env")" == "644" ]] || fail "repair dry-run modified secrets permissions"
grep -q 'not-json' "${rp_cfg}/avant/installed.json" || fail "repair dry-run modified the corrupt registry"
nf_run_rp repair --dry-run --json | jq -e '.mode == "dry-run" and (.fixes | length >= 4)' >/dev/null || fail "repair --json dry-run is incomplete"

doctor_fix_dry="$(nf_run_rp doctor --fix --dry-run)"
grep -q 'Reparación segura (simulación)' <<< "$doctor_fix_dry" || fail "doctor --fix --dry-run did not delegate to repair"

repair_out="$(nf_run_rp repair --yes)"
grep -q 'Reparación completada' <<< "$repair_out" || fail "repair --yes did not complete"
[[ "$(stat -c '%a' "${rp_cfg}/avant/secrets.env")" == "600" ]] || fail "repair did not fix secrets permissions"
[[ "$(stat -c '%a' "${rp_cfg}/avant")" == "700" ]] || fail "repair did not fix config dir permissions"
jq -e '.version == 2 and (.packages | type == "object")' "${rp_cfg}/avant/installed.json" >/dev/null || fail "repair did not reset the corrupt registry"
jq -e 'type == "object"' "${rp_cfg}/avant/config.json" >/dev/null || fail "repair did not reset corrupt config.json"
compgen -G "${rp_cfg}/avant/backups/installed.json.corrupt.*" >/dev/null || fail "repair did not back up corrupt installed.json"
compgen -G "${rp_cfg}/avant/backups/config.json.corrupt.*" >/dev/null || fail "repair did not back up corrupt config.json"
grep -q '# >>> avt:shell-banner >>>' "${rp_home}/.bashrc" || fail "repair did not install banner in active rc"
cmp -s "${rp_cfg}/avant/banner.zsh" "${ROOT_DIR}/core/banner.zsh" || fail "repair did not install the current banner template"
grep -q '^# \[avt legacy-disabled\]' "${rp_home}/.zshrc" || fail "repair did not disable the legacy banner"
nf_run_rp doctor --json | jq -e '.shell_banner == "active" and (.legacy_banner_rcs | length == 0)' >/dev/null || fail "doctor did not report repaired banner state"

cat > "${rp_prefix}/bin/demo-agent" <<EOF
#!${BASH_BIN}
# AVT_OPENCODE_WRAPPER
exec echo demo
EOF
chmod 755 "${rp_prefix}/bin/demo-agent"
jq '.packages.termux_bin["demo-agent"] = {installed_at:"x",updated_at:"x",source:"termux_bin",version:"v1.0.0",group:"ai",adopted:false}' \
  "${rp_cfg}/avant/installed.json" > "${rp_cfg}/avant/installed.json.tmp"
mv "${rp_cfg}/avant/installed.json.tmp" "${rp_cfg}/avant/installed.json"
chmod 600 "${rp_cfg}/avant/installed.json"
wrapper_dry="$(nf_run_rp repair --dry-run)"
grep -q 'Marcador de wrapper inconsistente para demo-agent' <<< "$wrapper_dry" || fail "repair did not detect inconsistent wrapper marker"
nf_run_rp repair --yes >/dev/null || fail "repair wrapper marker failed"
grep -Fqx '# AVT_BINARY_WRAPPER: demo-agent' "${rp_prefix}/bin/demo-agent" || fail "repair did not rewrite wrapper marker"
[[ "$(stat -c '%a' "${rp_prefix}/bin/demo-agent")" == "755" ]] || fail "repair changed wrapper permissions"
bash -n "${rp_prefix}/bin/demo-agent" || fail "repaired wrapper has invalid bash syntax"
pass "repair --dry-run/--yes fixes permissions, corrupt state/config, banner, legacy and wrapper markers"

nf_run_profile self-check --json > "${TEMP_DIR}/selfcheck.json" || fail "self-check --json failed"
jq -e '.version_matches == true and .blueprints.count == 4 and .blueprints.errors == 0 and .shell_banner == "active" and .state.registry_valid == true and .secrets.permissions_ok == true' "${TEMP_DIR}/selfcheck.json" >/dev/null || fail "self-check --json reported unexpected state"
selfcheck_human="$(nf_run_profile self-check)"
grep -q 'blueprints JSON válidos' <<< "$selfcheck_human" || fail "human self-check did not validate blueprints"
pass "self-check --json is structured and read-only"

printf 'All Avant Termux smoke checks passed.\n'
