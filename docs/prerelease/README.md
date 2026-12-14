# `docs/prerelease/` - prerelease channel (reserved)

This directory keeps prerelease metadata physically separate from the stable channel. It is
reserved for future client support: **RSClean 1.1.0-rc.1 does not read anything here.**

Why: `UpdateConfiguration.Load` accepts only `channel: "stable"` and refuses any other value
before a request is made, and `UpdateManifestParser.Parse` requires the manifest channel to
equal the configured channel. A manifest with `"channel": "prerelease"` is therefore rejected
by current clients by design, and a prerelease manifest must never be placed at
`docs/stable/latest.json`.

---

## Rules

1. Nothing here is ever served to `1.1.0-rc.1` clients.
2. Prerelease versions (`1.2.0-rc.1`, `1.2.0-beta.2`) belong here, not in `docs/stable/`.
3. The stable channel is never downgraded to a prerelease. A future client that understands
   this channel must opt in explicitly.
4. Release candidate `1.1.0-rc.1` is distributed as a normal download by its publisher. It is
   **not** published as the stable `latest.json`.

---

## Intended future layout

```
docs/prerelease/latest.json          generated from a prerelease ZIP, channel "prerelease"
docs/prerelease/latest.json.example  template only
```

`latest.json` is not present today, because no prerelease channel exists yet.
