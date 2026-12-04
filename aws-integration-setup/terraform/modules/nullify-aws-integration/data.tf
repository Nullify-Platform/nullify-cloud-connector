data "aws_caller_identity" "current" {}

data "aws_partition" "current" {}

data "aws_region" "current" {}

locals {
  lookup_eks_clusters = var.enable_kubernetes_integration && length(var.eks_oidc_issuer_urls) == 0
}

data "aws_eks_cluster" "clusters" {
  count = local.lookup_eks_clusters ? length(var.eks_cluster_arns) : 0
  name  = element(split("/", var.eks_cluster_arns[count.index]), length(split("/", var.eks_cluster_arns[count.index])) - 1)

  lifecycle {
    precondition {
      condition     = split(":", var.eks_cluster_arns[count.index])[3] == data.aws_region.current.name
      error_message = "EKS cluster ${var.eks_cluster_arns[count.index]} is outside this module's AWS provider region (${data.aws_region.current.name}), and AWS provider v5 can only look clusters up in the provider's region. Set eks_oidc_issuer_urls from a data.aws_eks_cluster read through a provider in the cluster's region (see examples/multi-cluster-complete), or use terraform-v6, which looks each cluster up in its own region."
    }
  }
}

locals {
  eks_oidc_issuer_urls = local.lookup_eks_clusters ? [for cluster in data.aws_eks_cluster.clusters : cluster.identity[0].oidc[0].issuer] : var.eks_oidc_issuer_urls

  all_clusters_info = var.enable_kubernetes_integration ? [
    for i, issuer in local.eks_oidc_issuer_urls : {
      oidc_id = split("/", issuer)[4]
      region  = try(split(":", var.eks_cluster_arns[i])[3], "")
    }
  ] : []

  all_oidc_ids = [for cluster in local.all_clusters_info : cluster.oidc_id]
  eks_oidc_provider_arns = var.enable_kubernetes_integration ? [
    for cluster in local.all_clusters_info :
    "arn:${data.aws_partition.current.partition}:iam::${data.aws_caller_identity.current.account_id}:oidc-provider/oidc.eks.${cluster.region}.amazonaws.com/id/${cluster.oidc_id}"
  ] : []
}

data "aws_iam_policy_document" "assume_role_policy" {
  lifecycle {
    precondition {
      condition     = !var.enable_kubernetes_integration || length(var.eks_cluster_arns) > 0
      error_message = "When Kubernetes integration is enabled, you must provide at least one cluster ARN in eks_cluster_arns"
    }

    precondition {
      condition     = length(var.eks_oidc_issuer_urls) == 0 || length(var.eks_oidc_issuer_urls) == length(var.eks_cluster_arns)
      error_message = "eks_oidc_issuer_urls must have one entry per cluster in eks_cluster_arns, in the same order"
    }

    precondition {
      condition     = alltrue([for i, url in var.eks_oidc_issuer_urls : split("/", url)[2] == "oidc.eks.${try(split(":", var.eks_cluster_arns[i])[3], "")}.amazonaws.com"])
      error_message = "Each eks_oidc_issuer_urls entry must be in the same region as the eks_cluster_arns entry at the same position"
    }
  }

  statement {
    effect = "Allow"
    principals {
      type        = "AWS"
      identifiers = [local.nullify_role_arn]
    }
    actions = ["sts:AssumeRole"]
    condition {
      test     = "StringEquals"
      variable = "sts:ExternalId"
      values   = [var.external_id]
    }
  }

  dynamic "statement" {
    for_each = var.enable_kubernetes_integration ? local.all_clusters_info : []
    content {
      effect = "Allow"
      principals {
        type        = "Federated"
        identifiers = ["arn:${data.aws_partition.current.partition}:iam::${data.aws_caller_identity.current.account_id}:oidc-provider/oidc.eks.${statement.value.region}.amazonaws.com/id/${statement.value.oidc_id}"]
      }
      actions = ["sts:AssumeRoleWithWebIdentity"]
      condition {
        test     = "StringEquals"
        variable = "oidc.eks.${statement.value.region}.amazonaws.com/id/${statement.value.oidc_id}:sub"
        values   = [local.oidc_subject]
      }
    }
  }
}

