# Sentry REST API — Endpoint Reference

All requests go to `${SENTRY_URL}/api/0/` with:

```
Authorization: Bearer ${SENTRY_TOKEN}
Content-Type: application/json     # on any request with a body
```

Official docs: `https://docs.sentry.io/api/`.

Path conventions:

- `{org}` — organization **slug** (string, e.g. `acme`)
- `{project}` — project **slug** (string, e.g. `backend`)
- `{issue_id}` — issue **numeric ID**
- `{event_id}` — event's 32-hex-char ID

Most endpoints accept a trailing slash; a few require it.
