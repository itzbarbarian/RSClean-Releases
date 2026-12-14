# RSClean Releases

Release metadata and update manifests for **RSClean** (SMART CLEANUP & MONITOR), published
via GitHub Pages.

This repository contains **release metadata only**. The RSClean application source code is
private and is not published here.

---

## What lives here

| Path | Purpose |
|---|---|
| `docs/` | GitHub Pages root (served as the public site) |
| `docs/index.html` | Landing page for the repository |
| `docs/stable/latest.json` | The stable update manifest (added only when a stable release exists) |
| `docs/stable/latest.json.example` | Schema-accurate template; never served as `latest.json` |
| `docs/prerelease/` | Reserved space for future prerelease metadata (not read by current clients) |
| `MANIFEST-SCHEMA.md` | Exact manifest contract enforced by the application |
| `PUBLISHING-GUIDE.md` | Step-by-step release and rollback procedure |
| `tools/New-RSCleanReleaseManifest.ps1` | Generates and validates a manifest from a real ZIP |
| `updates.json.example` | Configuration template for the publisher; not active configuration |

---

## Update endpoint

RSClean checks for updates only when the publisher has placed a real `updates.json` file on
the machine and the user chooses **Check for Updates**. The stable manifest is intended to be
served from:

```
https://<GITHUB_USERNAME>.github.io/RSClean-Releases/stable/latest.json
```

Replace `<GITHUB_USERNAME>` with the lowercase GitHub account or organisation that owns this
repository. GitHub Pages project sites are case-insensitive, but use lowercase consistently.

The package itself is downloaded from the GitHub **Release** that the manifest points at, for
example:

```
https://github.com/<GITHUB_USERNAME>/RSClean-Releases/releases/download/v1.2.0/RSClean-1.2.0-win-x64.zip
```

---

## Status

- Current public application build: **1.1.0-rc.1** (release candidate).
- Stable channel: **no stable release has been published yet**.
- `docs/stable/latest.json` does not exist until the first stable release is ready. CI or a
  maintainer must not create it from the example.

---

## Publishing a release (short version)

1. Build the release ZIP and record its byte size and SHA-256.
2. Create a GitHub Release with an immutable tag (for example `v1.2.0`) and upload the ZIP
   as a release asset.
3. Generate the manifest from the **exact uploaded file**:

   ```powershell
   .\tools\New-RSCleanReleaseManifest.ps1 `
       -Version 1.2.0 `
       -ZipPath .\RSClean-1.2.0-win-x64.zip `
       -AssetUrl 'https://github.com/<GITHUB_USERNAME>/RSClean-Releases/releases/download/v1.2.0/RSClean-1.2.0-win-x64.zip' `
       -ReleaseNotesPath .\RELEASE-NOTES-1.2.0.md
   ```

4. Review `out/latest.json` and `out/release-1.2.0-verification.txt`.
5. Copy the generated file to `docs/stable/latest.json`, commit and push.
6. Verify the live URL returns the same bytes you generated.

Full procedure, including rollback and the security checklist: `PUBLISHING-GUIDE.md`.

---

## Manifest contract

The updater validates product, semantic version, stable channel, release notes, an absolute
HTTPS asset URL, a positive declared size and a 64-character SHA-256. The precise rules and
failure modes are documented in `MANIFEST-SCHEMA.md`.

Unknown JSON members are ignored, so extra documentation fields such as `_comment` are
harmless. Renaming or re-casing a required field is not.

---

## Security notes

- The published manifest is public by design. It contains no secrets.
- A manifest is trusted input: it names a URL, a size and a hash. Protect the repository
  account with two-factor authentication, and treat write access to `docs/stable/` as
  release-signing authority.
- The application verifies size and SHA-256 before installing and refuses invalid
  Authenticode signatures.
- Packages are currently **unsigned**. Keep `requireAuthenticode` at `false` until a
  code-signing certificate is in use, otherwise every update will be refused by design.
- Never commit credentials, tokens, personal data, logs or source code to this repository.

---

## Licence

RSClean is free software. See the `LICENSE.txt` distributed with each release package.
