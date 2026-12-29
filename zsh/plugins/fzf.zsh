if 'zmodload' 'zsh/parameter' 2>'/dev/null' && (( ${+options} )); then
  __fzf_tmux_session_bindings_custom_options="options=(${(j: :)${(kv)options[@]}})"
else
  () {
    __fzf_tmux_session_bindings_custom_options="setopt"
    'local' '__fzf_opt'
    for __fzf_opt in "${(@)${(@f)$(set -o)}%% *}"; do
      if [[ -o "$__fzf_opt" ]]; then
        __fzf_tmux_session_bindings_custom_options+=" -o $__fzf_opt"
      else
        __fzf_tmux_session_bindings_custom_options+=" +o $__fzf_opt"
      fi
    done
  }
fi

'emulate' 'zsh' '-o' 'no_aliases'

{
  [[ -o interactive ]] || return 0

  # <...> - interact with github pull requests in the current repository
  fzf-gh-pr-widget() {
    fzf --ansi --height="100%" \
      --border-label ' Pull Requests ' --header-lines 4 \
      --preview 'GH_FORCE_TTY=$FZF_PREVIEW_COLUMNS gh pr view --comments {1}' \
      --preview-window up \
      --preview2 'GH_FORCE_TTY=$FZF_PREVIEW_COLUMNS gh pr checks {1}' \
      --preview2-window 40% --preview2-label ' Checks ' \
      --bind 'start:preview(echo Loading pull requests ...)+reload:GH_FORCE_TTY=95% gh pr list --limit=1000' \
      --bind 'load:transform:(( FZF_TOTAL_COUNT )) || echo become:echo No pull requests' \
      --bind 'alt-b:execute-silent:gh pr view --web {1}' \
      --bind 'enter:become:gh pr checkout {1}' \
      --footer 'Press Enter to checkout / ALT-B to open in browser' "$@"
  }

  # <CTRL-F> - recursively search the current directory for a provided pattern
  fzf-rg-widget() {
    local state rg="${CONFIG_HOME}/libexec/fzf/rg"
    state=$(mktemp -d) || return 1
    touch "$state"/{live,query.live,query.fuzzy}
    {
      fzf --ansi --height="100%" --multi \
        --disabled --query "${*:-}" \
        --border-label " Grep 󰐰 " \
        --bind "start:reload($rg $state search {q})" \
        --bind "change:reload:sleep 0.1; $rg $state search {q}" \
        --bind "ctrl-g:transform:$rg $state toggle live" \
        --bind "alt-h:transform:$rg $state toggle hidden" \
        --bind "alt-i:transform:$rg $state toggle ignored" \
        --bind "alt-r:transform:$rg $state toggle literal" \
        --bind 'ctrl-a:select-all' \
        --bind 'ctrl-q:become(nvim -q {+f} -c copen)' \
        --bind 'enter:become(nvim {1} +{2})' \
        --color "hl:-1:underline,hl+:-1:underline:reverse" \
        --prompt 'ripgrep ' \
        --delimiter : \
        --preview 'bat --style=numbers {1} --highlight-line {2}' \
        --preview-window 'up,60%,+{2}+3/3,~3' \
        --footer '╱ CTRL-G (ripgrep/fzf) ╱ ALT-H (hidden) ╱ ALT-I (ignored) ╱ ALT-R (literal) ╱'
    } always {
      rm -rf -- "$state"
    }
  }

  zle     -N            fzf-rg-widget
  bindkey -M emacs '^F' fzf-rg-widget
  bindkey -M vicmd '^F' fzf-rg-widget
  bindkey -M viins '^F' fzf-rg-widget

  # <CTRL-T> - open the selected files in $EDITOR, <CTRL-Y> inserts them into the command line instead
  fzf-file-open-widget() {
    local -a selection
    selection=("${(@Q)${(z)$(__fzf_select --expect=ctrl-y)}}")
    local -a files=(${selection[2,-1]})
    if [[ $selection[1] == ctrl-y ]]; then
      LBUFFER+="${(j: :)${(q)files}} "
    elif (( $#files )); then
      zle -I
      ${EDITOR:-vim} "${files[@]}" < /dev/tty
    fi
    zle reset-prompt
  }

  zle     -N            fzf-file-open-widget
  bindkey -M emacs '^T' fzf-file-open-widget
  bindkey -M vicmd '^T' fzf-file-open-widget
  bindkey -M viins '^T' fzf-file-open-widget

  # <CTRL-P> - start a tmux session at the selected directory
  fzf-session-widget() {
    zle -I
    "${CONFIG_HOME}/libexec/tmux/session" new <>$TTY >&0
    zle reset-prompt
  }

  zle     -N            fzf-session-widget
  bindkey -M emacs '^P' fzf-session-widget
  bindkey -M vicmd '^P' fzf-session-widget
  bindkey -M viins '^P' fzf-session-widget
  } always {
  eval $__fzf_tmux_session_bindings_custom_options
  'unset' '__fzf_tmux_session_bindings_custom_options'
}
