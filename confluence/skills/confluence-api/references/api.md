# Confluence Cloud REST API — Endpoint Reference

All requests go to `${CONFLUENCE_BASE}` (your site's `/wiki` root, e.g.
`https://your-domain.atlassian.net/wiki`) with:

```
Authorization: Basic <base64(email:api_token)>      # curl -u handles this
Accept: application/json
Content-Type: application/json                      # on any request with a body
```

v2 API is under `/api/v2/`; v1 (legacy + CQL search) is under `/rest/api/`. Official docs:
`https://developer.atlassian.com/cloud/confluence/rest/v2/` and
`https://developer.atlassian.com/cloud/confluence/rest/v1/`.
