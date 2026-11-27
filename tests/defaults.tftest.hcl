provider "aws" {
  region                      = "eu-west-1"
  access_key                  = "test"
  secret_key                  = "test"
  skip_credentials_validation = true
  skip_metadata_api_check     = true
  skip_region_validation      = true
  skip_requesting_account_id  = true
}

mock_provider "helm" {
}

override_data {
  target = data.aws_route53_zone.this
  values = {
    arn = "arn:aws:route53:::hostedzone/Z0123456789"
  }
}

override_data {
  target = module.eks.data.aws_caller_identity.current
  values = {
    account_id = "123456789012"
    arn        = "arn:aws:iam::123456789012:user/test"
    id         = "123456789012"
    user_id    = "AIDATEST"
  }
}

override_data {
  target = module.eks.module.kms.data.aws_caller_identity.current
  values = {
    account_id = "123456789012"
    arn        = "arn:aws:iam::123456789012:user/test"
    id         = "123456789012"
    user_id    = "AIDATEST"
  }
}

override_data {
  target = module.eks.module.eks_managed_node_group.data.aws_ssm_parameter.ami
  values = {
    arn   = "arn:aws:ssm:eu-west-1:123456789012:parameter/aws/service/eks/optimized-ami/test"
    type  = "String"
    value = "1.36.0-20260901"
  }
}

override_data {
  target = module.external_secrets_pod_identity.data.aws_caller_identity.current
  values = {
    account_id = "123456789012"
    arn        = "arn:aws:iam::123456789012:user/test"
    id         = "123456789012"
    user_id    = "AIDATEST"
  }
}

override_data {
  target = module.external_dns_pod_identity.data.aws_caller_identity.current
  values = {
    account_id = "123456789012"
    arn        = "arn:aws:iam::123456789012:user/test"
    id         = "123456789012"
    user_id    = "AIDATEST"
  }
}

override_data {
  target = module.cert_manager_pod_identity.data.aws_caller_identity.current
  values = {
    account_id = "123456789012"
    arn        = "arn:aws:iam::123456789012:user/test"
    id         = "123456789012"
    user_id    = "AIDATEST"
  }
}

variables {
  vpc_id             = "vpc-0123456789"
  subnet_ids         = ["subnet-0123456789", "subnet-9876543210"]
  aws_region         = "eu-west-1"
  environment        = "test"
  cluster_name       = "test-eks"
  project_name       = "platform"
  route53_zone_name  = "example.com"
  cert_manager_email = "platform@example.com"

  tags = {
    Environment = "overridden"
    Owner       = "platform-team"
    Project     = "overridden"
    Terraform   = "false"
  }
}

run "default_platform" {
  command = plan

  plan_options {
    refresh = false
  }

  assert {
    condition = local.tags == {
      Environment = "test"
      Owner       = "platform-team"
      Project     = "platform"
      Terraform   = "true"
    }
    error_message = "Required platform tags must take precedence over caller-provided values."
  }

  assert {
    condition     = helm_release.external_secrets.name == "external-secrets" && helm_release.external_secrets.namespace == "external-secrets"
    error_message = "External Secrets must use its expected release and namespace."
  }

  assert {
    condition     = yamldecode(helm_release.external_secrets.values[0]).serviceAccount.name == "external-secrets"
    error_message = "External Secrets must use the Pod Identity service account."
  }

  assert {
    condition     = endswith(helm_release.external_secrets_config.chart, "/charts/external-secrets-config")
    error_message = "External Secrets configuration must use the module-owned chart."
  }

  assert {
    condition     = yamldecode(helm_release.external_secrets_config.values[0]).awsRegion == "eu-west-1"
    error_message = "The External Secrets configuration chart must receive the AWS region."
  }

  assert {
    condition     = yamldecode(helm_release.external_dns.values[0]).domainFilters == ["example.com"]
    error_message = "External DNS must restrict records to the supplied hosted zone."
  }

  assert {
    condition     = yamldecode(helm_release.external_dns.values[0]).policy == "upsert-only"
    error_message = "External DNS must use upsert-only so it never deletes DNS records."
  }

  assert {
    condition     = yamldecode(helm_release.external_dns.values[0]).txtOwnerId == "test-eks"
    error_message = "External DNS must use the cluster name as its TXT owner ID."
  }

  assert {
    condition     = endswith(helm_release.cert_manager_config.chart, "/charts/cert-manager-config")
    error_message = "cert-manager configuration must use the module-owned chart."
  }

  assert {
    condition = (
      yamldecode(helm_release.cert_manager_config.values[0]).acmeEmail == "platform@example.com" &&
      yamldecode(helm_release.cert_manager_config.values[0]).awsRegion == "eu-west-1"
    )
    error_message = "The cert-manager configuration chart must receive its ACME email and AWS region."
  }

  assert {
    condition = (
      length(helm_release.aws_load_balancer_controller) == 0 &&
      length(helm_release.traefik) == 0 &&
      length(helm_release.kube_prometheus_stack) == 0 &&
      length(helm_release.karpenter) == 0 &&
      length(helm_release.karpenter_spot_nodepool) == 0 &&
      length(aws_ec2_tag.karpenter_subnet_discovery) == 0
    )
    error_message = "Optional add-ons must remain disabled by default."
  }

  assert {
    condition = (
      output.aws_load_balancer_controller_role_arn == null &&
      output.karpenter_controller_role_arn == null &&
      output.karpenter_node_role_arn == null &&
      output.karpenter_interruption_queue_name == null
    )
    error_message = "Disabled optional add-ons must expose null outputs."
  }
}

run "rejects_empty_subnets" {
  command = plan

  variables {
    subnet_ids = []
  }

  expect_failures = [var.subnet_ids]
}

run "rejects_invalid_cidr" {
  command = plan

  variables {
    allowed_cidr_blocks = ["not-a-cidr"]
  }

  expect_failures = [var.allowed_cidr_blocks]
}

run "rejects_empty_instance_types" {
  command = plan

  variables {
    node_group_instance_types = []
  }

  expect_failures = [var.node_group_instance_types]
}

run "rejects_negative_minimum_size" {
  command = plan

  variables {
    node_group_min_size = -1
  }

  expect_failures = [var.node_group_min_size]
}

run "rejects_maximum_below_minimum" {
  command = plan

  variables {
    node_group_min_size = 3
    node_group_max_size = 2
  }

  expect_failures = [var.node_group_max_size]
}

run "rejects_desired_size_outside_range" {
  command = plan

  variables {
    node_group_desired_size = 4
    node_group_max_size     = 3
  }

  expect_failures = [var.node_group_desired_size]
}

run "rejects_traefik_without_load_balancer_controller" {
  command = plan

  variables {
    enable_traefik = true
  }

  expect_failures = [var.enable_traefik]
}

run "rejects_empty_cluster_name" {
  command = plan

  variables {
    cluster_name = ""
  }

  expect_failures = [var.cluster_name]
}

run "rejects_long_cluster_name" {
  command = plan

  variables {
    cluster_name = "a-cluster-name-over-24-chars"
  }

  expect_failures = [var.cluster_name]
}

run "rejects_empty_secrets_manager_arns" {
  command = plan

  variables {
    external_secrets_manager_arns = []
  }

  expect_failures = [var.external_secrets_manager_arns]
}

run "rejects_invalid_cert_manager_email" {
  command = plan

  variables {
    cert_manager_email = "not-an-email"
  }

  expect_failures = [var.cert_manager_email]
}
