param(
    [switch]$NoUI,
    [string]$Screenshot,
    [string]$Theme,
    [string]$Tab,
    [int]$Left,
    [int]$Right,
    [int]$Up,
    [int]$Down,
    [int]$MouseDpi,
    [int]$Width,
    [int]$Height
)

$ErrorActionPreference = "Stop"

# Copy CLI parameters before any script-scope state defaults can overwrite them
$script:CliNoUI        = [bool]$NoUI
$script:CliScreenshot  = $Screenshot
$script:CliTheme       = $Theme
$script:CliTab         = $Tab
$script:CliHasMouseDpi = $PSBoundParameters.ContainsKey("MouseDpi")
$script:CliMouseDpi    = $MouseDpi
$script:CliHasLeft     = $PSBoundParameters.ContainsKey("Left")
$script:CliLeft        = $Left
$script:CliHasRight    = $PSBoundParameters.ContainsKey("Right")
$script:CliRight       = $Right
$script:CliHasUp       = $PSBoundParameters.ContainsKey("Up")
$script:CliUp          = $Up
$script:CliHasDown     = $PSBoundParameters.ContainsKey("Down")
$script:CliDown        = $Down
$script:CliHasWidth    = $PSBoundParameters.ContainsKey("Width")
$script:CliWidth       = $Width
$script:CliHasHeight   = $PSBoundParameters.ContainsKey("Height")
$script:CliHeight      = $Height

# Resolve application directory (works both when run directly and when dot-sourced)
$script:AppDir = $PSScriptRoot
if (-not $script:AppDir) {
    $script:AppDir = Split-Path -Parent $MyInvocation.MyCommand.Path
}
if (-not $script:AppDir) {
    $script:AppDir = (Get-Location).Path
}

$script:DefaultRA = Join-Path $env:USERPROFILE "Downloads\RawAccel\RawAccel"
$script:RawAccelLoaded = $false
$script:RawAccelLoadError = $null

function Get-RawAccelMissingFiles {
    param([string]$folder)
    $required = @("wrapper.dll", "Newtonsoft.Json.dll", "writer.exe", "settings.json")
    if ([string]::IsNullOrWhiteSpace($folder) -or (-not (Test-Path -LiteralPath $folder -PathType Container))) {
        return $required
    }
    $missing = New-Object System.Collections.Generic.List[string]
    foreach ($f in $required) {
        if (-not (Test-Path -LiteralPath (Join-Path $folder $f) -PathType Leaf)) {
            $missing.Add($f)
        }
    }
    return $missing.ToArray()
}

function Test-RawAccelFolder {
    param([string]$folder)
    if ([string]::IsNullOrWhiteSpace($folder)) {
        return $false
    }
    if (-not (Test-Path -LiteralPath $folder -PathType Container)) {
        return $false
    }
    foreach ($f in @("wrapper.dll", "Newtonsoft.Json.dll", "writer.exe", "settings.json")) {
        if (-not (Test-Path -LiteralPath (Join-Path $folder $f) -PathType Leaf)) {
            return $false
        }
    }
    return $true
}

function Get-SavedRawAccelPath {
    $statePath = Join-Path $script:AppDir "state.json"
    if (-not (Test-Path -LiteralPath $statePath -PathType Leaf)) {
        return $null
    }
    try {
        $obj = [IO.File]::ReadAllText($statePath) | ConvertFrom-Json
        if ($null -ne $obj -and $null -ne $obj.PSObject.Properties["rawAccelPath"] -and (-not [string]::IsNullOrWhiteSpace([string]$obj.rawAccelPath))) {
            return [string]$obj.rawAccelPath
        }
    } catch {
        return $null
    }
    return $null
}

function Find-RawAccelFolder {
    param([string]$savedPath = $null)
    $defaultPath = $script:DefaultRA
    if ([string]::IsNullOrWhiteSpace($defaultPath)) {
        $defaultPath = Join-Path $env:USERPROFILE "Downloads\RawAccel\RawAccel"
    }
    if ([string]::IsNullOrWhiteSpace($savedPath)) {
        $savedPath = Get-SavedRawAccelPath
    }

    $candidates = New-Object System.Collections.Generic.List[string]
    if (-not [string]::IsNullOrWhiteSpace($savedPath)) {
        $candidates.Add($savedPath)
    }
    $candidates.Add($defaultPath)
    $candidates.Add((Join-Path $env:USERPROFILE "Downloads\RawAccel"))
    if (-not [string]::IsNullOrWhiteSpace($script:AppDir)) {
        $candidates.Add((Join-Path $script:AppDir "RawAccel"))
    }
    try {
        $procs = @(Get-Process -Name "rawaccel" -ErrorAction SilentlyContinue)
        foreach ($pr in $procs) {
            try {
                $exePath = $pr.MainModule.FileName
                if (-not [string]::IsNullOrWhiteSpace($exePath)) {
                    $procDir = Split-Path -Parent $exePath
                    if (-not [string]::IsNullOrWhiteSpace($procDir)) {
                        $candidates.Add($procDir)
                    }
                }
            } catch {}
        }
    } catch {}

    foreach ($cand in $candidates) {
        if (Test-RawAccelFolder -folder $cand) {
            return $cand
        }
    }
    return $defaultPath
}

