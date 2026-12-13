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
jq -e . "${ROOT_DIR}/registry/terminal.json" >/dev/null
if jq -e '.tur_pkg[]? | select(.name == "ollama")' "${ROOT_DIR}/registry/ai.json" >/dev/null; then
  fail "Ollama should not be in the AI registry yet"
fi
jq -e '.pkg | any(.name == "python") and any(.name == "uv")' "${ROOT_DIR}/registry/python.json" >/dev/null || fail "Python profile should contain python and uv"
jq -e '.pkg | any(.name == "eza") and any(.name == "starship") and any(.name == "lazygit") and any(.name == "direnv")' "${ROOT_DIR}/registry/terminal.json" >/dev/null || fail "terminal profile is incomplete"
pass "registry JSON, optional profiles, and Ollama exclusion"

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
source "$secret_file"
[[ "$TEST_TOKEN" == "quoted'value-and-secret-123456" ]] || fail "secret round trip with shell quote"
avt_secrets_list > "${TEMP_DIR}/secret-list.out"
grep -q 'TEST_TOKEN' "${TEMP_DIR}/secret-list.out" || fail "secret name missing from list"
if grep -q 'quoted\|123456' "${TEMP_DIR}/secret-list.out"; then
  fail "secret value leaked in list output"
fi
pass "secret storage, quoting, permissions, and masking"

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
[[ ! -e "${TEMP_DIR}/unexpected-uv-command" ]] || fail "README content was executed during project generation"
grep -q 'uv run main.py' "${python_project}/README.md" || fail "py-cli README command is missing"
grep -q 'Python de Termux + uv' "${python_project}/AGENTS.md" || fail "py-cli should use the Python agent instructions"
[[ ! -e "${python_project}/pnpm-workspace.yaml" ]] || fail "py-cli should not generate pnpm configuration"
if command -v python >/dev/null 2>&1 && python -c 'import tomllib' >/dev/null 2>&1; then
  python -m py_compile "${python_project}/main.py"
  python -c 'import pathlib, sys, tomllib; p = tomllib.loads(pathlib.Path(sys.argv[1]).read_text()); assert p["project"]["name"] == "sample-python"; assert p["tool"]["uv"]["python-downloads"] == "never"' "${python_project}/pyproject.toml"
fi
pass "py-cli uses system Python, uv, and Python-specific agent instructions without Node/pnpm"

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
[[ "$(printf '%s\n' "$selection" | wc -l)" == "3" ]] || fail "explicit selection did not include all AI CLIs"
pass "non-interactive selection requires explicit --yes"

avt_select_items() { return 0; }
avt_glibc_ensure() { fail "glibc was prepared although nothing was selected"; }
if ! AVT_DISABLE_GUM=1 cmd_install ai >"${TEMP_DIR}/empty-install.out" 2>&1; then
  fail "an empty selection should finish without installing anything"
fi
pass "empty selections do not trigger glibc or package installation"

if AVT_DISABLE_GUM=1 avt_secrets_set TEST_TOKEN should-not-be-accepted >/dev/null 2>&1; then
  fail "secret value accepted as a command argument"
fi
pass "secret values cannot be supplied as positional arguments"

printf 'All Avant Termux smoke checks passed.\n'
