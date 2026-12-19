#!/usr/bin/env bash
set -Eeuo pipefail

# Capa visual de Avant Termux. Mantiene la CLI usable con o sin gum, TTY y color.

if [[ -n "${AVT_UI_LOADED:-}" ]]; then
  return 0
fi
AVT_UI_LOADED=1

avt_ui_color_enabled() {
  if [[ "${AVT_PLAIN:-0}" == "1" || "${AVT_NO_COLOR:-0}" == "1" || -n "${NO_COLOR:-}" ]]; then
    return 1
  fi
  if [[ "${AVT_FORCE_COLOR:-0}" == "1" ]]; then
    return 0
  fi
  [[ "${TERM:-dumb}" != "dumb" && -t 1 ]]
}

avt_ui_rich() {
  if [[ "${AVT_PLAIN:-0}" == "1" || "${AVT_JSON:-0}" == "1" || "${AVT_DISABLE_GUM:-0}" == "1" || -n "${NO_COLOR:-}" ]]; then
    return 1
  fi
  command -v gum >/dev/null 2>&1 && avt_has_tty
}

avt_ui_width() {
  local width=""
  if command -v tput >/dev/null 2>&1 && avt_has_tty; then
    width="$(tput cols 2>/dev/null || true)"
  fi
  [[ "$width" =~ ^[0-9]+$ ]] || width="${COLUMNS:-80}"
  [[ "$width" =~ ^[0-9]+$ ]] || width=80
  (( width < 36 )) && width=36
  (( width > 120 )) && width=120
  printf '%d\n' "$width"
}

avt_ui_init_colors() {
  AVT_C_RESET=""
  AVT_C_CYAN=""
  AVT_C_MINT=""
  AVT_C_AMBER=""
  AVT_C_CORAL=""
  AVT_C_VIOLET=""
  AVT_C_MUTED=""
  AVT_C_BOLD=""
  if avt_ui_color_enabled; then
    AVT_C_RESET=$'\033[0m'
    AVT_C_CYAN=$'\033[38;5;45m'
    AVT_C_MINT=$'\033[38;5;42m'
    AVT_C_AMBER=$'\033[38;5;214m'
    AVT_C_CORAL=$'\033[38;5;203m'
    AVT_C_VIOLET=$'\033[38;5;141m'
    AVT_C_MUTED=$'\033[38;5;245m'
    AVT_C_BOLD=$'\033[1m'
  fi
}

avt_ui_color_code() {
  case "$1" in
    cyan)   printf '%s' "${AVT_C_CYAN:-}" ;;
    mint)   printf '%s' "${AVT_C_MINT:-}" ;;
    amber)  printf '%s' "${AVT_C_AMBER:-}" ;;
    coral)  printf '%s' "${AVT_C_CORAL:-}" ;;
    violet) printf '%s' "${AVT_C_VIOLET:-}" ;;
    muted)  printf '%s' "${AVT_C_MUTED:-}" ;;
    bold)   printf '%s' "${AVT_C_BOLD:-}" ;;
    *)      printf '' ;;
  esac
}

avt_ui_paint() {
  local color="$1"
  shift
  local code
  avt_ui_init_colors
  code="$(avt_ui_color_code "$color")"
  if [[ -n "$code" ]]; then
    printf '%s%s%s' "$code" "$*" "$AVT_C_RESET"
  else
    printf '%s' "$*"
  fi
}

avt_ui_msg() {
  local kind="$1"
  shift
  local symbol color style_color
  case "$kind" in
    info)  symbol="▸"; color="cyan";  style_color="39" ;;
    ok)    symbol="✔"; color="mint";  style_color="42" ;;
    warn)  symbol="▲"; color="amber"; style_color="214" ;;
    err)   symbol="✖"; color="coral"; style_color="196" ;;
    *)     symbol="▸"; color="cyan";  style_color="39" ;;
  esac

  if [[ "$kind" == "err" ]]; then
    if avt_ui_rich; then
      gum style --foreground "$style_color" "${symbol} $*" >&2
    elif avt_ui_color_enabled; then
      avt_ui_init_colors
      printf '%s%s %s%s\n' "$(avt_ui_color_code "$color")" "$symbol" "$*" "$AVT_C_RESET" >&2
    else
      printf '%s %s\n' "$symbol" "$*" >&2
    fi
  else
    if avt_ui_rich; then
      gum style --foreground "$style_color" "${symbol} $*"
    elif avt_ui_color_enabled; then
      avt_ui_init_colors
      printf '%s%s %s%s\n' "$(avt_ui_color_code "$color")" "$symbol" "$*" "$AVT_C_RESET"
    else
      printf '%s %s\n' "$symbol" "$*"
    fi
  fi
}