function Test-StartupShortcut {
    param(
        [string]$raFolder,
        [string[]]$folders
    )
    if ([string]::IsNullOrWhiteSpace($raFolder)) {
        return $false
    }
    if (-not $PSBoundParameters.ContainsKey("folders")) {
        $folders = @(
            [Environment]::GetFolderPath("Startup"),
            [Environment]::GetFolderPath("CommonStartup")
        )
    }
    if ($null -eq $folders -or $folders.Count -eq 0) {
        return $false
    }
    $needle = $raFolder.TrimEnd('\', '/')
    if ([string]::IsNullOrWhiteSpace($needle)) {
        return $false
    }
    $wsh = $null
    try {
        $wsh = New-Object -ComObject WScript.Shell
        foreach ($dir in $folders) {
            if ([string]::IsNullOrWhiteSpace($dir)) { continue }
            if (-not (Test-Path -LiteralPath $dir -PathType Container)) { continue }
            $lnkFiles = @(Get-ChildItem -LiteralPath $dir -Filter "*.lnk" -File -ErrorAction SilentlyContinue)
            foreach ($f in $lnkFiles) {
                $sc = $null
                try {
                    $sc = $wsh.CreateShortcut($f.FullName)
                    foreach ($val in @($sc.TargetPath, $sc.Arguments, $sc.WorkingDirectory)) {
                        if (-not [string]::IsNullOrEmpty($val)) {
                            if ($val.IndexOf($needle, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
                                return $true
                            }
                        }
                    }
                } catch {
                    # Ignore unreadable shortcuts
                } finally {
                    if ($null -ne $sc) {
                        try { [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($sc) } catch {}
                    }
                }
            }
        }
    } catch {
        return $false
    } finally {
        if ($null -ne $wsh) {
            try { [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($wsh) } catch {}
        }
    }
    return $false
}

function New-StartupShortcut {
    param(
        [string]$raFolder,
        [string]$folder
    )
    if ([string]::IsNullOrWhiteSpace($raFolder)) {
        throw "Raw Accel folder path is empty."
    }
    if ([string]::IsNullOrWhiteSpace($folder)) {
        throw "Startup folder path is empty."
    }
    if (-not (Test-Path -LiteralPath $folder -PathType Container)) {
        throw "Startup folder not found: $folder"
    }
    $lnkPath = Join-Path $folder "Raw Accel settings.lnk"
    if (Test-Path -LiteralPath $lnkPath) {
        throw "Shortcut already exists at $lnkPath."
    }
    $writerPath = Join-Path $raFolder "writer.exe"
    $settingsPath = Join-Path $raFolder "settings.json"
    $wsh = $null
    $sc = $null
    try {
        $wsh = New-Object -ComObject WScript.Shell
        $sc = $wsh.CreateShortcut($lnkPath)
        $sc.TargetPath = $writerPath
        $sc.Arguments = '"' + $settingsPath + '"'
        $sc.WorkingDirectory = $raFolder
        $sc.WindowStyle = 7
        $sc.Save()
    } finally {
        if ($null -ne $sc) {
            try { [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($sc) } catch {}
        }
        if ($null -ne $wsh) {
            try { [void][System.Runtime.InteropServices.Marshal]::ReleaseComObject($wsh) } catch {}
        }
    }
    return $lnkPath
}

$script:RA = Find-RawAccelFolder

function Initialize-RawAccel {
    if ($script:RawAccelLoaded) {
        return $true
    }
    if (-not (Test-Path -LiteralPath $script:RA)) {
        $script:RawAccelLoadError = "Raw Accel folder not found at $($script:RA)."
        return $false
    }
    $newtonsoftPath = Join-Path $script:RA "Newtonsoft.Json.dll"
    $wrapperPath = Join-Path $script:RA "wrapper.dll"
    if (-not (Test-Path -LiteralPath $newtonsoftPath)) {
        $script:RawAccelLoadError = "Newtonsoft.Json.dll not found in Raw Accel folder."
        return $false
    }
    if (-not (Test-Path -LiteralPath $wrapperPath)) {
        $script:RawAccelLoadError = "wrapper.dll not found in Raw Accel folder."
        return $false
    }
    try {
        [void][Reflection.Assembly]::LoadFrom($newtonsoftPath)
        [void][Reflection.Assembly]::LoadFrom($wrapperPath)
        $script:RawAccelLoaded = $true
        $script:RawAccelLoadError = $null
        return $true
    } catch {
        if ($_.Exception.ToString() -match "80131515") {
            $script:RawAccelLoadError = "Windows blocked Raw Accel's files because they were downloaded. Right-click wrapper.dll and Newtonsoft.Json.dll in its folder, choose Properties, tick Unblock, then reopen this app."
        } else {
            $script:RawAccelLoadError = "Failed to load Raw Accel assemblies: $($_.Exception.Message)"
        }
        return $false
    }
}

function Get-ShiftValues {
    param(
        [double]$fwd,
        [double]$side,
        [double]$reach = 100.0
    )
    if ($reach -le 0.0) {
        throw "Reach must be greater than 0 mm."
    }
    $k = ($reach + $fwd) / $reach
    $outputDPI = 1000.0 * $k
    $yx = 1.0 / $k
    $tilt = [Math]::Atan($side / $reach) * (180.0 / [Math]::PI)
    if ($tilt -eq 0.0) { $tilt = 0.0 }
    $rotation = $tilt
    if ($rotation -lt 0.0) {
        $rotation = $rotation + 360.0
    }
    if ($rotation -eq 0.0) { $rotation = 0.0 }

    return [PSCustomObject]@{
        K         = $k
        OutputDPI = $outputDPI
        YX        = $yx
        Rotation  = $rotation
        Tilt      = $tilt
    }
}

function New-ShiftJson {
    param(
        [double]$fwd,
        [double]$side,
        [double]$reach = 100.0
    )
    if (-not (Initialize-RawAccel)) {
        throw $script:RawAccelLoadError
    }
    $settingsPath = Join-Path $script:RA "settings.json"
    if (-not (Test-Path -LiteralPath $settingsPath)) {
        throw "Raw Accel settings.json not found at $settingsPath."
    }
    $vals = Get-ShiftValues -fwd $fwd -side $side -reach $reach
    $rawText = [IO.File]::ReadAllText($settingsPath)
    $t = [DriverConfig]::Convert($rawText)
    if ($null -eq $t.Item1) {
        $errText = "Unknown error parsing settings.json."
        if ($t.Item2) { $errText = [string]$t.Item2 }
        throw "Could not read Raw Accel settings.json: $errText"
    }
    $cfg = $t.Item1
    $p = $cfg.profiles[0]
    $p.outputDPI = [double]$vals.OutputDPI
    $p.yxOutputDPIRatio = [double]$vals.YX
    $p.rotation = [double]$vals.Rotation
    $cfg.SetProfileAt(0, $p)

    $e = $cfg.Errors()
    if ($e -is [string]) {
        if (-not [string]::IsNullOrWhiteSpace($e)) {
            throw "Raw Accel rejected the settings: $e"
        }
    } elseif ($null -ne $e) {
        $errItems = @($e | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) })
        if ($errItems.Count -gt 0) {
            throw "Raw Accel rejected the settings: $($errItems -join '; ')"
        }
    }
    return $cfg.ToJSON()
}

function Get-ComboValues {
    param(
        [double]$fwd,
        [double]$side,
        [double]$reach = 100.0,
        [double]$mouseDpi = 1600.0,
        [double]$left = 1600.0,
        [double]$right = 1600.0,
        [double]$up = 1600.0,
        [double]$down = 1600.0
    )
    if ($reach -le 0.0) {
        throw "Reach must be greater than 0 mm."
    }
    if ([double]::IsNaN($mouseDpi) -or [double]::IsInfinity($mouseDpi) -or $mouseDpi -lt 200.0 -or $mouseDpi -gt 32000.0) {
        throw "Mouse DPI must be between 200 and 32000."
    }
    $minDir = 0.5 * $mouseDpi
    $maxDir = 2.0 * $mouseDpi
    $dirChecks = @(
        @{ Name = "Left";  Val = $left },
        @{ Name = "Right"; Val = $right },
        @{ Name = "Up";    Val = $up },
        @{ Name = "Down";  Val = $down }
    )
    foreach ($dc in $dirChecks) {
        $v = [double]$dc.Val
        if ([double]::IsNaN($v) -or [double]::IsInfinity($v) -or $v -lt $minDir -or $v -gt $maxDir) {
            throw "$($dc.Name) DPI must be within 0.5x to 2x of Mouse DPI ($([int][Math]::Ceiling($minDir)) to $([int][Math]::Floor($maxDir)))."
        }
    }

    $k = ($reach + $fwd) / $reach
    if ($k -le 0.0) {
        throw "Forward offset produces a non-positive scale."
    }
    $mL = $left / $mouseDpi
    $mR = $right / $mouseDpi
    $mU = $up / $mouseDpi
    $mD = $down / $mouseDpi

    $outputDPI = 1000.0 * $k * $mR
    $yx = $mD / ($k * $mR)
    $lr = $mL / $mR
    $ud = $mU / $mD

    $tilt = [Math]::Atan($side / $reach) * (180.0 / [Math]::PI)
    if ($tilt -eq 0.0) { $tilt = 0.0 }
    $rotation = $tilt
    if ($rotation -lt 0.0) {
        $rotation = $rotation + 360.0
    }
    if ($rotation -eq 0.0) { $rotation = 0.0 }

    return [PSCustomObject]@{
        K         = $k
        OutputDPI = $outputDPI
        YX        = $yx
        LR        = $lr
        UD        = $ud
        Rotation  = $rotation
        Tilt      = $tilt
    }
}

function Get-PullOffset {
    param(
        [double]$plus,
        [double]$minus
    )
    if ($plus -le 0.0 -or $minus -le 0.0) {
        return 0.0
    }
    return ([Math]::Log($plus / $minus, 2.0) / 2.0)
}

function Get-PullPair {
    param(
        [double]$startPlus,
        [double]$startMinus,
        [double]$offset,
        [int]$mouseDpi
    )
    $m = [double]$mouseDpi
    if ($m -le 0.0) { $m = 1600.0 }
    if ($startPlus -le 0.0 -or $startMinus -le 0.0) {
        $g = 1.0
    } else {
        $g = [Math]::Sqrt($startPlus * $startMinus) / $m
    }
    $limit = [Math]::Max(0.0, 1.0 - [Math]::Abs([Math]::Log($g, 2.0)))
    $clamped = $offset
    if ($clamped -lt -$limit) { $clamped = -$limit }
    if ($clamped -gt $limit)  { $clamped = $limit }

    $rawPlus  = $m * $g * [Math]::Pow(2.0, $clamped)
    $rawMinus = $m * $g * [Math]::Pow(2.0, -$clamped)

    $plusVal  = [int]([Math]::Round($rawPlus / 10.0, [MidpointRounding]::AwayFromZero) * 10)
    $minusVal = [int]([Math]::Round($rawMinus / 10.0, [MidpointRounding]::AwayFromZero) * 10)

    $minD = [int][Math]::Ceiling(0.5 * $mouseDpi)
    $maxD = [int][Math]::Floor(2.0 * $mouseDpi)
    if ($plusVal -lt $minD)  { $plusVal = $minD }
    if ($plusVal -gt $maxD)  { $plusVal = $maxD }
    if ($minusVal -lt $minD) { $minusVal = $minD }
    if ($minusVal -gt $maxD) { $minusVal = $maxD }

    return [PSCustomObject]@{
        Plus  = [int]$plusVal
        Minus = [int]$minusVal
    }
}

function New-ComboJson {
    param(
        [double]$fwd,
        [double]$side,
        [double]$reach = 100.0,
        [double]$mouseDpi = 1600.0,
        [double]$left = 1600.0,
        [double]$right = 1600.0,
        [double]$up = 1600.0,
        [double]$down = 1600.0
    )
    if (-not (Initialize-RawAccel)) {
        throw $script:RawAccelLoadError
    }
    $settingsPath = Join-Path $script:RA "settings.json"
    if (-not (Test-Path -LiteralPath $settingsPath)) {
        throw "Raw Accel settings.json not found at $settingsPath."
    }
    $vals = Get-ComboValues -fwd $fwd -side $side -reach $reach -mouseDpi $mouseDpi -left $left -right $right -up $up -down $down
    $rawText = [IO.File]::ReadAllText($settingsPath)
    $t = [DriverConfig]::Convert($rawText)
    if ($null -eq $t.Item1) {
        $errText = "Unknown error parsing settings.json."
        if ($t.Item2) { $errText = [string]$t.Item2 }
        throw "Could not read Raw Accel settings.json: $errText"
    }
    $cfg = $t.Item1
    $p = $cfg.profiles[0]
    $p.outputDPI = [double]$vals.OutputDPI
    $p.yxOutputDPIRatio = [double]$vals.YX
    $p.rotation = [double]$vals.Rotation
    $p.lrOutputDPIRatio = [double]$vals.LR
    $p.udOutputDPIRatio = [double]$vals.UD
    $cfg.SetProfileAt(0, $p)

    $e = $cfg.Errors()
    if ($e -is [string]) {
        if (-not [string]::IsNullOrWhiteSpace($e)) {
            throw "Raw Accel rejected the settings: $e"
        }
    } elseif ($null -ne $e) {
        $errItems = @($e | Where-Object { -not [string]::IsNullOrWhiteSpace([string]$_) })
        if ($errItems.Count -gt 0) {
            throw "Raw Accel rejected the settings: $($errItems -join '; ')"
        }
    }
    return $cfg.ToJSON()
}

function Get-FlickRatio {
    param(
        $samples,
        [double]$dx,
        [double]$dy,
        [double]$dist
    )
    if ($null -eq $samples -or $dist -le 0.0) {
        return $null
    }
    $arr = @($samples)
    $n = $arr.Count
    if ($n -lt 5) {
        return $null
    }

    $t = New-Object double[] $n
    $p = New-Object double[] $n
    for ($i = 0; $i -lt $n; $i++) {
        $s = $arr[$i]
        $t[$i] = [double]$s.T
        $p[$i] = ([double]$s.X * $dx) + ([double]$s.Y * $dy)
    }

    # Compute projected speed over a centered 20 ms window ([t-10, t+10])
    $v = New-Object double[] $n
    for ($i = 0; $i -lt $n; $i++) {
        $ti = $t[$i]
        $j = $i
        while ($j -gt 0 -and ($ti - $t[$j]) -lt 10.0) {
            $j--
        }
        $k = $i
        while ($k -lt ($n - 1) -and ($t[$k] - $ti) -lt 10.0) {
            $k++
        }
        $dt = $t[$k] - $t[$j]
        if ($dt -gt 0.0) {
            $v[$i] = ($p[$k] - $p[$j]) / $dt
        } else {
            $v[$i] = 0.0
        }
    }

    # Find the FIRST local forward burst that covers at least 40% of dist
    $minCover = 0.4 * $dist
    $i = 0
    while ($i -lt $n) {
        if ($v[$i] -le 0.0) {
            $i++
            continue
        }
        $burstStartIdx = $i
        $peakV = $v[$i]
        $j = $i + 1
        while ($j -lt $n -and $v[$j] -gt 0.0 -and $v[$j] -ge (0.15 * $peakV)) {
            if ($v[$j] -gt $peakV) {
                $peakV = $v[$j]
            }
            $j++
        }
        if ($j -lt $n) {
            $endIdx = $j
        } else {
            $endIdx = $n - 1
        }

        $covered = $p[$endIdx] - $p[$burstStartIdx]
        if ($covered -ge $minCover) {
            $ratio = $p[$endIdx] / $dist
            if ($ratio -lt 0.4 -or $ratio -gt 1.7) {
                return $null
            }
            return $ratio
        }
        $i = $j + 1
    }

    return $null
}

function Get-MedianValue {
    param([double[]]$values)
    $sorted = [double[]]@($values | Sort-Object)
    $n = $sorted.Length
    if ($n -eq 0) { return 0.0 }
    if (($n % 2) -eq 1) {
        return $sorted[[int][Math]::Floor($n / 2)]
    }
    $mid = [int]($n / 2)
    return ($sorted[$mid - 1] + $sorted[$mid]) / 2.0
}

function Get-FlickSuggestion {
    param(
        [System.Collections.IDictionary]$ratios,
        [System.Collections.IDictionary]$liveDpi
    )
    if ($null -eq $ratios -or $null -eq $liveDpi) {
        return $null
    }
    $dirs = @("Left", "Right", "Up", "Down")
    $medMap = @{}
    $seMap = @{}
    $rawMap = @{}

    foreach ($d in $dirs) {
        if (-not $ratios.Contains($d) -or -not $liveDpi.Contains($d)) {
            return $null
        }
        $vals = @($ratios[$d] | Where-Object { $null -ne $_ } | ForEach-Object { [double]$_ })
        if ($vals.Count -lt 6) {
            return $null
        }
        $med = Get-MedianValue -values $vals
        if ($med -le 0.0) {
            return $null
        }
        $devs = New-Object double[] $vals.Count
        for ($i = 0; $i -lt $vals.Count; $i++) {
            $devs[$i] = [Math]::Abs($vals[$i] - $med)
        }
        $mad = Get-MedianValue -values $devs
        $se = 1.2533 * 1.4826 * $mad / [Math]::Sqrt($vals.Count)

        $medMap[$d] = $med
        $seMap[$d] = $se
        $rawMap[$d] = 1.0 / $med
    }

    $prod = $rawMap["Left"] * $rawMap["Right"] * $rawMap["Up"] * $rawMap["Down"]
    if ($prod -le 0.0) {
        return $null
    }
    $g = [Math]::Pow($prod, 0.25)

    $result = [ordered]@{}
    foreach ($d in $dirs) {
        $med = $medMap[$d]
        $se = $seMap[$d]
        $rel = $rawMap[$d] / $g
        $threshold = 2.0 * $se / $med
        $liveVal = [double]$liveDpi[$d]

        if ([Math]::Abs($rel - 1.0) -lt $threshold -or [Math]::Abs($rel - 1.0) -lt 1e-12) {
            $c = 1.0
            $clear = $false
            $suggested = [int][Math]::Round($liveVal)
        } else {
            $c = 1.0 + 0.7 * ($rel - 1.0)
            if ($c -lt 0.85) { $c = 0.85 }
            if ($c -gt 1.15) { $c = 1.15 }
            $clear = $true
            $suggested = [int]([Math]::Round(($liveVal * $c) / 10.0, [MidpointRounding]::AwayFromZero) * 10)
        }

        $result[$d] = [PSCustomObject]@{
            Median     = $med
            Correction = $c
            Suggested  = $suggested
            Clear      = $clear
        }
    }

    return $result
}

function Test-ValuesMatch {
    param(
        $actual,
        $expected,
        [double]$tol = 0.01
    )
    if ($null -eq $actual -or $null -eq $expected) { return $false }
    if ([Math]::Abs([double]$actual.OutputDPI - [double]$expected.OutputDPI) -gt $tol) { return $false }
    if ([Math]::Abs([double]$actual.YX - [double]$expected.YX) -gt $tol) { return $false }

    $aLR = 1.0
    if ($null -ne $actual.PSObject.Properties["LR"] -and $null -ne $actual.LR) { $aLR = [double]$actual.LR }
    $eLR = 1.0
    if ($null -ne $expected.PSObject.Properties["LR"] -and $null -ne $expected.LR) { $eLR = [double]$expected.LR }
    if ([Math]::Abs($aLR - $eLR) -gt $tol) { return $false }

    $aUD = 1.0
    if ($null -ne $actual.PSObject.Properties["UD"] -and $null -ne $actual.UD) { $aUD = [double]$actual.UD }
    $eUD = 1.0
    if ($null -ne $expected.PSObject.Properties["UD"] -and $null -ne $expected.UD) { $eUD = [double]$expected.UD }
    if ([Math]::Abs($aUD - $eUD) -gt $tol) { return $false }

    $aRot = ([double]$actual.Rotation) % 360.0
    if ($aRot -lt 0.0) { $aRot += 360.0 }
    $eRot = ([double]$expected.Rotation) % 360.0
    if ($eRot -lt 0.0) { $eRot += 360.0 }
    $diffRot = [Math]::Abs($aRot - $eRot)
    if ($diffRot -gt 180.0) { $diffRot = 360.0 - $diffRot }
    if ($diffRot -gt $tol) { return $false }
    return $true
}

function Test-IsZeroShift {
    param($profile)
    $zero = [PSCustomObject]@{ OutputDPI = 1000.0; YX = 1.0; LR = 1.0; UD = 1.0; Rotation = 0.0 }
    return (Test-ValuesMatch -actual $profile -expected $zero -tol 0.01)
}

function Test-IsPureShift {
    param($profile)
    if ($null -eq $profile) { return $false }
    $lr = 1.0
    if ($null -ne $profile.PSObject.Properties["LR"] -and $null -ne $profile.LR) { $lr = [double]$profile.LR }
    $ud = 1.0
    if ($null -ne $profile.PSObject.Properties["UD"] -and $null -ne $profile.UD) { $ud = [double]$profile.UD }
    if ([Math]::Abs($lr - 1.0) -gt 0.01) { return $false }
    if ([Math]::Abs($ud - 1.0) -gt 0.01) { return $false }
    $outDpi = [double]$profile.OutputDPI
    if ($outDpi -le 0.0) { return $false }
    $prod = [double]$profile.YX * $outDpi
    if ([Math]::Abs($prod - 1000.0) -gt 1.0) { return $false }
    return $true
}

function Format-PositionWords {
    param(
        [int]$fwd,
        [int]$side
    )
    if ($fwd -gt 0) {
        $fwdStr = "$fwd mm forward"
    } elseif ($fwd -lt 0) {
        $fwdStr = "$([Math]::Abs($fwd)) mm back"
    } else {
        $fwdStr = "0 mm forward"
    }

    if ($side -gt 0) {
        $sideStr = "$side mm right"
    } elseif ($side -lt 0) {
        $sideStr = "$([Math]::Abs($side)) mm left"
    } else {
        $sideStr = "0 mm side"
    }

    return "$fwdStr, $sideStr"
}

function Format-InputsDescription {
    param($inputs)
    $sensorWords = Format-PositionWords -fwd ([int]$inputs.fwd) -side ([int]$inputs.side)
    $m = [int]$inputs.mouseDpi
    $l = [int]$inputs.left
    $r = [int]$inputs.right
    $u = [int]$inputs.up
    $d = [int]$inputs.down
    if ($l -eq $m -and $r -eq $m -and $u -eq $m -and $d -eq $m) {
        $dirWords = "directions even"
    } else {
        $dirWords = "DPI left $l, right $r, up $u, down $d"
    }
    return "sensor $sensorWords; $dirWords"
}

function Format-ProfileDescription {
    param(
        $profile,
        [double]$reach = 100.0,
        $savedInputs = $null
    )
    if ($null -eq $profile) {
        return "unknown"
    }
    if (Test-IsZeroShift -profile $profile) {
        return "all off"
    }
    if ($null -ne $savedInputs) {
        try {
            $expected = Get-ComboValues -fwd ([double]$savedInputs.fwd) -side ([double]$savedInputs.side) -reach ([double]$savedInputs.reach) -mouseDpi ([double]$savedInputs.mouseDpi) -left ([double]$savedInputs.left) -right ([double]$savedInputs.right) -up ([double]$savedInputs.up) -down ([double]$savedInputs.down)
            if (Test-ValuesMatch -actual $profile -expected $expected -tol 0.01) {
                return (Format-InputsDescription -inputs $savedInputs)
            }
        } catch {
            # Fall through to pure shift check
        }
    }
    if (Test-IsPureShift -profile $profile) {
        $k = [double]$profile.OutputDPI / 1000.0
        $fwdMm = [int][Math]::Round($reach * ($k - 1.0))
        $rot = ([double]$profile.Rotation) % 360.0
        if ($rot -lt 0.0) { $rot += 360.0 }
        $signedDeg = $rot
        if ($signedDeg -gt 180.0) { $signedDeg = $signedDeg - 360.0 }
        $sideMm = [int][Math]::Round($reach * [Math]::Tan($signedDeg * [Math]::PI / 180.0))
        return "sensor $(Format-PositionWords -fwd $fwdMm -side $sideMm); directions even"
    }
    return "custom Raw Accel settings"
}

function Get-ActiveProfile {
    if (-not (Initialize-RawAccel)) {
        return [PSCustomObject]@{ Ok = $false; Error = $script:RawAccelLoadError; Profile = $null }
    }
    try {
        $active = [DriverConfig]::GetActive()
        if ($null -eq $active -or $null -eq $active.profiles -or $active.profiles.Count -lt 1) {
            return [PSCustomObject]@{ Ok = $false; Error = "Raw Accel driver returned no active profile."; Profile = $null }
        }
        $p = $active.profiles[0]
        return [PSCustomObject]@{
            Ok      = $true
            Error   = $null
            Profile = [PSCustomObject]@{
                OutputDPI = [double]$p.outputDPI
                YX        = [double]$p.yxOutputDPIRatio
                LR        = [double]$p.lrOutputDPIRatio
                UD        = [double]$p.udOutputDPIRatio
                Rotation  = [double]$p.rotation
            }
        }
    } catch {
        return [PSCustomObject]@{
            Ok      = $false
            Error   = "Cannot read Raw Accel driver: $($_.Exception.Message)"
            Profile = $null
        }
    }
}

function Get-KeptProfile {
    if (-not (Initialize-RawAccel)) {
        return $null
    }
    $settingsPath = Join-Path $script:RA "settings.json"
    if (-not (Test-Path -LiteralPath $settingsPath)) {
        return $null
    }
    try {
        $t = [DriverConfig]::Convert([IO.File]::ReadAllText($settingsPath))
        if ($null -eq $t.Item1 -or $null -eq $t.Item1.profiles -or $t.Item1.profiles.Count -lt 1) {
            return $null
        }
        $p = $t.Item1.profiles[0]
        return [PSCustomObject]@{
            OutputDPI = [double]$p.outputDPI
            YX        = [double]$p.yxOutputDPIRatio
            LR        = [double]$p.lrOutputDPIRatio
            UD        = [double]$p.udOutputDPIRatio
            Rotation  = [double]$p.rotation
        }
    } catch {
        return $null
    }
}

# Load assemblies (WPF + Raw Accel)
try {
    Add-Type -AssemblyName PresentationFramework -ErrorAction Stop
    Add-Type -AssemblyName PresentationCore -ErrorAction Stop
    Add-Type -AssemblyName WindowsBase -ErrorAction Stop
} catch {
    if (-not $NoUI) {
        throw
    }
}
if (Test-RawAccelFolder -folder $script:RA) {
    [void](Initialize-RawAccel)
}

if ($NoUI) {
    return
}

# --- Helper functions for UI mode ---

$script:InvCulture = [System.Globalization.CultureInfo]::InvariantCulture

function Clamp-Int {
    param(
        [double]$val,
        [int]$min,
        [int]$max
    )
    $r = [int][Math]::Round($val)
    if ($r -lt $min) { return $min }
    if ($r -gt $max) { return $max }
    return $r
}

function Try-ParseIntInvariant {
    param(
        [string]$text,
        [ref]$outVal
    )
    if ([string]::IsNullOrWhiteSpace($text)) {
        return $false
    }
    $trimmed = $text.Trim()
    $parsed = 0
    $ok = [int]::TryParse($trimmed, [System.Globalization.NumberStyles]::Integer, $script:InvCulture, [ref]$parsed)
    if ($ok) {
        $outVal.Value = $parsed
        return $true
    }
    return $false
}

function Format-Invariant {
    param(
        [string]$fmt,
        [object[]]$argList
    )
    return [string]::Format($script:InvCulture, $fmt, $argList)
}

function Write-Utf8NoBom {
    param(
        [string]$path,
        [string]$text
    )
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [IO.File]::WriteAllText($path, $text, $utf8NoBom)
}

function Get-EffectiveTheme {
    param([string]$override)
    if ($override) {
        $norm = $override.Trim().ToLowerInvariant()
        if ($norm -eq "dark") { return "dark" }
        if ($norm -eq "light") { return "light" }
    }
    try {
        $regPath = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize"
        $val = Get-ItemProperty -Path $regPath -Name "AppsUseLightTheme" -ErrorAction Stop
        if ($null -ne $val -and $val.AppsUseLightTheme -eq 0) {
            return "dark"
        }
    } catch {
        # Default to light if key cannot be read
    }
    return "light"
}

function ConvertFrom-SavedInputs {
    param($obj)
    if ($null -eq $obj) { return $null }
    try {
        $m = 1600
        if ($null -ne $obj.mouseDpi) { $m = Clamp-Int ([double]$obj.mouseDpi) 200 32000 }
        $minD = [int][Math]::Ceiling(0.5 * $m)
        $maxD = [int][Math]::Floor(2.0 * $m)

        $f = 0; if ($null -ne $obj.fwd) { $f = Clamp-Int ([double]$obj.fwd) -30 30 }
        $s = 0; if ($null -ne $obj.side) { $s = Clamp-Int ([double]$obj.side) -20 20 }
        $r = 100; if ($null -ne $obj.reach) { $r = Clamp-Int ([double]$obj.reach) 50 200 }
        $l = $m; if ($null -ne $obj.left) { $l = Clamp-Int ([double]$obj.left) $minD $maxD }
        $ri = $m; if ($null -ne $obj.right) { $ri = Clamp-Int ([double]$obj.right) $minD $maxD }
        $u = $m; if ($null -ne $obj.up) { $u = Clamp-Int ([double]$obj.up) $minD $maxD }
        $d = $m; if ($null -ne $obj.down) { $d = Clamp-Int ([double]$obj.down) $minD $maxD }

        return [PSCustomObject]@{
            fwd      = $f
            side     = $s
            reach    = $r
            mouseDpi = $m
            left     = $l
            right    = $ri
            up       = $u
            down     = $d
        }
    } catch {
        return $null
    }
}

function Sync-DirRatiosFromDpi {
    $m = [double]$script:MouseDpi
    if ($m -le 0.0) { $m = 1600.0 }
    $script:DirRatios = @{
        Left  = [double]$script:LeftDpi  / $m
        Right = [double]$script:RightDpi / $m
        Up    = [double]$script:UpDpi    / $m
        Down  = [double]$script:DownDpi  / $m
    }
}

function Load-AppState {
    $script:Fwd = 0
    $script:Side = 0
    $script:Reach = 100
    $script:MouseDpi = 1600
    $script:LeftDpi = 1600
    $script:RightDpi = 1600
    $script:UpDpi = 1600
    $script:DownDpi = 1600
    $script:LiveReach = 100
    $script:KeptReach = 100
    $script:LiveInputs = $null
    $script:KeptInputs = $null
    $script:RawAccelPath = $null

    $statePath = Join-Path $script:AppDir "state.json"
    if (-not (Test-Path -LiteralPath $statePath)) {
        return
    }
    try {
        $raw = [IO.File]::ReadAllText($statePath)
        $obj = $raw | ConvertFrom-Json
        if ($null -ne $obj) {
            if ($null -ne $obj.fwd)   { $script:Fwd   = Clamp-Int ([double]$obj.fwd) -30 30 }
            if ($null -ne $obj.side)  { $script:Side  = Clamp-Int ([double]$obj.side) -20 20 }
            if ($null -ne $obj.reach) { $script:Reach = Clamp-Int ([double]$obj.reach) 50 200 }
            if ($null -ne $obj.mouseDpi) {
                $script:MouseDpi = Clamp-Int ([double]$obj.mouseDpi) 200 32000
            } else {
                $script:MouseDpi = 1600
            }
            $minD = [int][Math]::Ceiling(0.5 * $script:MouseDpi)
            $maxD = [int][Math]::Floor(2.0 * $script:MouseDpi)
            if ($null -ne $obj.left)  { $script:LeftDpi  = Clamp-Int ([double]$obj.left)  $minD $maxD } else { $script:LeftDpi  = $script:MouseDpi }
            if ($null -ne $obj.right) { $script:RightDpi = Clamp-Int ([double]$obj.right) $minD $maxD } else { $script:RightDpi = $script:MouseDpi }
            if ($null -ne $obj.up)    { $script:UpDpi    = Clamp-Int ([double]$obj.up)    $minD $maxD } else { $script:UpDpi    = $script:MouseDpi }
            if ($null -ne $obj.down)  { $script:DownDpi  = Clamp-Int ([double]$obj.down)  $minD $maxD } else { $script:DownDpi  = $script:MouseDpi }

            if ($null -ne $obj.liveReach) { $script:LiveReach = Clamp-Int ([double]$obj.liveReach) 50 200 }
            if ($null -ne $obj.keptReach) { $script:KeptReach = Clamp-Int ([double]$obj.keptReach) 50 200 }
            if ($null -ne $obj.live) { $script:LiveInputs = ConvertFrom-SavedInputs -obj $obj.live }
            if ($null -ne $obj.kept) { $script:KeptInputs = ConvertFrom-SavedInputs -obj $obj.kept }
            if ($null -ne $obj.PSObject.Properties["rawAccelPath"] -and (-not [string]::IsNullOrWhiteSpace([string]$obj.rawAccelPath))) {
                $script:RawAccelPath = [string]$obj.rawAccelPath
            }
        }
    } catch {
        $script:Fwd = 0
        $script:Side = 0
        $script:Reach = 100
        $script:MouseDpi = 1600
        $script:LeftDpi = 1600
        $script:RightDpi = 1600
        $script:UpDpi = 1600
        $script:DownDpi = 1600
        $script:LiveInputs = $null
        $script:KeptInputs = $null
        $script:RawAccelPath = $null
    }
    Sync-DirRatiosFromDpi
}

function Save-AppState {
    if ($script:SkipSaveState) {
        return
    }
    $statePath = Join-Path $script:AppDir "state.json"
    try {
        $data = [ordered]@{
            fwd       = [int]$script:Fwd
            side      = [int]$script:Side
            reach     = [int]$script:Reach
            mouseDpi  = [int]$script:MouseDpi
            left      = [int]$script:LeftDpi
            right     = [int]$script:RightDpi
            up        = [int]$script:UpDpi
            down      = [int]$script:DownDpi
            liveReach = [int]$script:LiveReach
            keptReach = [int]$script:KeptReach
            live      = $script:LiveInputs
            kept      = $script:KeptInputs
        }
        if (-not [string]::IsNullOrWhiteSpace($script:RawAccelPath)) {
            $data["rawAccelPath"] = $script:RawAccelPath
        }
        $payload = $data | ConvertTo-Json -Depth 4
        Write-Utf8NoBom -path $statePath -text $payload
    } catch {
        # Non-fatal if state.json cannot be saved
    }
}

# --- App state ---
$script:Fwd = 0
$script:Side = 0
$script:Reach = 100
$script:MouseDpi = 1600
$script:LeftDpi = 1600
$script:RightDpi = 1600
$script:UpDpi = 1600
$script:DownDpi = 1600
$script:DirRatios = @{ Left = 1.0; Right = 1.0; Up = 1.0; Down = 1.0 }
$script:LiveReach = 100
$script:KeptReach = 100
$script:LiveInputs = $null
$script:KeptInputs = $null
$script:RawAccelPath = $null
$script:ActiveTab = "sensor"
$script:FlickScreenshotMode = ""
$script:HasValidationError = $false
$script:SkipSaveState = [bool]$script:CliScreenshot
$script:ScreenshotPath = $script:CliScreenshot
$script:UpdatingControls = $false
$script:IsDragging = $false
$script:DialHover = ""
$script:DialDrag = ""
$script:DialDragStart = $null
$script:DialGrabOffsetX = 0.0
$script:DialGrabOffsetY = 0.0
$script:DialStartLeft = 1600
$script:DialStartRight = 1600
$script:DialStartUp = 1600
$script:DialStartDown = 1600
$script:IsApplying = $false
$script:DriverAvailable = $false
$script:DriverError = $null
$script:LiveProfile = $null
$script:KeptProfile = $null
$script:LastError = $null
$script:ApplyState = $null
$script:ApplyTimer = $null
$script:FlickState = $null

# Mouse drawing constants (1 mm = 3.2 px, body 120 x 63 mm)
$script:PxPerMm = 3.2
$script:CenterX = 140.0
$script:CenterY = 215.0

Load-AppState

# Apply CLI overrides for test hooks (using copied $script:Cli* params)
if ($script:CliTab) {
    $normTab = $script:CliTab.Trim().ToLowerInvariant()
    if ($normTab -eq "directions") {
        $script:ActiveTab = "directions"
    } elseif ($normTab -eq "flick-intro" -or $normTab -eq "flick-test" -or $normTab -eq "flick-results") {
        $script:FlickScreenshotMode = $normTab
        $script:ActiveTab = "directions"
    } else {
        $script:ActiveTab = "sensor"
    }
}

if ($script:CliHasMouseDpi) {
    $script:MouseDpi = Clamp-Int $script:CliMouseDpi 200 32000
    $minD = [int][Math]::Ceiling(0.5 * $script:MouseDpi)
    $maxD = [int][Math]::Floor(2.0 * $script:MouseDpi)
    $script:LeftDpi  = Clamp-Int ($script:DirRatios["Left"]  * $script:MouseDpi) $minD $maxD
    $script:RightDpi = Clamp-Int ($script:DirRatios["Right"] * $script:MouseDpi) $minD $maxD
    $script:UpDpi    = Clamp-Int ($script:DirRatios["Up"]    * $script:MouseDpi) $minD $maxD
    $script:DownDpi  = Clamp-Int ($script:DirRatios["Down"]  * $script:MouseDpi) $minD $maxD
}
$minDirCli = [int][Math]::Ceiling(0.5 * $script:MouseDpi)
$maxDirCli = [int][Math]::Floor(2.0 * $script:MouseDpi)
if ($script:CliHasLeft)  { $script:LeftDpi  = Clamp-Int $script:CliLeft  $minDirCli $maxDirCli }
if ($script:CliHasRight) { $script:RightDpi = Clamp-Int $script:CliRight $minDirCli $maxDirCli }
if ($script:CliHasUp)    { $script:UpDpi    = Clamp-Int $script:CliUp    $minDirCli $maxDirCli }
if ($script:CliHasDown)  { $script:DownDpi  = Clamp-Int $script:CliDown  $minDirCli $maxDirCli }
Sync-DirRatiosFromDpi

# --- XAML Definition (ASCII only) ---
$xamlString = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Sensor Position"
        Width="860" Height="740"
        MinWidth="760" MinHeight="560"
        WindowStartupLocation="CenterScreen"
        FontFamily="Segoe UI"
        FontSize="13"
        UseLayoutRounding="True"
        SnapsToDevicePixels="True"
        Background="{DynamicResource WindowBg}"
        Foreground="{DynamicResource TextPrimary}">
    <Window.Resources>
        <!-- Theme Brushes (defaults: Light; overwritten at startup by Apply-Theme) -->
        <SolidColorBrush x:Key="WindowBg" Color="#F5F6F8"/>
        <SolidColorBrush x:Key="CardBg" Color="#FFFFFF"/>
        <SolidColorBrush x:Key="SubtleBg" Color="#EEF1F5"/>
        <SolidColorBrush x:Key="BorderBrushKey" Color="#D0D7DE"/>
        <SolidColorBrush x:Key="TextPrimary" Color="#161B22"/>
        <SolidColorBrush x:Key="TextSecondary" Color="#4B5563"/>
        <SolidColorBrush x:Key="AccentBg" Color="#1D5FA7"/>
        <SolidColorBrush x:Key="AccentHover" Color="#164D8A"/>
        <SolidColorBrush x:Key="AccentPressed" Color="#113D6E"/>
        <SolidColorBrush x:Key="AccentText" Color="#FFFFFF"/>
        <SolidColorBrush x:Key="DotFill" Color="#1D5FA7"/>
        <SolidColorBrush x:Key="DotHover" Color="#164D8A"/>
        <SolidColorBrush x:Key="SecondaryBg" Color="#FFFFFF"/>
        <SolidColorBrush x:Key="SecondaryHover" Color="#E8EDF3"/>
        <SolidColorBrush x:Key="SecondaryPressed" Color="#DCE3EC"/>
        <SolidColorBrush x:Key="DisabledBg" Color="#E6E9EE"/>
        <SolidColorBrush x:Key="DisabledText" Color="#5A6270"/>
        <SolidColorBrush x:Key="MouseBodyFill" Color="#ECEFF4"/>
        <SolidColorBrush x:Key="MouseBodyStroke" Color="#8B95A5"/>
        <SolidColorBrush x:Key="MouseDetailStroke" Color="#A0AAB8"/>
        <SolidColorBrush x:Key="AllowedAreaFill" Color="#F8FAFC"/>
        <SolidColorBrush x:Key="AllowedAreaStroke" Color="#94A3B8"/>
        <SolidColorBrush x:Key="GridLineStroke" Color="#CBD5E1"/>
        <SolidColorBrush x:Key="CenterLineStroke" Color="#B6C2D1"/>
        <SolidColorBrush x:Key="RealSensorStroke" Color="#334155"/>
        <SolidColorBrush x:Key="TrackBg" Color="#CBD5E1"/>
        <SolidColorBrush x:Key="FocusStroke" Color="#1D5FA7"/>
        <SolidColorBrush x:Key="ErrorText" Color="#B42318"/>
        <SolidColorBrush x:Key="InputBg" Color="#FFFFFF"/>
        <SolidColorBrush x:Key="DialDiagStroke" Color="#94A3B8"/>
        <SolidColorBrush x:Key="DialRingStroke" Color="#CBD5E1"/>
        <SolidColorBrush x:Key="ScrollThumb" Color="#B8C2CE"/>
        <SolidColorBrush x:Key="ScrollThumbHover" Color="#8B95A5"/>

        <!-- Themed Thin ScrollBar -->
        <Style x:Key="ScrollPageButtonStyle" TargetType="RepeatButton">
            <Setter Property="OverridesDefaultStyle" Value="True"/>
            <Setter Property="IsTabStop" Value="False"/>
            <Setter Property="Focusable" Value="False"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="RepeatButton">
                        <Rectangle Fill="Transparent"/>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="ScrollBarThumbStyle" TargetType="Thumb">
            <Setter Property="OverridesDefaultStyle" Value="True"/>
            <Setter Property="IsTabStop" Value="False"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Thumb">
                        <Border x:Name="sbThumb"
                                Background="{DynamicResource ScrollThumb}"
                                CornerRadius="4"
                                Margin="1,2"/>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="sbThumb" Property="Background" Value="{DynamicResource ScrollThumbHover}"/>
                            </Trigger>
                            <Trigger Property="IsDragging" Value="True">
                                <Setter TargetName="sbThumb" Property="Background" Value="{DynamicResource ScrollThumbHover}"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style TargetType="ScrollBar">
            <Setter Property="OverridesDefaultStyle" Value="True"/>
            <Setter Property="Width" Value="8"/>
            <Setter Property="MinWidth" Value="8"/>
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="ScrollBar">
                        <Grid Background="{TemplateBinding Background}" SnapsToDevicePixels="True">
                            <Track x:Name="PART_Track" IsDirectionReversed="True">
                                <Track.DecreaseRepeatButton>
                                    <RepeatButton Command="ScrollBar.PageUpCommand" Style="{StaticResource ScrollPageButtonStyle}"/>
                                </Track.DecreaseRepeatButton>
                                <Track.IncreaseRepeatButton>
                                    <RepeatButton Command="ScrollBar.PageDownCommand" Style="{StaticResource ScrollPageButtonStyle}"/>
                                </Track.IncreaseRepeatButton>
                                <Track.Thumb>
                                    <Thumb Style="{StaticResource ScrollBarThumbStyle}"/>
                                </Track.Thumb>
                            </Track>
                        </Grid>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- Visible keyboard focus visual -->
        <Style x:Key="ControlFocusVisual">
            <Setter Property="Control.Template">
                <Setter.Value>
                    <ControlTemplate>
                        <Rectangle Margin="-3"
                                   RadiusX="5" RadiusY="5"
                                   StrokeThickness="2"
                                   Stroke="{DynamicResource FocusStroke}"
                                   SnapsToDevicePixels="True"/>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- Tab RadioButton Style -->
        <Style x:Key="TabRadioStyle" TargetType="RadioButton">
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="Foreground" Value="{DynamicResource TextSecondary}"/>
            <Setter Property="BorderBrush" Value="Transparent"/>
            <Setter Property="BorderThickness" Value="0,0,0,2"/>
            <Setter Property="Padding" Value="14,8"/>
            <Setter Property="FontSize" Value="13"/>
            <Setter Property="FontWeight" Value="Normal"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="FocusVisualStyle" Value="{StaticResource ControlFocusVisual}"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="RadioButton">
                        <Border x:Name="tabBd"
                                Background="{TemplateBinding Background}"
                                BorderBrush="{TemplateBinding BorderBrush}"
                                BorderThickness="{TemplateBinding BorderThickness}"
                                CornerRadius="4,4,0,0"
                                Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="tabBd" Property="Background" Value="{DynamicResource SecondaryHover}"/>
                                <Setter Property="Foreground" Value="{DynamicResource TextPrimary}"/>
                            </Trigger>
                            <Trigger Property="IsChecked" Value="True">
                                <Setter TargetName="tabBd" Property="Background" Value="{DynamicResource CardBg}"/>
                                <Setter TargetName="tabBd" Property="BorderBrush" Value="{DynamicResource AccentBg}"/>
                                <Setter Property="Foreground" Value="{DynamicResource TextPrimary}"/>
                                <Setter Property="FontWeight" Value="SemiBold"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- Primary Button -->
        <Style x:Key="PrimaryButtonStyle" TargetType="Button">
            <Setter Property="Background" Value="{DynamicResource AccentBg}"/>
            <Setter Property="Foreground" Value="{DynamicResource AccentText}"/>
            <Setter Property="BorderBrush" Value="{DynamicResource AccentBg}"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Padding" Value="14,8"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="FocusVisualStyle" Value="{StaticResource ControlFocusVisual}"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="bd"
                                Background="{TemplateBinding Background}"
                                BorderBrush="{TemplateBinding BorderBrush}"
                                BorderThickness="{TemplateBinding BorderThickness}"
                                CornerRadius="4"
                                Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="bd" Property="Background" Value="{DynamicResource AccentHover}"/>
                                <Setter TargetName="bd" Property="BorderBrush" Value="{DynamicResource AccentHover}"/>
                            </Trigger>
                            <Trigger Property="IsPressed" Value="True">
                                <Setter TargetName="bd" Property="Background" Value="{DynamicResource AccentPressed}"/>
                                <Setter TargetName="bd" Property="BorderBrush" Value="{DynamicResource AccentPressed}"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="bd" Property="Background" Value="{DynamicResource DisabledBg}"/>
                                <Setter TargetName="bd" Property="BorderBrush" Value="{DynamicResource BorderBrushKey}"/>
                                <Setter Property="Foreground" Value="{DynamicResource DisabledText}"/>
                                <Setter Property="Cursor" Value="Arrow"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- Secondary Button -->
        <Style x:Key="SecondaryButtonStyle" TargetType="Button">
            <Setter Property="Background" Value="{DynamicResource SecondaryBg}"/>
            <Setter Property="Foreground" Value="{DynamicResource TextPrimary}"/>
            <Setter Property="BorderBrush" Value="{DynamicResource BorderBrushKey}"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Padding" Value="14,8"/>
            <Setter Property="FontWeight" Value="Normal"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="FocusVisualStyle" Value="{StaticResource ControlFocusVisual}"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="bd"
                                Background="{TemplateBinding Background}"
                                BorderBrush="{TemplateBinding BorderBrush}"
                                BorderThickness="{TemplateBinding BorderThickness}"
                                CornerRadius="4"
                                Padding="{TemplateBinding Padding}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="bd" Property="Background" Value="{DynamicResource SecondaryHover}"/>
                            </Trigger>
                            <Trigger Property="IsPressed" Value="True">
                                <Setter TargetName="bd" Property="Background" Value="{DynamicResource SecondaryPressed}"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="bd" Property="Background" Value="{DynamicResource DisabledBg}"/>
                                <Setter TargetName="bd" Property="BorderBrush" Value="{DynamicResource BorderBrushKey}"/>
                                <Setter Property="Foreground" Value="{DynamicResource DisabledText}"/>
                                <Setter Property="Cursor" Value="Arrow"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- Small Secondary Button -->
        <Style x:Key="SmallSecondaryButtonStyle" TargetType="Button" BasedOn="{StaticResource SecondaryButtonStyle}">
            <Setter Property="Padding" Value="10,4"/>
            <Setter Property="FontSize" Value="12"/>
        </Style>

        <!-- Step - / + Button -->
        <Style x:Key="StepButtonStyle" TargetType="Button" BasedOn="{StaticResource SecondaryButtonStyle}">
            <Setter Property="Width" Value="28"/>
            <Setter Property="Height" Value="28"/>
            <Setter Property="Padding" Value="0"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="FontSize" Value="14"/>
        </Style>

        <!-- Styled TextBox -->
        <Style x:Key="AppTextBoxStyle" TargetType="TextBox">
            <Setter Property="Background" Value="{DynamicResource InputBg}"/>
            <Setter Property="Foreground" Value="{DynamicResource TextPrimary}"/>
            <Setter Property="CaretBrush" Value="{DynamicResource TextPrimary}"/>
            <Setter Property="BorderBrush" Value="{DynamicResource BorderBrushKey}"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Padding" Value="8,4"/>
            <Setter Property="Height" Value="28"/>
            <Setter Property="VerticalContentAlignment" Value="Center"/>
            <Setter Property="FocusVisualStyle" Value="{StaticResource ControlFocusVisual}"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="TextBox">
                        <Border x:Name="tbBd"
                                Background="{TemplateBinding Background}"
                                BorderBrush="{TemplateBinding BorderBrush}"
                                BorderThickness="{TemplateBinding BorderThickness}"
                                CornerRadius="4">
                            <ScrollViewer x:Name="PART_ContentHost" Margin="2,0" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsKeyboardFocused" Value="True">
                                <Setter TargetName="tbBd" Property="BorderBrush" Value="{DynamicResource FocusStroke}"/>
                                <Setter TargetName="tbBd" Property="BorderThickness" Value="1.5"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="tbBd" Property="Background" Value="{DynamicResource DisabledBg}"/>
                                <Setter Property="Foreground" Value="{DynamicResource DisabledText}"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- Slider RepeatButton (transparent hit target) -->
        <Style x:Key="SliderRepeatButtonStyle" TargetType="RepeatButton">
            <Setter Property="OverridesDefaultStyle" Value="True"/>
            <Setter Property="IsTabStop" Value="False"/>
            <Setter Property="Focusable" Value="False"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="RepeatButton">
                        <Rectangle Fill="Transparent" Height="20"/>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- Slider Thumb -->
        <Style x:Key="SliderThumbStyle" TargetType="Thumb">
            <Setter Property="OverridesDefaultStyle" Value="True"/>
            <Setter Property="Width" Value="18"/>
            <Setter Property="Height" Value="18"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Thumb">
                        <Ellipse x:Name="thumbCircle"
                                 Width="16" Height="16"
                                 Fill="{DynamicResource DotFill}"
                                 Stroke="{DynamicResource CardBg}"
                                 StrokeThickness="2"/>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="thumbCircle" Property="Fill" Value="{DynamicResource DotHover}"/>
                            </Trigger>
                            <Trigger Property="IsDragging" Value="True">
                                <Setter TargetName="thumbCircle" Property="Fill" Value="{DynamicResource AccentPressed}"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="thumbCircle" Property="Fill" Value="{DynamicResource DisabledText}"/>
                                <Setter Property="Cursor" Value="Arrow"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <!-- Styled Slider -->
        <Style x:Key="AppSliderStyle" TargetType="Slider">
            <Setter Property="OverridesDefaultStyle" Value="True"/>
            <Setter Property="Height" Value="26"/>
            <Setter Property="IsMoveToPointEnabled" Value="True"/>
            <Setter Property="FocusVisualStyle" Value="{StaticResource ControlFocusVisual}"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Slider">
                        <Grid VerticalAlignment="Center">
                            <Border x:Name="trackBg"
                                    Height="4"
                                    CornerRadius="2"
                                    Background="{DynamicResource TrackBg}"
                                    VerticalAlignment="Center"/>
                            <Track x:Name="PART_Track">
                                <Track.DecreaseRepeatButton>
                                    <RepeatButton Command="Slider.DecreaseLarge" Style="{StaticResource SliderRepeatButtonStyle}"/>
                                </Track.DecreaseRepeatButton>
                                <Track.IncreaseRepeatButton>
                                    <RepeatButton Command="Slider.IncreaseLarge" Style="{StaticResource SliderRepeatButtonStyle}"/>
                                </Track.IncreaseRepeatButton>
                                <Track.Thumb>
                                    <Thumb Style="{StaticResource SliderThumbStyle}"/>
                                </Track.Thumb>
                            </Track>
                        </Grid>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="trackBg" Property="Background" Value="{DynamicResource DisabledBg}"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
    </Window.Resources>

    <Grid x:Name="RootGrid" Background="{DynamicResource WindowBg}">
        <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
            <RowDefinition Height="Auto"/>
        </Grid.RowDefinitions>

        <!-- Top Tab Bar -->
        <Border Grid.Row="0"
                Background="{DynamicResource SubtleBg}"
                BorderBrush="{DynamicResource BorderBrushKey}"
                BorderThickness="0,0,0,1"
                Padding="18,8,18,0">
            <StackPanel Orientation="Horizontal">
                <RadioButton x:Name="TabSensorRadio"
                             GroupName="MainTabs"
                             Content="Sensor position"
                             IsChecked="True"
                             Style="{StaticResource TabRadioStyle}"
                             AutomationProperties.Name="Sensor position tab"
                             Margin="0,0,6,0"/>
                <RadioButton x:Name="TabDirectionsRadio"
                             GroupName="MainTabs"
                             Content="Direction DPI"
                             Style="{StaticResource TabRadioStyle}"
                             AutomationProperties.Name="Direction DPI tab"/>
            </StackPanel>
        </Border>

        <!-- Main content: Left drawing/dial, Right controls -->
        <Grid Grid.Row="1" Margin="18,14,18,12">
            <Grid.ColumnDefinitions>
                <ColumnDefinition Width="1*" MinWidth="320"/>
                <ColumnDefinition Width="18"/>
                <ColumnDefinition Width="1.15*" MinWidth="370"/>
            </Grid.ColumnDefinitions>

            <!-- Left (Sensor tab): Mouse Drawing Card -->
            <Border x:Name="DrawingCard"
                    Grid.Column="0"
                    Background="{DynamicResource CardBg}"
                    BorderBrush="{DynamicResource BorderBrushKey}"
                    BorderThickness="1"
                    CornerRadius="6"
                    Padding="12"
                    Focusable="True"
                    FocusVisualStyle="{StaticResource ControlFocusVisual}"
                    AutomationProperties.Name="Virtual sensor position pad. Drag the dot or press arrow keys to move 1 mm.">
                <Grid>
                    <Grid.RowDefinitions>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="*"/>
                        <RowDefinition Height="Auto"/>
                    </Grid.RowDefinitions>

                    <TextBlock Grid.Row="0"
                               Text="Fingers"
                               HorizontalAlignment="Center"
                               FontWeight="SemiBold"
                               Foreground="{DynamicResource TextSecondary}"
                               Margin="0,0,0,4"/>

                    <Viewbox Grid.Row="1" Stretch="Uniform" Margin="4">
                        <Canvas x:Name="MouseCanvas"
                                Width="280" Height="430"
                                Background="Transparent"
                                ClipToBounds="False">

                            <!-- Ergonomic-neutral top-down mouse body (approx 120 x 63 mm at 3.2 px/mm) -->
                            <Path Data="M 140,23 C 186,23 222,38 228,74 C 234,116 232,164 234,210 C 237,264 242,324 224,368 C 208,398 178,407 140,407 C 102,407 72,398 56,368 C 38,324 43,264 46,210 C 48,164 46,116 52,74 C 58,38 94,23 140,23 Z"
                                  Fill="{DynamicResource MouseBodyFill}"
                                  Stroke="{DynamicResource MouseBodyStroke}"
                                  StrokeThickness="2"/>

                            <!-- Two main buttons split -->
                            <Path Data="M 140,23 L 140,54 M 140,104 L 140,114 M 49,138 Q 140,152 231,138"
                                  Stroke="{DynamicResource MouseDetailStroke}"
                                  StrokeThickness="1.4"
                                  Fill="Transparent"/>

                            <!-- Scroll wheel -->
                            <Path Data="M 132,62 A 8,8 0 0 1 148,62 L 148,96 A 8,8 0 0 1 132,96 Z"
                                  Fill="{DynamicResource CardBg}"
                                  Stroke="{DynamicResource MouseBodyStroke}"
                                  StrokeThickness="1.5"/>
                            <Path Data="M 135,71 L 145,71 M 135,79 L 145,79 M 135,87 L 145,87"
                                  Stroke="{DynamicResource MouseDetailStroke}"
                                  StrokeThickness="1.2"/>

                            <!-- Allowed area rectangle: side -20..20 mm (128 px), fwd -30..30 mm (192 px) -->
                            <Rectangle Canvas.Left="76" Canvas.Top="119"
                                       Width="128" Height="192"
                                       Fill="{DynamicResource AllowedAreaFill}"
                                       Stroke="{DynamicResource AllowedAreaStroke}"
                                       StrokeThickness="1"
                                       RadiusX="2" RadiusY="2"/>

                            <!-- Faint 10 mm grid inside allowed area -->
                            <Line X1="108" Y1="119" X2="108" Y2="311" Stroke="{DynamicResource GridLineStroke}" StrokeThickness="1"/>
                            <Line X1="140" Y1="119" X2="140" Y2="311" Stroke="{DynamicResource CenterLineStroke}" StrokeThickness="1"/>
                            <Line X1="172" Y1="119" X2="172" Y2="311" Stroke="{DynamicResource GridLineStroke}" StrokeThickness="1"/>

                            <Line X1="76" Y1="151" X2="204" Y2="151" Stroke="{DynamicResource GridLineStroke}" StrokeThickness="1"/>
                            <Line X1="76" Y1="183" X2="204" Y2="183" Stroke="{DynamicResource GridLineStroke}" StrokeThickness="1"/>
                            <Line X1="76" Y1="215" X2="204" Y2="215" Stroke="{DynamicResource CenterLineStroke}" StrokeThickness="1"/>
                            <Line X1="76" Y1="247" X2="204" Y2="247" Stroke="{DynamicResource GridLineStroke}" StrokeThickness="1"/>
                            <Line X1="76" Y1="279" X2="204" Y2="279" Stroke="{DynamicResource GridLineStroke}" StrokeThickness="1"/>

                            <!-- Connecting line between real sensor and virtual sensor -->
                            <Line x:Name="OffsetLine"
                                  X1="140" Y1="215" X2="140" Y2="215"
                                  Stroke="{DynamicResource DotFill}"
                                  StrokeThickness="1.5"
                                  StrokeDashArray="3,2"
                                  IsHitTestVisible="False"/>

                            <!-- Fixed hollow ring = real sensor at body centre (140, 215) -->
                            <Ellipse Canvas.Left="133" Canvas.Top="208"
                                     Width="14" Height="14"
                                     Fill="Transparent"
                                     Stroke="{DynamicResource RealSensorStroke}"
                                     StrokeThickness="2"
                                     IsHitTestVisible="False"/>

                            <!-- Distance badge along the line -->
                            <Border x:Name="DistanceBadge"
                                    Canvas.Left="146" Canvas.Top="205"
                                    Background="{DynamicResource CardBg}"
                                    BorderBrush="{DynamicResource BorderBrushKey}"
                                    BorderThickness="1"
                                    CornerRadius="3"
                                    Padding="4,1"
                                    Visibility="Collapsed"
                                    IsHitTestVisible="False">
                                <TextBlock x:Name="DistanceText"
                                           FontSize="11"
                                           FontWeight="SemiBold"
                                           Foreground="{DynamicResource TextPrimary}"/>
                            </Border>

                            <!-- Draggable filled dot = virtual sensor (36x36 hit area >= 32 px) -->
                            <Grid x:Name="VirtualDot"
                                  Canvas.Left="122" Canvas.Top="197"
                                  Width="36" Height="36"
                                  Background="Transparent"
                                  Cursor="Hand">
                                <Ellipse Width="16" Height="16"
                                         HorizontalAlignment="Center"
                                         VerticalAlignment="Center"
                                         Fill="{DynamicResource DotFill}"
                                         Stroke="{DynamicResource CardBg}"
                                         StrokeThickness="2"/>
                            </Grid>
                        </Canvas>
                    </Viewbox>

                    <StackPanel Grid.Row="2" HorizontalAlignment="Center" Margin="0,4,0,0">
                        <TextBlock Text="Palm"
                                   HorizontalAlignment="Center"
                                   FontWeight="SemiBold"
                                   Foreground="{DynamicResource TextSecondary}"/>
                        <TextBlock Text="Drag dot or use arrow keys (1 mm step)"
                                   HorizontalAlignment="Center"
                                   FontSize="11"
                                   Foreground="{DynamicResource TextSecondary}"
                                   Margin="0,2,0,0"/>
                    </StackPanel>
                </Grid>
            </Border>

            <!-- Left (Directions tab): 8-Arm Dial Card -->
            <Border x:Name="DialCard"
                    Grid.Column="0"
                    Background="{DynamicResource CardBg}"
                    BorderBrush="{DynamicResource BorderBrushKey}"
                    BorderThickness="1"
                    CornerRadius="6"
                    Padding="12"
                    Visibility="Collapsed"
                    AutomationProperties.Name="Direction DPI dial. Drag the centre or an arm end, or use the number boxes.">
                <Grid>
                    <Grid.RowDefinitions>
                        <RowDefinition Height="Auto"/>
                        <RowDefinition Height="*"/>
                        <RowDefinition Height="Auto"/>
                    </Grid.RowDefinitions>

                    <TextBlock Grid.Row="0"
                               Text="Feels-like DPI by direction"
                               HorizontalAlignment="Center"
                               FontWeight="SemiBold"
                               Foreground="{DynamicResource TextSecondary}"
                               Margin="0,0,0,4"/>

                    <Viewbox Grid.Row="1" Stretch="Uniform" Margin="0">
                        <Canvas x:Name="DialCanvas"
                                Width="340" Height="340"
                                Background="Transparent"
                                ClipToBounds="False"/>
                    </Viewbox>

                    <TextBlock Grid.Row="2"
                               Text="Pull the centre towards a direction to make it faster and its opposite slower. Drag an end to change only that one. Dashed arms are automatic."
                               HorizontalAlignment="Center"
                               FontSize="11"
                               Foreground="{DynamicResource TextSecondary}"
                               TextWrapping="Wrap"
                               TextAlignment="Center"
                               Margin="0,4,0,0"/>
                </Grid>
            </Border>

            <!-- Right: Controls -->
            <ScrollViewer Grid.Column="2"
                          VerticalScrollBarVisibility="Auto"
                          HorizontalScrollBarVisibility="Disabled"
                          Focusable="False">
                <StackPanel Margin="0,0,4,0">

                    <!-- Sensor Sliders Card (Sensor tab only) -->
                    <Border x:Name="SensorSlidersCard"
                            Background="{DynamicResource CardBg}"
                            BorderBrush="{DynamicResource BorderBrushKey}"
                            BorderThickness="1"
                            CornerRadius="6"
                            Padding="16,14">
                        <StackPanel>
                            <!-- Forward / back -->
                            <Grid Margin="0,0,0,2">
                                <Grid.ColumnDefinitions>
                                    <ColumnDefinition Width="*"/>
                                    <ColumnDefinition Width="Auto"/>
                                </Grid.ColumnDefinitions>
                                <TextBlock Grid.Column="0" Text="Forward / back" FontWeight="SemiBold"/>
                                <TextBlock x:Name="FwdValueText" Grid.Column="1" Text="0 mm (centre)" Foreground="{DynamicResource TextSecondary}"/>
                            </Grid>
                            <Slider x:Name="FwdSlider"
                                    Minimum="-30" Maximum="30" Value="0"
                                    TickFrequency="1" SmallChange="1" LargeChange="5"
                                    IsSnapToTickEnabled="True"
                                    Style="{StaticResource AppSliderStyle}"
                                    AutomationProperties.Name="Forward and back offset in millimetres"
                                    Margin="0,0,0,10"/>

                            <!-- Left / right -->
                            <Grid Margin="0,0,0,2">
                                <Grid.ColumnDefinitions>
                                    <ColumnDefinition Width="*"/>
                                    <ColumnDefinition Width="Auto"/>
                                </Grid.ColumnDefinitions>
                                <TextBlock Grid.Column="0" Text="Left / right" FontWeight="SemiBold"/>
                                <TextBlock x:Name="SideValueText" Grid.Column="1" Text="0 mm (centre)" Foreground="{DynamicResource TextSecondary}"/>
                            </Grid>
                            <Slider x:Name="SideSlider"
                                    Minimum="-20" Maximum="20" Value="0"
                                    TickFrequency="1" SmallChange="1" LargeChange="5"
                                    IsSnapToTickEnabled="True"
                                    Style="{StaticResource AppSliderStyle}"
                                    AutomationProperties.Name="Left and right offset in millimetres"
                                    Margin="0,0,0,10"/>

                            <!-- Wrist to sensor -->
                            <Grid Margin="0,0,0,2">
                                <Grid.ColumnDefinitions>
                                    <ColumnDefinition Width="*"/>
                                    <ColumnDefinition Width="Auto"/>
                                </Grid.ColumnDefinitions>
                                <TextBlock Grid.Column="0" Text="Wrist to sensor" FontWeight="SemiBold"/>
                                <TextBlock x:Name="ReachValueText" Grid.Column="1" Text="100 mm" Foreground="{DynamicResource TextSecondary}"/>
                            </Grid>
                            <Slider x:Name="ReachSlider"
                                    Minimum="50" Maximum="200" Value="100"
                                    TickFrequency="1" SmallChange="1" LargeChange="10"
                                    IsSnapToTickEnabled="True"
                                    Style="{StaticResource AppSliderStyle}"
                                    AutomationProperties.Name="Wrist to sensor distance in millimetres"/>
                            <TextBlock Text="Measure from your wrist crease to the middle of the mouse"
                                       FontSize="12"
                                       Foreground="{DynamicResource TextSecondary}"
                                       TextWrapping="Wrap"
                                       Margin="0,2,0,0"/>
                        </StackPanel>
                    </Border>

                    <!-- Direction DPI Card (Directions tab only) -->
                    <Border x:Name="DirectionsCard"
                            Background="{DynamicResource CardBg}"
                            BorderBrush="{DynamicResource BorderBrushKey}"
                            BorderThickness="1"
                            CornerRadius="6"
                            Padding="16,12"
                            Visibility="Collapsed">
                        <StackPanel>
                            <!-- Mouse DPI -->
                            <Grid Margin="0,0,0,2">
                                <Grid.ColumnDefinitions>
                                    <ColumnDefinition Width="*"/>
                                    <ColumnDefinition Width="110"/>
                                </Grid.ColumnDefinitions>
                                <StackPanel Grid.Column="0" VerticalAlignment="Center" Margin="0,0,10,0">
                                    <TextBlock Text="Mouse DPI" FontWeight="SemiBold"/>
                                    <TextBlock Text="The DPI set on the mouse itself"
                                               FontSize="11"
                                               Foreground="{DynamicResource TextSecondary}"
                                               TextWrapping="Wrap"/>
                                </StackPanel>
                                <TextBox x:Name="MouseDpiBox"
                                         Grid.Column="1"
                                         Text="1600"
                                         Style="{StaticResource AppTextBoxStyle}"
                                         VerticalAlignment="Center"
                                         AutomationProperties.Name="Mouse DPI"/>
                            </Grid>
                            <TextBlock x:Name="MouseDpiErrorText"
                                       Foreground="{DynamicResource ErrorText}"
                                       FontSize="11"
                                       TextWrapping="Wrap"
                                       Visibility="Collapsed"
                                       Margin="0,2,0,4"/>

                            <Border Height="1" Background="{DynamicResource BorderBrushKey}" Margin="0,8,0,8"/>

                            <!-- Four direction rows -->
                            <!-- Left -->
                            <Grid Margin="0,0,0,4">
                                <Grid.ColumnDefinitions>
                                    <ColumnDefinition Width="*"/>
                                    <ColumnDefinition Width="Auto"/>
                                    <ColumnDefinition Width="84"/>
                                    <ColumnDefinition Width="Auto"/>
                                </Grid.ColumnDefinitions>
                                <TextBlock Grid.Column="0" Text="Left" FontWeight="SemiBold" VerticalAlignment="Center"/>
                                <Button x:Name="LeftMinusBtn" Grid.Column="1" Content="-" Style="{StaticResource StepButtonStyle}" Margin="0,0,4,0" AutomationProperties.Name="Decrease Left DPI by 10"/>
                                <TextBox x:Name="LeftDpiBox" Grid.Column="2" Text="1600" Style="{StaticResource AppTextBoxStyle}" AutomationProperties.Name="Left direction DPI"/>
                                <Button x:Name="LeftPlusBtn" Grid.Column="3" Content="+" Style="{StaticResource StepButtonStyle}" Margin="4,0,0,0" AutomationProperties.Name="Increase Left DPI by 10"/>
                            </Grid>
                            <TextBlock x:Name="LeftErrorText" Foreground="{DynamicResource ErrorText}" FontSize="11" TextWrapping="Wrap" Visibility="Collapsed" Margin="0,0,0,4"/>

                            <!-- Right -->
                            <Grid Margin="0,0,0,4">
                                <Grid.ColumnDefinitions>
                                    <ColumnDefinition Width="*"/>
                                    <ColumnDefinition Width="Auto"/>
                                    <ColumnDefinition Width="84"/>
                                    <ColumnDefinition Width="Auto"/>
                                </Grid.ColumnDefinitions>
                                <TextBlock Grid.Column="0" Text="Right" FontWeight="SemiBold" VerticalAlignment="Center"/>
                                <Button x:Name="RightMinusBtn" Grid.Column="1" Content="-" Style="{StaticResource StepButtonStyle}" Margin="0,0,4,0" AutomationProperties.Name="Decrease Right DPI by 10"/>
                                <TextBox x:Name="RightDpiBox" Grid.Column="2" Text="1600" Style="{StaticResource AppTextBoxStyle}" AutomationProperties.Name="Right direction DPI"/>
                                <Button x:Name="RightPlusBtn" Grid.Column="3" Content="+" Style="{StaticResource StepButtonStyle}" Margin="4,0,0,0" AutomationProperties.Name="Increase Right DPI by 10"/>
                            </Grid>
                            <TextBlock x:Name="RightErrorText" Foreground="{DynamicResource ErrorText}" FontSize="11" TextWrapping="Wrap" Visibility="Collapsed" Margin="0,0,0,4"/>

                            <!-- Up -->
                            <Grid Margin="0,0,0,4">
                                <Grid.ColumnDefinitions>
                                    <ColumnDefinition Width="*"/>
                                    <ColumnDefinition Width="Auto"/>
                                    <ColumnDefinition Width="84"/>
                                    <ColumnDefinition Width="Auto"/>
                                </Grid.ColumnDefinitions>
                                <TextBlock Grid.Column="0" Text="Up" FontWeight="SemiBold" VerticalAlignment="Center"/>
                                <Button x:Name="UpMinusBtn" Grid.Column="1" Content="-" Style="{StaticResource StepButtonStyle}" Margin="0,0,4,0" AutomationProperties.Name="Decrease Up DPI by 10"/>
                                <TextBox x:Name="UpDpiBox" Grid.Column="2" Text="1600" Style="{StaticResource AppTextBoxStyle}" AutomationProperties.Name="Up direction DPI"/>
                                <Button x:Name="UpPlusBtn" Grid.Column="3" Content="+" Style="{StaticResource StepButtonStyle}" Margin="4,0,0,0" AutomationProperties.Name="Increase Up DPI by 10"/>
                            </Grid>
                            <TextBlock x:Name="UpErrorText" Foreground="{DynamicResource ErrorText}" FontSize="11" TextWrapping="Wrap" Visibility="Collapsed" Margin="0,0,0,4"/>

                            <!-- Down -->
                            <Grid Margin="0,0,0,4">
                                <Grid.ColumnDefinitions>
                                    <ColumnDefinition Width="*"/>
                                    <ColumnDefinition Width="Auto"/>
                                    <ColumnDefinition Width="84"/>
                                    <ColumnDefinition Width="Auto"/>
                                </Grid.ColumnDefinitions>
                                <TextBlock Grid.Column="0" Text="Down" FontWeight="SemiBold" VerticalAlignment="Center"/>
                                <Button x:Name="DownMinusBtn" Grid.Column="1" Content="-" Style="{StaticResource StepButtonStyle}" Margin="0,0,4,0" AutomationProperties.Name="Decrease Down DPI by 10"/>
                                <TextBox x:Name="DownDpiBox" Grid.Column="2" Text="1600" Style="{StaticResource AppTextBoxStyle}" AutomationProperties.Name="Down direction DPI"/>
                                <Button x:Name="DownPlusBtn" Grid.Column="3" Content="+" Style="{StaticResource StepButtonStyle}" Margin="4,0,0,0" AutomationProperties.Name="Increase Down DPI by 10"/>
                            </Grid>
                            <TextBlock x:Name="DownErrorText" Foreground="{DynamicResource ErrorText}" FontSize="11" TextWrapping="Wrap" Visibility="Collapsed" Margin="0,0,0,4"/>

                            <!-- Direction helper buttons -->
                            <Grid Margin="0,6,0,0">
                                <Grid.ColumnDefinitions>
                                    <ColumnDefinition Width="*"/>
                                    <ColumnDefinition Width="8"/>
                                    <ColumnDefinition Width="*"/>
                                </Grid.ColumnDefinitions>
                                <Button x:Name="EvenButton"
                                        Grid.Column="0"
                                        Content="Make all even"
                                        Style="{StaticResource SecondaryButtonStyle}"
                                        Padding="10,6"
                                        AutomationProperties.Name="Make all four directions equal to Mouse DPI"/>
                                <Button x:Name="FlickTestButton"
                                        Grid.Column="2"
                                        Content="Flick test..."
                                        Style="{StaticResource SecondaryButtonStyle}"
                                        Padding="10,6"
                                        AutomationProperties.Name="Open flick test window"/>
                            </Grid>
                            <TextBlock x:Name="FlickHintText"
                                       Foreground="{DynamicResource ErrorText}"
                                       FontSize="11"
                                       TextWrapping="Wrap"
                                       Visibility="Collapsed"
                                       Margin="0,4,0,0"/>
                        </StackPanel>
                    </Border>

                    <!-- Shared: What changes box -->
                    <Border Background="{DynamicResource SubtleBg}"
                            BorderBrush="{DynamicResource BorderBrushKey}"
                            BorderThickness="1"
                            CornerRadius="6"
                            Padding="14,10"
                            Margin="0,10,0,0">
                        <StackPanel>
                            <TextBlock Text="What changes"
                                       FontWeight="SemiBold"
                                       Margin="0,0,0,6"/>
                            <Grid Margin="0,0,0,4">
                                <Grid.RowDefinitions>
                                    <RowDefinition Height="Auto"/>
                                    <RowDefinition Height="3"/>
                                    <RowDefinition Height="Auto"/>
                                </Grid.RowDefinitions>
                                <Grid.ColumnDefinitions>
                                    <ColumnDefinition Width="*"/>
                                    <ColumnDefinition Width="12"/>
                                    <ColumnDefinition Width="*"/>
                                </Grid.ColumnDefinitions>
                                <TextBlock x:Name="LeftSpeedText" Grid.Row="0" Grid.Column="0" Text="Left: same" TextWrapping="Wrap"/>
                                <TextBlock x:Name="RightSpeedText" Grid.Row="0" Grid.Column="2" Text="Right: same" TextWrapping="Wrap"/>
                                <TextBlock x:Name="UpSpeedText" Grid.Row="2" Grid.Column="0" Text="Up: same" TextWrapping="Wrap"/>
                                <TextBlock x:Name="DownSpeedText" Grid.Row="2" Grid.Column="2" Text="Down: same" TextWrapping="Wrap"/>
                            </Grid>
                            <TextBlock x:Name="SwipeTiltText"
                                       Text="Swipe tilt: 0.0 degrees"
                                       TextWrapping="Wrap"/>
                        </StackPanel>
                    </Border>

                    <!-- Shared: Action Buttons -->
                    <Grid Margin="0,12,0,0">
                        <Grid.RowDefinitions>
                            <RowDefinition Height="Auto"/>
                            <RowDefinition Height="8"/>
                            <RowDefinition Height="Auto"/>
                        </Grid.RowDefinitions>
                        <Grid.ColumnDefinitions>
                            <ColumnDefinition Width="*"/>
                            <ColumnDefinition Width="8"/>
                            <ColumnDefinition Width="*"/>
                        </Grid.ColumnDefinitions>

                        <Button x:Name="TryButton"
                                Grid.Row="0" Grid.Column="0"
                                Content="Try it"
                                Style="{StaticResource PrimaryButtonStyle}"
                                AutomationProperties.Name="Try it. Apply sensor position and direction DPI until restart."/>
                        <Button x:Name="OffButton"
                                Grid.Row="0" Grid.Column="2"
                                Content="Turn all off"
                                Style="{StaticResource SecondaryButtonStyle}"
                                AutomationProperties.Name="Turn all off. Reset driver to centre and even directions without changing preview."/>

                        <Button x:Name="KeepButton"
                                Grid.Row="2" Grid.Column="0"
                                Content="Keep after restart"
                                Style="{StaticResource SecondaryButtonStyle}"
                                AutomationProperties.Name="Keep after restart. Save preview settings to Raw Accel settings and apply."/>
                        <Button x:Name="CentreButton"
                                Grid.Row="2" Grid.Column="2"
                                Content="Centre dot"
                                Style="{StaticResource SecondaryButtonStyle}"
                                AutomationProperties.Name="Centre dot. Reset preview dot to 0 mm forward and 0 mm side."/>
                    </Grid>

                    <!-- Shared: Kept status row -->
                    <Border x:Name="KeptPanel"
                            Background="{DynamicResource CardBg}"
                            BorderBrush="{DynamicResource BorderBrushKey}"
                            BorderThickness="1"
                            CornerRadius="6"
                            Padding="12,8"
                            Margin="0,10,0,0"
                            Visibility="Collapsed">
                        <Grid>
                            <Grid.ColumnDefinitions>
                                <ColumnDefinition Width="*"/>
                                <ColumnDefinition Width="Auto"/>
                            </Grid.ColumnDefinitions>
                            <TextBlock x:Name="KeptText"
                                       Grid.Column="0"
                                       VerticalAlignment="Center"
                                       TextWrapping="Wrap"
                                       Margin="0,0,10,0"/>
                            <Button x:Name="StopKeepingButton"
                                    Grid.Column="1"
                                    Content="Stop keeping"
                                    Style="{StaticResource SmallSecondaryButtonStyle}"
                                    VerticalAlignment="Center"
                                    AutomationProperties.Name="Stop keeping. Reset saved Raw Accel settings to off and apply."/>
                        </Grid>
                    </Border>

                    <!-- Tab-specific short note -->
                    <TextBlock x:Name="SensorNoteText"
                               Text="Works for wrist aiming only. Left/right is a rough imitation. The mouse has no gyroscope, so this is not a true sensor move."
                               FontSize="12"
                               Foreground="{DynamicResource TextSecondary}"
                               TextWrapping="Wrap"
                               Margin="2,12,2,4"/>
                    <TextBlock x:Name="DirectionsNoteText"
                               Text="Diagonals are worked out from the two sides next to them. Applies to every mouse connected."
                               FontSize="12"
                               Foreground="{DynamicResource TextSecondary}"
                               TextWrapping="Wrap"
                               Visibility="Collapsed"
                               Margin="2,12,2,4"/>
                </StackPanel>
            </ScrollViewer>
        </Grid>

        <!-- Bottom Status Bar -->
        <Border Grid.Row="2"
                Background="{DynamicResource SubtleBg}"
                BorderBrush="{DynamicResource BorderBrushKey}"
                BorderThickness="0,1,0,0"
                Padding="18,10">
            <Grid>
                <Grid.ColumnDefinitions>
                    <ColumnDefinition Width="*"/>
                    <ColumnDefinition Width="Auto"/>
                </Grid.ColumnDefinitions>
                <TextBlock x:Name="StatusText"
                           Grid.Column="0"
                           Text="Checking Raw Accel..."
                           TextWrapping="Wrap"
                           VerticalAlignment="Center"
                           AutomationProperties.Name="Driver status"/>
                <Button x:Name="ChooseFolderButton"
                        Grid.Column="1"
                        Content="Choose Raw Accel folder..."
                        Style="{StaticResource SmallSecondaryButtonStyle}"
                        VerticalAlignment="Center"
                        Margin="12,0,0,0"
                        Visibility="Collapsed"
                        AutomationProperties.Name="Choose Raw Accel folder"/>
            </Grid>
        </Border>
    </Grid>
</Window>
'@

# Load Window
$xmlDoc = [xml]$xamlString
$reader = New-Object System.Xml.XmlNodeReader $xmlDoc
$script:Window = [Windows.Markup.XamlReader]::Load($reader)

# Cap default window size to the screen work area
$workArea = [System.Windows.SystemParameters]::WorkArea
if ($script:Window.Height -gt ($workArea.Height - 20)) {
    $script:Window.Height = [Math]::Max($script:Window.MinHeight, [Math]::Floor($workArea.Height - 20))
}
if ($script:Window.Width -gt ($workArea.Width - 20)) {
    $script:Window.Width = [Math]::Max($script:Window.MinWidth, [Math]::Floor($workArea.Width - 20))
}

if ($script:CliHasWidth -and $script:CliWidth -gt 0) {
    if ($script:CliWidth -lt $script:Window.MinWidth) { $script:Window.MinWidth = $script:CliWidth }
    $script:Window.Width = $script:CliWidth
}
if ($script:CliHasHeight -and $script:CliHeight -gt 0) {
    if ($script:CliHeight -lt $script:Window.MinHeight) { $script:Window.MinHeight = $script:CliHeight }
    $script:Window.Height = $script:CliHeight
}

# Cache named UI elements in $script: scope
$script:RootGrid           = $script:Window.FindName("RootGrid")
$script:TabSensorRadio     = $script:Window.FindName("TabSensorRadio")
$script:TabDirectionsRadio = $script:Window.FindName("TabDirectionsRadio")
$script:DrawingCard        = $script:Window.FindName("DrawingCard")
$script:DialCard           = $script:Window.FindName("DialCard")
$script:DialCanvas         = $script:Window.FindName("DialCanvas")
$script:MouseCanvas        = $script:Window.FindName("MouseCanvas")
$script:OffsetLine         = $script:Window.FindName("OffsetLine")
$script:DistanceBadge      = $script:Window.FindName("DistanceBadge")
$script:DistanceText       = $script:Window.FindName("DistanceText")
$script:VirtualDot         = $script:Window.FindName("VirtualDot")
$script:SensorSlidersCard  = $script:Window.FindName("SensorSlidersCard")
$script:DirectionsCard     = $script:Window.FindName("DirectionsCard")
$script:FwdSlider          = $script:Window.FindName("FwdSlider")
$script:SideSlider         = $script:Window.FindName("SideSlider")
$script:ReachSlider        = $script:Window.FindName("ReachSlider")
$script:FwdValueText       = $script:Window.FindName("FwdValueText")
$script:SideValueText      = $script:Window.FindName("SideValueText")
$script:ReachValueText     = $script:Window.FindName("ReachValueText")
$script:MouseDpiBox        = $script:Window.FindName("MouseDpiBox")
$script:MouseDpiErrorText  = $script:Window.FindName("MouseDpiErrorText")
$script:LeftDpiBox         = $script:Window.FindName("LeftDpiBox")
$script:LeftMinusBtn       = $script:Window.FindName("LeftMinusBtn")
$script:LeftPlusBtn        = $script:Window.FindName("LeftPlusBtn")
$script:LeftErrorText      = $script:Window.FindName("LeftErrorText")
$script:RightDpiBox        = $script:Window.FindName("RightDpiBox")
$script:RightMinusBtn      = $script:Window.FindName("RightMinusBtn")
$script:RightPlusBtn       = $script:Window.FindName("RightPlusBtn")
$script:RightErrorText     = $script:Window.FindName("RightErrorText")
$script:UpDpiBox           = $script:Window.FindName("UpDpiBox")
$script:UpMinusBtn         = $script:Window.FindName("UpMinusBtn")
$script:UpPlusBtn          = $script:Window.FindName("UpPlusBtn")
$script:UpErrorText        = $script:Window.FindName("UpErrorText")
$script:DownDpiBox         = $script:Window.FindName("DownDpiBox")
$script:DownMinusBtn       = $script:Window.FindName("DownMinusBtn")
$script:DownPlusBtn        = $script:Window.FindName("DownPlusBtn")
$script:DownErrorText      = $script:Window.FindName("DownErrorText")
$script:EvenButton         = $script:Window.FindName("EvenButton")
$script:FlickTestButton    = $script:Window.FindName("FlickTestButton")
$script:FlickHintText      = $script:Window.FindName("FlickHintText")
$script:LeftSpeedText      = $script:Window.FindName("LeftSpeedText")
$script:RightSpeedText     = $script:Window.FindName("RightSpeedText")
$script:UpSpeedText        = $script:Window.FindName("UpSpeedText")
$script:DownSpeedText      = $script:Window.FindName("DownSpeedText")
$script:SwipeTiltText      = $script:Window.FindName("SwipeTiltText")
$script:TryButton          = $script:Window.FindName("TryButton")
$script:OffButton          = $script:Window.FindName("OffButton")
$script:KeepButton         = $script:Window.FindName("KeepButton")
$script:CentreButton       = $script:Window.FindName("CentreButton")
$script:KeptPanel          = $script:Window.FindName("KeptPanel")
$script:KeptText           = $script:Window.FindName("KeptText")
$script:StopKeepingButton  = $script:Window.FindName("StopKeepingButton")
$script:SensorNoteText     = $script:Window.FindName("SensorNoteText")
$script:DirectionsNoteText = $script:Window.FindName("DirectionsNoteText")
$script:StatusText         = $script:Window.FindName("StatusText")
$script:ChooseFolderButton = $script:Window.FindName("ChooseFolderButton")

# --- Theme Application ---
function Apply-Theme {
    param([string]$mode)
    if ($mode -eq "dark") {
        $palette = @{
            WindowBg          = "#16181D"
            CardBg            = "#1E2128"
            SubtleBg          = "#252932"
            BorderBrushKey    = "#353B47"
            TextPrimary       = "#F0F2F5"
            TextSecondary     = "#A8B0BE"
            AccentBg          = "#2C6BA6"
            AccentHover       = "#367BBD"
            AccentPressed     = "#24598A"
            AccentText        = "#FFFFFF"
            DotFill           = "#4B93D8"
            DotHover          = "#62A4E3"
            SecondaryBg       = "#2A2F3A"
            SecondaryHover    = "#343B49"
            SecondaryPressed  = "#222731"
            DisabledBg        = "#232730"
            DisabledText      = "#788192"
            MouseBodyFill     = "#262B35"
            MouseBodyStroke   = "#636D80"
            MouseDetailStroke = "#4B5364"
            AllowedAreaFill   = "#1B1F27"
            AllowedAreaStroke = "#525B6D"
            GridLineStroke    = "#323846"
            CenterLineStroke  = "#434B5E"
            RealSensorStroke  = "#CBD5E1"
            TrackBg           = "#3E4554"
            FocusStroke       = "#5CA2E6"
            ErrorText         = "#F87171"
            InputBg           = "#171A21"
            DialDiagStroke    = "#6B768A"
            DialRingStroke    = "#333A48"
            ScrollThumb       = "#4B5364"
            ScrollThumbHover  = "#636D80"
        }
    } else {
        $palette = @{
            WindowBg          = "#F5F6F8"
            CardBg            = "#FFFFFF"
            SubtleBg          = "#EEF1F5"
            BorderBrushKey    = "#D0D7DE"
            TextPrimary       = "#161B22"
            TextSecondary     = "#4B5563"
            AccentBg          = "#1D5FA7"
            AccentHover       = "#164D8A"
            AccentPressed     = "#113D6E"
            AccentText        = "#FFFFFF"
            DotFill           = "#1D5FA7"
            DotHover          = "#164D8A"
            SecondaryBg       = "#FFFFFF"
            SecondaryHover    = "#E8EDF3"
            SecondaryPressed  = "#DCE3EC"
            DisabledBg        = "#E6E9EE"
            DisabledText      = "#5A6270"
            MouseBodyFill     = "#ECEFF4"
            MouseBodyStroke   = "#8B95A5"
            MouseDetailStroke = "#A0AAB8"
            AllowedAreaFill   = "#F8FAFC"
            AllowedAreaStroke = "#94A3B8"
            GridLineStroke    = "#CBD5E1"
            CenterLineStroke  = "#B6C2D1"
            RealSensorStroke  = "#334155"
            TrackBg           = "#CBD5E1"
            FocusStroke       = "#1D5FA7"
            ErrorText         = "#B42318"
            InputBg           = "#FFFFFF"
            DialDiagStroke    = "#94A3B8"
            DialRingStroke    = "#CBD5E1"
            ScrollThumb       = "#B8C2CE"
            ScrollThumbHover  = "#8B95A5"
        }
    }

    foreach ($k in $palette.Keys) {
        $color = [System.Windows.Media.ColorConverter]::ConvertFromString($palette[$k])
        $brush = New-Object System.Windows.Media.SolidColorBrush($color)
        $brush.Freeze()
        $script:Window.Resources[$k] = $brush.PSObject.BaseObject
    }
}

# --- Dial Rendering (340x340 logical space inside Viewbox; 2.0x ring = 224 px = ~66% of card) ---
function Update-Dial {
    $canvas = $script:DialCanvas
    $canvas.Children.Clear()

    $cx = 170.0
    $cy = 170.0
    $refRadius = 56.0

    $ringBrush = $script:Window.Resources["DialRingStroke"]
    $diagBrush = $script:Window.Resources["DialDiagStroke"]
    $accentBrush = $script:Window.Resources["DotFill"]
    $textPrimary = $script:Window.Resources["TextPrimary"]
    $textSecondary = $script:Window.Resources["TextSecondary"]
    $cardBg = $script:Window.Resources["CardBg"]

    # Reference circles at 0.5x, 1.0x, 2.0x
    $rings = @(
        @{ Scale = 0.5; Dash = $true },
        @{ Scale = 1.0; Dash = $false },
        @{ Scale = 2.0; Dash = $true }
    )
    foreach ($rg in $rings) {
        $rad = $refRadius * $rg.Scale
        $el = New-Object System.Windows.Shapes.Ellipse
        $el.Width = $rad * 2.0
        $el.Height = $rad * 2.0
        $el.Stroke = $ringBrush
        $el.StrokeThickness = 1.0
        $el.Fill = [System.Windows.Media.Brushes]::Transparent
        if ($rg.Dash) {
            $da = New-Object System.Windows.Media.DoubleCollection
            $da.Add(3.0)
            $da.Add(3.0)
            $el.StrokeDashArray = $da
        }
        [System.Windows.Controls.Canvas]::SetLeft($el, $cx - $rad)
        [System.Windows.Controls.Canvas]::SetTop($el, $cy - $rad)
        [void]$canvas.Children.Add($el)
    }

    $m = [double]$script:MouseDpi
    if ($m -le 0.0) { $m = 1600.0 }
    $lVal = [double]$script:LeftDpi
    $rVal = [double]$script:RightDpi
    $uVal = [double]$script:UpDpi
    $dVal = [double]$script:DownDpi

    $ulVal = [Math]::Round([Math]::Sqrt((($lVal * $lVal) + ($uVal * $uVal)) / 2.0))
    $urVal = [Math]::Round([Math]::Sqrt((($rVal * $rVal) + ($uVal * $uVal)) / 2.0))
    $dlVal = [Math]::Round([Math]::Sqrt((($lVal * $lVal) + ($dVal * $dVal)) / 2.0))
    $drVal = [Math]::Round([Math]::Sqrt((($rVal * $rVal) + ($dVal * $dVal)) / 2.0))

    $invSqrt2 = 1.0 / [Math]::Sqrt(2.0)

    $arms = @(
        @{ Name = "Up";        Dx = 0.0;        Dy = -1.0;       Val = $uVal;  Main = $true },
        @{ Name = "Right";     Dx = 1.0;        Dy = 0.0;        Val = $rVal;  Main = $true },
        @{ Name = "Down";      Dx = 0.0;        Dy = 1.0;        Val = $dVal;  Main = $true },
        @{ Name = "Left";      Dx = -1.0;       Dy = 0.0;        Val = $lVal;  Main = $true },
        @{ Name = "UpRight";   Dx = $invSqrt2;  Dy = -$invSqrt2; Val = $urVal; Main = $false },
        @{ Name = "DownRight"; Dx = $invSqrt2;  Dy = $invSqrt2;  Val = $drVal; Main = $false },
        @{ Name = "DownLeft";  Dx = -$invSqrt2; Dy = $invSqrt2;  Val = $dlVal; Main = $false },
        @{ Name = "UpLeft";    Dx = -$invSqrt2; Dy = -$invSqrt2; Val = $ulVal; Main = $false }
    )

    $mainTips = New-Object System.Collections.Generic.List[object]

    foreach ($arm in $arms) {
        $ratio = $arm.Val / $m
        if ($ratio -lt 0.5) { $ratio = 0.5 }
        if ($ratio -gt 2.0) { $ratio = 2.0 }
        $armLen = $refRadius * $ratio

        $tipX = $cx + ($arm.Dx * $armLen)
        $tipY = $cy + ($arm.Dy * $armLen)

        # Anchor labels outside tip, pushed to at least radius 68 so adjacent labels never overlap at 0.5x
        $anchorRad = $armLen
        if ($anchorRad -lt 68.0) { $anchorRad = 68.0 }

        # Faint leader line when label anchor is further out than the arm tip
        if ($anchorRad -gt ($armLen + 6.0)) {
            $leader = New-Object System.Windows.Shapes.Line
            $leader.X1 = $tipX
            $leader.Y1 = $tipY
            $leader.X2 = $cx + ($arm.Dx * ($anchorRad - 2.0))
            $leader.Y2 = $cy + ($arm.Dy * ($anchorRad - 2.0))
            $leader.Stroke = $ringBrush
            $leader.StrokeThickness = 1.0
            $lda = New-Object System.Windows.Media.DoubleCollection
            $lda.Add(2.0)
            $lda.Add(2.0)
            $leader.StrokeDashArray = $lda
            [void]$canvas.Children.Add($leader)
        }

        # Arm line
        $line = New-Object System.Windows.Shapes.Line
        $line.X1 = $cx
        $line.Y1 = $cy
        $line.X2 = $tipX
        $line.Y2 = $tipY
        if ($arm.Main) {
            $line.Stroke = $accentBrush
            $line.StrokeThickness = 3.0
            $mainTips.Add([PSCustomObject]@{ Name = $arm.Name; X = $tipX; Y = $tipY })
        } else {
            $line.Stroke = $diagBrush
            $line.StrokeThickness = 1.6
            $ada = New-Object System.Windows.Media.DoubleCollection
            $ada.Add(4.0)
            $ada.Add(2.0)
            $line.StrokeDashArray = $ada
        }
        [void]$canvas.Children.Add($line)

        # Diagonal arm tip dot (main tip dots are drawn after all lines and labels)
        if (-not $arm.Main) {
            $dotSize = 5.0
            $dot = New-Object System.Windows.Shapes.Ellipse
            $dot.Width = $dotSize
            $dot.Height = $dotSize
            $dot.Fill = $diagBrush
            [System.Windows.Controls.Canvas]::SetLeft($dot, $tipX - ($dotSize / 2.0))
            [System.Windows.Controls.Canvas]::SetTop($dot, $tipY - ($dotSize / 2.0))
            [void]$canvas.Children.Add($dot)
        }

        # Label positioned tightly outside the anchor point without clipping 340x340 canvas
        $anchorX = $cx + ($arm.Dx * $anchorRad)
        $anchorY = $cy + ($arm.Dy * $anchorRad)
        $valInt = [int][Math]::Round($arm.Val)

        $sp = New-Object System.Windows.Controls.StackPanel
        $align = [System.Windows.TextAlignment]::Center

        if ($arm.Main) {
            $boxW = 54.0
            $boxH = 34.0
            if ($arm.Name -eq "Right") {
                $align = [System.Windows.TextAlignment]::Left
                $lblLeft = $anchorX + 10.0
                $lblTop  = $anchorY - ($boxH / 2.0)
            } elseif ($arm.Name -eq "Left") {
                $align = [System.Windows.TextAlignment]::Right
                $lblLeft = $anchorX - 10.0 - $boxW
                $lblTop  = $anchorY - ($boxH / 2.0)
            } elseif ($arm.Name -eq "Up") {
                $lblLeft = $anchorX - ($boxW / 2.0)
                $lblTop  = $anchorY - 10.0 - $boxH
            } else {
                $lblLeft = $anchorX - ($boxW / 2.0)
                $lblTop  = $anchorY + 10.0
            }

            $sp.Width = $boxW
            $tbName = New-Object System.Windows.Controls.TextBlock
            $tbName.Text = $arm.Name
            $tbName.FontSize = 12.0
            $tbName.Foreground = $textSecondary
            $tbName.TextAlignment = $align
            [void]$sp.Children.Add($tbName)

            $tbVal = New-Object System.Windows.Controls.TextBlock
            $tbVal.Text = $valInt.ToString($script:InvCulture)
            $tbVal.FontSize = 14.5
            $tbVal.FontWeight = [System.Windows.FontWeights]::SemiBold
            $tbVal.Foreground = $textPrimary
            $tbVal.TextAlignment = $align
            [void]$sp.Children.Add($tbVal)
        } else {
            $boxW = 52.0
            $boxH = 30.0
            if ($arm.Dx -gt 0.0) {
                $align = [System.Windows.TextAlignment]::Left
                $lblLeft = $anchorX + 5.0
            } else {
                $align = [System.Windows.TextAlignment]::Right
                $lblLeft = $anchorX - 5.0 - $boxW
            }
            if ($arm.Dy -lt 0.0) {
                $lblTop = $anchorY - 3.0 - $boxH
            } else {
                $lblTop = $anchorY + 3.0
            }

            $sp.Width = $boxW
            $tbVal = New-Object System.Windows.Controls.TextBlock
            $tbVal.Text = $valInt.ToString($script:InvCulture)
            $tbVal.FontSize = 13.0
            $tbVal.Foreground = $textSecondary
            $tbVal.TextAlignment = $align
            [void]$sp.Children.Add($tbVal)

            $tbAuto = New-Object System.Windows.Controls.TextBlock
            $tbAuto.Text = "auto"
            $tbAuto.FontSize = 10.5
            $tbAuto.Foreground = $textSecondary
            $tbAuto.TextAlignment = $align
            [void]$sp.Children.Add($tbAuto)
        }

        [System.Windows.Controls.Canvas]::SetLeft($sp, $lblLeft)
        [System.Windows.Controls.Canvas]::SetTop($sp, $lblTop)
        [void]$canvas.Children.Add($sp)
    }

    # Determine which handle (if any) shows the hover/drag ring
    $activeHandle = ""
    if (-not [string]::IsNullOrEmpty($script:DialDrag)) {
        $activeHandle = $script:DialDrag
    } elseif (-not [string]::IsNullOrEmpty($script:DialHover)) {
        $activeHandle = $script:DialHover
    }

    # Main tip dots drawn after all arm lines and labels, just before the knob
    foreach ($tip in $mainTips) {
        if ($activeHandle -eq $tip.Name) {
            $ring = New-Object System.Windows.Shapes.Ellipse
            $ring.Width = 26.0
            $ring.Height = 26.0
            $ring.Stroke = $accentBrush
            $ring.StrokeThickness = 1.5
            $ring.Opacity = 0.6
            $ring.Fill = $null
            [System.Windows.Controls.Canvas]::SetLeft($ring, $tip.X - 13.0)
            [System.Windows.Controls.Canvas]::SetTop($ring, $tip.Y - 13.0)
            [void]$canvas.Children.Add($ring)
        }

        $dot = New-Object System.Windows.Shapes.Ellipse
        $dot.Width = 14.0
        $dot.Height = 14.0
        $dot.Fill = $accentBrush
        $dot.Stroke = $cardBg
        $dot.StrokeThickness = 2.0
        [System.Windows.Controls.Canvas]::SetLeft($dot, $tip.X - 7.0)
        [System.Windows.Controls.Canvas]::SetTop($dot, $tip.Y - 7.0)
        [void]$canvas.Children.Add($dot)
    }

    # Fixed 4 px pivot dot at centre
    $pivotDot = New-Object System.Windows.Shapes.Ellipse
    $pivotDot.Width = 4.0
    $pivotDot.Height = 4.0
    $pivotDot.Fill = $diagBrush
    [System.Windows.Controls.Canvas]::SetLeft($pivotDot, $cx - 2.0)
    [System.Windows.Controls.Canvas]::SetTop($pivotDot, $cy - 2.0)
    [void]$canvas.Children.Add($pivotDot)

    # Joystick knob position and stem line
    $knobX = $cx + ($refRadius * (Get-PullOffset -plus $rVal -minus $lVal))
    $knobY = $cy - ($refRadius * (Get-PullOffset -plus $uVal -minus $dVal))

    if ([Math]::Abs($knobX - $cx) -gt 0.01 -or [Math]::Abs($knobY - $cy) -gt 0.01) {
        $stem = New-Object System.Windows.Shapes.Line
        $stem.X1 = $cx
        $stem.Y1 = $cy
        $stem.X2 = $knobX
        $stem.Y2 = $knobY
        $stem.Stroke = $textPrimary
        $stem.StrokeThickness = 2.0
        [void]$canvas.Children.Add($stem)
    }

    if ($activeHandle -eq "Knob") {
        $knobRing = New-Object System.Windows.Shapes.Ellipse
        $knobRing.Width = 32.0
        $knobRing.Height = 32.0
        $knobRing.Stroke = $accentBrush
        $knobRing.StrokeThickness = 1.5
        $knobRing.Opacity = 0.6
        $knobRing.Fill = $null
        [System.Windows.Controls.Canvas]::SetLeft($knobRing, $knobX - 16.0)
        [System.Windows.Controls.Canvas]::SetTop($knobRing, $knobY - 16.0)
        [void]$canvas.Children.Add($knobRing)
    }

    # 20 px knob drawn last
    $knob = New-Object System.Windows.Shapes.Ellipse
    $knob.Width = 20.0
    $knob.Height = 20.0
    $knob.Fill = $cardBg
    $knob.Stroke = $textPrimary
    $knob.StrokeThickness = 2.5
    [System.Windows.Controls.Canvas]::SetLeft($knob, $knobX - 10.0)
    [System.Windows.Controls.Canvas]::SetTop($knob, $knobY - 10.0)
    [void]$canvas.Children.Add($knob)
}

# --- UI Update & Validation Functions ---
function Format-SpeedPercent {
    param([double]$mult)
    $pct = ($mult - 1.0) * 100.0
    if ([Math]::Abs($pct) -lt 0.05) {
        return "same"
    } elseif ($pct -gt 0.0) {
        return (Format-Invariant -fmt "{0:0.#}% faster" -argList @($pct))
    } else {
        return (Format-Invariant -fmt "{0:0.#}% slower" -argList @([Math]::Abs($pct)))
    }
}

function Switch-Tab {
    param([string]$tabName)
    $script:ActiveTab = $tabName
    $vis = [System.Windows.Visibility]::Visible
    $col = [System.Windows.Visibility]::Collapsed
    if ($tabName -eq "directions") {
        $script:DrawingCard.Visibility = $col
        $script:DialCard.Visibility = $vis
        $script:SensorSlidersCard.Visibility = $col
        $script:DirectionsCard.Visibility = $vis
        $script:CentreButton.Visibility = $col
        $script:SensorNoteText.Visibility = $col
        $script:DirectionsNoteText.Visibility = $vis
    } else {
        $script:DrawingCard.Visibility = $vis
        $script:DialCard.Visibility = $col
        $script:SensorSlidersCard.Visibility = $vis
        $script:DirectionsCard.Visibility = $col
        $script:CentreButton.Visibility = $vis
        $script:SensorNoteText.Visibility = $vis
        $script:DirectionsNoteText.Visibility = $col
    }
}

function Update-ButtonsEnabled {
    $canAct = $script:DriverAvailable -and (-not $script:IsApplying) -and (-not $script:HasValidationError)
    $script:TryButton.IsEnabled = $canAct
    $script:OffButton.IsEnabled = $canAct
    $script:KeepButton.IsEnabled = $canAct
    $script:StopKeepingButton.IsEnabled = $canAct
    $script:FlickTestButton.IsEnabled = $canAct
}

function Update-KeptDisplay {
    $script:KeptProfile = Get-KeptProfile
    if ($null -ne $script:KeptProfile -and (-not (Test-IsZeroShift -profile $script:KeptProfile))) {
        $desc = Format-ProfileDescription -profile $script:KeptProfile -reach $script:KeptReach -savedInputs $script:KeptInputs
        $script:KeptText.Text = "Kept: $desc"
        $script:KeptPanel.Visibility = [System.Windows.Visibility]::Visible
    } else {
        $script:KeptPanel.Visibility = [System.Windows.Visibility]::Collapsed
    }
}

function Update-StatusDisplay {
    if ($script:IsApplying) {
        $script:ChooseFolderButton.Visibility = [System.Windows.Visibility]::Collapsed
        $script:StatusText.Foreground = $script:Window.Resources["TextPrimary"]
        $script:StatusText.Text = "Applying to Raw Accel..."
        return
    }
    if (-not $script:DriverAvailable) {
        $script:ChooseFolderButton.Visibility = [System.Windows.Visibility]::Visible
        $script:StatusText.Foreground = $script:Window.Resources["ErrorText"]
        $script:StatusText.Text = $script:DriverError
        return
    }
    $script:ChooseFolderButton.Visibility = [System.Windows.Visibility]::Collapsed
    if ($script:LastError) {
        $script:StatusText.Foreground = $script:Window.Resources["ErrorText"]
        $script:StatusText.Text = $script:LastError
        return
    }

    $script:StatusText.Foreground = $script:Window.Resources["TextPrimary"]
    $liveDesc = Format-ProfileDescription -profile $script:LiveProfile -reach $script:LiveReach -savedInputs $script:LiveInputs

    if ($script:HasValidationError) {
        $script:StatusText.Text = "Live now: $liveDesc  -  Fix invalid input"
        return
    }

    $previewVals = Get-ComboValues -fwd $script:Fwd -side $script:Side -reach $script:Reach -mouseDpi $script:MouseDpi -left $script:LeftDpi -right $script:RightDpi -up $script:UpDpi -down $script:DownDpi
    $matchesLive = Test-ValuesMatch -actual $script:LiveProfile -expected $previewVals -tol 0.01

    if ($matchesLive) {
        $script:StatusText.Text = "Live now: $liveDesc"
    } else {
        $script:StatusText.Text = "Live now: $liveDesc  -  Not applied yet"
    }
}

function Set-BoxError {
    param(
        $errorBlock,
        [string]$message
    )
    if ([string]::IsNullOrEmpty($message)) {
        $errorBlock.Text = ""
        $errorBlock.Visibility = [System.Windows.Visibility]::Collapsed
    } else {
        $errorBlock.Text = $message
        $errorBlock.Visibility = [System.Windows.Visibility]::Visible
    }
}

function Sync-DirectionTextBoxes {
    $script:UpdatingControls = $true
    try {
        $script:MouseDpiBox.Text = $script:MouseDpi.ToString($script:InvCulture)
        $script:LeftDpiBox.Text  = $script:LeftDpi.ToString($script:InvCulture)
        $script:RightDpiBox.Text = $script:RightDpi.ToString($script:InvCulture)
        $script:UpDpiBox.Text    = $script:UpDpi.ToString($script:InvCulture)
        $script:DownDpiBox.Text  = $script:DownDpi.ToString($script:InvCulture)
    } finally {
        $script:UpdatingControls = $false
    }
    Set-BoxError -errorBlock $script:MouseDpiErrorText -message ""
    Set-BoxError -errorBlock $script:LeftErrorText     -message ""
    Set-BoxError -errorBlock $script:RightErrorText    -message ""
    Set-BoxError -errorBlock $script:UpErrorText       -message ""
    Set-BoxError -errorBlock $script:DownErrorText     -message ""
    $script:HasValidationError = $false
}

function Validate-DirectionBoxes {
    param([bool]$updateRatios = $true)
    $anyErr = $false

    $mVal = 0
    if (-not (Try-ParseIntInvariant -text $script:MouseDpiBox.Text -outVal ([ref]$mVal)) -or $mVal -lt 200 -or $mVal -gt 32000) {
        Set-BoxError -errorBlock $script:MouseDpiErrorText -message "Enter a whole number from 200 to 32000."
        $anyErr = $true
    } else {
        Set-BoxError -errorBlock $script:MouseDpiErrorText -message ""
    }

    $refM = $script:MouseDpi
    if (-not $anyErr) { $refM = $mVal }
    $minD = [int][Math]::Ceiling(0.5 * $refM)
    $maxD = [int][Math]::Floor(2.0 * $refM)
    $rangeMsg = "Enter a whole number from $minD to $maxD (0.5x to 2x of Mouse DPI)."

    $boxes = @(
        @{ Box = $script:LeftDpiBox;  Err = $script:LeftErrorText;  Key = "Left" },
        @{ Box = $script:RightDpiBox; Err = $script:RightErrorText; Key = "Right" },
        @{ Box = $script:UpDpiBox;    Err = $script:UpErrorText;    Key = "Up" },
        @{ Box = $script:DownDpiBox;  Err = $script:DownErrorText;  Key = "Down" }
    )
    $parsedDirs = @{}
    foreach ($b in $boxes) {
        $v = 0
        if (-not (Try-ParseIntInvariant -text $b.Box.Text -outVal ([ref]$v)) -or $v -lt $minD -or $v -gt $maxD) {
            Set-BoxError -errorBlock $b.Err -message $rangeMsg
            $anyErr = $true
        } else {
            Set-BoxError -errorBlock $b.Err -message ""
            $parsedDirs[$b.Key] = $v
        }
    }

    $script:HasValidationError = $anyErr
    if (-not $anyErr) {
        $script:LeftDpi  = $parsedDirs["Left"]
        $script:RightDpi = $parsedDirs["Right"]
        $script:UpDpi    = $parsedDirs["Up"]
        $script:DownDpi  = $parsedDirs["Down"]
        if ($updateRatios) {
            Sync-DirRatiosFromDpi
        }
    }
    Update-ButtonsEnabled
    if (-not $anyErr) {
        Update-PreviewUI -skipDirectionTextSync $true
    } else {
        Update-StatusDisplay
    }
}

function Update-PreviewUI {
    param([bool]$skipDirectionTextSync = $false)

    $script:UpdatingControls = $true
    try {
        $script:FwdSlider.Value = [double]$script:Fwd
        $script:SideSlider.Value = [double]$script:Side
        $script:ReachSlider.Value = [double]$script:Reach
    } finally {
        $script:UpdatingControls = $false
    }

    if (-not $skipDirectionTextSync) {
        Sync-DirectionTextBoxes
    }

    # Slider text values in words
    if ($script:Fwd -gt 0) {
        $script:FwdValueText.Text = "$($script:Fwd) mm forward"
    } elseif ($script:Fwd -lt 0) {
        $script:FwdValueText.Text = "$([Math]::Abs($script:Fwd)) mm back"
    } else {
        $script:FwdValueText.Text = "0 mm (centre)"
    }

    if ($script:Side -gt 0) {
        $script:SideValueText.Text = "$($script:Side) mm right"
    } elseif ($script:Side -lt 0) {
        $script:SideValueText.Text = "$([Math]::Abs($script:Side)) mm left"
    } else {
        $script:SideValueText.Text = "0 mm (centre)"
    }

    $script:ReachValueText.Text = "$($script:Reach) mm"

    # Update drawing dot, connecting line, and distance badge
    $dotX = $script:CenterX + ($script:Side * $script:PxPerMm)
    $dotY = $script:CenterY - ($script:Fwd * $script:PxPerMm)

    [System.Windows.Controls.Canvas]::SetLeft($script:VirtualDot, $dotX - 18.0)
    [System.Windows.Controls.Canvas]::SetTop($script:VirtualDot, $dotY - 18.0)

    $script:OffsetLine.X1 = $script:CenterX
    $script:OffsetLine.Y1 = $script:CenterY
    $script:OffsetLine.X2 = $dotX
    $script:OffsetLine.Y2 = $dotY

    $distMm = [Math]::Sqrt(($script:Fwd * $script:Fwd) + ($script:Side * $script:Side))
    if ($distMm -lt 0.05) {
        $script:DistanceBadge.Visibility = [System.Windows.Visibility]::Collapsed
    } else {
        $script:DistanceText.Text = (Format-Invariant -fmt "{0:0.#} mm" -argList @($distMm))
        $midX = ($script:CenterX + $dotX) / 2.0
        $midY = ($script:CenterY + $dotY) / 2.0
        if ($script:Side -ge 0) {
            [System.Windows.Controls.Canvas]::SetLeft($script:DistanceBadge, $midX + 8.0)
        } else {
            [System.Windows.Controls.Canvas]::SetLeft($script:DistanceBadge, $midX - 48.0)
        }
        [System.Windows.Controls.Canvas]::SetTop($script:DistanceBadge, $midY - 10.0)
        $script:DistanceBadge.Visibility = [System.Windows.Visibility]::Visible
    }

    # Update 8-arm dial
    Update-Dial

    # Update "What changes" box (sensor shift + direction DPI combined)
    $vals = Get-ComboValues -fwd $script:Fwd -side $script:Side -reach $script:Reach -mouseDpi $script:MouseDpi -left $script:LeftDpi -right $script:RightDpi -up $script:UpDpi -down $script:DownDpi
    $k = $vals.K
    $mL = [double]$script:LeftDpi  / [double]$script:MouseDpi
    $mR = [double]$script:RightDpi / [double]$script:MouseDpi
    $mU = [double]$script:UpDpi    / [double]$script:MouseDpi
    $mD = [double]$script:DownDpi  / [double]$script:MouseDpi

    $script:LeftSpeedText.Text  = "Left: $(Format-SpeedPercent -mult ($k * $mL))"
    $script:RightSpeedText.Text = "Right: $(Format-SpeedPercent -mult ($k * $mR))"
    $script:UpSpeedText.Text    = "Up: $(Format-SpeedPercent -mult $mU)"
    $script:DownSpeedText.Text  = "Down: $(Format-SpeedPercent -mult $mD)"

    $absTilt = [Math]::Abs($vals.Tilt)
    if ($absTilt -lt 0.05) {
        $script:SwipeTiltText.Text = "Swipe tilt: 0.0 degrees"
    } elseif ($vals.Tilt -gt 0.0) {
        $script:SwipeTiltText.Text = (Format-Invariant -fmt "Swipe tilt: {0:0.0} degrees (down when moving right)" -argList @($absTilt))
    } else {
        $script:SwipeTiltText.Text = (Format-Invariant -fmt "Swipe tilt: {0:0.0} degrees (up when moving right)" -argList @($absTilt))
    }

    # Refresh kept description and status line
    if ($script:KeptPanel.Visibility -eq [System.Windows.Visibility]::Visible -and $null -ne $script:KeptProfile) {
        $desc = Format-ProfileDescription -profile $script:KeptProfile -reach $script:KeptReach -savedInputs $script:KeptInputs
        $script:KeptText.Text = "Kept: $desc"
    }
    Update-ButtonsEnabled
    Update-StatusDisplay
}

function Set-PreviewFromCanvasPoint {
    param([System.Windows.Point]$pt)
    $newSide = Clamp-Int (($pt.X - $script:CenterX) / $script:PxPerMm) -20 20
    $newFwd  = Clamp-Int (($script:CenterY - $pt.Y) / $script:PxPerMm) -30 30
    if ($newSide -ne $script:Side -or $newFwd -ne $script:Fwd) {
        $script:Side = $newSide
        $script:Fwd = $newFwd
        $script:LastError = $null
        Update-PreviewUI -skipDirectionTextSync $true
    }
}

function Get-DialHandlePositions {
    $cx = 170.0
    $cy = 170.0
    $refRadius = 56.0
    $m = [double]$script:MouseDpi
    if ($m -le 0.0) { $m = 1600.0 }

    $rUp = [double]$script:UpDpi / $m
    if ($rUp -lt 0.5) { $rUp = 0.5 }
    if ($rUp -gt 2.0) { $rUp = 2.0 }

    $rRight = [double]$script:RightDpi / $m
    if ($rRight -lt 0.5) { $rRight = 0.5 }
    if ($rRight -gt 2.0) { $rRight = 2.0 }

    $rDown = [double]$script:DownDpi / $m
    if ($rDown -lt 0.5) { $rDown = 0.5 }
    if ($rDown -gt 2.0) { $rDown = 2.0 }

    $rLeft = [double]$script:LeftDpi / $m
    if ($rLeft -lt 0.5) { $rLeft = 0.5 }
    if ($rLeft -gt 2.0) { $rLeft = 2.0 }

    $knobX = $cx + ($refRadius * (Get-PullOffset -plus ([double]$script:RightDpi) -minus ([double]$script:LeftDpi)))
    $knobY = $cy - ($refRadius * (Get-PullOffset -plus ([double]$script:UpDpi) -minus ([double]$script:DownDpi)))

    return @{
        Up    = [PSCustomObject]@{ X = $cx;                    Y = $cy - ($refRadius * $rUp) }
        Right = [PSCustomObject]@{ X = $cx + ($refRadius * $rRight); Y = $cy }
        Down  = [PSCustomObject]@{ X = $cx;                    Y = $cy + ($refRadius * $rDown) }
        Left  = [PSCustomObject]@{ X = $cx - ($refRadius * $rLeft);  Y = $cy }
        Knob  = [PSCustomObject]@{ X = $knobX;                 Y = $knobY }
    }
}

function Get-DialHandleAt {
    param([System.Windows.Point]$pt)
    $pos = Get-DialHandlePositions

    $bestTip = ""
    $bestTipDist = [double]::PositiveInfinity
    foreach ($name in @("Up", "Right", "Down", "Left")) {
        $p = $pos[$name]
        $dx = $pt.X - $p.X
        $dy = $pt.Y - $p.Y
        $d = [Math]::Sqrt(($dx * $dx) + ($dy * $dy))
        if ($d -le 14.0 -and $d -lt $bestTipDist) {
            $bestTip = $name
            $bestTipDist = $d
        }
    }

    $kp = $pos["Knob"]
    $kdx = $pt.X - $kp.X
    $kdy = $pt.Y - $kp.Y
    $knobDist = [Math]::Sqrt(($kdx * $kdx) + ($kdy * $kdy))
    $knobHit = ($knobDist -le 16.0)

    if (-not [string]::IsNullOrEmpty($bestTip) -and $knobHit) {
        if ($knobDist -lt $bestTipDist) {
            return "Knob"
        }
        return $bestTip
    }
    if (-not [string]::IsNullOrEmpty($bestTip)) {
        return $bestTip
    }
    if ($knobHit) {
        return "Knob"
    }
    return ""
}

function Start-DialDrag {
    param([System.Windows.Point]$pt)
    $handle = Get-DialHandleAt -pt $pt
    if ([string]::IsNullOrEmpty($handle)) {
        return $false
    }
    $pos = Get-DialHandlePositions
    $hp = $pos[$handle]
    $script:DialDrag = $handle
    $script:DialDragStart = $pt
    $script:DialGrabOffsetX = $pt.X - $hp.X
    $script:DialGrabOffsetY = $pt.Y - $hp.Y
    $script:DialStartLeft  = [int]$script:LeftDpi
    $script:DialStartRight = [int]$script:RightDpi
    $script:DialStartUp    = [int]$script:UpDpi
    $script:DialStartDown  = [int]$script:DownDpi
    Update-Dial
    return $true
}

function Move-DialDrag {
    param([System.Windows.Point]$pt)
    if ([string]::IsNullOrEmpty($script:DialDrag) -or $null -eq $script:DialDragStart) {
        return
    }

    $cx = 170.0
    $cy = 170.0
    $refRadius = 56.0

    $newLeft  = [int]$script:LeftDpi
    $newRight = [int]$script:RightDpi
    $newUp    = [int]$script:UpDpi
    $newDown  = [int]$script:DownDpi

    if ($script:DialDrag -eq "Knob") {
        if ([Math]::Abs($pt.X - $script:DialDragStart.X) -lt 3.0) {
            $newRight = $script:DialStartRight
            $newLeft  = $script:DialStartLeft
        } else {
            $offsetX = ($pt.X - $script:DialGrabOffsetX - $cx) / $refRadius
            if ([Math]::Abs($offsetX * $refRadius) -lt 4.0) {
                $offsetX = 0.0
            }
            $pairH = Get-PullPair -startPlus $script:DialStartRight -startMinus $script:DialStartLeft -offset $offsetX -mouseDpi $script:MouseDpi
            $newRight = [int]$pairH.Plus
            $newLeft  = [int]$pairH.Minus
        }

        if ([Math]::Abs($pt.Y - $script:DialDragStart.Y) -lt 3.0) {
            $newUp   = $script:DialStartUp
            $newDown = $script:DialStartDown
        } else {
            $offsetY = ($cy - ($pt.Y - $script:DialGrabOffsetY)) / $refRadius
            if ([Math]::Abs($offsetY * $refRadius) -lt 4.0) {
                $offsetY = 0.0
            }
            $pairV = Get-PullPair -startPlus $script:DialStartUp -startMinus $script:DialStartDown -offset $offsetY -mouseDpi $script:MouseDpi
            $newUp   = [int]$pairV.Plus
            $newDown = [int]$pairV.Minus
        }
    } else {
        $dx = 0.0
        $dy = 0.0
        $startVal = [int]$script:MouseDpi
        switch ($script:DialDrag) {
            "Right" { $dx =  1.0; $dy =  0.0; $startVal = $script:DialStartRight }
            "Left"  { $dx = -1.0; $dy =  0.0; $startVal = $script:DialStartLeft }
            "Up"    { $dx =  0.0; $dy = -1.0; $startVal = $script:DialStartUp }
            "Down"  { $dx =  0.0; $dy =  1.0; $startVal = $script:DialStartDown }
        }

        $moveAlong = (($pt.X - $script:DialDragStart.X) * $dx) + (($pt.Y - $script:DialDragStart.Y) * $dy)
        if ([Math]::Abs($moveAlong) -lt 2.0) {
            $val = $startVal
        } else {
            $adjX = $pt.X - $script:DialGrabOffsetX
            $adjY = $pt.Y - $script:DialGrabOffsetY
            $distAlong = (($adjX - $cx) * $dx) + (($adjY - $cy) * $dy)
            $ratio = $distAlong / $refRadius
            if ($ratio -lt 0.5) { $ratio = 0.5 }
            if ($ratio -gt 2.0) { $ratio = 2.0 }

            if ([Math]::Abs($ratio - 1.0) * $refRadius -lt 2.0) {
                $val = [int]$script:MouseDpi
            } else {
                $minD = [int][Math]::Ceiling(0.5 * $script:MouseDpi)
                $maxD = [int][Math]::Floor(2.0 * $script:MouseDpi)
                $rounded = [Math]::Round(([double]$script:MouseDpi * $ratio) / 10.0, [MidpointRounding]::AwayFromZero) * 10.0
                $val = Clamp-Int $rounded $minD $maxD
            }
        }

        switch ($script:DialDrag) {
            "Right" { $newRight = $val }
            "Left"  { $newLeft  = $val }
            "Up"    { $newUp    = $val }
            "Down"  { $newDown  = $val }
        }
    }

    if ($newLeft -ne $script:LeftDpi -or $newRight -ne $script:RightDpi -or $newUp -ne $script:UpDpi -or $newDown -ne $script:DownDpi) {
        $script:LeftDpi  = $newLeft
        $script:RightDpi = $newRight
        $script:UpDpi    = $newUp
        $script:DownDpi  = $newDown
        Sync-DirRatiosFromDpi
        $script:LastError = $null
        Set-BoxError -errorBlock $script:FlickHintText -message ""
        Update-PreviewUI
    }
}

function Stop-DialDrag {
    if (-not [string]::IsNullOrEmpty($script:DialDrag)) {
        $script:DialDrag = ""
        $script:DialDragStart = $null
        Update-Dial
    }
}

function Set-DialHover {
    param($pt = $null)
    if (-not [string]::IsNullOrEmpty($script:DialDrag)) {
        return
    }
    $h = ""
    if ($null -ne $pt) {
        $h = Get-DialHandleAt -pt $pt
    }
    if ($h -ne $script:DialHover) {
        $script:DialHover = $h
        Update-Dial
    }
    switch ($h) {
        "Knob"  { $script:DialCanvas.Cursor = [System.Windows.Input.Cursors]::SizeAll }
        "Left"  { $script:DialCanvas.Cursor = [System.Windows.Input.Cursors]::SizeWE }
        "Right" { $script:DialCanvas.Cursor = [System.Windows.Input.Cursors]::SizeWE }
        "Up"    { $script:DialCanvas.Cursor = [System.Windows.Input.Cursors]::SizeNS }
        "Down"  { $script:DialCanvas.Cursor = [System.Windows.Input.Cursors]::SizeNS }
        default { $script:DialCanvas.Cursor = [System.Windows.Input.Cursors]::Arrow }
    }
}

function Step-DirectionDpi {
    param(
        [string]$dir,
        [int]$delta
    )
    $minD = [int][Math]::Ceiling(0.5 * $script:MouseDpi)
    $maxD = [int][Math]::Floor(2.0 * $script:MouseDpi)
    switch ($dir) {
        "Left"  { $script:LeftDpi  = Clamp-Int ($script:LeftDpi  + $delta) $minD $maxD }
        "Right" { $script:RightDpi = Clamp-Int ($script:RightDpi + $delta) $minD $maxD }
        "Up"    { $script:UpDpi    = Clamp-Int ($script:UpDpi    + $delta) $minD $maxD }
        "Down"  { $script:DownDpi  = Clamp-Int ($script:DownDpi  + $delta) $minD $maxD }
    }
    Sync-DirRatiosFromDpi
    $script:LastError = $null
    Set-BoxError -errorBlock $script:FlickHintText -message ""
    Update-PreviewUI
}

function Refresh-DriverState {
    if (-not (Test-RawAccelFolder -folder $script:RA)) {
        $script:DriverAvailable = $false
        $script:DriverError = "Raw Accel not found. Install it, then choose its folder."
        $script:LiveProfile = $null
        return
    }
    $activeRes = Get-ActiveProfile
    if ($activeRes.Ok) {
        $script:DriverAvailable = $true
        $script:DriverError = $null
        $script:LiveProfile = $activeRes.Profile
    } else {
        $script:DriverAvailable = $false
        $script:DriverError = [string]$activeRes.Error
        if ($script:RawAccelLoaded) { $script:DriverError += " Is the Raw Accel driver installed and the PC restarted?" }
        $script:LiveProfile = $null
    }
}

function Confirm-ReplaceCustomSettings {
    if ($script:ScreenshotPath) {
        return $true
    }
    if ($null -ne $script:LiveInputs) {
        return $true
    }
    $prof = $script:LiveProfile
    if ($null -eq $prof) {
        $activeRes = Get-ActiveProfile
        if ($activeRes.Ok) {
            $prof = $activeRes.Profile
            $script:LiveProfile = $prof
        }
    }
    if ($null -eq $prof) {
        return $true
    }
    $desc = Format-ProfileDescription -profile $prof -reach $script:LiveReach -savedInputs $script:LiveInputs
    if ($desc -ne "custom Raw Accel settings") {
        return $true
    }
    $ans = [System.Windows.MessageBox]::Show(
        $script:Window,
        "Your Raw Accel already has its own Output DPI, ratio or rotation. This app will replace those five values. Continue?",
        "Sensor Position",
        [System.Windows.MessageBoxButton]::YesNo,
        [System.Windows.MessageBoxImage]::Warning
    )
    return ($ans -eq [System.Windows.MessageBoxResult]::Yes)
}

function Select-RawAccelFolder {
    if ($script:ScreenshotPath) {
        return
    }
    try {
        Add-Type -AssemblyName System.Windows.Forms -ErrorAction Stop
        if (-not ([System.Management.Automation.PSTypeName]"SensorPosWin32Owner").Type) {
            Add-Type -ReferencedAssemblies System.Windows.Forms -TypeDefinition @"
using System;
using System.Windows.Forms;
public class SensorPosWin32Owner : IWin32Window {
    private readonly IntPtr _handle;
    public SensorPosWin32Owner(IntPtr handle) { _handle = handle; }
    public IntPtr Handle { get { return _handle; } }
}
"@
        }
    } catch {
        $script:DriverAvailable = $false
        $script:DriverError = "Could not open folder picker: $($_.Exception.Message)"
        Update-ButtonsEnabled
        Update-StatusDisplay
        return
    }

    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.Description = "Choose your Raw Accel folder"
    $dlg.ShowNewFolderButton = $false
    if ((-not [string]::IsNullOrWhiteSpace($script:RA)) -and (Test-Path -LiteralPath $script:RA -PathType Container)) {
        $dlg.SelectedPath = $script:RA
    }

    $hwnd = (New-Object System.Windows.Interop.WindowInteropHelper($script:Window)).Handle
    $owner = New-Object SensorPosWin32Owner($hwnd)
    try {
        $res = $dlg.ShowDialog($owner)
    } finally {
        $picked = $dlg.SelectedPath
        $dlg.Dispose()
    }
    if ($res -ne [System.Windows.Forms.DialogResult]::OK) {
        return
    }

    if (-not (Test-RawAccelFolder -folder $picked)) {
        $missing = @(Get-RawAccelMissingFiles -folder $picked)
        if ($missing.Count -eq 1 -and $missing[0] -eq "settings.json") {
            $script:DriverError = "Open Raw Accel once and press Apply, then try again."
        } elseif ($missing.Count -gt 0) {
            $script:DriverError = "Selected folder is missing: $($missing -join ', ')."
        } else {
            $script:DriverError = "Raw Accel not found. Install it, then choose its folder."
        }
        $script:DriverAvailable = $false
        $script:LiveProfile = $null
        Update-ButtonsEnabled
        Update-StatusDisplay
        return
    }

    $script:RA = $picked
    $script:RawAccelPath = $picked
    $script:RawAccelLoadError = $null
    $script:LastError = $null
    Save-AppState
    Refresh-DriverState
    Update-KeptDisplay
    Update-ButtonsEnabled
    Update-PreviewUI
}

# --- Async Apply via writer.exe + DispatcherTimer ---
function Start-ApplyJson {
    param(
        [string]$jsonPath,
        $targetInputs,
        [bool]$refreshKept,
        [bool]$checkStartup = $false
    )
    if ($script:IsApplying) { return }

    $writerPath = Join-Path $script:RA "writer.exe"
    if (-not (Test-Path -LiteralPath $writerPath)) {
        $script:LastError = "Failed to apply: writer.exe not found in Raw Accel folder."
        Update-StatusDisplay
        return
    }

    $expectedVals = Get-ComboValues -fwd $targetInputs.fwd -side $targetInputs.side -reach $targetInputs.reach -mouseDpi $targetInputs.mouseDpi -left $targetInputs.left -right $targetInputs.right -up $targetInputs.up -down $targetInputs.down
    $script:LastError = $null
    Set-BoxError -errorBlock $script:FlickHintText -message ""
    $script:IsApplying = $true
    Update-ButtonsEnabled
    Update-StatusDisplay

    try {
        $arg = '"' + $jsonPath + '"'
        $proc = Start-Process -FilePath $writerPath -ArgumentList $arg -WindowStyle Hidden -PassThru
    } catch {
        $script:IsApplying = $false
        $script:LastError = "Failed to start writer.exe: $($_.Exception.Message)"
        Update-ButtonsEnabled
        Update-StatusDisplay
        return
    }

    $script:ApplyState = [PSCustomObject]@{
        Process      = $proc
        StartTime    = [DateTime]::UtcNow
        Expected     = $expectedVals
        RefreshKept  = $refreshKept
        CheckStartup = $checkStartup
        TargetInputs = $targetInputs
        ExitedAt     = $null
    }

    if ($null -eq $script:ApplyTimer) {
        $script:ApplyTimer = New-Object System.Windows.Threading.DispatcherTimer
        $script:ApplyTimer.Interval = [TimeSpan]::FromMilliseconds(200)
        $script:ApplyTimer.Add_Tick({
            if ($null -eq $script:ApplyState) {
                $script:ApplyTimer.Stop()
                return
            }

            $st = $script:ApplyState
            $elapsed = ([DateTime]::UtcNow - $st.StartTime).TotalSeconds

            if ($st.Process.HasExited) {
                if ($null -eq $st.ExitedAt) {
                    $st.ExitedAt = [DateTime]::UtcNow
                }
                $exitCode = 0
                try { $exitCode = $st.Process.ExitCode } catch { $exitCode = 0 }

                $activeRes = Get-ActiveProfile
                if ($activeRes.Ok -and (Test-ValuesMatch -actual $activeRes.Profile -expected $st.Expected -tol 0.01)) {
                    $script:ApplyTimer.Stop()
                    $script:ApplyState = $null
                    $script:IsApplying = $false
                    $script:LiveProfile = $activeRes.Profile
                    $script:LastError = $null
                    $script:LiveInputs = $st.TargetInputs
                    $script:LiveReach = [int]$st.TargetInputs.reach
                    if ($st.RefreshKept) {
                        $script:KeptInputs = $st.TargetInputs
                        $script:KeptReach = [int]$st.TargetInputs.reach
                    }
                    Save-AppState
                    if ($st.RefreshKept) {
                        Update-KeptDisplay
                    }
                    Update-ButtonsEnabled
                    Update-StatusDisplay
                    if ($st.CheckStartup -and (-not $script:ScreenshotPath)) {
                        $userStartup = [Environment]::GetFolderPath("Startup")
                        $commonStartup = [Environment]::GetFolderPath("CommonStartup")
                        if (-not (Test-StartupShortcut -raFolder $script:RA -folders @($userStartup, $commonStartup))) {
                            $ans = [System.Windows.MessageBox]::Show(
                                $script:Window,
                                "Raw Accel forgets its settings when Windows restarts. Add a shortcut to your Startup folder so your kept settings load at sign-in?",
                                "Sensor Position",
                                [System.Windows.MessageBoxButton]::YesNo,
                                [System.Windows.MessageBoxImage]::Question
                            )
                            if ($ans -eq [System.Windows.MessageBoxResult]::Yes) {
                                try {
                                    [void](New-StartupShortcut -raFolder $script:RA -folder $userStartup)
                                } catch {
                                    $script:LastError = "Could not add Startup shortcut: $($_.Exception.Message)"
                                    Update-StatusDisplay
                                }
                            }
                        }
                    }
                    return
                }

                if ($exitCode -ne 0) {
                    $script:ApplyTimer.Stop()
                    $script:ApplyState = $null
                    $script:IsApplying = $false
                    $script:LastError = "Failed to apply: writer.exe exited with code $exitCode."
                    Update-ButtonsEnabled
                    Update-StatusDisplay
                    return
                }

                $sinceExit = ([DateTime]::UtcNow - $st.ExitedAt).TotalSeconds
                if ($sinceExit -ge 1.0 -or $elapsed -ge 10.0) {
                    $script:ApplyTimer.Stop()
                    $script:ApplyState = $null
                    $script:IsApplying = $false
                    if (-not $activeRes.Ok) {
                        $script:LastError = "Failed to verify driver after applying: $($activeRes.Error)"
                    } else {
                        $script:LiveProfile = $activeRes.Profile
                        $script:LastError = "Failed to apply: driver settings did not match the requested values."
                    }
                    Update-ButtonsEnabled
                    Update-StatusDisplay
                    return
                }
            } elseif ($elapsed -ge 10.0) {
                $script:ApplyTimer.Stop()
                try { $st.Process.Kill() } catch {}
                $script:ApplyState = $null
                $script:IsApplying = $false
                $script:LastError = "Failed to apply: writer.exe timed out after 10 seconds."
                Update-ButtonsEnabled
                Update-StatusDisplay
                return
            }
        })
    }

    $script:ApplyTimer.Start()
}

# --- Flick Test Window ---
function Position-FlickCenter {
    $fs = $script:FlickState
    if ($null -eq $fs) { return }
    $w = $fs.TestCanvas.ActualWidth
    $h = $fs.TestCanvas.ActualHeight
    if ($w -lt 100) { $w = [System.Windows.SystemParameters]::PrimaryScreenWidth }
    if ($h -lt 100) { $h = [System.Windows.SystemParameters]::PrimaryScreenHeight }
    $fs.CenterX = $w / 2.0
    $fs.CenterY = $h / 2.0
    [System.Windows.Controls.Canvas]::SetLeft($fs.CenterDot, $fs.CenterX - 10.0)
    [System.Windows.Controls.Canvas]::SetTop($fs.CenterDot, $fs.CenterY - 10.0)
}

function Enter-FlickWaitingCenter {
    param([string]$hint)
    $fs = $script:FlickState
    if ($null -eq $fs) { return }
    $fs.DelayTimer.Stop()
    $fs.TimeoutTimer.Stop()
    $fs.Phase = "WaitingCenter"
    Position-FlickCenter
    $fs.CenterDot.Visibility = [System.Windows.Visibility]::Visible
    $fs.FlickTarget.Visibility = [System.Windows.Visibility]::Collapsed
    $shownNum = $fs.Completed + 1
    if ($shownNum -gt 40) { $shownNum = 40 }
    $fs.ProgressText.Text = "$shownNum of 40"
    $fs.TrialHintText.Text = $hint
}

function Show-FlickResults {
    $fs = $script:FlickState
    if ($null -eq $fs) { return }
    $fs.DelayTimer.Stop()
    $fs.TimeoutTimer.Stop()
    $fs.Phase = "Results"
    $fs.IntroPanel.Visibility = [System.Windows.Visibility]::Collapsed
    $fs.TestGrid.Visibility = [System.Windows.Visibility]::Collapsed
    $fs.ResultsPanel.Visibility = [System.Windows.Visibility]::Visible
    $fs.ResultsRows.Children.Clear()

    $ratioArrays = @{
        Left  = $fs.Ratios["Left"].ToArray()
        Right = $fs.Ratios["Right"].ToArray()
        Up    = $fs.Ratios["Up"].ToArray()
        Down  = $fs.Ratios["Down"].ToArray()
    }
    $sugg = Get-FlickSuggestion -ratios $ratioArrays -liveDpi $fs.LiveDirDpi
    $fs.Suggestion = $sugg

    if ($null -eq $sugg) {
        $tb = New-Object System.Windows.Controls.TextBlock
        $tb.Text = "Not enough clean flicks were recorded to make a suggestion (at least 6 valid flicks per direction are needed)."
        $tb.TextWrapping = [System.Windows.TextWrapping]::Wrap
        [void]$fs.ResultsRows.Children.Add($tb)
        $fs.UseNumbersBtn.IsEnabled = $false
        return
    }

    $fs.UseNumbersBtn.IsEnabled = $true
    $textPrimary = $script:Window.Resources["TextPrimary"]
    $textSecondary = $script:Window.Resources["TextSecondary"]
    $borderBrush = $script:Window.Resources["BorderBrushKey"]

    $rawMap = @{}
    foreach ($d in @("Left", "Right", "Up", "Down")) {
        $rawMap[$d] = 1.0 / [double]$sugg[$d].Median
    }
    $geoMean = [Math]::Pow($rawMap["Left"] * $rawMap["Right"] * $rawMap["Up"] * $rawMap["Down"], 0.25)

    foreach ($d in @("Left", "Right", "Up", "Down")) {
        $info = $sugg[$d]
        $curDpi = [int]$fs.LiveDirDpi[$d]
        $sugDpi = [int]$info.Suggested

        $rel = $rawMap[$d] / $geoMean
        $pct = [int][Math]::Round([Math]::Abs((1.0 / $rel) - 1.0) * 100.0)
        if ((-not $info.Clear) -or ($pct -eq 0)) {
            $biasText = "${d}: no clear bias"
        } elseif ($rel -lt 1.0) {
            $biasText = "${d}: lands ${pct}% too far compared with your average"
        } else {
            $biasText = "${d}: lands ${pct}% too short compared with your average"
        }

        $rowBorder = New-Object System.Windows.Controls.Border
        $rowBorder.BorderBrush = $borderBrush
        $rowBorder.BorderThickness = New-Object System.Windows.Thickness(0, 0, 0, 1)
        $rowBorder.Padding = New-Object System.Windows.Thickness(0, 8, 0, 8)

        $rowGrid = New-Object System.Windows.Controls.Grid
        $c1 = New-Object System.Windows.Controls.ColumnDefinition
        $c1.Width = New-Object System.Windows.GridLength(1, [System.Windows.GridUnitType]::Star)
        $c2 = New-Object System.Windows.Controls.ColumnDefinition
        $c2.Width = [System.Windows.GridLength]::Auto
        [void]$rowGrid.ColumnDefinitions.Add($c1)
        [void]$rowGrid.ColumnDefinitions.Add($c2)

        $tbBias = New-Object System.Windows.Controls.TextBlock
        $tbBias.Text = $biasText
        $tbBias.FontWeight = [System.Windows.FontWeights]::SemiBold
        $tbBias.Foreground = $textPrimary
        $tbBias.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
        [System.Windows.Controls.Grid]::SetColumn($tbBias, 0)

        $tbDpi = New-Object System.Windows.Controls.TextBlock
        $tbDpi.Text = "Current $curDpi  ->  Suggested $sugDpi DPI"
        $tbDpi.Foreground = $textSecondary
        $tbDpi.VerticalAlignment = [System.Windows.VerticalAlignment]::Center
        $tbDpi.Margin = New-Object System.Windows.Thickness(14, 0, 0, 0)
        [System.Windows.Controls.Grid]::SetColumn($tbDpi, 1)

        [void]$rowGrid.Children.Add($tbBias)
        [void]$rowGrid.Children.Add($tbDpi)
        $rowBorder.Child = $rowGrid
        [void]$fs.ResultsRows.Children.Add($rowBorder)
    }
}

function Show-FlickTest {
    param(
        [string]$ScreenshotMode = "",
        [string]$ScreenshotOut = ""
    )

    $liveDirDpi = $null
    if (-not [string]::IsNullOrEmpty($ScreenshotMode)) {
        $liveDirDpi = @{
            Left  = [int]$script:LeftDpi
            Right = [int]$script:RightDpi
            Up    = [int]$script:UpDpi
            Down  = [int]$script:DownDpi
        }
    } else {
        $activeRes = Get-ActiveProfile
        if (-not $activeRes.Ok) {
            $script:DriverAvailable = $false
            $script:DriverError = [string]$activeRes.Error
        if ($script:RawAccelLoaded) { $script:DriverError += " Is the Raw Accel driver installed and the PC restarted?" }
            Update-ButtonsEnabled
            Update-StatusDisplay
            return
        }
        $script:LiveProfile = $activeRes.Profile

        # Determine whether flick test is allowed and what live direction DPIs are active
        if ($null -ne $script:LiveInputs) {
            try {
                $exp = Get-ComboValues -fwd ([double]$script:LiveInputs.fwd) -side ([double]$script:LiveInputs.side) -reach ([double]$script:LiveInputs.reach) -mouseDpi ([double]$script:LiveInputs.mouseDpi) -left ([double]$script:LiveInputs.left) -right ([double]$script:LiveInputs.right) -up ([double]$script:LiveInputs.up) -down ([double]$script:LiveInputs.down)
                if (Test-ValuesMatch -actual $script:LiveProfile -expected $exp -tol 0.01) {
                    $liveDirDpi = @{
                        Left  = [int]$script:LiveInputs.left
                        Right = [int]$script:LiveInputs.right
                        Up    = [int]$script:LiveInputs.up
                        Down  = [int]$script:LiveInputs.down
                    }
                }
            } catch {
                $liveDirDpi = $null
            }
        }
        if ($null -eq $liveDirDpi) {
            if ((Test-IsZeroShift -profile $script:LiveProfile) -or (Test-IsPureShift -profile $script:LiveProfile)) {
                $liveDirDpi = @{
                    Left  = [int]$script:MouseDpi
                    Right = [int]$script:MouseDpi
                    Up    = [int]$script:MouseDpi
                    Down  = [int]$script:MouseDpi
                }
            }
        }

        if ($null -eq $liveDirDpi) {
            $msg = "Press Try it or Turn all off first"
            Set-BoxError -errorBlock $script:FlickHintText -message $msg
            $script:LastError = $msg
            Update-StatusDisplay
            return
        }

        Set-BoxError -errorBlock $script:FlickHintText -message ""
        $script:LastError = $null
        Update-StatusDisplay
    }

    $flickXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Flick Test"
        WindowStyle="None"
        WindowState="Maximized"
        ResizeMode="NoResize"
        Topmost="True"
        FontFamily="Segoe UI"
        FontSize="13"
        UseLayoutRounding="True"
        SnapsToDevicePixels="True"
        Background="{DynamicResource WindowBg}"
        Foreground="{DynamicResource TextPrimary}">
    <Grid x:Name="FlickRoot" Background="{DynamicResource WindowBg}">
        <!-- Intro Panel -->
        <Border x:Name="IntroPanel"
                MaxWidth="520"
                HorizontalAlignment="Center"
                VerticalAlignment="Center"
                Background="{DynamicResource CardBg}"
                BorderBrush="{DynamicResource BorderBrushKey}"
                BorderThickness="1"
                CornerRadius="6"
                Padding="28,24">
            <StackPanel>
                <TextBlock Text="Flick test"
                           FontSize="20"
                           FontWeight="SemiBold"
                           Margin="0,0,0,12"/>
                <TextBlock Text="Flick to each target in one quick movement, then click it. 40 flicks, about 2 minutes. This is a rough test at Windows pointer speed, not your game sensitivity."
                           TextWrapping="Wrap"
                           LineHeight="20"
                           Margin="0,0,0,18"/>
                <TextBlock Text="Press Esc at any time to close."
                           FontSize="12"
                           Foreground="{DynamicResource TextSecondary}"
                           Margin="0,0,0,18"/>
                <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
                    <Button x:Name="IntroCloseBtn" Content="Close" Margin="0,0,10,0" Padding="16,8"/>
                    <Button x:Name="IntroStartBtn" Content="Start" Padding="18,8" FontWeight="SemiBold"/>
                </StackPanel>
            </StackPanel>
        </Border>

        <!-- Test Surface -->
        <Grid x:Name="TestGrid" Visibility="Collapsed">
            <Canvas x:Name="TestCanvas" Background="Transparent" ClipToBounds="True">
                <!-- Centre target -->
                <Ellipse x:Name="CenterDot"
                         Width="20" Height="20"
                         Fill="{DynamicResource CardBg}"
                         Stroke="{DynamicResource TextPrimary}"
                         StrokeThickness="2.5"
                         Cursor="Hand"
                         IsHitTestVisible="False"/>
                <!-- Flick target (36 px round) -->
                <Ellipse x:Name="FlickTarget"
                         Width="36" Height="36"
                         Fill="{DynamicResource AccentBg}"
                         Stroke="{DynamicResource CardBg}"
                         StrokeThickness="2"
                         Visibility="Collapsed"
                         IsHitTestVisible="False"/>
            </Canvas>

            <!-- Top HUD -->
            <StackPanel HorizontalAlignment="Center" VerticalAlignment="Top" Margin="0,20,0,0" IsHitTestVisible="False">
                <TextBlock x:Name="ProgressText"
                           Text="1 of 40"
                           FontSize="16"
                           FontWeight="SemiBold"
                           HorizontalAlignment="Center"/>
                <TextBlock x:Name="TrialHintText"
                           Text="Click the centre dot to begin"
                           FontSize="12"
                           Foreground="{DynamicResource TextSecondary}"
                           HorizontalAlignment="Center"
                           Margin="0,4,0,0"/>
            </StackPanel>

            <Button x:Name="TestCloseBtn"
                    Content="Close (Esc)"
                    HorizontalAlignment="Right"
                    VerticalAlignment="Top"
                    Margin="0,18,22,0"
                    Padding="12,6"/>
        </Grid>

        <!-- Results Panel -->
        <Border x:Name="ResultsPanel"
                MaxWidth="720"
                MinWidth="540"
                HorizontalAlignment="Center"
                VerticalAlignment="Center"
                Background="{DynamicResource CardBg}"
                BorderBrush="{DynamicResource BorderBrushKey}"
                BorderThickness="1"
                CornerRadius="6"
                Padding="28,24"
                Visibility="Collapsed">
            <StackPanel>
                <TextBlock Text="Flick test results"
                           FontSize="20"
                           FontWeight="SemiBold"
                           Margin="0,0,0,12"/>
                <StackPanel x:Name="ResultsRows" Margin="0,0,0,18"/>
                <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
                    <Button x:Name="ResultsCloseBtn" Content="Close" Margin="0,0,10,0" Padding="16,8"/>
                    <Button x:Name="UseNumbersBtn" Content="Use these numbers" Padding="18,8" FontWeight="SemiBold"/>
                </StackPanel>
            </StackPanel>
        </Border>
    </Grid>
</Window>
'@

    $fDoc = [xml]$flickXaml
    $fReader = New-Object System.Xml.XmlNodeReader $fDoc
    $fw = [Windows.Markup.XamlReader]::Load($fReader)
    if ([string]::IsNullOrEmpty($ScreenshotMode)) {
        $fw.Owner = $script:Window
    } else {
        $fw.WindowState = [System.Windows.WindowState]::Normal
        $fw.Width = 1920
        $fw.Height = 1080
        $fw.Topmost = $false
        $fw.ShowInTaskbar = $false
    }

    # Copy theme brushes and button styles from main window
    foreach ($resKey in @("WindowBg","CardBg","SubtleBg","BorderBrushKey","TextPrimary","TextSecondary","AccentBg","AccentHover","AccentPressed","AccentText","SecondaryBg","SecondaryHover","SecondaryPressed","DisabledBg","DisabledText","FocusStroke","ErrorText")) {
        if ($script:Window.Resources.Contains($resKey)) {
            $fw.Resources[$resKey] = $script:Window.Resources[$resKey]
        }
    }
    $primaryStyle = $script:Window.Resources["PrimaryButtonStyle"]
    $secondaryStyle = $script:Window.Resources["SecondaryButtonStyle"]

    $introPanel    = $fw.FindName("IntroPanel")
    $introStartBtn = $fw.FindName("IntroStartBtn")
    $introCloseBtn = $fw.FindName("IntroCloseBtn")
    $testGrid      = $fw.FindName("TestGrid")
    $testCanvas    = $fw.FindName("TestCanvas")
    $centerDot     = $fw.FindName("CenterDot")
    $flickTarget   = $fw.FindName("FlickTarget")
    $progressText  = $fw.FindName("ProgressText")
    $trialHintText = $fw.FindName("TrialHintText")
    $testCloseBtn  = $fw.FindName("TestCloseBtn")
    $resultsPanel  = $fw.FindName("ResultsPanel")
    $resultsRows   = $fw.FindName("ResultsRows")
    $resultsClose  = $fw.FindName("ResultsCloseBtn")
    $useNumbersBtn = $fw.FindName("UseNumbersBtn")

    $introStartBtn.Style = $primaryStyle
    $introCloseBtn.Style = $secondaryStyle
    $testCloseBtn.Style  = $secondaryStyle
    $resultsClose.Style  = $secondaryStyle
    $useNumbersBtn.Style = $primaryStyle

    # Build shuffled queue of 40 trials (10 per direction)
    $rng = New-Object System.Random
    $queue = New-Object System.Collections.Generic.List[string]
    foreach ($d in @("Left", "Right", "Up", "Down")) {
        for ($i = 0; $i -lt 10; $i++) {
            $queue.Add($d)
        }
    }
    for ($i = $queue.Count - 1; $i -gt 0; $i--) {
        $j = $rng.Next(0, $i + 1)
        $tmp = $queue[$i]
        $queue[$i] = $queue[$j]
        $queue[$j] = $tmp
    }

    $delayTimer = New-Object System.Windows.Threading.DispatcherTimer
    $timeoutTimer = New-Object System.Windows.Threading.DispatcherTimer
    $timeoutTimer.Interval = [TimeSpan]::FromMilliseconds(3000)

    $script:FlickState = [PSCustomObject]@{
        Window        = $fw
        IntroPanel    = $introPanel
        TestGrid      = $testGrid
        TestCanvas    = $testCanvas
        CenterDot     = $centerDot
        FlickTarget   = $flickTarget
        ProgressText  = $progressText
        TrialHintText = $trialHintText
        ResultsPanel  = $resultsPanel
        ResultsRows   = $resultsRows
        UseNumbersBtn = $useNumbersBtn
        DelayTimer    = $delayTimer
        TimeoutTimer  = $timeoutTimer
        Rng           = $rng
        Queue         = $queue
        Ratios        = @{
            Left  = (New-Object System.Collections.Generic.List[double])
            Right = (New-Object System.Collections.Generic.List[double])
            Up    = (New-Object System.Collections.Generic.List[double])
            Down  = (New-Object System.Collections.Generic.List[double])
        }
        LiveDirDpi    = $liveDirDpi
        Phase         = "Intro"
        Completed     = 0
        ExtrasUsed    = 0
        MaxExtras     = 15
        CenterX       = 0.0
        CenterY       = 0.0
        ClickPos      = $null
        StartPos      = $null
        TargetX       = 0.0
        TargetY       = 0.0
        Stopwatch     = $null
        Samples       = $null
        Suggestion    = $null
    }

    $fw.Add_KeyDown({
        param($sender, $e)
        if ($e.Key -eq [System.Windows.Input.Key]::Escape) {
            $e.Handled = $true
            $script:FlickState.Window.Close()
        }
    })

    $fw.Add_Closing({
        if ($null -ne $script:FlickState) {
            $script:FlickState.DelayTimer.Stop()
            $script:FlickState.TimeoutTimer.Stop()
        }
    })

    $introCloseBtn.Add_Click({ $script:FlickState.Window.Close() })
    $testCloseBtn.Add_Click({ $script:FlickState.Window.Close() })
    $resultsClose.Add_Click({ $script:FlickState.Window.Close() })

    $introStartBtn.Add_Click({
        $fs = $script:FlickState
        $fs.IntroPanel.Visibility = [System.Windows.Visibility]::Collapsed
        $fs.TestGrid.Visibility = [System.Windows.Visibility]::Visible
        $fs.TestCanvas.UpdateLayout()
        Enter-FlickWaitingCenter -hint "Click the centre dot to start"
    })

    $useNumbersBtn.Add_Click({
        $fs = $script:FlickState
        if ($null -ne $fs.Suggestion) {
            $minD = [int][Math]::Ceiling(0.5 * $script:MouseDpi)
            $maxD = [int][Math]::Floor(2.0 * $script:MouseDpi)
            $script:LeftDpi  = Clamp-Int ([double]$fs.Suggestion["Left"].Suggested)  $minD $maxD
            $script:RightDpi = Clamp-Int ([double]$fs.Suggestion["Right"].Suggested) $minD $maxD
            $script:UpDpi    = Clamp-Int ([double]$fs.Suggestion["Up"].Suggested)    $minD $maxD
            $script:DownDpi  = Clamp-Int ([double]$fs.Suggestion["Down"].Suggested)  $minD $maxD
            Sync-DirRatiosFromDpi
            $script:LastError = $null
            Update-PreviewUI
        }
        $fs.Window.Close()
    })

    $delayTimer.Add_Tick({
        $fs = $script:FlickState
        $fs.DelayTimer.Stop()
        if ($fs.Phase -ne "WaitingDelay") { return }

        $curPos = [System.Windows.Input.Mouse]::GetPosition($fs.TestCanvas)
        $moveDist = [Math]::Sqrt(([Math]::Pow($curPos.X - $fs.ClickPos.X, 2)) + ([Math]::Pow($curPos.Y - $fs.ClickPos.Y, 2)))
        if ($moveDist -gt 12.0) {
            Enter-FlickWaitingCenter -hint "Moved before target appeared - click centre again"
            return
        }

        $w = $fs.TestCanvas.ActualWidth
        $h = $fs.TestCanvas.ActualHeight
        $dir = $fs.Queue[0]
        $frac = 0.30 + ($fs.Rng.NextDouble() * 0.06)
        $nomDist = $h * $frac

        $tx = $fs.CenterX
        $ty = $fs.CenterY
        switch ($dir) {
            "Left"  { $tx = $fs.CenterX - $nomDist }
            "Right" { $tx = $fs.CenterX + $nomDist }
            "Up"    { $ty = $fs.CenterY - $nomDist }
            "Down"  { $ty = $fs.CenterY + $nomDist }
        }
        if ($tx -lt 36.0) { $tx = 36.0 }
        if ($tx -gt ($w - 36.0)) { $tx = $w - 36.0 }
        if ($ty -lt 64.0) { $ty = 64.0 }
        if ($ty -gt ($h - 36.0)) { $ty = $h - 36.0 }

        $fs.StartPos = $curPos
        $fs.TargetX = $tx
        $fs.TargetY = $ty
        [System.Windows.Controls.Canvas]::SetLeft($fs.FlickTarget, $tx - 18.0)
        [System.Windows.Controls.Canvas]::SetTop($fs.FlickTarget, $ty - 18.0)
        $fs.FlickTarget.Visibility = [System.Windows.Visibility]::Visible
        $fs.CenterDot.Visibility = [System.Windows.Visibility]::Collapsed
        $fs.TrialHintText.Text = ""

        $fs.Samples = New-Object System.Collections.Generic.List[object]
        $fs.Samples.Add([PSCustomObject]@{ T = 0.0; X = 0.0; Y = 0.0 })
        $fs.Stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
        $fs.Phase = "ActiveTarget"
        $fs.TimeoutTimer.Start()
    })

    $timeoutTimer.Add_Tick({
        $fs = $script:FlickState
        $fs.TimeoutTimer.Stop()
        if ($fs.Phase -ne "ActiveTarget") { return }
        if ($null -ne $fs.Stopwatch) { $fs.Stopwatch.Stop() }
        Enter-FlickWaitingCenter -hint "Timed out - click centre again"
    })

    $testCanvas.Add_MouseMove({
        param($sender, $e)
        $fs = $script:FlickState
        $pt = $e.GetPosition($fs.TestCanvas)
        if ($fs.Phase -eq "WaitingDelay") {
            $moveDist = [Math]::Sqrt(([Math]::Pow($pt.X - $fs.ClickPos.X, 2)) + ([Math]::Pow($pt.Y - $fs.ClickPos.Y, 2)))
            if ($moveDist -gt 12.0) {
                Enter-FlickWaitingCenter -hint "Moved before target appeared - click centre again"
            }
        } elseif ($fs.Phase -eq "ActiveTarget") {
            $tMs = $fs.Stopwatch.Elapsed.TotalMilliseconds
            $fs.Samples.Add([PSCustomObject]@{
                T = $tMs
                X = ($pt.X - $fs.StartPos.X)
                Y = ($pt.Y - $fs.StartPos.Y)
            })
        }
    })

    $testCanvas.Add_MouseLeftButtonDown({
        param($sender, $e)
        $fs = $script:FlickState
        $pt = $e.GetPosition($fs.TestCanvas)

        if ($fs.Phase -eq "WaitingCenter") {
            $dc = [Math]::Sqrt(([Math]::Pow($pt.X - $fs.CenterX, 2)) + ([Math]::Pow($pt.Y - $fs.CenterY, 2)))
            if ($dc -le 18.0) {
                $fs.ClickPos = $pt
                $fs.Phase = "WaitingDelay"
                $fs.TrialHintText.Text = "Hold still..."
                $delayMs = $fs.Rng.Next(300, 701)
                $fs.DelayTimer.Interval = [TimeSpan]::FromMilliseconds($delayMs)
                $fs.DelayTimer.Start()
            }
        } elseif ($fs.Phase -eq "ActiveTarget") {
            $dt = [Math]::Sqrt(([Math]::Pow($pt.X - $fs.TargetX, 2)) + ([Math]::Pow($pt.Y - $fs.TargetY, 2)))
            if ($dt -le 18.0) {
                $fs.TimeoutTimer.Stop()
                $tMs = $fs.Stopwatch.Elapsed.TotalMilliseconds
                $fs.Stopwatch.Stop()
                $fs.Samples.Add([PSCustomObject]@{
                    T = $tMs
                    X = ($pt.X - $fs.StartPos.X)
                    Y = ($pt.Y - $fs.StartPos.Y)
                })

                $vx = $fs.TargetX - $fs.StartPos.X
                $vy = $fs.TargetY - $fs.StartPos.Y
                $actualDist = [Math]::Sqrt(($vx * $vx) + ($vy * $vy))
                $ratio = $null
                if ($actualDist -gt 1.0) {
                    $ratio = Get-FlickRatio -samples $fs.Samples.ToArray() -dx ($vx / $actualDist) -dy ($vy / $actualDist) -dist $actualDist
                }

                $dir = $fs.Queue[0]
                $fs.Queue.RemoveAt(0)
                if ($null -ne $ratio) {
                    $fs.Ratios[$dir].Add([double]$ratio)
                    $fs.Completed++
                } else {
                    if ($fs.ExtrasUsed -lt $fs.MaxExtras) {
                        $fs.ExtrasUsed++
                        if ($fs.Queue.Count -eq 0) {
                            $fs.Queue.Add($dir)
                        } else {
                            $insIdx = $fs.Rng.Next(0, $fs.Queue.Count + 1)
                            $fs.Queue.Insert($insIdx, $dir)
                        }
                    }
                }

                if ($fs.Queue.Count -eq 0) {
                    Show-FlickResults
                } else {
                    Enter-FlickWaitingCenter -hint "Click the centre dot for the next flick"
                }
            }
            # Missed click does not end the trial
        }
    })

    if (-not [string]::IsNullOrEmpty($ScreenshotMode)) {
        $fs = $script:FlickState
        $flickRoot = $fw.FindName("FlickRoot")
        if ($ScreenshotMode -eq "flick-test") {
            $fs.IntroPanel.Visibility = [System.Windows.Visibility]::Collapsed
            $fs.TestGrid.Visibility = [System.Windows.Visibility]::Visible
            $fs.ResultsPanel.Visibility = [System.Windows.Visibility]::Collapsed
            $fs.CenterX = 960.0
            $fs.CenterY = 540.0
            [System.Windows.Controls.Canvas]::SetLeft($fs.CenterDot, $fs.CenterX - 10.0)
            [System.Windows.Controls.Canvas]::SetTop($fs.CenterDot, $fs.CenterY - 10.0)
            $fs.CenterDot.Visibility = [System.Windows.Visibility]::Collapsed
            $tx = 960.0 + (1080.0 * 0.33)
            $ty = 540.0
            [System.Windows.Controls.Canvas]::SetLeft($fs.FlickTarget, $tx - 18.0)
            [System.Windows.Controls.Canvas]::SetTop($fs.FlickTarget, $ty - 18.0)
            $fs.FlickTarget.Visibility = [System.Windows.Visibility]::Visible
            $fs.ProgressText.Text = "12 of 40"
            $fs.TrialHintText.Text = ""
        } elseif ($ScreenshotMode -eq "flick-results") {
            foreach ($v in @(0.99, 1.01, 1.00, 1.00, 0.99, 1.01, 1.00, 1.00, 1.01, 0.99)) { $fs.Ratios["Left"].Add($v) }
            foreach ($v in @(1.11, 1.13, 1.12, 1.10, 1.14, 1.12, 1.11, 1.13, 1.12, 1.12)) { $fs.Ratios["Right"].Add($v) }
            foreach ($v in @(1.00, 0.99, 1.01, 1.00, 1.00, 0.99, 1.01, 1.00, 1.00, 1.00)) { $fs.Ratios["Up"].Add($v) }
            foreach ($v in @(1.01, 1.00, 0.99, 1.00, 1.00, 1.01, 0.99, 1.00, 1.00, 1.00)) { $fs.Ratios["Down"].Add($v) }
            Show-FlickResults
        }

        $script:FlickShotRoot = $flickRoot
        $script:FlickShotOut = $ScreenshotOut
        $fw.Add_ContentRendered({
            $script:FlickState.Window.Dispatcher.BeginInvoke(
                [System.Windows.Threading.DispatcherPriority]::ApplicationIdle,
                [Action]{
                    try {
                        $root = $script:FlickShotRoot
                        $root.Width = 1920
                        $root.Height = 1080
                        $root.Measure((New-Object System.Windows.Size(1920, 1080)))
                        $root.Arrange((New-Object System.Windows.Rect(0, 0, 1920, 1080)))
                        $root.UpdateLayout()
                        $rtb = New-Object System.Windows.Media.Imaging.RenderTargetBitmap(
                            1920, 1080, 96, 96, [System.Windows.Media.PixelFormats]::Pbgra32
                        )
                        $rtb.Render($root)
                        $encoder = New-Object System.Windows.Media.Imaging.PngBitmapEncoder
                        $encoder.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($rtb))

                        $outPath = $script:FlickShotOut
                        if (-not [IO.Path]::IsPathRooted($outPath)) {
                            $outPath = Join-Path (Get-Location).Path $outPath
                        }
                        $outDir = Split-Path -Parent $outPath
                        if ($outDir -and (-not (Test-Path -LiteralPath $outDir))) {
                            [void][IO.Directory]::CreateDirectory($outDir)
                        }
                        $fsOut = [IO.File]::Open($outPath, [IO.FileMode]::Create)
                        try {
                            $encoder.Save($fsOut)
                        } finally {
                            $fsOut.Close()
                            $fsOut.Dispose()
                        }
                    } finally {
                        $script:FlickState.Window.Close()
                    }
                }
            ) | Out-Null
        })
    }

    [void]$fw.ShowDialog()
    $script:FlickState = $null
}

# --- Event Handlers ---

# Tab switching
$script:TabSensorRadio.Add_Checked({
    Switch-Tab -tabName "sensor"
})

$script:TabDirectionsRadio.Add_Checked({
    Switch-Tab -tabName "directions"
})

# Mouse canvas dragging
$script:MouseCanvas.Add_MouseLeftButtonDown({
    param($sender, $e)
    [void]$script:DrawingCard.Focus()
    $script:IsDragging = $true
    [void]$script:MouseCanvas.CaptureMouse()
    $pt = $e.GetPosition($script:MouseCanvas)
    Set-PreviewFromCanvasPoint -pt $pt
    $e.Handled = $true
})

$script:MouseCanvas.Add_MouseMove({
    param($sender, $e)
    if (-not $script:IsDragging) { return }
    $pt = $e.GetPosition($script:MouseCanvas)
    Set-PreviewFromCanvasPoint -pt $pt
})

$script:MouseCanvas.Add_MouseLeftButtonUp({
    param($sender, $e)
    if ($script:IsDragging) {
        $script:IsDragging = $false
        if ($script:MouseCanvas.IsMouseCaptured) {
            $script:MouseCanvas.ReleaseMouseCapture()
        }
        $e.Handled = $true
    }
})

$script:MouseCanvas.Add_LostMouseCapture({
    $script:IsDragging = $false
})

# Dial canvas dragging and hover
$script:DialCanvas.Add_MouseLeftButtonDown({
    param($sender, $e)
    $pt = $e.GetPosition($script:DialCanvas)
    if (Start-DialDrag -pt $pt) {
        [void]$script:DialCanvas.CaptureMouse()
        $e.Handled = $true
    }
})

$script:DialCanvas.Add_MouseMove({
    param($sender, $e)
    $pt = $e.GetPosition($script:DialCanvas)
    if (-not [string]::IsNullOrEmpty($script:DialDrag)) {
        Move-DialDrag -pt $pt
    } else {
        Set-DialHover -pt $pt
    }
})

$script:DialCanvas.Add_MouseLeftButtonUp({
    param($sender, $e)
    if (-not [string]::IsNullOrEmpty($script:DialDrag)) {
        Stop-DialDrag
        if ($script:DialCanvas.IsMouseCaptured) {
            $script:DialCanvas.ReleaseMouseCapture()
        }
        $pt = $e.GetPosition($script:DialCanvas)
        Set-DialHover -pt $pt
        $e.Handled = $true
    }
})

$script:DialCanvas.Add_LostMouseCapture({
    Stop-DialDrag
})

$script:DialCanvas.Add_MouseLeave({
    Set-DialHover
})

# Keyboard arrow keys on drawing card (1 mm step)
$script:DrawingCard.Add_KeyDown({
    param($sender, $e)
    $handled = $true
    switch ($e.Key) {
        "Up"    { $script:Fwd  = Clamp-Int ($script:Fwd + 1) -30 30 }
        "Down"  { $script:Fwd  = Clamp-Int ($script:Fwd - 1) -30 30 }
        "Right" { $script:Side = Clamp-Int ($script:Side + 1) -20 20 }
        "Left"  { $script:Side = Clamp-Int ($script:Side - 1) -20 20 }
        default { $handled = $false }
    }
    if ($handled) {
        $script:LastError = $null
        Update-PreviewUI -skipDirectionTextSync $true
        $e.Handled = $true
    }
})

# Sliders
$script:FwdSlider.Add_ValueChanged({
    if ($script:UpdatingControls) { return }
    $script:Fwd = Clamp-Int $script:FwdSlider.Value -30 30
    $script:LastError = $null
    Update-PreviewUI -skipDirectionTextSync $true
})

$script:SideSlider.Add_ValueChanged({
    if ($script:UpdatingControls) { return }
    $script:Side = Clamp-Int $script:SideSlider.Value -20 20
    $script:LastError = $null
    Update-PreviewUI -skipDirectionTextSync $true
})

$script:ReachSlider.Add_ValueChanged({
    if ($script:UpdatingControls) { return }
    $script:Reach = Clamp-Int $script:ReachSlider.Value 50 200
    $script:LastError = $null
    Update-PreviewUI -skipDirectionTextSync $true
})

# Mouse DPI text box: scales the four directions from $script:DirRatios without rounding drift
$script:MouseDpiBox.Add_TextChanged({
    if ($script:UpdatingControls) { return }
    $script:LastError = $null
    Set-BoxError -errorBlock $script:FlickHintText -message ""
    $newM = 0
    if (-not (Try-ParseIntInvariant -text $script:MouseDpiBox.Text -outVal ([ref]$newM)) -or $newM -lt 200 -or $newM -gt 32000) {
        Set-BoxError -errorBlock $script:MouseDpiErrorText -message "Enter a whole number from 200 to 32000."
        $script:HasValidationError = $true
        Update-ButtonsEnabled
        Update-StatusDisplay
        return
    }
    Set-BoxError -errorBlock $script:MouseDpiErrorText -message ""
    if ($newM -ne $script:MouseDpi) {
        $minD = [int][Math]::Ceiling(0.5 * $newM)
        $maxD = [int][Math]::Floor(2.0 * $newM)
        $script:MouseDpi = $newM
        $script:LeftDpi  = Clamp-Int ($script:DirRatios["Left"]  * $newM) $minD $maxD
        $script:RightDpi = Clamp-Int ($script:DirRatios["Right"] * $newM) $minD $maxD
        $script:UpDpi    = Clamp-Int ($script:DirRatios["Up"]    * $newM) $minD $maxD
        $script:DownDpi  = Clamp-Int ($script:DirRatios["Down"]  * $newM) $minD $maxD

        $script:UpdatingControls = $true
        try {
            $script:LeftDpiBox.Text  = $script:LeftDpi.ToString($script:InvCulture)
            $script:RightDpiBox.Text = $script:RightDpi.ToString($script:InvCulture)
            $script:UpDpiBox.Text    = $script:UpDpi.ToString($script:InvCulture)
            $script:DownDpiBox.Text  = $script:DownDpi.ToString($script:InvCulture)
        } finally {
            $script:UpdatingControls = $false
        }
    }
    Validate-DirectionBoxes -updateRatios $false
})

# Direction DPI text boxes
$script:LeftDpiBox.Add_TextChanged({
    if ($script:UpdatingControls) { return }
    $script:LastError = $null
    Set-BoxError -errorBlock $script:FlickHintText -message ""
    Validate-DirectionBoxes
})
$script:RightDpiBox.Add_TextChanged({
    if ($script:UpdatingControls) { return }
    $script:LastError = $null
    Set-BoxError -errorBlock $script:FlickHintText -message ""
    Validate-DirectionBoxes
})
$script:UpDpiBox.Add_TextChanged({
    if ($script:UpdatingControls) { return }
    $script:LastError = $null
    Set-BoxError -errorBlock $script:FlickHintText -message ""
    Validate-DirectionBoxes
})
$script:DownDpiBox.Add_TextChanged({
    if ($script:UpdatingControls) { return }
    $script:LastError = $null
    Set-BoxError -errorBlock $script:FlickHintText -message ""
    Validate-DirectionBoxes
})

# Step - / + buttons (step 10)
$script:LeftMinusBtn.Add_Click({  Step-DirectionDpi -dir "Left"  -delta -10 })
$script:LeftPlusBtn.Add_Click({   Step-DirectionDpi -dir "Left"  -delta 10 })
$script:RightMinusBtn.Add_Click({ Step-DirectionDpi -dir "Right" -delta -10 })
$script:RightPlusBtn.Add_Click({  Step-DirectionDpi -dir "Right" -delta 10 })
$script:UpMinusBtn.Add_Click({    Step-DirectionDpi -dir "Up"    -delta -10 })
$script:UpPlusBtn.Add_Click({     Step-DirectionDpi -dir "Up"    -delta 10 })
$script:DownMinusBtn.Add_Click({  Step-DirectionDpi -dir "Down"  -delta -10 })
$script:DownPlusBtn.Add_Click({   Step-DirectionDpi -dir "Down"  -delta 10 })

# Direction helper buttons
$script:EvenButton.Add_Click({
    $script:LeftDpi  = $script:MouseDpi
    $script:RightDpi = $script:MouseDpi
    $script:UpDpi    = $script:MouseDpi
    $script:DownDpi  = $script:MouseDpi
    Sync-DirRatiosFromDpi
    $script:LastError = $null
    Set-BoxError -errorBlock $script:FlickHintText -message ""
    Update-PreviewUI
})

$script:FlickTestButton.Add_Click({
    Show-FlickTest
})

# Shared action buttons
$script:ChooseFolderButton.Add_Click({
    Select-RawAccelFolder
})

$script:TryButton.Add_Click({
    if ($script:HasValidationError) { return }
    if (-not (Confirm-ReplaceCustomSettings)) { return }
    try {
        $inputs = [PSCustomObject]@{
            fwd      = [int]$script:Fwd
            side     = [int]$script:Side
            reach    = [int]$script:Reach
            mouseDpi = [int]$script:MouseDpi
            left     = [int]$script:LeftDpi
            right    = [int]$script:RightDpi
            up       = [int]$script:UpDpi
            down     = [int]$script:DownDpi
        }
        $json = New-ComboJson -fwd $inputs.fwd -side $inputs.side -reach $inputs.reach -mouseDpi $inputs.mouseDpi -left $inputs.left -right $inputs.right -up $inputs.up -down $inputs.down
        $tryPath = Join-Path $script:AppDir "try-settings.json"
        Write-Utf8NoBom -path $tryPath -text $json
        Start-ApplyJson -jsonPath $tryPath -targetInputs $inputs -refreshKept $false
    } catch {
        $script:LastError = "Failed to prepare settings: $($_.Exception.Message)"
        Update-StatusDisplay
    }
})

$script:OffButton.Add_Click({
    if (-not (Confirm-ReplaceCustomSettings)) { return }
    try {
        $inputs = [PSCustomObject]@{
            fwd      = 0
            side     = 0
            reach    = [int]$script:Reach
            mouseDpi = [int]$script:MouseDpi
            left     = [int]$script:MouseDpi
            right    = [int]$script:MouseDpi
            up       = [int]$script:MouseDpi
            down     = [int]$script:MouseDpi
        }
        $json = New-ComboJson -fwd $inputs.fwd -side $inputs.side -reach $inputs.reach -mouseDpi $inputs.mouseDpi -left $inputs.left -right $inputs.right -up $inputs.up -down $inputs.down
        $tryPath = Join-Path $script:AppDir "try-settings.json"
        Write-Utf8NoBom -path $tryPath -text $json
        Start-ApplyJson -jsonPath $tryPath -targetInputs $inputs -refreshKept $false
    } catch {
        $script:LastError = "Failed to prepare settings: $($_.Exception.Message)"
        Update-StatusDisplay
    }
})

$script:KeepButton.Add_Click({
    if ($script:HasValidationError) { return }
    if (-not (Confirm-ReplaceCustomSettings)) { return }
    try {
        $settingsPath = Join-Path $script:RA "settings.json"
        $backupPath = Join-Path $script:RA "settings.before-sensor-app.json"
        if ((Test-Path -LiteralPath $settingsPath) -and (-not (Test-Path -LiteralPath $backupPath))) {
            Copy-Item -LiteralPath $settingsPath -Destination $backupPath -ErrorAction Stop
        }
        $inputs = [PSCustomObject]@{
            fwd      = [int]$script:Fwd
            side     = [int]$script:Side
            reach    = [int]$script:Reach
            mouseDpi = [int]$script:MouseDpi
            left     = [int]$script:LeftDpi
            right    = [int]$script:RightDpi
            up       = [int]$script:UpDpi
            down     = [int]$script:DownDpi
        }
        $json = New-ComboJson -fwd $inputs.fwd -side $inputs.side -reach $inputs.reach -mouseDpi $inputs.mouseDpi -left $inputs.left -right $inputs.right -up $inputs.up -down $inputs.down
        Write-Utf8NoBom -path $settingsPath -text $json
        Start-ApplyJson -jsonPath $settingsPath -targetInputs $inputs -refreshKept $true -checkStartup $true
    } catch {
        $script:LastError = "Failed to save settings: $($_.Exception.Message)"
        Update-StatusDisplay
    }
})

$script:StopKeepingButton.Add_Click({
    if (-not (Confirm-ReplaceCustomSettings)) { return }
    try {
        $settingsPath = Join-Path $script:RA "settings.json"
        $inputs = [PSCustomObject]@{
            fwd      = 0
            side     = 0
            reach    = [int]$script:Reach
            mouseDpi = [int]$script:MouseDpi
            left     = [int]$script:MouseDpi
            right    = [int]$script:MouseDpi
            up       = [int]$script:MouseDpi
            down     = [int]$script:MouseDpi
        }
        $json = New-ComboJson -fwd $inputs.fwd -side $inputs.side -reach $inputs.reach -mouseDpi $inputs.mouseDpi -left $inputs.left -right $inputs.right -up $inputs.up -down $inputs.down
        Write-Utf8NoBom -path $settingsPath -text $json
        Start-ApplyJson -jsonPath $settingsPath -targetInputs $inputs -refreshKept $true
    } catch {
        $script:LastError = "Failed to reset saved settings: $($_.Exception.Message)"
        Update-StatusDisplay
    }
})

$script:CentreButton.Add_Click({
    $script:Fwd = 0
    $script:Side = 0
    $script:LastError = $null
    Update-PreviewUI -skipDirectionTextSync $true
})

$script:Window.Add_Closing({
    if ($null -ne $script:ApplyTimer) {
        $script:ApplyTimer.Stop()
    }
    Save-AppState
})

# --- Initial Theme, Tab & Driver Check ---
$resolvedTheme = Get-EffectiveTheme -override $script:CliTheme
Apply-Theme -mode $resolvedTheme

# Direct flick-window screenshot hook (1920x1080, skips live check, never saves state)
if ($script:ScreenshotPath -and (-not [string]::IsNullOrEmpty($script:FlickScreenshotMode))) {
    Show-FlickTest -ScreenshotMode $script:FlickScreenshotMode -ScreenshotOut $script:ScreenshotPath
    return
}

if ($script:ActiveTab -eq "directions") {
    $script:TabDirectionsRadio.IsChecked = $true
    Switch-Tab -tabName "directions"
} else {
    $script:TabSensorRadio.IsChecked = $true
    Switch-Tab -tabName "sensor"
}

Refresh-DriverState

Update-KeptDisplay
Update-ButtonsEnabled
Update-PreviewUI

# --- Screenshot Hook ---
if ($script:ScreenshotPath) {
    $script:Window.Add_ContentRendered({
        $script:Window.Dispatcher.BeginInvoke(
            [System.Windows.Threading.DispatcherPriority]::ApplicationIdle,
            [Action]{
                try {
                    $script:RootGrid.UpdateLayout()
                    $w = [int][Math]::Ceiling($script:RootGrid.ActualWidth)
                    $h = [int][Math]::Ceiling($script:RootGrid.ActualHeight)
                    if ($w -lt 1) { $w = 860 }
                    if ($h -lt 1) { $h = 640 }
                    $rtb = New-Object System.Windows.Media.Imaging.RenderTargetBitmap(
                        $w, $h, 96, 96, [System.Windows.Media.PixelFormats]::Pbgra32
                    )
                    $rtb.Render($script:RootGrid)
                    $encoder = New-Object System.Windows.Media.Imaging.PngBitmapEncoder
                    $encoder.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($rtb))

                    $outPath = $script:ScreenshotPath
                    if (-not [IO.Path]::IsPathRooted($outPath)) {
                        $outPath = Join-Path (Get-Location).Path $outPath
                    }
                    $outDir = Split-Path -Parent $outPath
                    if ($outDir -and (-not (Test-Path -LiteralPath $outDir))) {
                        [void][IO.Directory]::CreateDirectory($outDir)
                    }
                    $fs = [IO.File]::Open($outPath, [IO.FileMode]::Create)
                    try {
                        $encoder.Save($fs)
                    } finally {
                        $fs.Close()
                        $fs.Dispose()
                    }
                } finally {
                    $script:Window.Close()
                }
            }
        ) | Out-Null
    })
}

[void]$script:Window.ShowDialog()
