# Grafana HTTP API — Endpoint Reference

All requests go to `${GRAFANA_URL}` with:

```
Authorization: Bearer ${GRAFANA_TOKEN}
Content-Type: application/json     # on any request with a body
```

Official docs: `https://grafana.com/docs/grafana/latest/developer-resources/api-reference/http-api/`
(legacy `/api/` routes are catalogued under `.../http-api/api-legacy/`).

Grafana's API has grown organically, so paths aren't consistently versioned. Most live under
`/api/`. Starting with Grafana 13 these `/api/` routes are flagged as legacy in favor of
Kubernetes-style resource APIs under `/apis/<group>.grafana.app/...`, but the legacy routes are not
being disabled and remain fully operative — everything below works on current Grafana Cloud and
self-hosted instances. The unified-alerting provisioning endpoints are under
`/api/v1/provisioning/`. The Alertmanager-compatible endpoints are under
`/api/alertmanager/{am_name}/api/v2/`. The Prometheus-compatible read endpoints (for rule _state_)
are under `/api/prometheus/{am_name}/api/v1/`. `{am_name}` is `grafana` for the built-in
Alertmanager, or the datasource UID of an external one.
