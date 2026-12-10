# Salesforce REST API — Endpoint & SOQL Reference

All requests go to `${SALESFORCE_INSTANCE_URL}/services/data/vXX.0/` (this doc uses `v66.0`, the
Spring '26 release; `GET /services/data/` lists every version the org supports) with these headers:

```
Authorization: Bearer ${SALESFORCE_ACCESS_TOKEN}
Content-Type: application/json          # on any request with a body
```

Official docs: `https://developer.salesforce.com/docs/atlas.en-us.api_rest.meta/api_rest/`.