avt_ui_section() {
  local title="$1"
  local width size line="" char i
  width="$(avt_ui_width)"
  size=$(( width - ${#title} - 4 ))
  (( size < 4 )) && size=4
  if [[ "${AVT_PLAIN:-0}" == "1" || "${AVT_JSON:-0}" == "1" ]]; then
    char="-"
  else
    char="─"
  fi
  for (( i = 0; i < size; i++ )); do
    line+="$char"
  done
  if [[ "${AVT_PLAIN:-0}" == "1" || "${AVT_JSON:-0}" == "1" ]]; then
    printf -- '-- %s %s\n' "$title" "$line"
  else
    avt_ui_paint bold "$title"
    printf ' '
    avt_ui_paint muted "$line"
    printf '\n'
  fi
}

avt_ui_kv() {
  local key="$1"
  local value="$2"
  local width max_len prefix rest
  width="$(avt_ui_width)"
  max_len=$(( width - 19 ))
  (( max_len < 16 )) && max_len=16

  while :; do
    if (( ${#value} > max_len )); then
      rest="${value:max_len}"
      value="${value:0:max_len}"
    else
      rest=""
    fi
    prefix="$(printf '  %-14s : ' "$key")"
    if [[ "${AVT_PLAIN:-0}" == "1" || "${AVT_JSON:-0}" == "1" ]]; then
      printf '%s%s\n' "$prefix" "$value"
    else
      printf '%s%s\n' "$(avt_ui_paint muted "$prefix")" "$value"
    fi
    [[ -n "$rest" ]] || break
    key=""
    value="$rest"
  done
}

avt_ui_step() {
  local current="$1"
  local total="$2"
  local label="$3"
  if [[ "${AVT_PLAIN:-0}" == "1" || "${AVT_JSON:-0}" == "1" ]]; then
    printf '[%s/%s] %s\n' "$current" "$total" "$label"
  else
    printf '%s %s\n' "$(avt_ui_paint violet "[${current}/${total}]")" "$(avt_ui_paint bold "$label")"
  fi
}

avt_ui_badge() {
  local status="$1"
  case "$status" in
    Avant|gestionado|ok|OK)  avt_ui_paint mint "✔ ${status}" ;;
    'Avant*'|no-detected|warn) avt_ui_paint amber "⚠ ${status}" ;;
    Externo|externo)         avt_ui_paint violet "● ${status}" ;;
    Falta|falta|missing)     avt_ui_paint coral "○ ${status}" ;;
    *)                       printf '%s' "$status" ;;
  esac
}

avt_ui_hint() {
  local text="$*"
  local width max_len chunk rest
  width="$(avt_ui_width)"
  max_len=$(( width - 4 ))
  (( max_len < 16 )) && max_len=16
  while :; do
    if (( ${#text} > max_len )); then
      rest="${text:max_len}"
      chunk="${text:0:max_len}"
    else
      rest=""
      chunk="$text"
    fi
    if [[ "${AVT_PLAIN:-0}" == "1" || "${AVT_JSON:-0}" == "1" ]]; then
      printf '  ↳ %s\n' "$chunk"
    else
      printf '%s\n' "$(avt_ui_paint muted "  ↳ $chunk")"
    fi
    [[ -n "$rest" ]] || break
    text="$rest"
  done
}

avt_ui_error_box() {
  local title="$1"
  local detail="${2:-}"
  local hint="${3:-}"
  if [[ "${AVT_PLAIN:-0}" == "1" || "${AVT_JSON:-0}" == "1" ]]; then
    printf 'ERROR: %s\n' "$title" >&2
    [[ -z "$detail" ]] || printf '  %s\n' "$detail" >&2
    [[ -z "$hint" ]] || printf '  Sugerencia: %s\n' "$hint" >&2
  else
    avt_ui_msg err "$title"
    [[ -z "$detail" ]] || printf '  %s\n' "$detail" >&2
    if [[ -n "$hint" ]]; then
      avt_ui_paint muted "  Sugerencia: $hint" >&2
      printf '\n' >&2
    fi
  fi
}

avt_ui_footer() {
  local text="$1"
  if [[ "${AVT_PLAIN:-0}" == "1" || "${AVT_JSON:-0}" == "1" ]]; then
    printf '%s\n' "$text"
  else
    printf '%s\n' "$(avt_ui_paint muted "$text")"
  fi
}

avt_ui_help_entry() {
  local usage="$1"
  local desc="$2"
  local width max_len line word
  width="$(avt_ui_width)"
  if (( width >= 78 )); then
    if [[ "${AVT_PLAIN:-0}" == "1" || "${AVT_JSON:-0}" == "1" ]]; then
      printf '  %-34s %s\n' "$usage" "$desc"
    else
      printf '  %s %s\n' "$(avt_ui_paint cyan "$(printf '%-34s' "$usage")")" "$desc"
    fi
    return 0
  fi
  max_len=$(( width - 4 ))
  (( max_len < 16 )) && max_len=16
  line=""
  local -a words=()
  read -r -a words <<< "$usage — $desc"
  for word in "${words[@]}"; do
    if [[ -z "$line" ]]; then
      line="$word"
    elif (( ${#line} + 1 + ${#word} <= max_len )); then
      line+=" $word"
    else
      printf '  %s\n' "$line"
      line="$word"
    fi
  done
  [[ -n "$line" ]] && printf '  %s\n' "$line"
}

avt_ui_banner() {
  local compact="${1:-false}"
  local width version
  width="$(avt_ui_width)"
  version="${AVT_VERSION:-dev}"
  avt_ui_init_colors
  local line_color="$AVT_C_CYAN" reset="$AVT_C_RESET" muted="$AVT_C_MUTED" bold="$AVT_C_BOLD"
  if (( width < 54 )) || [[ "$compact" == "true" ]]; then
    if [[ -n "$line_color" ]]; then
      local inner
      inner="$(printf '%-36s' "AVANT TERMUX v${version}")"
      printf '%s╭────────────────────────────────────╮%s\n' "$line_color" "$reset"
      printf '%s│%s  %s%s%s  %s│%s\n' "$line_color" "$reset" "$bold" "${inner:0:36}" "$reset" "$line_color" "$reset"
      printf '%s│%s  %s%-36s%s  %s│%s\n' "$line_color" "$reset" "$muted" "Mobile dev workspace" "$reset" "$line_color" "$reset"
      printf '%s╰────────────────────────────────────╯%s\n' "$line_color" "$reset"
    else
      printf '╭────────────────────────────────────╮\n'
      printf '│  %-36s│\n' "AVANT TERMUX v${version}"
      printf '│  %-36s│\n' "Mobile dev workspace"
      printf '╰────────────────────────────────────╯\n'
    fi
    return 0
  fi

  local -a logo=(
    ' █████╗ ██╗   ██╗ █████╗ ███╗   ██╗████████╗'
    '██╔══██╗██║   ██║██╔══██╗████╗  ██║╚══██╔══╝'
    '███████║██║   ██║███████║██╔██╗ ██║   ██║   '
    '██╔══██║╚██╗ ██╔╝██╔══██║██║╚██╗██║   ██║   '
    '██║  ██║ ╚████╔╝ ██║  ██║██║ ╚████║   ██║   '
    '╚═╝  ╚═╝  ╚═══╝  ╚═╝  ╚═╝╚═╝  ╚═══╝   ╚═╝   '
  )
  local line
  printf '\n'
  for line in "${logo[@]}"; do
    if [[ -n "$line_color" ]]; then
      printf '%s%s%s\n' "$line_color" "$line" "$reset"
    else
      printf '%s\n' "$line"
    fi
  done
  if [[ -n "$line_color" ]]; then
    printf '  %sAVANT TERMUX%s  %sMobile dev workspace%s  %sv%s%s\n\n' "$bold" "$reset" "$muted" "$reset" "$muted" "$version" "$reset"
  else
    printf '  AVANT TERMUX  Mobile dev workspace  v%s\n\n' "$version"
  fi
}
