# LokiStack S3 storage secret

`lokistack-s3.yaml` reads object storage credentials from the secret `loki-s3` in the `openshift-logging` namespace. The secret holds credentials, so it is not stored in git. Create it manually before ArgoCD syncs the LokiStack.

## Secret keys

| Key | Required | Description |
|---|---|---|
| `bucketnames` | Yes | Bucket name. Separate multiple buckets with commas. |
| `endpoint` | Yes | S3 endpoint URL, including `https://`. |
| `access_key_id` | Yes | S3 access key ID. |
| `access_key_secret` | Yes | S3 secret access key. |
| `region` | No | Bucket region. Some S3 backends need any value, such as `us-east-1`. |
| `forcepathstyle` | No | Set to `true` for backends that need path-style URLs, such as Ceph RGW or MinIO. |

## Create the secret

```bash
oc create secret generic loki-s3 \
  -n openshift-logging \
  --from-literal=bucketnames=<bucket-name> \
  --from-literal=endpoint=https://<s3-endpoint> \
  --from-literal=access_key_id=<access-key-id> \
  --from-literal=access_key_secret=<access-key-secret> \
  --from-literal=region=<region>
```

## Create the secret from an ODF ObjectBucketClaim

If the bucket comes from an OpenShift Data Foundation `ObjectBucketClaim`, read the values from the claim's ConfigMap and Secret. Set `OBC` to the claim name and `OBC_NS` to its namespace.

```bash
OBC=<obc-name>
OBC_NS=openshift-logging

BUCKET_NAME=$(oc get cm "$OBC" -n "$OBC_NS" -o jsonpath='{.data.BUCKET_NAME}')
BUCKET_HOST=$(oc get cm "$OBC" -n "$OBC_NS" -o jsonpath='{.data.BUCKET_HOST}')
BUCKET_PORT=$(oc get cm "$OBC" -n "$OBC_NS" -o jsonpath='{.data.BUCKET_PORT}')
ACCESS_KEY_ID=$(oc get secret "$OBC" -n "$OBC_NS" -o jsonpath='{.data.AWS_ACCESS_KEY_ID}' | base64 -d)
SECRET_ACCESS_KEY=$(oc get secret "$OBC" -n "$OBC_NS" -o jsonpath='{.data.AWS_SECRET_ACCESS_KEY}' | base64 -d)

oc create secret generic loki-s3 \
  -n openshift-logging \
  --from-literal=bucketnames="$BUCKET_NAME" \
  --from-literal=endpoint="https://${BUCKET_HOST}:${BUCKET_PORT}" \
  --from-literal=access_key_id="$ACCESS_KEY_ID" \
  --from-literal=access_key_secret="$SECRET_ACCESS_KEY" \
  --from-literal=forcepathstyle=true
```

## TLS

The LokiStack sets `storage.tls.caName: openshift-service-ca.crt`. OpenShift creates this ConfigMap in every namespace, and it trusts endpoints signed by the service CA, such as the internal NooBaa service `s3.openshift-storage.svc`. If your S3 endpoint uses a different CA, create a ConfigMap with key `service-ca.crt` that holds the CA bundle, and set `caName` to that ConfigMap's name.

## Verify

```bash
oc get secret loki-s3 -n openshift-logging
oc get lokistack lokistack -n openshift-logging -o jsonpath='{.status.conditions}' | jq
```

