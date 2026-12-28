function Set-Theme {
	# switch the color theme of this machine; without a name, pick one with fzf
	# (or re-apply the stored one when there is no fzf or terminal)
	param([string]$Name)

	$config = $env:CONFIG_HOME
	$dotenv = "$config\dotenv.json"
	$store = $PSBoundParameters.ContainsKey("Name")

	$legacy = "$config\nvim\dotenv.json"
	if (-not (Test-Path -LiteralPath $dotenv) -and (Test-Path -LiteralPath $legacy)) {
		throw "dotenv.json has moved; run: Move-Item '$legacy' '$dotenv'"
	}

	$settings = [Text.Json.Nodes.JsonObject]::new()
	$stored = $null
	if (Test-Path -LiteralPath $dotenv) {
		try {
			$settings = [Text.Json.Nodes.JsonNode]::Parse([IO.File]::ReadAllText($dotenv))
			# members load lazily, so read one to reject duplicate keys before any write
			$stored = $settings["theme"]
		} catch {
			$settings = $null
		}
		if ($settings -isnot [Text.Json.Nodes.JsonObject]) {
			throw "$dotenv is not a valid JSON object"
		}
	}

	if (-not $store) {
		$Name = if ($null -ne $stored) { "$($stored.ToString())" } else { "kdark" }

		if ((Get-Command fzf -ErrorAction SilentlyContinue) -and -not [Console]::IsInputRedirected) {
			$themes = @(Get-ChildItem -File -Path "$config\nvim\colors\*.lua" | ForEach-Object BaseName)
			# list the stored theme first, so that <enter> re-applies it
			if ($themes -ccontains $Name) {
				$themes = @($Name) + @($themes -cne $Name)
			}
			$choice = $themes | fzf --border-label " Themes "
			if ($LASTEXITCODE -eq 130) {
				return
			}
			if ($LASTEXITCODE -ne 0) {
				throw "fzf failed"
			}
			$Name = $choice
			$store = $true
		}
	}

	# a theme exists when nvim has a colorscheme for it; other apps without it stay on kdark
	if ($Name -cnotmatch '^[a-z0-9]+(-[a-z0-9]+)*\z') {
		throw "invalid theme name: $Name"
	}
	if (-not (Test-Path -PathType Leaf -LiteralPath "$config\nvim\colors\$Name.lua")) {
		throw "unsupported theme: $Name"
	}

	$assets = [ordered]@{
		bat = "bat\themes\$Name.tmTheme"
		eza = "eza\$Name.yml"
	}
	$missing = @($assets.Keys | Where-Object { -not (Test-Path -PathType Leaf -LiteralPath "$config\$($assets[$_])") })
	# delta themes are sections of the included gitconfig files rather than files of their own
	$null = git.exe config -f "$config\git\gitconfig" --includes --get-regexp "^delta\.$Name\." 2>&1
	if ($LASTEXITCODE -ne 0) {
		$missing += "delta"
	}

	# set before dotenv.json is written: that write makes wezterm reload and read the variable
	[Environment]::SetEnvironmentVariable("DS_THEME", $Name, "User")
	$env:DS_THEME = $Name

	# written in place to keep the file attributes and any symlink intact
	if ($store) {
		$settings["theme"] = $Name
		$options = [Text.Json.JsonSerializerOptions]::new()
		$options.WriteIndented = $true
		$options.Encoder = [Text.Encodings.Web.JavaScriptEncoder]::UnsafeRelaxedJsonEscaping
		[IO.File]::WriteAllText($dotenv, $settings.ToJsonString($options) + [Environment]::NewLine)
	}

	$deltaLocal = "$config\git\theme.local.gitconfig"
	if ($missing -notcontains "delta") {
		git.exe config -f $deltaLocal delta.decorations.features $Name
		if ($LASTEXITCODE -ne 0) {
			throw "failed to write $deltaLocal"
		}
	} elseif (Test-Path -LiteralPath $deltaLocal) {
		Remove-Item -LiteralPath $deltaLocal -Force -ErrorAction Stop
	}

	$eza = if ($missing -contains "eza") { "kdark" } else { $Name }
	Copy-Item -LiteralPath "$config\eza\$eza.yml" -Destination "$config\eza\theme.yml" -Force -ErrorAction Stop

	# Windows Terminal has no include, so set its chrome theme and color scheme in place
	$normalize = { ($args[0] -replace '[^a-zA-Z0-9]').ToLowerInvariant() }
	$settingsFiles = Resolve-Path -ErrorAction SilentlyContinue -Path @(
		"$env:LOCALAPPDATA\Packages\Microsoft.WindowsTerminal*\LocalState\settings.json"
		"$env:LOCALAPPDATA\Microsoft\Windows Terminal\settings.json"
	)
	foreach ($file in $settingsFiles.ProviderPath) {
		$text = [IO.File]::ReadAllText($file)
		$json = $text | ConvertFrom-Json
		$updated = $text
		# each key has its own list of names; the pattern keeps comments and formatting intact
		foreach ($target in @(
				@{ Names = $json.themes.name; Pattern = '("theme"\s*:\s*)"[^"]*"' }
				@{ Names = $json.schemes.name; Pattern = '("defaults"\s*:\s*\{[\s\S]*?"colorScheme"\s*:\s*)"[^"]*"' }
			)) {
			$match = $target.Names | Where-Object { (& $normalize $_) -eq (& $normalize $Name) } | Select-Object -First 1
			if (-not $match) {
				$missing += "wt"
				$match = $target.Names | Where-Object { (& $normalize $_) -eq "kdark" } | Select-Object -First 1
			}
			if ($match) {
				$updated = ([regex]$target.Pattern).Replace($updated, "`${1}`"$match`"", 1)
			}
		}
		if ($updated -cne $text) {
			[IO.File]::WriteAllText($file, $updated)
		}
	}

	Write-Status ok set-theme "theme set to $Name"
	if ($missing.Count -gt 0) {
		Write-Status info set-theme "no $Name theme for: $(($missing | Sort-Object -Unique) -join ', ') (using kdark)"
	}
	Write-Status info set-theme "open a new terminal to pick up the theme"
}
