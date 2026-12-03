# Print a tagged status line; red messages go to stderr.
# Usage: _terminfo_log <color> <message...>
_terminfo_log() {
  local -r color=$1; shift
  local -i fd=1
  [[ $color == red ]] && fd=2
  print -u $fd -nP -- "%F{$color}[terminfo]%f "
  print -u $fd -r -- "$*"
}

# Compile modern terminfo entries (truecolor, OSC 104, tmux) into
# $XDG_DATA_HOME/terminfo. Sources definitions from Homebrew ncurses when
# available, otherwise downloads the upstream terminfo.src.
update_terminfo() {
  emulate -L zsh
  setopt err_return no_unset pipe_fail

  local -r outdir=${XDG_DATA_HOME:-$HOME/.local/share}/terminfo
  local -r ncdir=${HOMEBREW_PREFIX:-/opt/homebrew}/opt/ncurses
  local -r url=https://invisible-island.net/datafiles/current/terminfo.src.gz
  local -ra terms=(
    xterm xterm-new xterm+osc104 xterm+direct
    xterm-256color xterm+256color
    tmux tmux-256color
  )

  # --- Gate: validate the toolchain before downloading or compiling anything ---

  # Prefer the system tic so system apps (e.g. macOS's ncurses 5.7) can read the output
  local tic=/usr/bin/tic
  [[ -x $tic ]] || tic=${commands[tic]:-}
  if [[ -z $tic ]]; then
    _terminfo_log red "tic not found; install ncurses first."
    return 1
  fi

  if [[ ! $("$tic" -V 2>/dev/null) =~ '[0-9]+\.[0-9]+' ]]; then
    _terminfo_log red "Could not determine ncurses version from $tic."
    return 1
  fi
  local -r ver=$MATCH

  # ncurses < 6.1 cannot store pairs#0x10000 (16-bit limit)
  autoload -Uz is-at-least
  local -i patch_pairs=0
  is-at-least 6.1 $ver || patch_pairs=1

  local -r infocmp=$ncdir/bin/infocmp
  if [[ ! -x $infocmp ]]; then
    local cmd
    for cmd in curl gunzip; do
      if (( ! $+commands[$cmd] )); then
        _terminfo_log red "Homebrew ncurses not found and '$cmd' is unavailable."
        return 1
      fi
    done
  fi

  # --- Build ---

  local tmpdir
  tmpdir=$(mktemp -d)
  {
    local -r src=$tmpdir/terminfo.src

    if [[ -x $infocmp ]]; then
      _terminfo_log blue "Extracting definitions from Homebrew ncurses ($ncdir)..."
      # One name per call: given several names, infocmp compares instead of dumping
      local term
      for term in $terms; do
        $infocmp -x -A $ncdir/share/terminfo $term
      done > $src
    else
      _terminfo_log blue "Downloading $url..."
      curl -fsSL $url | gunzip -c > $src
    fi

    if (( patch_pairs )); then
      _terminfo_log yellow "ncurses $ver (< 6.1) via $tic; patching pairs#0x10000 -> pairs#32767."
      local content
      content=$(<$src)
      print -r -- ${content//'pairs#0x10000'/pairs#32767} > $src
    fi

    mkdir -p -- $outdir
    $tic -x -e ${(j:,:)terms} -o $outdir $src
    _terminfo_log green "Compiled ${(j:, :)terms} into $outdir (ncurses $ver)."
  } always {
    rm -rf -- $tmpdir
  }
}
