# RSClean release publishing guide

This guide covers the one-time GitHub setup and the exact procedure for publishing a stable
RSClean release through this repository. It is written for Windows PowerShell 5.1 or later.

Nothing in this repository is published automatically. Every step below is deliberate.

---

## 0. Placeholders used in this guide

| Placeholder | Meaning |
|---|---|
| `<GITHUB_USERNAME>` | The lowercase GitHub account or organisation that owns the repository |
| `<TAG>` | The git tag of the release, for example `v1.2.0` |
| `<VERSION>` | The semantic version, for example `1.2.0` |

Public URLs:

```
Site:      https://<GITHUB_USERNAME>.github.io/RSClean-Releases/
Manifest:  https://<GITHUB_USERNAME>.github.io/RSClean-Releases/stable/latest.json
Asset:     https://github.com/<GITHUB_USERNAME>/RSClean-Releases/releases/download/<TAG>/RSClean-<VERSION>-win-x64.zip
```

---

## 1. One-time repository setup

### 1.1 Create the repository

1. Create a **public** repository named exactly `RSClean-Releases`.
2. Do not initialise it with source code. This repository holds metadata only.
3. Enable two-factor authentication on the account and require it for the organisation, if
   applicable. Write access to this repository is effectively release-signing authority.
4. Add a branch protection rule for `main` requiring pull requests for changes under
   `docs/stable/`. This makes manifest changes reviewable.

### 1.2 Upload the prepared files

Upload the contents of this folder, keeping the structure:

```
README.md
MANIFEST-SCHEMA.md
PUBLISHING-GUIDE.md
updates.json.example
docs/
    .nojekyll
    index.html
    stable/
        README.md
        latest.json.example
    prerelease/
        README.md
        latest.json.example
tools/
    New-RSCleanReleaseManifest.ps1
```

`docs/.nojekyll` tells GitHub Pages to serve the folder verbatim instead of running Jekyll.
Keep it.

### 1.3 Enable GitHub Pages

1. Repository **Settings -> Pages**.
2. **Source**: *Deploy from a branch*.
3. **Branch**: `main`, **folder**: `/docs`.
4. Save. Wait for the deployment to finish.
5. Open `https://<GITHUB_USERNAME>.github.io/RSClean-Releases/` and confirm the landing page
   appears and the URL contains no `404`.

The manifest URL is now live but returns 404 until `docs/stable/latest.json` exists. That is
correct for a repository with no stable release: clients report a source error and change
nothing.

### 1.4 Optional: custom domain

A custom domain works, but it changes the manifest URL. If you add one, update
`updates.json` for every client and keep the redirect from the `github.io` name working. For
the first release, prefer the plain `github.io` URL.

### 1.5 What must never be added

- C# or XAML source, project files or solution files.
- The full project archive or any build output.
- Logs, development backups, screenshots of a personal machine.
- Credentials, tokens, private configuration, `.env` files.
- Any `updates.json` that is presented as active configuration.

---

## 2. Release prerequisites

Before generating a manifest, all of the following must be true:

- [ ] The release ZIP is built from the tagged source and has passed the release checks.
- [ ] The ZIP is named `RSClean-<VERSION>-win-x64.zip`.
- [ ] The ZIP contains `app/RamScope.exe` (or `RamScope.exe` at the root) and all runtime
      dependencies.
- [ ] The version is a **stable** semantic version. No `-rc`, `-beta` or `-preview` suffix.
- [ ] The version is strictly greater than the published stable version.
- [ ] Release notes exist as plain text or Markdown and are at most 20,000 characters.
- [ ] You have the exact SHA-256 and byte size of the ZIP, computed from the file you will
      upload. The generator does this for you.

---

## 3. Publish a release

### 3.1 Create the GitHub release and upload the ZIP

1. Repository **Releases -> Draft a new release**.
2. **Choose a tag**: create `v<VERSION>` on the release commit.
3. **Title**: `RSClean <VERSION>`.
4. **Description**: paste the release notes.
5. Attach `RSClean-<VERSION>-win-x64.zip` as a release asset.
6. Leave **Set as the latest release** checked and **This is a pre-release** unchecked.
7. Publish the release.

Record the browser download URL of the asset. It looks like:

```
https://github.com/<GITHUB_USERNAME>/RSClean-Releases/releases/download/v<VERSION>/RSClean-<VERSION>-win-x64.zip
```

Do not rename or replace the asset after publication. The manifest pins its hash.

