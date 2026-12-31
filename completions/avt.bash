# Bash completion for Avant Termux (avt)

_avt_complete() {
  local cur prev
  COMPREPLY=()
  cur="${COMP_WORDS[COMP_CWORD]}"
  prev="${COMP_WORDS[COMP_CWORD-1]}"

  local commands="init install list status mode onboarding adopt reconcile upgrade uninstall search show blueprint repair workspace snapshot rollback history logs export apply run completions shell update secrets doctor self-check version help"

  if (( COMP_CWORD == 1 )); then
    COMPREPLY=( $(compgen -W "$commands" -- "$cur") )
    return 0
  fi

  case "${COMP_WORDS[1]}" in
    install|list|ls|adopt|reconcile|uninstall|remove)
      COMPREPLY=( $(compgen -W "dev ai python shell terminal --yes --dry-run --wide --json --apply" -- "$cur") )
      ;;
    upgrade)
      COMPREPLY=( $(compgen -W "--system --all --yes --dry-run" -- "$cur") )
      ;;
    search)
      COMPREPLY=( $(compgen -W "--json --group dev ai python shell terminal" -- "$cur") )
      ;;
    show)
      COMPREPLY=( $(compgen -W "--json" -- "$cur") )
      ;;
    blueprint|blueprints)
      if (( COMP_CWORD == 2 )); then
        COMPREPLY=( $(compgen -W "list show apply" -- "$cur") )
      elif [[ "${COMP_WORDS[2]}" == "show" || "${COMP_WORDS[2]}" == "apply" ]] && (( COMP_CWORD == 3 )); then
        COMPREPLY=( $(compgen -W "esencial ai-dev python-cli web-mobile" -- "$cur") )
      else
        COMPREPLY=( $(compgen -W "--json --dry-run --yes --project" -- "$cur") )
      fi
      ;;
    repair)
      COMPREPLY=( $(compgen -W "--dry-run --yes --json" -- "$cur") )
      ;;
    workspace)
      if (( COMP_CWORD == 2 )); then
        COMPREPLY=( $(compgen -W "init list show doctor sync export" -- "$cur") )
      else
        COMPREPLY=( $(compgen -W "--json --force --template --blueprint --fix --dry-run --yes --output --stdout" -- "$cur") )
      fi
      ;;
    snapshot)
      if (( COMP_CWORD == 2 )); then
        COMPREPLY=( $(compgen -W "list create show delete" -- "$cur") )
      else
        COMPREPLY=( $(compgen -W "--json --yes --name" -- "$cur") )
      fi
      ;;
    rollback)
      COMPREPLY=( $(compgen -W "--dry-run --packages --yes" -- "$cur") )
      ;;
    history|logs)
      COMPREPLY=( $(compgen -W "--json --limit --path" -- "$cur") )
      ;;
    export)
      COMPREPLY=( $(compgen -W "--stdout --output" -- "$cur") )
      ;;
    apply)
      COMPREPLY=( $(compgen -f -- "$cur") )
      ;;
    mode)
      COMPREPLY=( $(compgen -W "guided expert" -- "$cur") )
      ;;
    secrets)
      if (( COMP_CWORD == 2 )); then
        COMPREPLY=( $(compgen -W "set list check remove" -- "$cur") )
      fi
      ;;
    doctor)
      COMPREPLY=( $(compgen -W "--json --fix --dry-run --yes" -- "$cur") )
      ;;
    status|self-check)
      COMPREPLY=( $(compgen -W "--json" -- "$cur") )
      ;;
    completions)
      COMPREPLY=( $(compgen -W "bash zsh" -- "$cur") )
      ;;
    shell)
      if (( COMP_CWORD == 2 )); then
        COMPREPLY=( $(compgen -W "setup status restore banner legacy font" -- "$cur") )
      elif [[ "${COMP_WORDS[2]}" == "banner" ]] && (( COMP_CWORD == 3 )); then
        COMPREPLY=( $(compgen -W "install status" -- "$cur") )
      elif [[ "${COMP_WORDS[2]}" == "banner" && "${COMP_WORDS[3]}" == "install" ]] && (( COMP_CWORD == 4 )); then
        COMPREPLY=( $(compgen -W "auto bash zsh" -- "$cur") )
      elif [[ "${COMP_WORDS[2]}" == "legacy" ]] && (( COMP_CWORD == 3 )); then
        COMPREPLY=( $(compgen -W "disable" -- "$cur") )
      fi
      ;;
    help)
      COMPREPLY=( $(compgen -W "$commands" -- "$cur") )
      ;;
    *) : ;;
  esac
  : "$prev"
}

complete -F _avt_complete avt
