# RSClean update manifest schema (v1)

This document describes the **exact** contract enforced by the RSClean updater in
`1.1.0-rc.1`. It is a description of the existing code, not a proposal. Do not rename,
re-case or restructure fields: the application validates them as documented here.

Source of truth:

| Concern | File |
|---|---|
| Manifest DTO, parsing and validation | `RamScope.App\Services\Updates\UpdateModels.cs` (`UpdateManifestParser.Parse`) |
| Update configuration (`updates.json`) | `RamScope.App\Services\Updates\UpdateSource.cs` (`UpdateConfiguration.Load`) |
| Version comparison and download verification | `RamScope.App\Services\Updates\UpdateService.cs` |
| HTTPS transport | `RamScope.App\Services\Updates\UpdateSource.cs` (`HttpUpdateSource`) |

---

## 1. Manifest (`latest.json`)

A single JSON object. The parser deserializes with
`PropertyNameCaseInsensitive = true`, so `Product` and `product` are equivalent, and
unknown members are ignored (that is why `_comment` is tolerated). The canonical
form below is the one this repository uses.

```json
{
  "product": "RSClean",
  "version": "1.2.0",
  "channel": "stable",
  "releaseNotes": "Short, plain-text release notes.",
  "asset": {
    "name": "RSClean-1.2.0-win-x64.zip",
    "url": "https://github.com/<OWNER>/RSClean-Releases/releases/download/v1.2.0/RSClean-1.2.0-win-x64.zip",
    "sizeBytes": 66287022,
    "sha256": "<64 UPPERCASE HEX CHARACTERS>"
  }
}
```

### 1.1 Fields

| Field | Type | Required | Validation performed by the app |
|---|---|---|---|
| `product` | string | yes | Must equal `RSClean` (case-insensitive, `OrdinalIgnoreCase`). Anything else is rejected. |
| `version` | string | yes | Must parse as a semantic version. An optional leading `v`/`V` is accepted. Build metadata after `+` is ignored. One to three numeric parts, each a non-negative integer written with digits only. An optional `-prerelease` suffix is allowed. |
| `channel` | string | yes | Must equal the configured channel. The app only configures `stable`; `prerelease` is rejected before any request. |
| `releaseNotes` | string | yes | Must not be empty or whitespace after trimming, and must be at most **20,000** characters. It is trimmed before display. |
| `asset` | object | yes | Must be present and non-null. |
| `asset.name` | string | yes | Non-empty and must not contain any of `\ / : * ? " < > |`. Used as a display/file name only. |
| `asset.url` | string | yes | Must be an absolute URI with the `https` scheme. `http`, relative paths and `file:` are rejected. |
| `asset.sizeBytes` | number | yes | Must be an integer **greater than zero**. It must equal the exact byte length of the ZIP (see 2.2). |
| `asset.sha256` | string | yes | Must be exactly **64** characters, every one a hexadecimal digit (0-9, a-f, A-F). Stored and compared uppercase. |

Unknown members are ignored, at both the top level and inside `asset`.

### 1.2 Parsed representation

`UpdateManifestParser.Parse` returns:

```csharp
UpdateManifest(
    Product:      "RSClean",                    // always the literal
    Version:      SemanticVersion,              // parsed, ordered
    VersionText:  "1.2.0",                      // normalized: no "v", no build metadata
    Channel:      <manifest channel>,           // as supplied
    ReleaseNotes: <trimmed notes>,
    Asset:        UpdateAsset(Name, Url, SizeBytes, Sha256 /* uppercase */))
```

---

## 2. How the app uses the manifest

### 2.1 Update check

1. `updates.json` is located next to `RamScope.exe`, or at
   `%LOCALAPPDATA%\RamScope\updates.json`. With no file, the check is disabled and no
   network request is made.
2. The manifest URL is fetched over HTTPS (45 s timeout; manifests over 1,000,000 bytes
   are refused by `Content-Length`).
