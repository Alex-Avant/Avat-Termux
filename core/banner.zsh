if [[ -o interactive && -t 1 ]]; then
  _avt_banner_cols="${COLUMNS:-80}"
  if [[ "$_avt_banner_cols" != <-> ]]; then
    _avt_banner_cols=80
  fi
  print -P ''
  if (( _avt_banner_cols < 54 )); then
    print -P '  %F{cyan}▸%f %BAVANT TERMUX%b  %F{245}Mobile dev workspace%f'
  else
    print -P '  %F{cyan} █████╗ ██╗   ██╗ █████╗ ███╗   ██╗████████╗%f'
    print -P '  %F{cyan}██╔══██╗██║   ██║██╔══██╗████╗  ██║╚══██╔══╝%f'
    print -P '  %F{cyan}███████║██║   ██║███████║██╔██╗ ██║   ██║%f'
    print -P '  %F{cyan}██╔══██║╚██╗ ██╔╝██╔══██║██║╚██╗██║   ██║%f'
    print -P '  %F{cyan}██║  ██║ ╚████╔╝ ██║  ██║██║ ╚████║   ██║%f'
    print -P '  %F{cyan}╚═╝  ╚═╝  ╚═══╝  ╚═╝  ╚═╝╚═╝  ╚═══╝   ╚═╝%f'
    print -P '  %BAVANT TERMUX%b  %F{245}Mobile dev workspace%f'
  fi
  print -P ''
  unset _avt_banner_cols
fi
