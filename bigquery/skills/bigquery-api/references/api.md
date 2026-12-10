# BigQuery REST API — Endpoint Reference

All endpoints are rooted at `https://bigquery.googleapis.com/bigquery/v2`. Most are project-scoped: `/projects/{project}/...`. Headers on every request (the bearer value is injected by the runtime — a placeholder is fine):

```
Authorization: Bearer ${BQ_TOKEN}
Content-Type: application/json      # on any request with a body
```

Official docs: `https://cloud.google.com/bigquery/docs/reference/rest`.
