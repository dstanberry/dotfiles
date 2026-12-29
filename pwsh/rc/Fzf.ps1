$script:ShellCmd = 'cmd.exe /S /C {0}'
$script:DefaultFileSystemFdCmd = "fd.exe --hidden --color always . --full-path `"{0}`" --fixed-strings"
$script:PreviewCmd = "(bat --style=plain {} || cat {} || tree -C {}) | head -200"

function Get-FileSystemCmd {
	param($dir, [switch]$dirOnly = $false)

	if ($dirOnly -or [string]::IsNullOrWhiteSpace($env:FZF_DEFAULT_COMMAND)) {
		if ($script:UseFd) {
			if ($dirOnly) {
				"$($script:DefaultFileSystemFdCmd -f $dir) --type directory"
			} else {
				$script:DefaultFileSystemFdCmd -f $dir
			}
		} else {
			$cmd = $script:DefaultFileSystemCmd
			if ($dirOnly) {
				$cmd = $script:DefaultFileSystemCmdDirOnly
			}
			$script:ShellCmd -f ($cmd -f $dir)
		}
	} else {
		$script:ShellCmd -f ($env:FZF_DEFAULT_COMMAND -f $dir)
	}
}

function Invoke-CustomFuzzyEdit() {
	param($Directory = ".", [switch]$Wait)

	$files = @()
	$insert = $false
	try {
		if ( Test-Path $Directory) {
			if ( (Get-Item $Directory).PsIsContainer ) {
				$prevDir = $PWD.ProviderPath
				Set-Location $Directory
				$selection = @(Invoke-Expression (Get-FileSystemCmd .) | Invoke-Fzf -Multi -Preview "$script:PreviewCmd" -BorderLabel ' Files ' -Expect ctrl-y)
				$insert = $selection[0] -eq 'ctrl-y'
				$selection | Select-Object -Skip 1 | ForEach-Object { $files += "$_" }
			} else {
				$files += $Directory
				$Directory = Split-Path -Parent $Directory
			}
		}
	} catch {
	} finally {
		if ($prevDir) {
			Set-Location $prevDir
		}
	}

	if ($insert) {
		return $files
	}

	$Editor = $env:EDITOR
	if ($files.Count -gt 0) {
		try {
			if ($Directory) {
				$prevDir = $PWD.Path
				Set-Location $Directory
			}
			$cmd = Invoke-Editor -FileList $files
			($Editor, $Arguments) = $cmd.Split(' ')
			Start-Process $Editor -ArgumentList $Arguments -Wait:$Wait -NoNewWindow
		} catch {
		} finally {
			if ($prevDir) {
				Set-Location $prevDir
			}
		}
	}
}

function Invoke-ProjectSwitcher() {
	$previewer = "(glow -s dark {1}/README.md || bat --style=plain {1}/README.md || cat {1}/README.md || eza -lh --icons {1} || ls -lh {1}) 2> Nul"
	$git_dirs = Get-ChildItem -Path ( -join ($global:basedir, "Git")) -Directory
	$project_dirs = Get-ChildItem -Path $env:PROJECTS_DIR -Directory
	$worktree_dirs = @()
	foreach ($d in $git_dirs) {
		if ((Test-Path "$($d.FullName)/worktrees") -or (Test-Path "$($d.FullName)/.git/worktrees")) {
			$worktree_list = git -C "$($d.FullName)" worktree list 2> Nul | ForEach-Object { $_.Split()[0] }
			if ($worktree_list) {
				foreach ($w in $worktree_list) {
					$worktree_dirs += $w.Replace("/", "\")
				}
			}
		}
	}
	foreach ($d in $project_dirs) {
		if ((Test-Path "$($d.FullName)/worktrees") -or (Test-Path "$($d.FullName)/.git/worktrees")) {
			$worktree_list = git -C "$($d.FullName)" worktree list 2> Nul | ForEach-Object { $_.Split()[0] }
			if ($worktree_list) {
				foreach ($w in $worktree_list) {
					$worktree_dirs += $w.Replace("/", "\")
				}
			}
		}
	}
	$mru = @(
		$env:CONFIG_HOME.Replace("/", "\"),
		-join ($global:basedir.Replace("/", "\"), "Git"),
		$env:PROJECTS_DIR.Replace("/", "\")
	)
	$mru + $git_dirs + $project_dirs + $worktree_dirs |`
			Sort-Object -Unique |`
			Invoke-Fzf -Height "100%" -Preview "$previewer" |`
			Set-Location
	FixInvokePrompt
}

