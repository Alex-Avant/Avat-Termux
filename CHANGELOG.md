# Changelog

All notable changes to Avant Termux are documented here.

This project uses Semantic Versioning. While the major version is `0`, minor
releases may include incompatible changes.

## [1.0.0] - 2026-12-19

### Added
- **Interfaz guiada y modo experto:** `avt` sin argumentos abre un dashboard
  guiado con onboarding de primera vez; `avt mode guided|expert` cambia el modo
  del panel. Los subcomandos funcionan siempre en estilo experto.
- Capa visual `core/ui.sh` con paleta Avant, banner adaptativo, componentes de
  estado accesibles y salida plana/JSON para scripts (`--plain`, `--no-color`,
  `AVT_PLAIN`, `NO_COLOR`).
- **Avant Time Machine:** `avt snapshot` crea/listan/muestra/elimina snapshots
  ligeros; cada operación que modifica el entorno crea un snapshot automático.
  `avt rollback` restaura configuración y registro con vista previa y
  confirmación (`--dry-run`, `--packages`, `--yes`). `avt history` y `avt logs`
  registran la actividad reciente.
- **Perfiles reproducibles:** `avt export` genera `avant.profile.json` sin
  secretos y `avt apply` muestra un diff/simulación antes de adoptar, instalar y
  aplicar ajustes de UI, heap de Node, shell y fuente.
- **Runtime IA seguro:** `avt run <herramienta>` carga las claves de la bóveda
  solo en el proceso hijo; `avt secrets check` y `avt secrets remove`.
- Comandos de automatización: `avt list --json`, `avt status [--json]`,
  `avt doctor --json`, `avt upgrade --all`, y `--dry-run` en `install`,
  `upgrade`, `uninstall`, `adopt` y `reconcile`.
- Autocompletado para Bash y Zsh mediante `avt completions bash|zsh`.
- Plantillas `AGENTS.md` con reglas explícitas de memoria, almacenamiento,
  ausencia de root/servicios y manejo seguro de secretos.

### Changed
- El registro `installed.json` pasa a esquema v2 con fecha, grupo, versión y
  estado de adopción; los registros v1 se migran automáticamente.
- El instalador de binarios `termux_bin` es genérico y guiado por manifiesto
  (repositorio, asset, binario y SHA-256), manteniendo compatibilidad con
  OpenCode.
- Las instalaciones registran cada herramienta tras su éxito para no perder
  estado parcial si un paso posterior falla.
- `avt doctor`, `self-check` y `status` informan sobre snapshots, historial,
  bóveda de secretos y runtime glibc.
- `avt secrets check` verifica permisos 600 y formato sin modificar nada.

## [0.6.0] - 2026-12-14

### Added
- `avt adopt` records already installed tools without downloading them.
- `avt reconcile` previews stale managed-package entries and removes them only
  with explicit `--apply`, without uninstalling system packages.
- `avt list --wide` shows descriptions and detailed statuses.

### Changed
- `avt list` now uses a compact, screen-width-aware format without horizontal
  overflow on small Termux displays.

## [0.5.0] - 2026-12-13

### Added
- `avt list` for a read-only inventory of manifest tools, their source, and
  whether they were installed by Avant.
- A private registry of Avant-managed packages with restricted permissions.
- `avt upgrade --system` for full Termux rolling upgrades and selective updates
  for managed NPM and OpenCode tools.
- `avt uninstall` limited to Avant-managed entries, with protected base tools
  and explicit confirmation.

## [0.4.1] - 2026-12-13

### Added
- A single package selector for every installation group, including all AI
  agents in one list with their installation source shown as a label.

### Fixed
- Repository refresh now runs once and stops installation with actionable
  mirror guidance when `pkg update` fails.
- Package and NPM installation failures are reported explicitly instead of
  claiming that the installation finished successfully.

## [0.4.0] - 2026-12-13

### Added
- Read-only `avt self-check` command to report version consistency,
  installation mode, base tools, registries, shell components, secret-vault
  permissions, glibc mode, and OpenCode status without exposing secrets.

## [0.3.1] - 2026-12-13

### Fixed
- OpenCode installation on Termux no longer relies on its npm package's
  unsupported Android platform entry; it uses a checksum-verified Linux ARM64
  release through Termux glibc compatibility.
- CI smoke tests are compatible with ShellCheck 0.11 and no longer redefine
  helpers after using them.

## [0.3.0] - 2026-12-13

### Added
- Optional Zsh setup with Oh My Zsh, Powerlevel10k, a compact Avant banner, and
  backup/restore commands for shell configuration and Termux fonts.
- A separate shell prerequisite profile.

### Fixed
- Corrected Gum's multi-select instructions and report empty selections instead
  of claiming packages were installed.

## [0.2.0] - 2026-12-13

### Added
- Optional Python profile with Termux Python and uv.
- `py-cli` project template using the system Python interpreter.
- Optional terminal profile with eza, Starship, lazygit, and direnv.
- CI checks for shell syntax, ShellCheck, registries, smoke tests, and release
  tag/version consistency.
- Explicit framework update command for bootstrap-managed installations.

### Changed
- Installation bootstrap now targets a version tag instead of the default
  branch.
- Version output is read from the repository's `VERSION` file.
