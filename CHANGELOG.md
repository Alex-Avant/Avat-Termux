# Changelog

All notable changes to Avant Termux are documented here.

This project uses Semantic Versioning. While the major version is `0`, minor
releases may include incompatible changes.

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