function Get-FzfPalette {
	$palette = @{}
	foreach ($m in [regex]::Matches("$env:FZF_DEFAULT_OPTS", '(?<!\S)--color=([a-z+-]+):(#[0-9a-fA-F]{6})(?::\S+)?(?!\S)')) {
		$palette[$m.Groups[1].Value] = $m.Groups[2].Value
	}
	$palette
}

function Invoke-FuzzyGrep() {
	$toggleBody = @'
[Console]::OutputEncoding = [Text.UTF8Encoding]::new()
$s = $env:FZF_RG_STATE
$rc = "$s\rgrc"
$live = $env:FZF_PROMPT -like 'ripgrep*'
$flags = @(@(Get-Content $rc) | Where-Object { $_ })
if ($m -eq 'live') {
	if ($live) {
		[IO.File]::WriteAllText("$s\qr", $env:FZF_QUERY)
		$out = "unbind(change)+change-prompt(fzf )+enable-search+transform-query(type `"$s\qf`")"
	} else {
		[IO.File]::WriteAllText("$s\qf", $env:FZF_QUERY)
		$out = "rebind(change)+change-prompt(ripgrep )+disable-search+transform-query(type `"$s\qr`")+$env:FZF_RG_RELOAD"
	}
	$live = -not $live
} else {
	$flag = @{ hidden = '--hidden'; ignored = '--no-ignore'; literal = '--fixed-strings' }[$m]
	$flags = @(if ($flags -contains $flag) { $flags | Where-Object { $_ -ne $flag } } else { $flags + $flag })
	[IO.File]::WriteAllLines($rc, [string[]]$flags)
	$out = $env:FZF_RG_RELOAD
}
$badges = [ordered]@{ '--hidden' = 'h'; '--no-ignore' = 'i'; '--fixed-strings' = 'R' }
$pill = $env:FZF_RG_PILL
$label = ' Grep' + $(if ($live) { ' 󰐰' })
foreach ($flag in $badges.Keys) {
	if ($flags -contains $flag) {
		$label += " $pill $($badges[$flag]) $($PSStyle.Reset)"
	}
}
"$out+change-border-label($label )"
'@
	$toggle = {
		param($mode)
		$script = "`$m = '$mode'`n" + $toggleBody
		$encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($script))
		"transform:pwsh.exe -NoProfile -NonInteractive -EncodedCommand $encoded"
	}
	$state = Join-Path ([IO.Path]::GetTempPath()) "fzf-rg-$PID"
	$palette = Get-FzfPalette
	$rgb = { "0x$($args[0].Substring(1, 2)),0x$($args[0].Substring(3, 2)),0x$($args[0].Substring(5, 2))" }
	$rgColors = @(
		if ($palette['fg']) { "--colors path:fg:$(& $rgb $palette['fg'])" }
		if ($palette['info']) { "--colors line:fg:$(& $rgb $palette['info']) --colors column:fg:$(& $rgb $palette['info'])" }
		if ($palette['hl']) { "--colors match:fg:$(& $rgb $palette['hl']) --colors match:style:bold" }
	) -join ' '
	$pill = $PSStyle.Reverse
	if ($palette['input-border'] -and $palette['bg']) {
		$pill = $PSStyle.Bold + $PSStyle.Foreground.FromRgb([Convert]::ToInt32($palette['bg'].Substring(1), 16)) + $PSStyle.Background.FromRgb([Convert]::ToInt32($palette['input-border'].Substring(1), 16))
	}
	$rg = "rg --column --line-number --no-heading --color=always --smart-case $rgColors -- {q}"
	try {
		$AppNames = @('fzf-*-windows_*.exe', 'fzf.exe')
		$AppNames | ForEach-Object {
			$result = Get-Command $_ -ErrorAction Ignore
			$result | ForEach-Object {
				$FzfLocation = Resolve-Path $_.Source
			}
		}
		$null = New-Item -ItemType Directory -Path $state -Force
		foreach ($f in 'rgrc', 'qr', 'qf') {
			[IO.File]::WriteAllText("$state\$f", '')
		}
		$env:FZF_RG_STATE = $state
		$env:FZF_RG_RELOAD = "reload($rg)"
		$env:FZF_RG_PILL = $pill
		$env:RIPGREP_CONFIG_PATH = "$state\rgrc"

		& $FzfLocation --ansi --height="100%" --multi --disabled --query "" `
			--border-label " Grep 󰐰 " `
			--bind "start:reload($rg)" `
			--bind "change:reload:$rg || cd ." `
			--bind "ctrl-g:$(& $toggle 'live')" `
			--bind "alt-h:$(& $toggle 'hidden')" `
			--bind "alt-i:$(& $toggle 'ignored')" `
			--bind "alt-r:$(& $toggle 'literal')" `
			--bind "ctrl-a:select-all" `
			--bind "ctrl-q:become(nvim -q {+f} -c copen)" `
			--bind "enter:become(nvim {1} +{2})" `
			--color "hl:-1:underline,hl+:-1:underline:reverse" `
			--prompt 'ripgrep ' `
			--delimiter : `
			--footer '╱ CTRL-G (ripgrep/fzf) ╱ ALT-H (hidden) ╱ ALT-I (ignored) ╱ ALT-R (literal) ╱' `
			--preview 'bat --style=numbers {1} --highlight-line {2}' `
			--preview-window 'up,60%,+{2}+3/3,~3'
	} catch {
		Write-Error "Error occurred: $_"
	} finally {
		Remove-Item Env:FZF_RG_STATE, Env:FZF_RG_RELOAD, Env:FZF_RG_PILL, Env:RIPGREP_CONFIG_PATH -ErrorAction Ignore
		Remove-Item $state -Recurse -Force -ErrorAction Ignore
	}
}

