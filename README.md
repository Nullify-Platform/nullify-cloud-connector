# 🛡️ Nullify Cloud Connector - Infrastructure Templates

**Complete infrastructure templates for deploying Nullify's cloud security integrations across AWS, GCP, Azure, and supported Kubernetes collection paths.**

> 🚨 **SECURITY NOTICE**: This repository contains **GENERIC TEMPLATES ONLY**. Contact Nullify support for production configuration values.

## 🎯 **Overview**

This repository provides comprehensive infrastructure-as-code templates for integrating Nullify's security platform with your cloud environment. It includes multiple deployment options to suit different infrastructure preferences and requirements.

### **What's Included**
- ⚙️ **Helm Charts** - Production-ready Kubernetes deployment for **EKS (IRSA)**, and **GKE** and **AKS** (projected Kubernetes service-account tokens)
- 🏗️ **CloudFormation Templates** - AWS infrastructure setup with IAM roles and policies
- 🔧 **Terraform Modules** - Modular infrastructure-as-code for AWS and multi-cluster EKS integration
- ☁️ **GCP Terraform** - Read-only GCP integration via Workload Identity Federation
- **Azure Terraform and az CLI installer** - Azure subscription or management-group Reader access via workload federation, with optional directory permissions
- 🤖 **GitHub Actions** - Automated chart publishing and validation
- 📚 **Documentation** - Comprehensive setup and security guides
- ❌ **NO real sensitive data, bucket names, or account IDs**

### **Use Cases**
- **Kubernetes Security Scanning** - Deploy collectors to gather cluster metadata
- **AWS Account Integration** - Set up cross-account access for security assessments
- **Multi-Cloud Deployments** - Consistent infrastructure across environments
- **Multi-Cluster Support** - Integrate multiple EKS clusters across regions
- **GitOps Workflows** - Automated deployment and updates via CI/CD

### **Deployment Options**
1. **Helm Charts** (`helm-charts/`) - For Kubernetes-native deployments
2. **CloudFormation** (`aws-integration-setup/cloudformation/`) - For AWS-centric infrastructure
3. **Terraform** (`aws-integration-setup/terraform/`) - For infrastructure-as-code workflows with modular architecture
4. **GCP Terraform** (`gcp-integration-setup/terraform/`) - For Google Cloud read-only integration via Workload Identity Federation
5. **GKE Collector Terraform** (`gcp-integration-setup/terraform/modules/nullify-gke-collector/`) - For deploying the k8s-collector on GKE clusters

## 🚀 **Quick Start**

### **Choose Your Deployment Method**

| Method | Best For | Prerequisites |
|--------|----------|---------------|
| **🎯 Helm Charts** | Kubernetes-native teams, GitOps workflows | EKS, GKE or AKS cluster, Helm 3.x, kubectl |
| **Managed EKS scan (no agent)** | EKS clusters with a public API endpoint; nothing runs in the cluster | AWS integration deployed, EKS access entry, kubectl (Helm optional) |
| **🏗️ CloudFormation** | AWS-centric infrastructure, ClickOps teams | AWS CLI, appropriate IAM permissions |
| **🔧 Terraform (AWS)** | Infrastructure-as-code, multi-cluster teams | Terraform, AWS provider configured |
| **☁️ Terraform (GCP)** | GCP environments, Workload Identity Federation | Terraform, `gcloud` auth on the host project, org or folder admin access |
| **☁️ Terraform (GKE service account)** | Optional GCP identity resources; not needed for the standard projected-token collector | Terraform; confirm the alternate identity requirement with Nullify |

### **GCP Quick Start**

The GCP integration uses Workload Identity Federation only — no long-lived service account JSON keys are minted.

```bash
cd gcp-integration-setup/terraform
cp terraform.tfvars.example terraform.tfvars
$EDITOR terraform.tfvars            # paste values from the Nullify console
terraform init && terraform apply
```

Then paste the `service_account_email` and `workload_identity_provider` outputs into the Nullify console under **Settings → Connectors → GCP**, set the matching project, folder or organization scope, select **Save changes**, then **Validate**. Validation checks the saved identity. Confirm fresh inventory separately.

See [`gcp-integration-setup/terraform/README.md`](gcp-integration-setup/terraform/README.md) for the full guide, the org / folder / project scope options, and the gcloud-only installer.

### Azure quick start

