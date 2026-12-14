# `docs/stable/` - stable channel

Everything a stable RSClean client may read lives here. The only file served to the
application is:

```
docs/stable/latest.json
```

It does not exist yet. That is intentional: there is no stable release, and the current
build is `1.1.0-rc.1`, a release candidate.

---

## Rules for this directory

1. **`latest.json` is generated, never hand-written.** Use
   `tools/New-RSCleanReleaseManifest.ps1`, which reads the real ZIP, measures it and hashes
   it. Editing the file after generation invalidates the verification record.
2. **`latest.json` is immutable once verified.** To move forward, publish a new version.
   The generator refuses to write a version lower than or equal to the published one unless
   `-Force` is given.
3. **The asset bytes never change.** The ZIP named in `asset.name` is uploaded once to the
   GitHub release for its tag and is not replaced. Re-uploading a different file under the
   same name breaks every client that cached the old hash.
4. **Only stable versions.** A stable manifest must not carry a prerelease version
   (`1.2.0-rc.1`). The generator rejects this.
5. **Keep the example intact.** `latest.json.example` is a template for documentation and
   review. It intentionally fails validation so it can never be mistaken for a release.

---

## What the application checks

Full detail: [`../../MANIFEST-SCHEMA.md`](../../MANIFEST-SCHEMA.md).

- product must be `RSClean`
- version must be a semantic version
- channel must be `stable`
- release notes non-empty, at most 20,000 characters
- asset URL absolute HTTPS
- `sizeBytes` exactly the byte length of the ZIP
- `sha256` exactly 64 hexadecimal characters, matching the ZIP

The application also requires the ZIP to contain `RamScope.exe` (at `app/RamScope.exe`, at
the root, or as the single copy anywhere in the archive).

---

## Verifying a published manifest

```powershell
$url = 'https://<GITHUB_USERNAME>.github.io/RSClean-Releases/stable/latest.json'
$manifest = Invoke-RestMethod -Uri $url -UseBasicParsing
$manifest.product    # RSClean
$manifest.version    # e.g. 1.2.0
$manifest.channel    # stable
$manifest.asset.sha256
```

Then confirm that the asset URL returns exactly `asset.sizeBytes` bytes and that its SHA-256
equals `asset.sha256`. `PUBLISHING-GUIDE.md` provides a ready-to-run snippet.

GitHub Pages may serve a cached copy for a short time after a commit. If a change does not
appear immediately, wait for the Pages deployment to finish rather than re-uploading assets.

---

## Removing a release

If a manifest must be withdrawn, the deliberate options are:

1. **Roll forward** (preferred): publish a higher version that supersedes it.
2. **Withdraw the stable channel**: delete `docs/stable/latest.json`, commit, and let Pages
   redeploy. Clients then see an HTTP error from the manifest URL, report a source error and
   make no change to the installed application.

Deleting a GitHub release asset without updating the manifest leaves clients with a hash they
can no longer download. Always change the manifest first, or withdraw it entirely.
