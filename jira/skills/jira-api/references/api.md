# Jira Cloud REST API — Endpoint Reference

All requests go to `${JIRA_BASE}` (your site, e.g. `https://your-domain.atlassian.net`) with:

```
Authorization: Basic <base64(email:api_token)>      # curl -u handles this for you
Accept: application/json
Content-Type: application/json                      # on any request with a body
```

Platform API is under `/rest/api/3/`; Agile API is under `/rest/agile/1.0/`. Official docs:
`https://developer.atlassian.com/cloud/jira/platform/rest/v3/` and
`https://developer.atlassian.com/cloud/jira/software/rest/`.
