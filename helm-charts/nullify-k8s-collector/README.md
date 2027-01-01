# Kubernetes Information Collector Helm Chart

This Helm chart deploys a Kubernetes collector for the Nullify platform to gather information about your cluster for security analysis.

## Prerequisites

- Kubernetes 1.21+ (the chart uses `batch/v1` CronJob)
- Helm 3
- **EKS:** the Nullify AWS integration deployed with its EKS integration enabled (see [AWS IAM Configuration](#aws-iam-configuration))
- **GKE:** the cluster registered with Nullify (see [GKE](#gke-with-a-projected-kubernetes-token))
- **AKS:** the cluster's OIDC issuer enabled and added to the Nullify Azure connector (see [AKS](#aks-with-a-projected-kubernetes-token))
- HTTPS access from cluster nodes to `images.nullify.ai` for image pulls
- HTTPS access from the collector pod to STS and S3 in the Nullify bucket's region

> **Image tag:** the default `collector.image.tag` is `k8s-collector-3.49.0`,
> the same pin as the Terraform `k8s-resources` module.

When upgrading from chart 0.9.0 or earlier, allow the new registry before
upgrading. To keep the existing registry, set `collector.image.repository`
to `public.ecr.aws/w4o2j2x4/integrations`. The image tag stays the same.

## Supported platforms

The same chart runs on **EKS**, **GKE** and **AKS**. Select the platform via `cloudProvider`:

| `cloudProvider` | Cluster  | How the collector authenticates to AWS              |
| --------------- | -------- | --------------------------------------------------- |
| `aws` (default) | EKS      | IRSA — ServiceAccount → AWS IAM role                |
| `gcp`           | GKE      | Projected Kubernetes token → AWS STS |
| `azure`         | AKS      | Projected Kubernetes token → AWS STS |

In every case the collector uploads cluster metadata to the same Nullify-managed
S3 bucket. No long-lived AWS credential is stored in the customer cluster.

## Installation

Use the chart version, image tag and upload prefix returned by your Nullify
deployment's `GET /admin/integrations/cloud/k8s/setup` endpoint. The Kubernetes
connector panel can generate the complete install command and start a collection
Job immediately. A successful Job confirms upload; check Nullify for the fresh
inventory and audit to confirm ingestion. When you write the values yourself,
set `collector.s3.sourcePrefix` to the upload prefix the panel shows.

The examples use chart 0.10.0. Do not use chart 0.6.0 or image
`k8s-collector-4.0.0`: that image is not published.

The chart does not create its namespace. Let Helm create it:

```bash
helm repo add nullify https://nullify-platform.github.io/nullify-cloud-connector/
helm repo update
helm upgrade --install nullify-k8s-collector nullify/nullify-k8s-collector \
  --version 0.10.0 --namespace nullify --create-namespace \
  -f values-production.yaml
```

With Flux, set `spec.targetNamespace: nullify` and `spec.install.createNamespace: true` on the HelmRelease.

All namespaced objects go to `serviceAccount.namespace` (default `nullify`), whatever `--namespace` says; set it to `""` to use the release namespace.
On EKS keep the defaults: the connector's IRSA trust only allows `system:serviceaccount:nullify:nullify-k8s-collector-sa`.

The chart refuses to render when a required value is missing or still a placeholder, and names the value in the error.

## Configuration

> **Required values**: `collector.clusterName`, `collector.s3.bucket`, `collector.kms.keyArn`, and
> `serviceAccount.annotations."eks.amazonaws.com/role-arn"` (EKS), `collector.gke.awsRoleArn` (GKE) or `collector.aks.awsRoleArn` (AKS).
> Get these from the Nullify configure page.

| Parameter | Description | Default |
|-----------|-------------|---------|
| `cloudProvider` | Platform the collector runs on: `aws` (EKS), `gcp` (GKE) or `azure` (AKS) | `aws` |
| `serviceAccount.create` | If true, create a new service account | `true` |
| `serviceAccount.requireRoleArn` | EKS: fail the render unless `eks.amazonaws.com/role-arn` is an `arn:aws:iam::` role ARN. Set `false` when the pod gets AWS credentials another way (see [Other Kubernetes Clusters](#other-kubernetes-clusters)). | `true` |
| `serviceAccount.annotations` | Annotations for the service account. The chart renders only the annotation that matches `cloudProvider`. | `eks.amazonaws.com/role-arn: ""` |
| `serviceAccount.name` | Name of the service account | `nullify-k8s-collector-sa` |
| `serviceAccount.namespace` | Namespace of every namespaced object; `""` means the release namespace. Must already exist. | `nullify` |
| `collector.image.repository` | Image repository | `images.nullify.ai/integrations` |
| `collector.image.tag` | Image tag | `k8s-collector-3.49.0` |
| `collector.image.pullPolicy` | Pull policy | `IfNotPresent` |
| `collector.schedule` | CronJob schedule | `0 0 * * *` (daily at midnight) |
| `collector.s3.bucket` | S3 bucket for storing data (from Nullify configure page) | `""` (required) |
| `collector.s3.keyPrefix` | S3 key prefix | `k8s-collector` |
| `collector.s3.sourcePrefix` | Upload prefix from the Nullify Kubernetes setup panel. When set, uploads go under it instead of `keyPrefix`. | `""` |
| `collector.aws.region` | Region of the **Nullify S3 bucket**, not your cluster. Defaults to the region in `collector.kms.keyArn`; any other value is rejected, because S3 only accepts a KMS key from the bucket's region. | `""` |
| `collector.clusterName` | Cluster name (must match your actual cluster name) | `""` (required) |
| `collector.kms.keyArn` | KMS key ARN `arn:aws:kms:<region>:<account-id>:key/<key-id>` or alias ARN `arn:aws:kms:<region>:<account-id>:alias/<name>`, from the Nullify configure page. With an alias, the IAM role's KMS statement must cover the key the alias resolves to, for example `arn:aws:kms:<region>:<account-id>:key/*`; see [KMS alias ARNs](#kms-alias-arns). | `""` (required) |
| `collector.debug.enabled` | Enable debug logging for troubleshooting | `false` |
| `collector.gke.awsRoleArn` | **GKE only.** Nullify-owned federated AWS IAM role ARN (provided after cluster registration). | `""` |
| `collector.gke.audience` | **GKE only.** Token audience for the projected SA token. Do not change unless Nullify asks you to. | `sts.amazonaws.com` |
| `collector.gke.webIdentityTokenPath` | **GKE only.** In-pod path of the projected SA token. | `/var/run/secrets/tokens/gcp-sa-token` |
| `collector.aks.awsRoleArn` | **AKS only.** Nullify collector IAM role ARN from the Kubernetes setup panel. Must be an `arn:aws:iam::` role ARN. | `""` |
| `collector.aks.audience` | **AKS only.** Token audience for the projected SA token. Do not change unless Nullify asks you to. | `sts.amazonaws.com` |
| `collector.aks.webIdentityTokenPath` | **AKS only.** In-pod path of the projected SA token. | `/var/run/secrets/tokens/aks-sa-token` |
| `nodeSelector` / `tolerations` | Collector pod placement | `{}` / `[]` |
| `labels` | Additional labels for the collector resources | `{}` |
| `grantSecretsRead` | Explicit Secret list permission, which can return values | `false` |
| `grantConfigMapsRead` | Include ConfigMaps; match the cluster collection policy | `true` |
| `extraRules` | Extra named resource list rules; no wildcard groups/resources or nonresource URLs. Only `status` and `scale` subresources are accepted. Core Secret/ConfigMap rules require their grant switch. | `[]` |

The collector lists discovered permitted kinds in every namespace. The chart sets
`NULLIFY_COLLECT_SECRETS` and `NULLIFY_COLLECT_CONFIGMAPS` from the matching grant
switches, so disabling either also excludes it from collection. These values do
not change the cluster's admin collection policy; required but skipped kinds
remain incomplete coverage.

The chart passes the issued prefix as `NULLIFY_S3_SOURCE_PREFIX`, which selects
the source-qualified writer in collector 3.49.0. `NULLIFY_S3_KEY_PREFIX` remains
present for compatibility. Install the backend's exact tenant source grant
before the collector: legacy `k8s-collector/*` grants do not match the new root.
The prefix alone is not a credential readiness check. See the
[source cutover and rollback order](../../README.md#source-qualified-collector-prefix-cutover).

## Security Context

The collector container runs with:

- `runAsNonRoot: true`
- Read-only root filesystem
- No privilege escalation
- All capabilities dropped

## AWS IAM Configuration

> 📖 **Note**: The IAM role ARN, S3 bucket and KMS key ARN are provided in the Nullify configure page (Configure > Integrations > AWS).

### EKS with IRSA (IAM Roles for Service Accounts)

Do not create the IRSA role by hand. The Nullify AWS integration role gains the collector's trust and permissions when you enable its EKS integration:

- **CloudFormation** ([template](../../aws-integration-setup/cloudformation/README.md)): update the stack with `EnableEKSIntegration=true`, `EKSOidcProviderURL=oidc.eks.<cluster-region>.amazonaws.com/id/<ISSUER_ID>` (no `https://`), `NullifyS3Bucket` and `NullifyKMSKeyArn` (the key ARN).
- **Terraform** ([module](../../aws-integration-setup/terraform/README.md)): set `enable_kubernetes_integration = true`, `eks_cluster_arns`, `s3_bucket_name` and `kms_key_arn`. `kubernetes_namespace` and `service_account_name` must match this chart's `serviceAccount.namespace` and `serviceAccount.name`. Deploy the collector with either this chart or the `k8s-resources` module, not both.

The cluster needs an IAM OIDC provider (`eksctl utils associate-iam-oidc-provider --cluster <name> --approve`).

The collector only uploads. It needs `s3:PutObject` on the Nullify bucket and `kms:GenerateDataKey` on the key, both granted by the integration. It never reads from the bucket, and the integration explicitly denies `s3:GetObject`.

### KMS alias ARNs

IAM evaluates KMS permissions against the key an alias resolves to, not the alias. When `collector.kms.keyArn` is an alias ARN, the IAM role's KMS statement must cover that key, for example `kms:GenerateDataKey` on `arn:aws:kms:<region>:<account-id>:key/*` in Nullify's KMS account and region. Otherwise uploads are denied.

- **CloudFormation:** connector releases that include PR #64 grant `key/*` in the account and region of the `NullifyKMSKeyArn` parameter. A stack created from an earlier template grants only the ARN it was given; update it to a later release.
- **Terraform:** the module accepts an alias in `kms_key_arn`. Check that your module version's KMS statement also covers `key/*`; one that grants only `kms_key_arn` denies uploads.
- Either way, a key ARN (`key/<key-id>`) works with every version.

Then set the role ARN in your values:

```yaml
serviceAccount:
  annotations:
    eks.amazonaws.com/role-arn: "arn:aws:iam::123456789012:role/AWSIntegration-yourcompany-NullifyReadOnlyRole"
```

### GKE with a projected Kubernetes token

For GKE clusters, the collector authenticates to AWS without any long-lived credential.
The flow is:

1. Kubernetes projects a ServiceAccount token signed by the cluster issuer into the collector pod.
2. The collector forwards that token to AWS STS `AssumeRoleWithWebIdentity`.
3. AWS validates the token against the cluster OIDC provider and returns short-lived
   credentials for a Nullify-owned IAM role scoped to your S3 prefix.

#### One-time onboarding

1. **Get your cluster's OIDC issuer URL** and share it with Nullify:

   ```bash
   kubectl --context YOUR-CONTEXT get --raw /.well-known/openid-configuration | jq -r .issuer
   ```

   Use the returned `issuer` exactly. The cluster API `selfLink` is not a
   substitute for the token issuer. AWS must be able to discover the issuer and
   its signing keys.

2. **Share the OIDC issuer URL with Nullify** (via the configure page or support).
   Nullify registers it and gives you back the **role ARN** to use in the Helm values.

No GCP service accounts, Workload Identity bindings, or special cluster configuration required.
The chart uses a projected Kubernetes ServiceAccount token signed by the cluster's OIDC issuer.

#### Helm values

```yaml
cloudProvider: gcp

collector:
  clusterName: "my-gke-cluster"
  s3:
    bucket: "your-nullify-bucket"
    sourcePrefix: "k8s-collector-scoped/YOUR-SOURCE-ID/"
  kms:
    keyArn: "arn:aws:kms:us-east-1:123456789012:key/your-key-id"
  gke:
    # Provided by Nullify after you register the cluster.
    awsRoleArn: "arn:aws:iam::123456789012:role/NullifyK8sCollectorRole"
```

Then install:

```bash
helm upgrade --install nullify-k8s-collector nullify/nullify-k8s-collector \
  --version 0.10.0 --namespace nullify --create-namespace -f values-gke.yaml
```

### AKS with a projected Kubernetes token

AKS uses the same flow as GKE: the collector exchanges a projected
ServiceAccount token, signed by the cluster's OIDC issuer, for short-lived
credentials of the Nullify collector role.

#### One-time onboarding

1. **Enable the cluster's OIDC issuer** and read its URL:

   ```bash
   az aks update --resource-group YOUR-RG --name YOUR-CLUSTER --enable-oidc-issuer
   az aks show --resource-group YOUR-RG --name YOUR-CLUSTER --query oidcIssuerProfile.issuerUrl -o tsv
   ```

   The URL has the form `https://<region>.oic.prod-aks.azure.com/<tenant-id>/<id>/`.

2. **Add the issuer URL to the Nullify Azure connector.** Nullify registers it
   with AWS and trusts `system:serviceaccount:nullify:nullify-k8s-collector-sa`.
   Copy the collector **role ARN** from the Kubernetes setup panel.

No Microsoft Entra Workload ID, managed identity or federated credential is needed.
Keep the default ServiceAccount name and namespace: the trust names them.

#### Helm values

```yaml
cloudProvider: azure

collector:
  clusterName: "my-aks-cluster"
  s3:
    bucket: "your-nullify-bucket"
    sourcePrefix: "k8s-collector-scoped/YOUR-SOURCE-ID/"
  kms:
    keyArn: "arn:aws:kms:us-east-1:123456789012:key/your-key-id"
  aks:
    # Shown in the Nullify Kubernetes setup panel.
    awsRoleArn: "arn:aws:iam::123456789012:role/NullifyK8sCollectorRole"
```

Then install:

```bash
helm upgrade --install nullify-k8s-collector nullify/nullify-k8s-collector \
  --version 0.10.0 --namespace nullify --create-namespace -f values-aks.yaml
```

### Other Kubernetes Clusters

For clusters outside EKS, GKE and AKS, or EKS without IRSA, you'll need to provide AWS
credentials through other means, and set `serviceAccount.requireRoleArn: false`
so the chart renders without the role-arn annotation:

- Using EKS Pod Identity for the collector's ServiceAccount
- Using AWS environment variables in the pod
- Using instance profiles for nodes running on EC2
- Using a solution like Kube2IAM or kiam

## Upgrading to 0.4.0

- `namespace.create` and `namespace.requireNamespace` are removed, along with the pre-install namespace hook and the `bitnami/kubectl` Job. Existing namespaces are not deleted. New installs need `--create-namespace`, or an existing namespace.
- `collector.dataCollection.*` is removed. The collector never read `EXCLUDE_NAMESPACES`, `INCLUDE_RESOURCES` or `METADATA_ONLY`.
- `collector.clusterName`, `collector.s3.bucket` and `collector.kms.keyArn` now default to `""`, and rendering fails when they are empty or still the old placeholders. The EKS role-arn annotation is validated the same way, unless `serviceAccount.requireRoleArn: false`.
- `collector.kms.keyArn` must be an `arn:aws:kms:` key or alias ARN. With an alias, the IAM role's KMS statement must cover the resolved key (for example `arn:aws:kms:<region>:<account-id>:key/*`), or uploads are denied; see [KMS alias ARNs](#kms-alias-arns).
- `collector.aws.region` now defaults to the KMS key's region instead of `us-east-1`.
- `helm upgrade --reuse-values` from 0.2.0 keeps 0.2.0's defaults, including `collector.aws.region: us-east-1`, so the region check fails unless the key is in `us-east-1`. Upgrade with `--reset-then-reuse-values` (Helm 3.14+) or `-f <your values>`, or set `collector.aws.region` to the key's region.
- `nodeSelector` and `tolerations` now apply to the collector pod; before, only the removed pre-install Job used them.

## Uninstallation

```bash
helm uninstall nullify-k8s-collector --namespace nullify
kubectl delete namespace nullify   # optional; Helm does not delete the namespace
```

## Troubleshooting

### Job Not Running

If the CronJob is not creating jobs on schedule:

1. Check that the cron schedule is valid:

   ```bash
   kubectl -n nullify get cronjob nullify-k8s-collector -o jsonpath='{.spec.schedule}'
   ```

2. Check the CronJob status:

   ```bash
   kubectl -n nullify describe cronjob nullify-k8s-collector
   ```

### Access Issues

If the job is failing due to S3 access issues:

1. `AccessDenied` on `kms:GenerateDataKey` with an alias in `collector.kms.keyArn`: the IAM role's KMS statement does not cover the key the alias resolves to. Grant `arn:aws:kms:<region>:<account-id>:key/*` in Nullify's KMS account (see [KMS alias ARNs](#kms-alias-arns)), or use the key ARN.
2. `AccessDenied` on `sts:AssumeRoleWithWebIdentity`: the service account must be `nullify/nullify-k8s-collector-sa`, and the OIDC issuer registered with Nullify (the EKS OIDC provider URL, or the issuer URL in the GKE or Azure connector) must match the cluster.
3. Wrong-region or redirect errors: `collector.aws.region` must be the Nullify bucket's region (leave it empty).
4. Examine the job logs for detailed error messages.

### Debug Mode

To enable debug logging for troubleshooting:

1. **Enable debug mode** in your values file:
   ```yaml
   collector:
     debug:
       enabled: true
   ```

2. **Upgrade the deployment**:
   ```bash
   helm upgrade nullify-k8s-collector nullify/nullify-k8s-collector -n nullify -f values.yaml
   ```

3. **Check debug logs**:
   ```bash
   # Wait for the next job to run or trigger manually
   kubectl create job --from=cronjob/nullify-k8s-collector manual-debug-run -n nullify

   # View debug logs
   kubectl logs -l job-name=manual-debug-run -n nullify
   ```

Debug mode enables the `ENABLE_DEBUG_LOG` environment variable, which provides more detailed logging information to help diagnose collection issues.

## Routing inventory

Collector 3.48.0 lists GatewayClass, Gateway, HTTPRoute and ReferenceGrant
from `gateway.networking.k8s.io`, and VirtualService, ServiceEntry and
DestinationRule from `networking.istio.io`. Only installed, supported API
versions are listed. Discovery inspects experimental Gateway API version
metadata to distinguish an absent kind from an unsupported version; it never
lists experimental routing objects. Routing failures stay isolated from core
cluster collection. The scan payload records complete (including empty),
absent, denied, failed and unsupported outcomes for each resource kind.

The chart grants `list` on these seven resources and `get` on API discovery
endpoints. It does not grant Secret access or write/watch permissions.
Header/query literals (including negative Istio header matches), infrastructure
annotation/label values, direct-response bodies and status messages are redacted; certificate and
credential references are retained. Collected declarations do not prove
that a route is programmed or receiving traffic.

Upgrading an existing collector requires both the new image and the updated
ClusterRole. This chart requires collector 3.49.0. Set `collector.s3.sourcePrefix`
to use the source-qualified upload layout.

## Source-qualified collector prefix cutover

See the [upgrade and rollback requirements](../../README.md#source-qualified-collector-prefix-cutover).

## Discovered resource grants

Chart 0.8.0 accepts the [generated discovery RBAC values](../../README.md#discovered-kubernetes-resource-permissions).
Review the file, then add it after your existing collector values:

```bash
helm upgrade --install nullify-k8s-collector nullify/nullify-k8s-collector \
  --version 0.10.0 --namespace nullify --create-namespace \
  -f values-production.yaml -f discovered-rbac.json
```

The script does not apply RBAC. New CRDs require regeneration and a reviewed chart
upgrade. Existing extra rules are replaced by the generated `extraRules` list;
merge any required hand-written rules into that list before you install it.
Chart 0.8.0 and the Terraform defaults use the published
`k8s-collector-3.49.0` image.
