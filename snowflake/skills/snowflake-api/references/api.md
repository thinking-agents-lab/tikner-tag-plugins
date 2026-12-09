# Snowflake SQL API v2 — Endpoint Reference

Base URL: `https://${SNOWFLAKE_ACCOUNT}.snowflakecomputing.com`. Required headers on every request:

```
Authorization: Bearer ${SNOWFLAKE_TOKEN}
X-Snowflake-Authorization-Token-Type: KEYPAIR_JWT | OAUTH | PROGRAMMATIC_ACCESS_TOKEN   # optional — omit and Snowflake infers the type from the token
Content-Type: application/json
Accept: application/json
User-Agent: <name>/<version>              # required — requests without one are rejected
```

Official docs: `https://docs.snowflake.com/en/developer-guide/sql-api/`.