3. `UpdateManifestParser.Parse(json, "stable")` runs all validation in 1.1.
4. The manifest version is compared with the installed informational version:
   - manifest version **lower or equal** -> `UpToDate`;
   - **higher** -> `Available`, and the release notes are shown before any download.

Version ordering follows the local `SemanticVersion` comparer: numeric parts first, then
prerelease identifiers (`1.1.0-rc.1 < 1.1.0`, numeric identifiers compare numerically).

> Consequence for this repository: a stable manifest must always carry a version strictly
> greater than the installed build. `1.1.0-rc.1` is a release candidate and must never be
> published as the stable `latest.json`.

### 2.2 Download and verification

After the user explicitly confirms:

1. The asset URL is re-validated as absolute HTTPS.
2. The file is streamed to
   `%LOCALAPPDATA%\RamScope\updates\downloads\<version>-<guid>.zip`.
3. **Exact size check**: the received byte count must equal `asset.sizeBytes`. A mismatch
   aborts the update and deletes the partial file.
4. **SHA-256 check**: the computed hash must equal `asset.sha256`
   (`OrdinalIgnoreCase`). A mismatch aborts the update.
5. **Authenticode**: `WinVerifyTrust` result is evaluated. An invalid signature always
   aborts. If the configuration sets `requireAuthenticode: true`, an unsigned package also
   aborts. The current package is **unsigned**, so `requireAuthenticode` must stay `false`
   until a code-signing certificate is used.
6. Extraction rejects absolute or `..` paths (zip-slip protection). The payload must
   contain `RamScope.exe` at `app/RamScope.exe`, `RamScope.exe` at the root, or exactly one
   `RamScope.exe` anywhere in the archive.
7. Application is applied by a helper that waits for the process to exit, backs up the
   install directory, copies the payload, and restores on failure.

### 2.3 Practical consequence for release assets

- `sizeBytes` must be the byte length of the file that the URL actually serves, **not** the
  size of a local staging copy. Re-run the generator against the exact uploaded bytes.
- GitHub release asset URLs redirect to `objects.githubusercontent.com`; the .NET handler
  follows redirects and preserves HTTPS. The final response must return `Content-Length`
  equal to `sizeBytes` or the download aborts.
- Never edit a published `latest.json` by hand to point at different bytes. Generate a new
  one from the real file.

---

## 3. Configuration file (`updates.json`)

Read from the first of these that exists:

1. `%LOCALAPPDATA%\Programs\RamScope\updates.json` (next to `RamScope.exe`)
2. `%LOCALAPPDATA%\RamScope\updates.json`

```json
{
  "manifestUrl": "https://<OWNER>.github.io/RSClean-Releases/stable/latest.json",
  "channel": "stable",
  "requireAuthenticode": false
}
```

| Field | Rule |
|---|---|
| `manifestUrl` | Absolute URI, `https` scheme. Anything else disables the check and records an error. |
| `channel` | Optional. Defaults to `stable`. Any value other than `stable` disables the check: only the stable channel is implemented. |
| `requireAuthenticode` | Optional boolean. Only the literal JSON `true` enables it. Keep `false` for unsigned builds. |

Unknown fields are ignored. `_comment` is allowed and ignored.

This repository ships `updates.json.example` only. It is **not** active configuration and is
never installed by the RSClean installer. Enabling it is a deliberate, separate decision
made by the publisher after the first stable release is live.

---

## 4. Stability rules

1. **Immutable versions.** A published version's asset bytes never change. Fixes ship as a
   new version.
2. **Monotonic versions.** `latest.json` must only ever move forward. The generator refuses
   to write a version lower than or equal to the currently published stable manifest unless
   `-Force` is passed.
3. **No prerelease on stable.** The generator refuses a `-Version` containing a prerelease
   suffix on the stable channel.
4. **One asset per version.** The ZIP named in `asset.name` is uploaded once to the GitHub
   release and never replaced.
5. **Channels stay separate.** Stable is served from `docs/stable/latest.json`; prerelease
   material belongs under `docs/prerelease/` and is not consumed by `1.1.0-rc.1` clients.