### 3.2 Generate the manifest

From the repository root:

```powershell
.\tools\New-RSCleanReleaseManifest.ps1 `
    -Version 1.2.0 `
    -ZipPath .\RSClean-1.2.0-win-x64.zip `
    -AssetUrl 'https://github.com/<GITHUB_USERNAME>/RSClean-Releases/releases/download/v1.2.0/RSClean-1.2.0-win-x64.zip' `
    -ReleaseNotesPath .\RELEASE-NOTES-1.2.0.md
```

The script will:

1. refuse a prerelease version on the stable channel;
2. refuse a non-`RSClean` product identifier;
3. confirm the ZIP exists, open it, reject duplicate/unsafe entries, and require a usable
   `RamScope.exe` payload;
4. compute the real byte size and SHA-256 of the ZIP;
5. build `out/latest.json` in the exact schema;
6. re-validate the JSON with a strict mirror of the application parser;
7. refuse a version that is not newer than `docs/stable/latest.json` unless `-Force`;
8. write `out/release-<VERSION>-verification.txt`.

It never writes into `docs/`, never calls the network, and never commits or publishes.

Optional: cross-check with the real parser from a built `RamScope.dll`:

```powershell
.\tools\New-RSCleanReleaseManifest.ps1 -Version 1.2.0 -ZipPath .\RSClean-1.2.0-win-x64.zip `
    -AssetUrl 'https://...' -ReleaseNotesPath .\RELEASE-NOTES-1.2.0.md `
    -AppDll 'C:\path\to\RamScope.dll'
```

The cross-check requires a runtime that can load the assembly. If it cannot, the script warns
and continues with the schema mirror, which implements the same rules.

### 3.3 Review the output

Open both files:

- `out/latest.json` - confirm version, notes, size, hash and URL.
- `out/release-<VERSION>-verification.txt` - confirm the numbers match the uploaded asset.

Cross-check the size against what the release asset actually serves:

```powershell
$url = 'https://github.com/<GITHUB_USERNAME>/RSClean-Releases/releases/download/v1.2.0/RSClean-1.2.0-win-x64.zip'
$head = Invoke-WebRequest -Uri $url -Method Head -UseBasicParsing
$head.Headers['Content-Length']
```

The value must equal `asset.sizeBytes`. If it does not, stop: the wrong file was measured or
the wrong asset was uploaded.

### 3.4 Commit the manifest

```powershell
Copy-Item .\out\latest.json .\docs\stable\latest.json -Force
git add docs/stable/latest.json
git commit -m "Publish stable manifest 1.2.0"
git push
```

Wait for the Pages deployment to finish.

### 3.5 Verify the live result

```powershell
$url = 'https://<GITHUB_USERNAME>.github.io/RSClean-Releases/stable/latest.json'
$manifest = Invoke-RestMethod -Uri $url -UseBasicParsing
$manifest.version
$manifest.asset.sha256

$asset = $manifest.asset.url
$tmp = Join-Path $env:TEMP 'rsclean-asset-check.zip'
Invoke-WebRequest -Uri $asset -OutFile $tmp -UseBasicParsing
(Get-Item $tmp).Length
(Get-FileHash -Algorithm SHA256 $tmp).Hash
Remove-Item $tmp
```

The size and hash must match the manifest exactly.

### 3.6 Test the client path (optional but recommended)

On a disposable machine, place a real `updates.json` next to the installed `RamScope.exe`
(or at `%LOCALAPPDATA%\RamScope\updates.json`), then use **Check for Updates**. Confirm:

- the version and release notes are shown before download;
- the download completes and the hash check passes;
- installation asks for a second confirmation and creates a backup.

Remove the configuration afterwards if this machine should stay on the default
"not configured" state.

---

## 4. Rollback and withdrawal

The manifest is the switch. Clients only change when it changes.

| Situation | Deliberate action |
|---|---|
| Bad release discovered before the manifest is published | Delete the GitHub release; nothing was served. |
| Bad manifest published, asset still valid | Commit a corrected manifest for the same version if the bytes did not change; otherwise withdraw. |
| Bad asset published | Publish a **new higher version** with the fix. Never re-upload different bytes under the old name. |
| Must stop all stable updates | Delete `docs/stable/latest.json`, commit, push. Clients receive an HTTP error, report a source error and make no change. |
| Need to restore the previous version | Restore the previous `latest.json` from git history and commit it. The generator refuses downgrades without `-Force`; here you are editing the served file directly and deliberately. |