data "aws_iam_policy_document" "readonly_policy_part1" {
  statement {
    effect = "Allow"
    actions = [
      "access-analyzer:List*",
      "acm:Describe*",
      "acm:List*",
      "apigateway:GET",
      "apprunner:DescribeService",
      "apprunner:List*",
      "appsync:ListGraphqlApis",
      "athena:GetWorkGroup",
      "athena:List*",
      "backup:GetBackupPlan",
      "backup:GetBackupSelection",
      "backup:GetBackupVaultAccessPolicy",
      "backup:List*",
      "cloudfront:List*",
      "cloudtrail:Describe*",
      "cloudtrail:GetEventDataStore",
      "cloudtrail:GetTrailStatus",
      "cloudtrail:List*",
      "cloudwatch:Describe*",
      "codebuild:BatchGetProjects",
      "codebuild:List*",
      "cognito-identity:Describe*",
      "cognito-identity:List*",
      "cognito-idp:DescribeUserPool",
      "cognito-idp:ListUserPools",
      "config:Describe*",
      "dynamodb:Describe*",
      "dynamodb:GetResourcePolicy",
      "dynamodb:List*",
      "ec2:DescribeAddresses",
      "ec2:DescribeFlowLogs",
      "ec2:DescribeImages",
      "ec2:DescribeInstances",
      "ec2:DescribeInternetGateways",
      "ec2:DescribeLaunchTemplates",
      "ec2:DescribeManagedPrefixLists",
      "ec2:DescribeNatGateways",
      "ec2:DescribeNetworkAcls",
      "ec2:DescribeNetworkInterfaces",
      "ec2:DescribeRegions",
      "ec2:DescribeRouteTables",
      "ec2:DescribeSecurityGroups",
      "ec2:DescribeSnapshotAttribute",
      "ec2:DescribeSnapshots",
      "ec2:DescribeSubnets",
      "ec2:DescribeTransitGatewayAttachments",
      "ec2:DescribeTransitGatewayRouteTables",
      "ec2:DescribeTransitGateways",
      "ec2:DescribeVolumes",
      "ec2:DescribeVpcEndpoints",
      "ec2:DescribeVpcPeeringConnections",
      "ec2:DescribeVpcs",
      "ec2:GetEbsEncryptionByDefault",
      "ec2:GetManagedPrefixListEntries",
      "ec2:GetSnapshotBlockPublicAccessState",
      "ec2:SearchTransitGateway*",
      "ecr:Describe*",
      "ecr:GetDownloadUrlForLayer",
      "ecr:BatchGetImage",
      "ecr:GetAuthorizationToken",
      "ecr:GetLifecyclePolicy",
      "ecr:GetRegistryScanningConfiguration",
      "ecr:GetRepositoryPolicy",
      "ecs:Describe*",
      "ecs:List*",
      "eks:Describe*",
      "eks:List*",
      "elasticache:Describe*",
      "elasticfilesystem:Describe*",
      "elasticloadbalancing:Describe*",
      "elasticmapreduce:Describe*",
      "elasticmapreduce:GetBlockPublicAccessConfiguration",
      "elasticmapreduce:List*",
      "es:Describe*",
      "es:List*",
      "events:List*",
      "globalaccelerator:List*",
      "glue:GetCrawlers",
      "glue:GetDataCatalogEncryptionSettings",
      "glue:GetDevEndpoints"
    ]
    resources = ["*"]
  }
}

data "aws_iam_policy_document" "readonly_policy_part2" {
  statement {
    effect = "Allow"
    actions = [
      "glue:GetJobs",
      "glue:GetSecurityConfigurations",
      "guardduty:GetDetector",
      "guardduty:List*",
      "iam:GenerateCredentialReport",
      "iam:GetAccessKeyLastUsed",
      "iam:GetAccountPasswordPolicy",
      "iam:GetAccountSummary",
      "iam:GetCredentialReport",
      "iam:GetGroupPolicy",
      "iam:GetOpenIDConnectProvider",
      "iam:GetPolicyVersion",
      "iam:GetRole",
      "iam:GetRolePolicy",
      "iam:GetUserPolicy",
      "iam:ListAccessKeys",
      "iam:ListAttachedGroupPolicies",
      "iam:ListAttachedRolePolicies",
      "iam:ListAttachedUserPolicies",
      "iam:ListGroupPolicies",
      "iam:ListGroups",
      "iam:ListGroupsForUser",
      "iam:ListInstanceProfiles",
      "iam:ListMFADevices",
      "iam:ListOpenIDConnectProviders",
      "iam:ListPolicies",
      "iam:ListRolePolicies",
      "iam:ListRoles",
      "iam:ListUserPolicies",
      "iam:ListUsers",
      "kafka:List*",
      "kinesis:Describe*",
      "kinesis:List*",
      "kms:Describe*",
      "kms:GetKeyPolicy",
      "kms:GetKeyRotationStatus",
      "kms:List*",
      "lambda:GetFunction",
      "lambda:GetFunctionCodeSigningConfig",
      "lambda:GetFunctionConfiguration",
      "lambda:GetFunctionUrlConfig",
      "lambda:GetPolicy",
      "lambda:List*",
      "logs:Describe*",
      "memorydb:Describe*",
      "memorydb:List*",
      "mq:Describe*",
      "mq:List*",
      "network-firewall:Describe*",
      "network-firewall:List*",
      "organizations:Describe*",
      "organizations:List*",
      "rds:Describe*",
      "rds:ListTagsForResource",
      "redshift:Describe*",
      "route53:List*",
      "s3:GetAccountPublicAccessBlock",
      "s3:GetBucket*",
      "s3:GetEncryptionConfiguration",
      "s3:GetLifecycleConfiguration",
      "s3:GetReplicationConfiguration",
      "s3:ListAllMyBuckets",
      "sagemaker:Describe*",
      "sagemaker:List*",
      "scheduler:GetSchedule",
      "scheduler:ListSchedules",
      "secretsmanager:GetResourcePolicy",
      "secretsmanager:List*",
      "sns:GetTopicAttributes",
      "sns:List*",
      "sqs:GetQueueAttributes",
      "sqs:List*",
      "ssm:Describe*",
      "ssm:ListDocuments",
      "states:DescribeStateMachine",
      "states:List*",
      "sts:GetCallerIdentity",
      "wafv2:GetWebACL",
      "wafv2:List*"
    ]
    resources = ["*"]
  }

  statement {
    effect    = "Allow"
    actions   = ["ssm:GetDocument"]
    resources = ["arn:${data.aws_partition.current.partition}:ssm:*:*:document/SSM-SessionManagerRunShell"]
  }

  statement {
    effect    = "Allow"
    actions   = ["iam:SimulatePrincipalPolicy"]
    resources = ["arn:${data.aws_partition.current.partition}:iam::${data.aws_caller_identity.current.account_id}:role/${local.role_name}"]
  }
}

