# Amazon Redshift Data API — Action Reference

Endpoint: `https://redshift-data.${AWS_DEFAULT_REGION}.amazonaws.com/`. All calls are `POST /` with:

```
Content-Type: application/x-amz-json-1.1
X-Amz-Target: RedshiftData.<Action>
Authorization: placeholder    # the runtime replaces this with a real AWS request signature
```

(For reference: the AWS CLI's `aws redshift-data <action>` wraps these same shapes with kebab-case
flags, but it is not available in this runtime — use the raw HTTP form shown here.) Official docs:
`https://docs.aws.amazon.com/redshift-data/latest/APIReference/`.
