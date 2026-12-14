#requires -Version 5.1
<#
.SYNOPSIS
    Generates and validates an RSClean update manifest (latest.json) from a real release ZIP.

.DESCRIPTION
    Reads the actual release archive, measures it, hashes it, checks that it is a usable
    RSClean package, and writes a manifest that matches the exact schema enforced by
    RamScope.App (Services/Updates/UpdateModels.cs, UpdateManifestParser.Parse).

    The script never downloads, uploads, commits, pushes or publishes anything. It only
    writes local files. Copying the result to docs/stable/latest.json and committing it is a
    separate, deliberate step described in PUBLISHING-GUIDE.md.

    Safety behaviour:
      - sizeBytes and sha256 are always computed from the file on disk; nothing is guessed;
      - a version that is not strictly newer than the published stable manifest is refused
        unless -Force is given;
      - a prerelease version is refused on the stable channel;
      - writing over docs/stable/latest.json is refused unless -Force is given;
      - the generated JSON is re-validated with a strict mirror of the application parser,
        and optionally with the real parser from a RamScope.dll when the host can load it.

.PARAMETER Version
    Release version, for example 1.2.0. An optional leading "v" and build metadata are
    accepted and normalized away. Prerelease suffixes are refused on the stable channel.

.PARAMETER ZipPath
    Path to the release ZIP that will be (or has been) uploaded as the release asset.

.PARAMETER AssetUrl
    Absolute HTTPS URL from which the application will download that ZIP. It must serve
    exactly the bytes of ZipPath.

.PARAMETER Product
    Product identifier written to the manifest. Must be RSClean; the application rejects
    anything else.

.PARAMETER Channel
    Update channel. Only "stable" is supported by the application.

.PARAMETER AssetName
    File name recorded in asset.name. Defaults to the file name of ZipPath.

.PARAMETER ReleaseNotes
    Inline release notes. Mutually exclusive with -ReleaseNotesPath.

.PARAMETER ReleaseNotesPath
    Path to a UTF-8 text or Markdown file with the release notes.

.PARAMETER OutputPath
    Where to write the manifest. Defaults to <repo>\out\latest.json. The default never
    touches the published docs/stable/latest.json.

.PARAMETER AppDll
    Optional path to RamScope.dll. When supplied, the generated JSON is additionally parsed
    by the real UpdateManifestParser. Loading requires a host runtime compatible with the
    assembly; if it cannot be loaded the cross-check is skipped with a warning.

.PARAMETER Force
    Allows an equal or lower version and allows writing over docs/stable/latest.json.

.PARAMETER ValidateManifest
    Validate an existing manifest file and print its normalized fields. Does not generate.