data "aws_iam_policy_document" "s3_access_policy" {
  count = local.enable_s3_access ? 1 : 0

  dynamic "statement" {
    for_each = var.s3_bucket_name != "" ? [local.s3_bucket_arn] : []
    content {
      effect = "Allow"
      actions = [
        "s3:PutObject",
        "s3:PutObjectAcl"
      ]
      resources = [for prefix in local.collector_upload_prefixes : "${statement.value}/${prefix}*"]
    }
  }

  dynamic "statement" {
    for_each = var.nullify_s3_access_point_arn != "" ? [var.nullify_s3_access_point_arn] : []
    content {
      effect = "Allow"
      actions = [
        "s3:PutObject",
        "s3:PutObjectAcl"
      ]
      resources = [for prefix in local.collector_upload_prefixes : "${statement.value}/object/${prefix}*"]
    }
  }
  dynamic "statement" {
    for_each = var.s3_bucket_name != "" ? [local.s3_bucket_arn] : []
    content {
      effect    = "Allow"
      actions   = ["s3:ListBucket"]
      resources = [statement.value]
      condition {
        test     = "StringLike"
        variable = "s3:prefix"
        values   = [for prefix in local.collector_upload_prefixes : "${prefix}*"]
      }
    }
  }
}

data "aws_iam_policy_document" "kms_access_policy" {
  count = local.enable_kms_access ? 1 : 0

  statement {
    effect = "Allow"
    actions = [
      "kms:DescribeKey",
      "kms:GenerateDataKey",
      "kms:GenerateDataKeyWithoutPlaintext",
      "kms:ReEncryptFrom",
      "kms:ReEncryptTo"
    ]
    resources = local.kms_policy_resources
  }
}

