# Google Drive API v3 — Endpoint Reference

All requests go to `https://www.googleapis.com/drive/v3/` (or `/upload/drive/v3/` for content
uploads) with the header:

```
Authorization: Bearer ${GOOGLE_ACCESS_TOKEN}
Content-Type: application/json          # on any request with a JSON body
```

Official docs: `https://developers.google.com/workspace/drive/api/reference/rest/v3`.

**Every request should pass `fields=`** to select exactly the response fields you need — the default
field set is minimal. Use `fields=*` only when exploring, never in production loops. For
shared-drive files, pass `supportsAllDrives=true` on per-file calls that accept it
(get/update/copy/delete/download); `files.export` does not take the parameter.