Without Terraform, open Azure Cloud Shell (Bash), set `NULLIFY_CUSTOMER_NAME`, `NULLIFY_OIDC_ISSUER_URL`, `NULLIFY_TENANT_ID` and `NULLIFY_MANAGEMENT_GROUP_ID` (or `NULLIFY_SCOPE=subscriptions` with `NULLIFY_SUBSCRIPTION_IDS`), and run `azure-integration-setup/scripts/install.sh`. It provisions an Entra app, service principal, federated credential and Reader grants, and prints the Tenant ID and Client ID for the console.

The installer requires Bash, `az` and `jq` and only adds grants: reducing the subscription list, changing scope, or disabling directory read does not revoke earlier access. `uninstall.sh` requires the application ID in `NULLIFY_CONFIRM_UNINSTALL` and removes Reader and connector app settings grants only at the supplied scopes before deleting the application. Supply every previously used scope or remove old assignments separately. See the [installer limits and uninstall steps](azure-integration-setup/terraform/README.md#installer-reruns-and-removal).

With Terraform, open `azure-integration-setup/terraform`, copy `terraform.tfvars.example`, and fill in the tenant-specific values supplied by Nullify. Choose management-group or subscription scope, review `terraform plan`, then apply it. Paste `entra_tenant_id` and `application_client_id` into **Settings → Connectors → Azure** with Workload Identity Federation selected. Add and enable at least one subscription covered by the Terraform grant, including when the grant is at management-group scope. Select **Save changes**, then **Validate**.

Azure cloud access is separate from Entra sign-in, Azure DevOps, and Teams. The optional [app settings grant](azure-integration-setup/terraform/README.md#optional-app-settings-access) is disabled by default. It exposes App Service and Function App secrets and publishing credentials, which can deploy code where SCM or FTP basic authentication is enabled. The default module grants ARM Reader; optional directory permissions require separate administrator consent. See the [Azure module guide](azure-integration-setup/terraform/README.md).

### **Prerequisites**

**All methods:**
1. **Nullify Account** and dashboard access
2. Log in to **Settings → Connectors** to obtain provider-specific values

**AWS integration:**
- AWS account with IAM permissions
- Values from the Nullify console: Role ARN, External ID, S3 Bucket, KMS Key ARN
- (Optional) EKS cluster for Kubernetes collector — see [chart README](helm-charts/nullify-k8s-collector/README.md)

**GCP integration:**
- GCP project with `gcloud` authenticated
- Org or folder admin access (for WIF pool + IAM bindings)
- Values from the Nullify console: OIDC issuer URI, Tenant ID
- (Optional) GKE cluster with its [OIDC issuer registered with Nullify](helm-charts/nullify-k8s-collector/README.md#gke-with-a-projected-kubernetes-token) for the Kubernetes collector

---

## Helm release compatibility

The public Helm index serves collector chart **0.6.2** with image **3.49.0** and read-only access chart **0.1.0**. Collector chart 0.6.2 uses the legacy upload layout. Chart 0.6.0 remains indexed and references the unpublished collector 4.0.0 image.

The current CloudFormation and Terraform collector paths require a source-qualified prefix. Confirm the complete chart, image, IAM template and backend version set with Nullify before changing an existing collector's upload layout.

## ⚙️ **Helm Chart Deployment**

### **Option 1: Install from Helm Repository (Recommended)**

Install 0.8.0 after it is published and your tenant backend and upload grants are ready.
For existing releases on 0.7.0 or earlier, or any release without
`collector.s3.sourcePrefix`, follow the
[source-qualified prefix cutover](#source-qualified-collector-prefix-cutover) first.

```bash
# 1. Add the Nullify Helm repository
helm repo add nullify https://nullify-platform.github.io/nullify-cloud-connector/
helm repo update

# 2. Create your production values file (get values from Nullify configure page)
cat > values-production.yaml << EOF
collector:
  clusterName: "your-cluster-name"     # Must match your actual EKS cluster name
  s3:
    bucket: "your-nullify-bucket"
    sourcePrefix: "k8s-collector-scoped/YOUR-SOURCE-ID/"  # Exact collectorUploadPrefix from Nullify
  kms:
    keyArn: "arn:aws:kms:us-west-2:123456789012:key/your-key-id"

serviceAccount:
  annotations:
    eks.amazonaws.com/role-arn: "arn:aws:iam::123456789012:role/AWSIntegration-your-company-NullifyReadOnlyRole"
EOF

# 3. Install the chart
helm install nullify-collector nullify/nullify-k8s-collector \
  --version 0.8.0 \
  -f values-production.yaml \
  --namespace nullify \
  --create-namespace

# 4. Verify deployment
kubectl get all -n nullify
```

### **Option 2: Install from Source**

Confirm that the checked-out chart matches your deployment's backend and IAM grants before following this path.

```bash
# 1. Clone this repository
git clone https://github.com/Nullify-Platform/nullify-cloud-connector.git
cd nullify-cloud-connector

# 2. Create your production values file
cp helm-charts/nullify-k8s-collector/values-example.yaml values-production.yaml

# 3. Edit with your actual values (provided by Nullify configure page)
vi values-production.yaml

# 4. Install the chart
helm install nullify-collector helm-charts/nullify-k8s-collector \
  -f values-production.yaml \
  --namespace nullify \
  --create-namespace
```

### **Verify Deployment**

```bash
# Check if the resources were created
kubectl get all -n nullify

# Check the CronJob
kubectl get cronjob -n nullify

# Check the ServiceAccount (should have IRSA annotation)
kubectl get serviceaccount nullify-k8s-collector-sa -n nullify -o yaml

# View the last job run
kubectl get jobs -n nullify

# Check logs from the latest job
kubectl logs -l job-name=<job-name> -n nullify
```

## **Managed EKS scan (no in-cluster agent)**

Nullify can read an EKS cluster's configuration from Nullify's AWS account through the cluster's public API endpoint, using the read-only integration role. Nothing runs in the cluster; you grant list-only RBAC to a group and map the integration role to that group with an EKS access entry.

- RBAC: the [`nullify-k8s-readonly-access`](helm-charts/nullify-k8s-readonly-access/README.md) chart, or the equivalent raw manifest [`manifests/nullify-readonly-rbac.yaml`](manifests/nullify-readonly-rbac.yaml) for kubectl and Flux.
- Default: ClusterRole `nullify-readonly` with `list` on 34 kinds, no Secret access by default, and `get` on discovery URLs, bound to group `nullify-readonly`.
- Secret access is disabled by default. Opting in grants access to Secret values, even though the scanner requests Table metadata. Collection options should match the granted kinds.
- Use the RBAC role rather than EKS access policies. `AmazonEKSViewPolicy` lacks required kinds; `AmazonEKSAdminViewPolicy` grants Secret and other unintended access. The managed-scan verifier rejects associated access policies.

| | In-cluster collector | Managed EKS scan |
|---|---|---|
| Where it runs | CronJob in your cluster | Nullify's AWS account |
| Network | Outbound from the cluster to AWS S3/STS | Inbound to the EKS public endpoint from Nullify egress IPs |
| Private-only endpoint | Supported | Not supported |
| In-cluster objects | ServiceAccount, ClusterRole, ClusterRoleBinding, CronJob | ClusterRole, ClusterRoleBinding |
| A denied kind | Coverage gap | Coverage gap |
| Platforms | EKS, GKE, AKS | EKS |

### Map the Nullify role to the group

```bash
export CLUSTER=my-cluster REGION=eu-west-1 ACCOUNT_ID=123456789012 CUSTOMER_NAME=acme
export ROLE_ARN="arn:aws:iam::${ACCOUNT_ID}:role/AWSIntegration-${CUSTOMER_NAME}-NullifyReadOnlyRole"
export NULLIFY_GROUP=nullify-readonly

aws eks describe-cluster --name "$CLUSTER" --region "$REGION" \
  --query 'cluster.accessConfig.authenticationMode' --output text

aws eks create-access-entry --cluster-name "$CLUSTER" --region "$REGION" \
  --principal-arn "$ROLE_ARN" --type STANDARD --kubernetes-groups "$NULLIFY_GROUP"
```

- Do **not** associate an EKS access policy. The chart's RBAC is the only grant.
- `update-access-entry --kubernetes-groups` **replaces** the group list. If the role already has an entry, include its existing groups.
- If the authentication mode is `CONFIG_MAP`, either switch to `API_AND_CONFIG_MAP` (one-way) or add the role to `aws-auth` `mapRoles` with `groups: [nullify-readonly]`.

Then install the chart (Helm, Flux, or kubectl) as described in the
[readonly-access chart README](helm-charts/nullify-k8s-readonly-access/README.md).

### Allow Nullify on the API endpoint

Add Nullify's egress IP addresses for your Nullify region to the cluster's
public access CIDRs. The region is where your Nullify tenant runs, not where the
cluster runs.

Fetch the current NAT addresses from `GET https://api.<tenant>.nullify.ai/dast/sourceips`.
That endpoint resolves live IPs per region and is the list to allow.

`ap-southeast-2` currently publishes `13.55.32.104/32`, `3.105.146.106/32`,
`13.211.99.100/32`. Confirm those against the API before you apply them, and do
the same for every other region — this repository does not pin those addresses.

`publicAccessCidrs` **replaces** the list, so merge with the current value, and
the list holds at most 40 CIDRs. If the current value is `0.0.0.0/0`, the
endpoint is already open to Nullify.

```bash
aws eks describe-cluster --name "$CLUSTER" --region "$REGION" \
  --query 'cluster.resourcesVpcConfig.{public:endpointPublicAccess,cidrs:publicAccessCidrs}'
```

## 🏗️ **CloudFormation Deployment**

Deploy AWS infrastructure using CloudFormation templates for cross-account access and IAM role setup.

> ⚠️ **Important**: CloudFormation only sets up IAM roles and trust policies. For EKS integration, you must deploy Kubernetes resources separately using Helm charts.

```bash
# 1. Clone the repository
git clone https://github.com/Nullify-Platform/nullify-cloud-connector.git
cd nullify-cloud-connector/aws-integration-setup/cloudformation

# 2. Deploy the CloudFormation stack
aws cloudformation create-stack \
  --stack-name nullify-aws-integration \
  --template-body file://nullify-cloudformation-template.json \
  --parameters \
    ParameterKey=CustomerName,ParameterValue=your-company \
    ParameterKey=ExternalID,ParameterValue=your-external-id \
    ParameterKey=CrossAccountRoleArn,ParameterValue=arn:aws:iam::ACCOUNT:role/ROLE \
    ParameterKey=NullifyS3Bucket,ParameterValue=your-nullify-bucket \
    ParameterKey=EnableEKSIntegration,ParameterValue=true \
    ParameterKey=CollectorUploadPrefix,ParameterValue=k8s-collector-scoped/YOUR-SOURCE-TENANT-ID/ \
    ParameterKey=EKSOidcProviderURL,ParameterValue=your-oidc-url \
  --capabilities CAPABILITY_NAMED_IAM \
  --region us-west-2

# Note: ExternalID and CrossAccountRoleArn are provided in the Nullify configure page

# 3. Verify stack creation
aws cloudformation describe-stacks --stack-name nullify-aws-integration
```

**See:** [CloudFormation README](aws-integration-setup/cloudformation/README.md) for detailed instructions.

## 🔧 **Terraform Deployment**

Use Terraform's modular architecture for infrastructure-as-code deployments with version control and state management.

> ⚠️ **Important**: The AWS integration module only sets up IAM roles and trust policies. For full EKS integration, you must also deploy the Kubernetes resources using the separate `k8s-resources` module.

### **Multi-Cluster EKS Integration**

```bash
# 1. Clone the repository
git clone https://github.com/Nullify-Platform/nullify-cloud-connector.git
cd nullify-cloud-connector/aws-integration-setup/terraform/examples/multi-cluster-complete

# 2. Create terraform configuration
cp terraform.tfvars.example terraform.tfvars

# 3. Edit with your cluster ARNs and values (supports multiple regions)
cat > terraform.tfvars << EOF
customer_name = "your-company"
external_id   = "your-external-id"  # From Nullify configure page
nullify_role_arn = "arn:aws:iam::NULLIFY-ACCOUNT:role/ROLE"  # From Nullify configure page

# Multi-cluster support - clusters can be from different regions
eks_cluster_arns = [
  "arn:aws:eks:us-west-2:123456789012:cluster/prod-cluster",
  "arn:aws:eks:eu-west-1:123456789012:cluster/eu-cluster"
]

aws_region = "us-west-2"
s3_bucket_name = "your-nullify-bucket"  # From Nullify configure page
EOF

# 4. Initialize and apply
terraform init
terraform plan
terraform apply
```

### **AWS-Only Integration**

```bash
# For AWS resources only (no Kubernetes)
cd aws-integration-setup/terraform/examples/basic

cp ../../terraform.tfvars.example terraform.tfvars
# Edit with your values
terraform init && terraform apply
```

### **Module Architecture**

The Terraform configuration uses separate, focused modules:

- **`nullify-aws-integration`**: Creates IAM roles with multi-cluster OIDC trust policies
- **`k8s-resources`**: Deploys collector cronjob and RBAC to any cluster

**Benefits:**
- Deploy AWS resources once, K8s resources per cluster
- Multi-region support with automatic region detection
- Independent module lifecycle management

**See:** [Terraform README](aws-integration-setup/terraform/README.md) for detailed instructions.

## 📁 **Repository Structure**

```
nullify-cloud-connector/
├── 📋 README.md                          # This file - main documentation
├── 📄 LICENSE                            # MIT License
├── 🚫 .gitignore                         # Prevents sensitive file commits
├── 📖 IMPLEMENTATION.md                  # Technical implementation details
│
├── 🤖 .github/workflows/                 # CI/CD Automation
│   ├── helm-release.yml                  # Lint charts on PRs; publish, tag and release them from main
│   └── terraform-validate.yml            # Terraform validation on PRs
│
├── 🔧 scripts/                           # Repository tooling
│   ├── publish-helm-repo.sh              # Build the GitHub Pages Helm repository (keeps every published version)
│   ├── test-helm-charts.sh               # Lint and render one chart (used by CI)
│   └── test-k8s-collector-kind.sh        # Install the collector chart in kind and check its S3 upload (used by CI)
│
├── ⚙️ helm-charts/                       # 🎯 KUBERNETES DEPLOYMENT
│   ├── nullify-k8s-collector/            # Main Helm chart for K8s collector
│   │   ├── Chart.yaml                    # Chart metadata and version
│   │   ├── values.yaml                   # Default values (generic/safe)
│   │   ├── values-example.yaml           # Example production configuration
│   │   ├── README.md                     # Chart-specific documentation
│   │   └── templates/                    # Kubernetes resource templates
│   │       ├── serviceaccount.yaml       # IRSA service account
│   │       ├── clusterrole.yaml          # Read-only cluster permissions
│   │       ├── clusterrolebinding.yaml   # RBAC binding
│   │       └── cronjob.yaml              # Main collector CronJob
│   └── nullify-k8s-readonly-access/      # List-only RBAC for the managed EKS scan
│
├── manifests/
│   └── nullify-readonly-rbac.yaml        # Raw manifest equal to the readonly chart's default render
│
├── aws-integration-setup/               # 🏗️ AWS INFRASTRUCTURE
│   ├── 🏗️ cloudformation/               # CloudFormation Templates
│   │   ├── nullify-cloudformation-template.json  # Main CF template
│   │   └── README.md                     # CloudFormation deployment guide
│   ├── 🔧 terraform/                     # Terraform Modules
│   │   ├── modules/                      # Reusable Terraform modules
│   │   │   ├── nullify-aws-integration/  # AWS IAM resources only
│   │   │   └── k8s-resources/            # Kubernetes resources only
│   │   ├── examples/                     # Example configurations
│   │   ├── terraform.tfvars.example      # Example configuration
│   │   └── README.md                     # Terraform documentation
│   └── 🔧 scripts/                       # Utility Scripts
│       ├── validate-deployment.sh        # Deployment validation
│       ├── cleanup.sh                    # Clean removal script
│       └── setup-aws-integration.sh      # AWS setup automation
│
├── gcp-integration-setup/               # ☁️ GCP INFRASTRUCTURE
│   ├── 🔧 terraform/                     # Terraform Modules
│   │   ├── modules/
│   │   │   ├── nullify-gcp-integration/  # WIF pool, provider, SA, IAM bindings
│   │   │   └── nullify-gke-collector/    # Optional GCP service-account identity resources
│   │   ├── examples/                     # Example configurations
│   │   ├── terraform.tfvars.example      # Example configuration
│   │   └── README.md                     # GCP Terraform documentation
│   ├── 📚 docs/                          # GCP-specific documentation
│   │   └── permissions.md                # Required GCP permissions
│   └── 🔧 scripts/                       # Utility Scripts
│       └── uninstall.sh                  # Clean removal script
│
└── azure-integration-setup/             # ☁️ AZURE INFRASTRUCTURE
    ├── 🔧 terraform/                     # Terraform module and examples
    └── 🔧 scripts/                       # az CLI installer
        ├── install.sh                    # Entra app, federated credential, Reader
        └── uninstall.sh                  # Clean removal script
```

### **Component Overview**

| Component | Purpose | Use When |
|-----------|---------|----------|
| **🎯 Helm Charts** | Deploy K8s collector (EKS via IRSA, GKE and AKS via projected service-account tokens) | You have EKS, GKE or AKS and prefer K8s-native tools |
| **🏗️ CloudFormation** | Set up AWS IAM roles and policies | You prefer AWS-native infrastructure |
| **🔧 Terraform** | Modular infrastructure-as-code with multi-cluster support | You use Terraform for infrastructure |
| **🤖 GitHub Actions** | Automated testing and publishing | You want CI/CD for chart updates |
| **📚 Documentation** | Setup guides and troubleshooting | You need detailed implementation help |

## 🔐 **Security Configuration**

### **IRSA (IAM Roles for Service Accounts)**

The collector uses IRSA for secure AWS authentication. You only need to provide the complete IAM role ARN:

```yaml
serviceAccount:
  annotations:
    # Complete IAM role ARN provided by Nullify configure page
    eks.amazonaws.com/role-arn: "arn:aws:iam::ACCOUNT-ID:role/ROLE-NAME"
```

### **Security Features**
- 🔒 **Non-root container** execution
- 🛡️ **Read-only root filesystem**
- 🚫 **No privilege escalation**
- 📊 **Minimal resource requests**
- 🎯 **Least-privilege RBAC**
- 🌍 **Multi-cluster security isolation**

## ⚙️ **Configuration Options**

### **Basic Configuration**

These values apply to collector chart 0.8.0 and its source-qualified upload layout. Replace every placeholder with the deployment values from Nullify.

```yaml
collector:
  aws:
    region: ""                       # Nullify bucket's region; empty = the KMS key's region
  clusterName: "your-cluster-name"   # Must match your actual EKS cluster name
  s3:
    bucket: "your-nullify-bucket"
    sourcePrefix: "k8s-collector-scoped/YOUR-SOURCE-ID/"
  kms:
    keyArn: "arn:aws:kms:us-west-2:123456789012:key/your-key-id"
  schedule: "0 2 * * *"              # Daily at 2 AM UTC

serviceAccount:
  annotations:
    eks.amazonaws.com/role-arn: "arn:aws:iam::ACCOUNT:role/ROLE-NAME"
```

### **Multi-Cluster Configuration**

```hcl
# Terraform configuration for multiple clusters
eks_cluster_arns = [
  "arn:aws:eks:us-west-2:123456789012:cluster/prod-cluster",
  "arn:aws:eks:eu-west-1:123456789012:cluster/eu-cluster",
  "arn:aws:eks:us-west-2:123456789012:cluster/staging-cluster"
]

# Features:
# - Automatic region extraction from cluster ARNs
# - Dynamic OIDC provider discovery
# - Multi-region trust policy generation
# - Single IAM role trusts all specified clusters
```

### **Advanced Configuration**

```yaml
collector:
  # The collector has no namespace or resource filters.
  # Resource limits
  resources:
    limits:
      cpu: "500m"
      memory: "512Mi"
    requests:
      cpu: "200m"
      memory: "256Mi"
```

## 🔧 **Management Commands**

### **Repository Management**
```bash
# View available chart versions
helm search repo nullify/nullify-k8s-collector --versions

# Get chart information
helm show chart nullify/nullify-k8s-collector
helm show values nullify/nullify-k8s-collector
```

Every chart version merged to `main` stays published, so `--version` pins keep working.
Each release is tagged `<chart>-v<version>` (for example `nullify-k8s-collector-v0.3.0`).
Collector releases up to 0.2.0 were tagged `vX.Y.Z`; only 0.2.0 of those is still in the repository.

### **Deployment Management**

This command upgrades to the chart version used by the quick start.

```bash
# Upgrade to the version used by the quick start
helm upgrade nullify-collector nullify/nullify-k8s-collector --version 0.8.0 \
  -f values-production.yaml \
  --namespace nullify

# Uninstall the chart
helm uninstall nullify-collector --namespace nullify

# Trigger manual collection
kubectl create job --from=cronjob/nullify-k8s-collector manual-collection -n nullify
```

## 🚚 **Publishing the Helm charts (maintainers)**

`main`'s `helm-release.yml` (the #60 rework) builds the GitHub Pages index from
every chart under `helm-charts/`. It restores tagged versions that are missing
from the live index (after checking the tag is on `main` and the asset matches)
and will not drop a version the live index already serves.

This branch's workflow is that rework (`84304b9` took it from `main`). There is
no remaining merge-order hold for #60 / #65 / #70 / #75.

## 📚 **Documentation**

| Document | Description |
|----------|-------------|
| [IMPLEMENTATION.md](IMPLEMENTATION.md) | Implementation details and technical overview |
| [Chart README](helm-charts/nullify-k8s-collector/README.md) | Helm chart documentation (EKS, GKE and AKS) |
| [Read-only access chart README](helm-charts/nullify-k8s-readonly-access/README.md) | Managed EKS scan: RBAC install (Helm, Flux, kubectl) and verification |
| [CloudFormation README](aws-integration-setup/cloudformation/README.md) | CloudFormation template documentation |
| [AWS Terraform README](aws-integration-setup/terraform/README.md) | AWS Terraform modules documentation |
| [GCP Terraform README](gcp-integration-setup/terraform/README.md) | GCP Terraform modules documentation |
| [GCP Permissions](gcp-integration-setup/docs/permissions.md) | Required GCP permissions reference |

## 🐛 **Troubleshooting**

### **Common Issues**

**CronJob not running:**
```bash
kubectl describe cronjob nullify-k8s-collector -n nullify
kubectl get events -n nullify --sort-by='.lastTimestamp'
```

**IRSA authentication issues:**
```bash
kubectl logs -l app=nullify-k8s-collector -n nullify
```

**Permission errors:**
```bash
kubectl auth can-i --list --as=system:serviceaccount:nullify:nullify-k8s-collector-sa
```

**Multi-cluster configuration issues:**
```bash
# Check cluster ARN format
aws eks describe-cluster --name YOUR_CLUSTER_NAME --query 'cluster.arn'

# Verify OIDC provider
aws eks describe-cluster --name YOUR_CLUSTER_NAME --query 'cluster.identity.oidc.issuer'
```

### **Validation Script**
```bash
# Run deployment validation
./scripts/validate-deployment.sh
```

## 🤝 **Contributing**

1. **Fork** this repository
2. **Create** a feature branch
3. **Ensure** no sensitive data in commits
4. **Test** your changes with a real cluster
5. **Submit** a pull request

> 📝 **Note**: Never commit sensitive information like role ARNs, bucket names, or real configuration values.

## 📞 **Support**

- **Nullify Support**: Contact through official channels for configuration values
- **Chart Issues**: Use GitHub issues for template problems (no sensitive data)
- **Documentation**: Check existing docs before opening issues

## 📄 **License**

This project is licensed under the MIT License - see the [LICENSE](LICENSE) file for details.

---

## 🚨 **Security Reminder**

**Before deploying:**
1. 📖 Read [IMPLEMENTATION.md](IMPLEMENTATION.md) for technical details
2. 🔐 Obtain all required values from Nullify configure page (IAM role ARN, KMS key ARN, S3 bucket)
3. 🚫 Never commit `values-production.yaml`
4. ✅ Use `values-example.yaml` as a template only
5. 🔍 Verify IRSA configuration before deployment

**Remember**: This repository contains generic templates. Always use placeholder values and obtain real configuration from the Nullify configure page.

## Source-qualified collector prefix cutover

Collector chart 0.8.0 and image `k8s-collector-3.49.0` use the disjoint
`k8s-collector-scoped/` upload root. Copy the exact `collectorUploadPrefix`
returned by the current tenant's Nullify settings. The prefix identifies a
source; it does not prove that credentials or ingestion are ready.

Deploy the paired backend and its tenant-scoped S3/IAM grants first. The image
and chart version in this source tree are release dependencies, not evidence
that a cluster was upgraded. Do not install chart 0.6.0: it references the
unpublished `k8s-collector-4.0.0` image.

- Helm: set `collector.s3.sourcePrefix` to the issued prefix. The chart rejects
  legacy roots and passes it as `NULLIFY_S3_SOURCE_PREFIX`. Keep
  `collector.s3.keyPrefix` at its default, `k8s-collector`.
  When upgrading with `--reuse-values`, specify both the prefix and image tag. Helm
  carries the previous release's image tag forward unless you set it explicitly.

  ```bash
  helm upgrade RELEASE nullify/nullify-k8s-collector --namespace NAMESPACE \
    --version 0.8.0 --reuse-values \
    --set-string collector.s3.keyPrefix=k8s-collector \
    --set-string collector.s3.sourcePrefix=ISSUED-PREFIX/ \
    --set-string collector.image.tag=k8s-collector-3.49.0
  ```

- Terraform: pass `collector_upload_prefix` to both the AWS integration role
  module and each `k8s-resources` collector module.
- CloudFormation: set `CollectorUploadPrefix` to the exact issued value. An
  enabled EKS collector without this value fails validation.

Old credentials that grant `k8s-collector/*` do not grant access to the new root.
Install the new exact source grant before upgrading the collector. Replace the
legacy `k8s-collector/<source>/` value in your saved Helm values or Terraform
variables with the issued `k8s-collector-scoped/<source>/` value. In Helm, move it
from `collector.s3.keyPrefix` to `collector.s3.sourcePrefix`; a legacy value in
`sourcePrefix`, including through `--reuse-values`, fails the chart validator.
Keep the existing S3 bucket or access point ARN and KMS configuration. Use the
combined image pinned above for this cutover. Manual deployments with no
`NULLIFY_S3_SOURCE_PREFIX` keep their old upload keys, including custom legacy
`NULLIFY_S3_KEY_PREFIX` values. Custom paths need their existing notification
configuration; this change does not register new arbitrary ingest paths.

Upgrade one cluster at a time. Verify its source-qualified snapshot reached its
assigned tenant and canonical inventory. Once the backend admits a qualified
upload, its PostgreSQL scan receipt blocks later legacy uploads for that tenant
and cluster, even if their timestamps are newer. Keep a qualified-capable image
for rollback. Same-name clusters within one tenant remain ambiguous and need
registration names that identify one cluster; a tenant prefix does not select a
region or project.

## Discovered Kubernetes resource permissions

The collector discovers served Kubernetes resource types. The default roles keep
fixed named grants. To include additional CRDs and custom resources, generate a
reviewable values file from the target cluster's discovery documents:

```bash
python3 scripts/kubernetes-discovery-rbac.py --context YOUR-CONTEXT > discovered-rbac.json.tmp &&
  mv discovered-rbac.json.tmp discovered-rbac.json
```

This command reads `/api`, `/apis`, and each served group-version discovery
endpoint with `kubectl get --raw`. It does not list resource objects, change RBAC,
or install anything. A failed discovery request produces no values. It emits
explicit API groups and resource names with only `list`, merges resources served
in several versions, and skips subresources and resources without a list verb.
Review the generated file before installation. Regenerate it when CRDs or API
services change; the grant is a point-in-time set, not a wildcard for future kinds.

Core Secrets are excluded by default. `--include-secrets` explicitly enables
`grantSecretsRead` and Secret list access. `--exclude-configmaps` disables
`grantConfigMapsRead` and omits ConfigMap rules; match the cluster's `collectConfigMaps`
policy. These switches govern both charts' base and extra rules. Collector chart 0.8.0
also sets `NULLIFY_COLLECT_SECRETS` and `NULLIFY_COLLECT_CONFIGMAPS` to those exact
booleans so collection and RBAC agree. Existing
`extraRules` values are replaced, so merge any required manual rules before use.
Custom resources can also contain credentials. Kubernetes `list` permission can
return full objects, including Secret values when enabled; RBAC does not enforce
metadata-only responses. The generic inventory client requests partial objects;
existing typed collection reads its configured full objects. Another client with
the same identity can request complete objects.

Use the file with collector chart 0.8.0 as shown in its README, or with the
read-only chart 0.2.0 for managed scans. For a supplemental role alongside existing
Terraform RBAC, use distinct object names and the existing managed-scan group:

```bash
helm upgrade --install nullify-discovered nullify/nullify-k8s-readonly-access \
  --version 0.2.0 --namespace default \
  --set clusterRoleName=nullify-discovered \
  --set clusterRoleBindingName=nullify-discovered \
  --set groupName=YOUR-MANAGED-SCAN-GROUP -f discovered-rbac.json
```

For a Terraform-installed collector, also bind that role to its exact
ServiceAccount with an extra values file. Use its configured namespace and name:

```yaml
extraSubjects:
  - kind: ServiceAccount
    name: nullify-k8s-collector-sa
    namespace: nullify
```

Add `-f collector-subject.yaml` to the supplemental Helm command after saving
those values as `collector-subject.yaml`. The chart rejects `default` and
control-plane ServiceAccounts.
Review and apply this Helm release separately; this procedure does not change
Terraform's fixed resource rules or its existing bindings. An administrator must
approve the grants and install/update the selected RBAC path. A read-only chart
changes no collector image, so update a Terraform collector's `collector_image`
separately when the new collector release is available. A supplemental role cannot
revoke a ConfigMap grant already held through Terraform, or change that collector's
process flags. Terraform and manual collectors without explicit collection flags
keep their existing read-selection behavior; this chart only controls its own Job.
Changing an admin collection policy is a separate action. If the admin policy
requires a kind that the collector skips, that scan remains incomplete.

The built-in nonresource `get` grants cover `/version`, `/api`, `/api/*`, `/apis`,
and `/apis/*`. Kubernetes classifies group-version discovery paths separately
from resource requests ([request parsing in v1.34.2](https://github.com/kubernetes/kubernetes/blob/v1.34.2/staging/src/k8s.io/apiserver/pkg/endpoints/request/requestinfo.go#L118)).
Its [RBAC rule evaluation](https://github.com/kubernetes/kubernetes/blob/v1.34.2/plugin/pkg/auth/authorizer/rbac/rbac.go#L163)
uses resource rules for resource requests; the discovery URL prefixes do not grant
resource `get`, `watch`, or write access. Resource API groups and names remain explicit.

Release order: deploy the paired Nullify backend, publish and verify the
`k8s-collector-3.49.0` image and its digest, then publish collector chart 0.8.0 and
read-only chart 0.2.0. Only then install the chart or apply the new Terraform image
defaults. This source change does not publish an image or upgrade a customer cluster.
Validate the next scan's per-resource outcomes; installed grants do not prove that
a scan reached every API or ingested the snapshot successfully.