data "aws_iam_policy_document" "deny_actions_policy" {
  statement {
    effect = "Deny"
    actions = [
      "s3:GetObject",
      "s3:GetObject*",
      "s3:DeleteObject*",
      "s3:RestoreObject",
      "ecr:PutImage",
      "ecr:InitiateLayerUpload",
      "ecr:UploadLayerPart",
      "ecr:CompleteLayerUpload",
      "secretsmanager:GetSecretValue",
      "secretsmanager:DescribeSecret",
      "ssm:GetParameter*",
      "ssm:PutParameter*",
      "ssm:DeleteParameter*",
      "kms:Decrypt",
      "lambda:InvokeFunction",
      "lambda:InvokeAsync",
      "sts:AssumeRole",
      "iam:PassRole",
      "iam:CreateRole",
      "iam:DeleteRole",
      "iam:AttachRolePolicy",
      "iam:DetachRolePolicy",
      "iam:PutRolePolicy",
      "iam:DeleteRolePolicy",
      "iam:CreateUser",
      "iam:DeleteUser",
      "iam:CreateAccessKey",
      "iam:DeleteAccessKey",
      "iam:UpdateAccessKey",
      "ec2:RunInstances",
      "ec2:TerminateInstances",
      "ec2:StopInstances",
      "ec2:StartInstances",
      "ec2:RebootInstances",
      "ec2:CreateSnapshot",
      "ec2:DeleteSnapshot",
      "ec2:CreateImage",
      "ec2:DeregisterImage",
      "ec2:DescribeLaunchTemplateVersions",
      "logs:CreateLogStream",
      "logs:PutLogEvents",
      "logs:DeleteLogGroup",
      "logs:DeleteLogStream",
      "athena:GetQueryResults",
      "cloudtrail:GetQueryResults",
      "cognito-idp:AdminListUserAuthEvents",
      "cognito-idp:ListUsers",
      "dynamodb:BatchGetItem",
      "dynamodb:GetItem",
      "dynamodb:Query",
      "dynamodb:Scan",
      "es:ESHttp*",
      "events:ListTargetsByRule",
      "glue:GetConnection",
      "glue:GetConnections",
      "glue:GetPartition*",
      "glue:GetTable*",
      "kinesis:GetRecords",
      "kinesis:GetShardIterator",
      "lakeformation:GetDataAccess",
      "lakeformation:GetTemporaryGlue*",
      "lightsail:GetInstanceAccessDetails",
      "logs:FilterLogEvents",
      "logs:GetLogEvents",
      "logs:StartQuery",
      "rds-data:*",
      "rekognition:Detect*",
      "sdb:Select*",
      "sqs:ReceiveMessage",
      "wafv2:GetRateBasedStatementManagedKeys",
      "wafv2:GetSampledRequests",
      "workmail:Search*",
      "clouddirectory:BatchRead",
      "cloudfront-keyvaluestore:GetKey",
      "cloudfront-keyvaluestore:ListKeys",
      "cognito-idp:ListUsersInGroup",
      "cognito-sync:ListRecords",
      "cognito-sync:QueryRecords",
      "dynamodb:PartiQLSelect",
      "kinesis:SubscribeToShard",
      "lightsail:GetRelationalDatabaseMasterUserPassword",
      "logs:StartLiveTail",
      "medialive:DescribeInputDeviceThumbnail",
      "pi:DescribeDimensionKeys",
      "rum:GetAppMonitorData",
      "aps:QueryMetrics",
      "s3-outposts:GetObject",
      "s3-outposts:GetObjectVersion",
      "ssm:ListCommandInvocations",
      "states:DescribeExecution",
      "states:GetExecutionHistory",
      "storagegateway:DescribeChapCredentials",
      "support:DescribeCases",
      "support:DescribeCommunications",
      "support:SearchForCases",
      "transfer:TestIdentityProvider",
      "verifiedpermissions:IsAuthorized",
      "verifiedpermissions:IsAuthorizedWithToken",
      "appstream:DescribeSessions",
      "appstream:DescribeUsers",
      "appsync:ListApiKeys",
      "cognito-identity:LookupDeveloperIdentity",
      "cognito-idp:AdminListDevices",
      "cognito-idp:DescribeUserPoolClient",
      "identitystore:DescribeUser",
      "kinesisanalytics:DiscoverInputSchema",
      "lakeformation:GetWorkUnitResults",
      "lakeformation:GetWorkUnits",
      "lightsail:GetContainerLog",
      "notifications:GetManagedNotificationEvent",
      "notifications:GetNotificationEvent",
      "rekognition:ListFaces",
      "rekognition:ListUsers",
      "sso:ListAccountAssignments",
      "sso:ListAccountAssignmentsForPrincipal",
      "support:DescribeAttachment",
      "workmail:DescribeUser",
      "workmail:ListAliases",
      "workmail:ListUsers",
      "workspaces:DescribeWorkspaces",
      "ec2:DescribeClientVpnAuthorizationRules",
      "ec2:DescribeClientVpnConnections",
      "ec2:DescribeInstanceAttribute",
      "ec2:DescribeVpnConnections",
      "eks:DescribeIdentityProviderConfig",
      "iam:GetAccountAuthorizationDetails",
      "iam:GetLoginProfile",
      "iam:GetOrganizationsAccessReport",
      "iam:GetSAMLProvider",
      "iam:GetServiceLastAccessedDetails",
      "iam:GetServiceLastAccessedDetailsWithEntities",
      "iam:ListPoliciesGrantingServiceAccess",
      "kms:ListGrants",
      "ssm:DescribeSessions",
      "ssm:DescribeDocument",
      "ssm:DescribeAutomationExecutions",
      "states:ListExecutions",
      "workmailmessageflow:GetRawMessageContent"
    ]
    resources = ["*"]
  }

  statement {
    effect  = "Deny"
    actions = ["apigateway:GET"]
    resources = [
      "arn:aws:apigateway:*::/apikeys",
      "arn:aws:apigateway:*::/apikeys/*",
      "arn:aws:apigateway:*::/usageplans",
      "arn:aws:apigateway:*::/usageplans/*",
    ]
  }
}
