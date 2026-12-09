# Datadog REST API — Endpoint Reference

All requests go to `${DD_API}` (e.g. `https://api.datadoghq.com`) with these headers:

```
DD-API-KEY: ${DD_API_KEY}
DD-APPLICATION-KEY: ${DD_APP_KEY}      # required for nearly all endpoints below
Content-Type: application/json          # on any request with a body
```

Substitute your org's site (`us3.`, `us5.`, `datadoghq.eu`, `ap1.`, `ap2.`, `ddog-gov.com`) if not
US1. The official docs live at `https://docs.datadoghq.com/api/latest/`.

Many query params below are bracketed (`page[size]`, `filter[query]`, …) — the `ddog` helper's `-g`
handles this. See `../SKILL.md` → Request setup for the `curl -g` / percent-encoding requirement.