After any change, re-run the verification in 3.5. GitHub Pages caches briefly; wait for the
deployment rather than re-uploading assets.

---

## 5. Prerelease handling

- Prerelease versions (`1.2.0-rc.1`, `1.2.0-beta.2`) are never placed in
  `docs/stable/`.
- Publish them as GitHub **pre-releases** and, if needed, prepare metadata under
  `docs/prerelease/`. The `1.1.0-rc.1` client ignores that channel entirely: its
  configuration accepts only `stable`, and the parser rejects any other channel.
- The generator refuses a prerelease `-Version` on the stable channel by design.
- Release candidate `1.1.0-rc.1` remains a direct download. It is not the stable
  `latest.json`.

---

## 6. Security and publication checklist

Run through this before every manifest commit.

### Repository

- [ ] Repository is public and contains no source code, project files or build output.
- [ ] No credentials, tokens, `.env` files or private configuration in the tree or history.
- [ ] Two-factor authentication is enabled for every account with write access.
- [ ] `docs/stable/` changes go through a pull request or a reviewed commit.
- [ ] The repository has no GitHub Actions workflow that can rewrite `latest.json`
      automatically.

### Release asset

- [ ] The ZIP was built from the tagged source and passed release checks.
- [ ] The asset name includes the exact version and `win-x64`.
- [ ] The asset was uploaded once and not replaced.
- [ ] The live `Content-Length` equals `asset.sizeBytes`.
- [ ] The live SHA-256 equals `asset.sha256`.
- [ ] The asset URL starts with `https://` and returns HTTP 200 (redirects to
      `objects.githubusercontent.com` are expected and safe).

### Manifest

- [ ] Generated by the script, not hand-edited.
- [ ] `product` is exactly `RSClean`.
- [ ] `version` is stable, strictly greater than the previous stable version.
- [ ] `channel` is `stable`.
- [ ] `releaseNotes` is non-empty, accurate and under 20,000 characters.
- [ ] `asset.name` contains no path separators or shell metacharacters.
- [ ] `asset.sizeBytes` is the exact uploaded byte count.
- [ ] `asset.sha256` is 64 hexadecimal characters and matches the uploaded file.
- [ ] `New-RSCleanReleaseManifest.ps1 -ValidateManifest docs\stable\latest.json` passes after
      the copy.
- [ ] The live manifest URL returns the committed content.

### Client configuration

- [ ] `requireAuthenticode` stays `false` while packages are unsigned.
- [ ] `updates.json` is only deployed to machines that should check for updates.
- [ ] The application is not shipped with a placeholder or non-resolving manifest URL.

---

## 7. Troubleshooting

| Symptom | Likely cause | Fix |
|---|---|---|
| Pages URL returns 404 | Pages not enabled, wrong folder, or deployment still running | Settings -> Pages: `main` / `/docs`; wait for the deployment |
| `latest.json` 404 but other files work | File not committed yet | Commit `docs/stable/latest.json` |
| Client says "Update source not configured" | No `updates.json`, or the channel is not `stable` | Check both configuration locations |
| Client reports an invalid manifest | Field missing, wrong product, non-HTTPS URL, size 0, or bad hash | Run `-ValidateManifest`; compare with `MANIFEST-SCHEMA.md` |
| Download aborts at the size check | Declared size differs from the served bytes | Regenerate the manifest from the exact uploaded file |
| Download aborts at the hash check | Asset replaced or regenerated after hashing | Re-upload as a new version; never reuse the name |
| Update refused with Authenticode error | `requireAuthenticode: true` with an unsigned package | Set it to `false` until signing is in place |
| Old manifest still served | Pages cache/deployment lag | Wait for the deployment; do not re-upload assets |

---

## 8. Manifest URL summary

| Purpose | URL |
|---|---|
| Stable manifest (live after first stable release) | `https://<GITHUB_USERNAME>.github.io/RSClean-Releases/stable/latest.json` |
| Manifest template (never live) | `https://<GITHUB_USERNAME>.github.io/RSClean-Releases/stable/latest.json.example` |
| Landing page | `https://<GITHUB_USERNAME>.github.io/RSClean-Releases/` |
| Release assets | `https://github.com/<GITHUB_USERNAME>/RSClean-Releases/releases/download/<TAG>/<ASSET>` |

Replace `<GITHUB_USERNAME>` everywhere before enabling any client configuration.
