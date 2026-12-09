# Asana REST API — Endpoint Reference

All endpoints are rooted at `https://app.asana.com/api/1.0`. Every request carries
`Authorization: Bearer ${ASANA_TOKEN}` (the value is injected by the runtime — a placeholder is
fine) and `Accept: application/json`; write requests add `Content-Type: application/json`.

Reads return `{"data": ...}`; writes send `{"data": {...}}` and may add an `{"options": {...}}`
sibling (`opt_fields`, `opt_pretty`). Errors return `{"errors": [...]}`. Objects are keyed by string
`gid`. Compact records carry only `gid`, `name`, `resource_type` — expand with `opt_fields`.

Official docs: `https://developers.asana.com/reference/rest-api-reference`.
