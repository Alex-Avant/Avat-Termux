if [[ -t 1 && "$-" == *i* ]]; then
  _avt_banner_cols="${COLUMNS:-}"
  case "$_avt_banner_cols" in
    ''|*[!0-9]*)
      if command -v tput >/dev/null 2>&1; then
        _avt_banner_cols="$(tput cols 2>/dev/null || printf '80')"
      else
        _avt_banner_cols=80
      fi
      ;;
  esac
  case "$_avt_banner_cols" in
    ''|*[!0-9]*) _avt_banner_cols=80 ;;
  esac

  _avt_banner_c=""
  _avt_banner_r=""
  _avt_banner_m=""
  _avt_banner_b=""
  if [[ -z "${NO_COLOR:-}" && "${AVT_PLAIN:-0}" != "1" && "${TERM:-dumb}" != "dumb" ]]; then
    _avt_banner_c=$'\033[38;5;45m'
    _avt_banner_r=$'\033[0m'
    _avt_banner_m=$'\033[38;5;245m'
    _avt_banner_b=$'\033[1m'
  fi

  printf '\n'
  if (( _avt_banner_cols < 54 )); then
    printf '  %s▸%s %sAVANT TERMUX%s  %sMobile dev workspace%s\n' \
      "$_avt_banner_c" "$_avt_banner_r" "$_avt_banner_b" "$_avt_banner_r" "$_avt_banner_m" "$_avt_banner_r"
  else
    printf '%s%s%s\n' "$_avt_banner_c" ' █████╗ ██╗   ██╗ █████╗ ███╗   ██╗████████╗' "$_avt_banner_r"
    printf '%s%s%s\n' "$_avt_banner_c" '██╔══██╗██║   ██║██╔══██╗████╗  ██║╚══██╔══╝' "$_avt_banner_r"
    printf '%s%s%s\n' "$_avt_banner_c" '███████║██║   ██║███████║██╔██╗ ██║   ██║   ' "$_avt_banner_r"
    printf '%s%s%s\n' "$_avt_banner_c" '██╔══██║╚██╗ ██╔╝██╔══██║██║╚██╗██║   ██║   ' "$_avt_banner_r"
    printf '%s%s%s\n' "$_avt_banner_c" '██║  ██║ ╚████╔╝ ██║  ██║██║ ╚████║   ██║   ' "$_avt_banner_r"
    printf '%s%s%s\n' "$_avt_banner_c" '╚═╝  ╚═╝  ╚═══╝  ╚═╝  ╚═╝╚═╝  ╚═══╝   ╚═╝   ' "$_avt_banner_r"
    printf '  %sAVANT TERMUX%s  %sMobile dev workspace%s\n' \
      "$_avt_banner_b" "$_avt_banner_r" "$_avt_banner_m" "$_avt_banner_r"
  fi
  printf '\n'
  unset _avt_banner_cols _avt_banner_c _avt_banner_r _avt_banner_m _avt_banner_b
fi