function Invoke-FuzzyPullRequest() {
	try {
		$AppNames = @('fzf-*-windows_*.exe', 'fzf.exe')
		$AppNames | ForEach-Object {
			$result = Get-Command $_ -ErrorAction Ignore
			$result | ForEach-Object {
				$FzfLocation = Resolve-Path $_.Source
			}
		}

		& $FzfLocation --ansi --height="100%" `
			--border-label ' Pull Requests ' --header-lines 4 `
			--preview 'set GH_FORCE_TTY=%FZF_PREVIEW_COLUMNS%&& gh pr view --comments {1}' `
			--preview-window up `
			--preview2 'set GH_FORCE_TTY=%FZF_PREVIEW_COLUMNS%&& gh pr checks {1}' `
			--preview2-window 40% --preview2-label ' Checks ' `
			--bind 'start:preview(echo Loading pull requests ...)+reload:set GH_FORCE_TTY=95%&& gh pr list --limit=1000' `
			--bind 'load:transform:if "%FZF_TOTAL_COUNT%"=="0" echo become:echo No pull requests' `
			--bind 'alt-b:execute-silent:gh pr view --web {1}' `
			--bind 'enter:become:gh pr checkout {1}' `
			--footer 'Press Enter to checkout / ALT-B to open in browser' @args
	} catch {
		Write-Error "Error occurred: $_"
	}
}