.EXAMPLE
    .\New-RSCleanReleaseManifest.ps1 -Version 1.2.0 `
        -ZipPath .\RSClean-1.2.0-win-x64.zip `
        -AssetUrl 'https://github.com/OWNER/RSClean-Releases/releases/download/v1.2.0/RSClean-1.2.0-win-x64.zip' `
        -ReleaseNotesPath .\RELEASE-NOTES-1.2.0.md

.EXAMPLE
    .\New-RSCleanReleaseManifest.ps1 -ValidateManifest ..\docs\stable\latest.json
#>
[CmdletBinding(DefaultParameterSetName = 'Generate')]
param(
    [Parameter(Mandatory = $true, ParameterSetName = 'Generate', Position = 0)]
    [string]$Version,

    [Parameter(Mandatory = $true, ParameterSetName = 'Generate', Position = 1)]
    [string]$ZipPath,

    [Parameter(Mandatory = $true, ParameterSetName = 'Generate', Position = 2)]
    [string]$AssetUrl,

    [Parameter(ParameterSetName = 'Generate')]
    [string]$Product = 'RSClean',

    [Parameter(ParameterSetName = 'Generate')]
    [ValidateSet('stable')]
    [string]$Channel = 'stable',

    [Parameter(ParameterSetName = 'Generate')]
    [string]$AssetName,

    [Parameter(ParameterSetName = 'Generate')]
    [string]$ReleaseNotes,

    [Parameter(ParameterSetName = 'Generate')]
    [string]$ReleaseNotesPath,

    [Parameter(ParameterSetName = 'Generate')]
    [string]$OutputPath,

    [Parameter(ParameterSetName = 'Generate')]
    [string]$AppDll,

    [Parameter(ParameterSetName = 'Generate')]
    [switch]$Force,

    [Parameter(Mandatory = $true, ParameterSetName = 'Validate')]
    [string]$ValidateManifest
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression.FileSystem

$script:ToolVersion = '1.0.0'
$script:MaxReleaseNotes = 20000
$repoRoot = Split-Path -Parent $PSScriptRoot

# --------------------------------------------------------------------------- output

function Write-Section([string]$Text) {
    Write-Host ''
    Write-Host $Text -ForegroundColor Cyan
    Write-Host ('-' * $Text.Length) -ForegroundColor DarkGray
}

function Write-Fact([string]$Label, [string]$Value) {
    Write-Host ('  {0,-16} {1}' -f ($Label + ':'), $Value)
}

# ------------------------------------------------------------------ semantic version

# Strict mirror of RamScope.Services.Updates.SemanticVersion.TryParse.
function ConvertTo-RscSemanticVersion {
    param([string]$Text)

    if ([string]::IsNullOrWhiteSpace($Text)) { return $null }

    $value = $Text.Trim()
    if ($value.StartsWith('v') -or $value.StartsWith('V')) { $value = $value.Substring(1) }

    $plus = $value.IndexOf('+')
    if ($plus -ge 0) { $value = $value.Substring(0, $plus) }

    $pre = $null
    $dash = $value.IndexOf('-')
    if ($dash -ge 0) {
        $pre = $value.Substring($dash + 1)
        $value = $value.Substring(0, $dash)
    }
    if ([string]::IsNullOrWhiteSpace($pre)) { $pre = $null }

    $parts = $value.Split('.')
    if ($parts.Length -lt 1 -or $parts.Length -gt 3) { return $null }

    $numbers = @(0, 0, 0)
    for ($i = 0; $i -lt $parts.Length; $i++) {
        if ($parts[$i] -notmatch '^\d+$') { return $null }
        $number = 0
        if (-not [int]::TryParse($parts[$i], [ref]$number)) { return $null }
        $numbers[$i] = $number
    }

    $text = '{0}.{1}.{2}' -f $numbers[0], $numbers[1], $numbers[2]
    if ($null -ne $pre) { $text = $text + '-' + $pre }

    [pscustomobject]@{
        Major      = $numbers[0]
        Minor      = $numbers[1]
        Patch      = $numbers[2]
        PreRelease = $pre
        Text       = $text
    }
}

# Strict mirror of SemanticVersion.CompareTo. Returns -1, 0 or 1.
function Compare-RscVersion {
    param($Left, $Right)

    if ($Left.Major -ne $Right.Major) { return [Math]::Sign($Left.Major - $Right.Major) }
    if ($Left.Minor -ne $Right.Minor) { return [Math]::Sign($Left.Minor - $Right.Minor) }
    if ($Left.Patch -ne $Right.Patch) { return [Math]::Sign($Left.Patch - $Right.Patch) }

    if ($null -eq $Left.PreRelease -and $null -eq $Right.PreRelease) { return 0 }
    if ($null -eq $Left.PreRelease) { return 1 }
    if ($null -eq $Right.PreRelease) { return -1 }

    $left = $Left.PreRelease.Split('.')
    $right = $Right.PreRelease.Split('.')
    $count = [Math]::Max($left.Length, $right.Length)

    for ($i = 0; $i -lt $count; $i++) {
        if ($i -ge $left.Length) { return -1 }
        if ($i -ge $right.Length) { return 1 }

        $leftNumber = 0
        $rightNumber = 0
        $leftNumeric = [int]::TryParse($left[$i], [ref]$leftNumber)
        $rightNumeric = [int]::TryParse($right[$i], [ref]$rightNumber)

        if ($leftNumeric -and $rightNumeric) {
            if ($leftNumber -ne $rightNumber) { return [Math]::Sign($leftNumber - $rightNumber) }
        }
        elseif ($leftNumeric) { return -1 }
        elseif ($rightNumeric) { return 1 }
        else {
            $ordinal = [string]::CompareOrdinal($left[$i], $right[$i])
            if ($ordinal -ne 0) { return [Math]::Sign($ordinal) }
        }
    }

    return 0
}

# ---------------------------------------------------------------- manifest validation

# Strict mirror of RamScope.Services.Updates.UpdateManifestParser.Parse.
# Throws on any rule the application enforces. Returns the normalized manifest.
function Test-RscManifestText {
    param(
        [string]$Json,
        [string]$ExpectedChannel
    )

    if ([string]::IsNullOrWhiteSpace($Json)) { throw 'The manifest is empty.' }

    try {
        $dto = $Json | ConvertFrom-Json -ErrorAction Stop
    }
    catch {
        throw ('The manifest is not valid JSON: ' + $_.Exception.Message)
    }

    if ($null -eq $dto) { throw 'The manifest is empty.' }

    $asset = Get-RscProperty $dto 'asset'

    if (-not [string]::Equals([string](Get-RscProperty $dto 'product'), 'RSClean', [StringComparison]::OrdinalIgnoreCase)) {
        throw 'The manifest product is not RSClean.'
    }

    $semantic = ConvertTo-RscSemanticVersion ([string](Get-RscProperty $dto 'version'))
    if ($null -eq $semantic) { throw 'The manifest version is not a valid semantic version.' }

    $channelText = [string](Get-RscProperty $dto 'channel')
    if (-not [string]::Equals($channelText, $ExpectedChannel, [StringComparison]::OrdinalIgnoreCase)) {
        throw ("The manifest channel '{0}' does not match the configured '{1}' channel." -f $channelText, $ExpectedChannel)
    }

    $notes = [string](Get-RscProperty $dto 'releaseNotes')
    if ([string]::IsNullOrWhiteSpace($notes)) { throw 'The manifest does not include release notes.' }
    if ($notes.Length -gt $script:MaxReleaseNotes) { throw 'The manifest release notes are too long.' }

    if ($null -eq $asset) { throw 'The manifest does not include a package asset.' }

    $name = [string](Get-RscProperty $asset 'name')
    if ([string]::IsNullOrWhiteSpace($name) -or
        $name.IndexOfAny([char[]]@('\', '/', ':', '*', '?', '"', '<', '>', '|')) -ge 0) {
        throw 'The package asset name is invalid.'
    }

    $uri = $null
    if (-not [Uri]::TryCreate([string](Get-RscProperty $asset 'url'), [UriKind]::Absolute, [ref]$uri) -or $uri.Scheme -ne 'https') {
        throw 'The package URL must be an absolute HTTPS URL.'
    }

    $size = 0L
    if (-not [long]::TryParse([string](Get-RscProperty $asset 'sizeBytes'), [ref]$size) -or $size -le 0) {
        throw 'The package size must be greater than zero.'
    }

    $sha = [string](Get-RscProperty $asset 'sha256')
    if ([string]::IsNullOrWhiteSpace($sha) -or $sha.Length -ne 64 -or $sha -notmatch '^[0-9A-Fa-f]{64}$') {
        throw 'The package SHA-256 must be 64 hexadecimal characters.'
    }

    [pscustomobject]@{
        Product      = 'RSClean'
        Version      = $semantic
        VersionText  = $semantic.Text
        Channel      = $channelText
        ReleaseNotes = $notes.Trim()
        Asset        = [pscustomobject]@{
            Name      = $name
            Url       = $uri.AbsoluteUri
            SizeBytes = $size
            Sha256    = $sha.ToUpperInvariant()
        }
    }
}

# ---------------------------------------------------------------- package inspection

# Opens the ZIP, rejects unsafe or duplicate entries, and confirms a usable payload.
function Get-RscReleaseArchiveInfo {
    param([string]$Path)

    $archive = [IO.Compression.ZipFile]::OpenRead($Path)
    try {
        $entries = @($archive.Entries | Where-Object { $_.FullName -and -not $_.FullName.EndsWith('/') })
        if ($entries.Count -eq 0) { throw 'The ZIP archive contains no files.' }

        $seen = @{}
        foreach ($entry in $entries) {
            $key = $entry.FullName.ToLowerInvariant()
            if ($seen.ContainsKey($key)) {
                throw ("The ZIP archive contains a duplicate entry: '{0}'." -f $entry.FullName)
            }
            $seen[$key] = $true

            if ([IO.Path]::IsPathRooted($entry.FullName)) {
                throw ("The ZIP archive contains an absolute path: '{0}'." -f $entry.FullName)
            }

            $segments = $entry.FullName.Replace('\', '/').Split('/')
            if ($segments -contains '..') {
                throw ("The ZIP archive contains an unsafe path: '{0}'." -f $entry.FullName)
            }
        }

        # Mirror UpdateInstaller.FindPayloadRoot precedence: root, then app, then unique.
        $payloadRoot = $null
        $exeEntry = $null

        if ($seen.ContainsKey('ramscope.exe')) {
            $payloadRoot = '.'
            $exeEntry = $entries | Where-Object { $_.FullName -eq 'RamScope.exe' } | Select-Object -First 1
        }
        elseif ($seen.ContainsKey('app/ramscope.exe')) {
            $payloadRoot = 'app'
            $exeEntry = $entries | Where-Object { $_.FullName -eq 'app/RamScope.exe' } | Select-Object -First 1
        }
        else {
            $candidates = @($entries | Where-Object { $_.Name -eq 'RamScope.exe' })
            if ($candidates.Count -ne 1) {
                throw 'The ZIP archive does not contain a usable RamScope.exe payload (expected app/RamScope.exe, RamScope.exe at the root, or exactly one RamScope.exe anywhere).'
            }
            $exeEntry = $candidates[0]
            $payloadRoot = ($exeEntry.FullName -replace '[^/]+$', '').TrimEnd('/')
            if ([string]::IsNullOrEmpty($payloadRoot)) { $payloadRoot = '.' }
        }

        $sha = [Security.Cryptography.SHA256]::Create()
        $stream = $exeEntry.Open()
        try {
            $exeHash = [BitConverter]::ToString($sha.ComputeHash($stream)).Replace('-', '')
        }
        finally {
            $stream.Dispose()
            $sha.Dispose()
        }

        $topFolder = $null
        $slash = $entries[0].FullName.IndexOf('/')
        if ($slash -gt 0) { $topFolder = $entries[0].FullName.Substring(0, $slash) }

        [pscustomobject]@{
            EntryCount = $entries.Count
            PayloadRoot = $payloadRoot
            ExeEntry   = $exeEntry.FullName
            ExeSha256  = $exeHash
            TopFolder  = $topFolder
        }
    }
    finally {
        $archive.Dispose()
    }
}

# ------------------------------------------------------------------------- app parser

function Invoke-RscAppParserCrossCheck {
    param(
        [string]$DllPath,
        [string]$Json,
        [string]$ExpectedChannel
    )

    try {
        $resolved = (Resolve-Path -LiteralPath $DllPath).Path
        $assembly = [Reflection.Assembly]::LoadFrom($resolved)
        $type = $assembly.GetType('RamScope.Services.Updates.UpdateManifestParser', $true)
        $method = $type.GetMethod('Parse', [Reflection.BindingFlags]'Public, Static')
        if ($null -eq $method) { throw 'UpdateManifestParser.Parse was not found in the assembly.' }
        $null = $method.Invoke($null, @($Json, $ExpectedChannel))
        return [pscustomobject]@{ Status = 'Passed'; Detail = 'The real UpdateManifestParser accepted the manifest.' }
    }
    catch [System.Reflection.TargetInvocationException] {
        $inner = $_.Exception.InnerException
        $message = if ($null -ne $inner) { $inner.Message } else { $_.Exception.Message }
        return [pscustomobject]@{ Status = 'Failed'; Detail = $message }
    }
    catch {
        return [pscustomobject]@{ Status = 'Skipped'; Detail = $_.Exception.Message }
    }
}

# ------------------------------------------------------------------------ JSON text

# Escapes a string for inclusion in JSON. Keeps UTF-8 characters readable and
# escapes only what the JSON grammar requires.
function ConvertTo-RscJsonString {
    param([string]$Value)

    $builder = New-Object System.Text.StringBuilder
    $null = $builder.Append('"')
    foreach ($character in $Value.ToCharArray()) {
        $code = [int]$character
        if ($character -eq '"') { $null = $builder.Append('\"') }
        elseif ($character -eq '\') { $null = $builder.Append('\\') }
        elseif ($code -eq 8) { $null = $builder.Append('\b') }
        elseif ($code -eq 9) { $null = $builder.Append('\t') }
        elseif ($code -eq 10) { $null = $builder.Append('\n') }
        elseif ($code -eq 12) { $null = $builder.Append('\f') }
        elseif ($code -eq 13) { $null = $builder.Append('\r') }
        elseif ($code -lt 32) { $null = $builder.Append(('\u{0:x4}' -f $code)) }
        else { $null = $builder.Append($character) }
    }
    $null = $builder.Append('"')
    $builder.ToString()
}

# -------------------------------------------------------------------- property access

# StrictMode-safe property read: returns $null for a missing member instead of
# throwing, so validation reports the same messages as the application parser.
function Get-RscProperty {
    param($Object, [string]$Name)

    if ($null -eq $Object) { return $null }
    $property = $Object.PSObject.Properties[$Name]
    if ($null -eq $property) { return $null }
    return $property.Value
}

# --------------------------------------------------------------------------- validate

if ($PSCmdlet.ParameterSetName -eq 'Validate') {
    try {
        $path = (Resolve-Path -LiteralPath $ValidateManifest).Path
        $json = [IO.File]::ReadAllText($path)
        $manifest = Test-RscManifestText -Json $json -ExpectedChannel 'stable'

        Write-Section 'Manifest is valid'
        Write-Fact 'File' $path
        Write-Fact 'Product' $manifest.Product
        Write-Fact 'Version' $manifest.VersionText
        Write-Fact 'Channel' $manifest.Channel
        Write-Fact 'Asset name' $manifest.Asset.Name
        Write-Fact 'Asset URL' $manifest.Asset.Url
        Write-Fact 'Size' ("{0} bytes" -f $manifest.Asset.SizeBytes)
        Write-Fact 'SHA-256' $manifest.Asset.Sha256
        Write-Fact 'Notes length' ("{0} characters" -f $manifest.ReleaseNotes.Length)
        Write-Host ''
        Write-Host 'Nothing was modified.' -ForegroundColor Green
        exit 0
    }
    catch {
        Write-Host ''
        Write-Host ('INVALID MANIFEST: ' + $_.Exception.Message) -ForegroundColor Red
        Write-Host 'The application would reject this file. Nothing was modified.' -ForegroundColor Red
        exit 1
    }
}

# --------------------------------------------------------------------------- generate

try {
    Write-Section '1. Input checks'

    $semantic = ConvertTo-RscSemanticVersion $Version
    if ($null -eq $semantic) { throw ("'{0}' is not a valid semantic version." -f $Version) }
    Write-Fact 'Version' $semantic.Text
    Write-Fact 'Channel' $Channel

    if ($null -ne $semantic.PreRelease) {
        throw ("Version '{0}' is a prerelease. The stable channel must not publish prerelease versions; keep them under docs/prerelease/." -f $semantic.Text)
    }

    if (-not [string]::Equals($Product, 'RSClean', [StringComparison]::OrdinalIgnoreCase)) {
        throw ("Product must be 'RSClean'; the application rejects any other identifier (got '{0}')." -f $Product)
    }
    Write-Fact 'Product' 'RSClean'

    $zip = (Resolve-Path -LiteralPath $ZipPath).Path
    if (-not (Test-Path -LiteralPath $zip -PathType Leaf)) { throw ("Release ZIP not found: {0}" -f $ZipPath) }
    if ([IO.Path]::GetExtension($zip) -ne '.zip') { Write-Warning 'The release asset does not have a .zip extension.' }

    $zipFile = Get-Item -LiteralPath $zip
    Write-Fact 'ZIP' $zip

    if ([string]::IsNullOrWhiteSpace($AssetName)) { $AssetName = $zipFile.Name }
    if ([string]::IsNullOrWhiteSpace($AssetName) -or
        $AssetName.IndexOfAny([char[]]@('\', '/', ':', '*', '?', '"', '<', '>', '|')) -ge 0) {
        throw ("Asset name '{0}' is not acceptable to the application." -f $AssetName)
    }
    Write-Fact 'Asset name' $AssetName

    $uri = $null
    if (-not [Uri]::TryCreate($AssetUrl, [UriKind]::Absolute, [ref]$uri) -or $uri.Scheme -ne 'https') {
        throw 'AssetUrl must be an absolute HTTPS URL.'
    }
    Write-Fact 'Asset URL' $uri.AbsoluteUri

    if (-not [string]::Equals($AssetName, $zipFile.Name, [StringComparison]::OrdinalIgnoreCase)) {
        Write-Warning ("AssetName '{0}' differs from the ZIP file name '{1}'; make sure the URL really serves that file." -f $AssetName, $zipFile.Name)
    }
    if (-not $uri.AbsoluteUri.EndsWith('/' + $AssetName, [StringComparison]::OrdinalIgnoreCase)) {
        Write-Warning ("The asset URL does not end with '/{0}'. Double-check the release asset link." -f $AssetName)
    }

    $notes = $null
    if (-not [string]::IsNullOrWhiteSpace($ReleaseNotes) -and -not [string]::IsNullOrWhiteSpace($ReleaseNotesPath)) {
        throw 'Provide either -ReleaseNotes or -ReleaseNotesPath, not both.'
    }
    if (-not [string]::IsNullOrWhiteSpace($ReleaseNotesPath)) {
        $notesFile = (Resolve-Path -LiteralPath $ReleaseNotesPath).Path
        $notes = [IO.File]::ReadAllText($notesFile)
        Write-Fact 'Notes file' $notesFile
    }
    elseif (-not [string]::IsNullOrWhiteSpace($ReleaseNotes)) {
        $notes = $ReleaseNotes
    }
    else {
        throw 'Release notes are required: pass -ReleaseNotes or -ReleaseNotesPath. The application rejects an empty manifest.'
    }

    $notes = $notes.Trim()
    if ($notes.Length -eq 0) { throw 'Release notes must not be empty.' }
    if ($notes.Length -gt $script:MaxReleaseNotes) {
        throw ("Release notes are {0} characters; the application allows at most {1}." -f $notes.Length, $script:MaxReleaseNotes)
    }
    Write-Fact 'Notes length' ("{0} characters" -f $notes.Length)

    Write-Section '2. Measure the real archive'

    $sizeBytes = [int64]$zipFile.Length
    if ($sizeBytes -le 0) { throw 'The release ZIP is empty.' }
    $sha256 = (Get-FileHash -Algorithm SHA256 -LiteralPath $zip).Hash.ToUpperInvariant()
    Write-Fact 'Size' ("{0} bytes" -f $sizeBytes)
    Write-Fact 'SHA-256' $sha256

    $archiveInfo = Get-RscReleaseArchiveInfo -Path $zip
    Write-Fact 'Entries' ([string]$archiveInfo.EntryCount)
    Write-Fact 'Payload root' $archiveInfo.PayloadRoot
    Write-Fact 'Payload exe' ("{0} ({1})" -f $archiveInfo.ExeEntry, $archiveInfo.ExeSha256.Substring(0, 16) + '...')

    Write-Section '3. Build the manifest'

    $manifestText = @(
        '{'
        ('  "product": {0},' -f (ConvertTo-RscJsonString 'RSClean'))
        ('  "version": {0},' -f (ConvertTo-RscJsonString $semantic.Text))
        ('  "channel": {0},' -f (ConvertTo-RscJsonString $Channel))
        ('  "releaseNotes": {0},' -f (ConvertTo-RscJsonString $notes))
        '  "asset": {'
        ('    "name": {0},' -f (ConvertTo-RscJsonString $AssetName))
        ('    "url": {0},' -f (ConvertTo-RscJsonString $uri.AbsoluteUri))
        ('    "sizeBytes": {0},' -f $sizeBytes)
        ('    "sha256": {0}' -f (ConvertTo-RscJsonString $sha256))
        '  }'
        '}'
    )
    $json = ($manifestText -join "`n") + "`n"

    Write-Section '4. Validate with the application contract'

    $parsed = Test-RscManifestText -Json $json -ExpectedChannel $Channel
    Write-Host '  Schema mirror: PASS' -ForegroundColor Green
    Write-Fact 'Parsed version' $parsed.VersionText
    Write-Fact 'Parsed size' ([string]$parsed.Asset.SizeBytes)

    $crossCheck = $null
    if (-not [string]::IsNullOrWhiteSpace($AppDll)) {
        $crossCheck = Invoke-RscAppParserCrossCheck -DllPath $AppDll -Json $json -ExpectedChannel $Channel
        switch ($crossCheck.Status) {
            'Passed'  { Write-Host ('  Real parser:   PASS - ' + $crossCheck.Detail) -ForegroundColor Green }
            'Failed'  { throw ('The real application parser rejected the manifest: ' + $crossCheck.Detail) }
            default   { Write-Warning ('Real parser cross-check skipped: ' + $crossCheck.Detail) }
        }
    }
    else {
        Write-Host '  Real parser:   not requested (use -AppDll to enable)' -ForegroundColor DarkGray
    }

    Write-Section '5. Version guards'

    $publishedPath = Join-Path $repoRoot 'docs\stable\latest.json'
    if (Test-Path -LiteralPath $publishedPath) {
        $published = Test-RscManifestText -Json ([IO.File]::ReadAllText($publishedPath)) -ExpectedChannel 'stable'
        Write-Fact 'Published' $published.VersionText
        if ((Compare-RscVersion $semantic $published.Version) -le 0) {
            if (-not $Force) {
                throw ("Version {0} is not newer than the published stable {1}. Publish a higher version, or pass -Force if you are deliberately republishing." -f $semantic.Text, $published.VersionText)
            }
            Write-Warning 'Force was given: replacing an equal or lower stable version.'
        }
    }
    else {
        Write-Fact 'Published' 'none yet'
    }

    if ([string]::IsNullOrWhiteSpace($OutputPath)) {
        $OutputPath = Join-Path $repoRoot 'out\latest.json'
    }
    $outputFull = [IO.Path]::GetFullPath($OutputPath)

    if ([string]::Equals($outputFull, [IO.Path]::GetFullPath($publishedPath), [StringComparison]::OrdinalIgnoreCase)) {
        if (-not $Force) {
            throw 'Refusing to write directly to docs\stable\latest.json. Write to out\ first, review it, then copy it deliberately (or pass -Force).'
        }
        Write-Warning 'Force was given: writing straight into the published manifest path.'
    }

    Write-Section '6. Write outputs'

    $outputDirectory = Split-Path -Parent $outputFull
    if (-not [string]::IsNullOrEmpty($outputDirectory) -and -not (Test-Path -LiteralPath $outputDirectory)) {
        $null = New-Item -ItemType Directory -Path $outputDirectory -Force
    }

    $utf8 = New-Object System.Text.UTF8Encoding($false)
    [IO.File]::WriteAllText($outputFull, $json, $utf8)

    $verificationPath = Join-Path $outputDirectory ('release-{0}-verification.txt' -f $semantic.Text)
    $manifestHash = (Get-FileHash -Algorithm SHA256 -LiteralPath $outputFull).Hash

    $lines = New-Object System.Collections.Generic.List[string]
    function Add-Line([string]$Text) { $lines.Add($Text) }

    Add-Line 'RSClean release manifest verification'
    Add-Line ('Generated        : {0:yyyy-MM-dd HH:mm:ss}' -f (Get-Date))
    Add-Line ('Tool             : New-RSCleanReleaseManifest.ps1 v' + $script:ToolVersion)
    Add-Line ''
    Add-Line 'Manifest'
    Add-Line ('  path           : ' + $outputFull)
    Add-Line ('  sha256         : ' + $manifestHash)
    Add-Line ''
    Add-Line 'Release package'
    Add-Line ('  path           : ' + $zip)
    Add-Line ('  bytes          : ' + $sizeBytes)
    Add-Line ('  sha256         : ' + $sha256)
    Add-Line ('  entries        : ' + $archiveInfo.EntryCount)
    Add-Line ('  payload root   : ' + $archiveInfo.PayloadRoot)
    Add-Line ('  payload exe    : ' + $archiveInfo.ExeEntry)
    Add-Line ('  payload sha256 : ' + $archiveInfo.ExeSha256)
    Add-Line ''
    Add-Line 'Manifest content'
    Add-Line ('  product        : RSClean')
    Add-Line ('  version        : ' + $semantic.Text)
    Add-Line ('  channel        : ' + $Channel)
    Add-Line ('  asset name     : ' + $AssetName)
    Add-Line ('  asset url      : ' + $uri.AbsoluteUri)
    Add-Line ('  size declared  : ' + $sizeBytes)
    Add-Line ('  hash declared  : ' + $sha256)
    Add-Line ('  notes length   : ' + $notes.Length)
    Add-Line ''
    Add-Line 'Checks'
    Add-Line '  schema mirror  : PASS'
    if ($null -ne $crossCheck) { Add-Line ('  real parser    : ' + $crossCheck.Status) }
    else { Add-Line '  real parser    : not requested' }
    Add-Line ('  published      : ' + $(if (Test-Path -LiteralPath $publishedPath) { 'exists; version guard applied' } else { 'none (first stable release)' }))
    Add-Line ''
    Add-Line 'Reminders'
    Add-Line '  - The package is unsigned: keep requireAuthenticode false until a'
    Add-Line '    code-signing certificate is in use, or updates will be refused.'
    Add-Line '  - Do not edit latest.json after this point. Regenerate from the ZIP.'
    Add-Line '  - Nothing was uploaded, committed or published by this script.'
    Add-Line ''
    Add-Line 'After uploading the asset, confirm the live URL serves exactly these bytes:'
    Add-Line ('  (Invoke-WebRequest -Uri "<asset url>" -Method Head).Headers["Content-Length"]')
    Add-Line ('  expected: {0}' -f $sizeBytes)

    [IO.File]::WriteAllLines($verificationPath, $lines, $utf8)

    Write-Fact 'Manifest' $outputFull
    Write-Fact 'Verification' $verificationPath
    Write-Fact 'Manifest hash' $manifestHash

    Write-Section 'Done - nothing was published'
    Write-Host '  Review the two files above, then copy the manifest to docs\stable\latest.json' -ForegroundColor Gray
    Write-Host '  and commit it as described in PUBLISHING-GUIDE.md.' -ForegroundColor Gray
    Write-Host ''
    exit 0
}
catch {
    Write-Host ''
    Write-Host ('FAILED: ' + $_.Exception.Message) -ForegroundColor Red
    Write-Host 'No manifest was published. Fix the input and run the script again.' -ForegroundColor Red
    exit 1
}
