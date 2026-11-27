provider "aws" {
  region                      = "eu-west-1"
  access_key                  = "test"
  secret_key                  = "test"
  skip_credentials_validation = true
  skip_metadata_api_check     = true
  skip_region_validation      = true
  skip_requesting_account_id  = true
}

mock_provider "helm" {}

override_data {
  target = data.aws_eks_cluster.cluster
  values = {
    endpoint = "https://example.eks.amazonaws.com"
    certificate_authority = [{
      data = "dGVzdA=="
    }]
  }
}

override_data {
  target = data.aws_eks_cluster_auth.cluster
  values = {
    token = "test-token"
  }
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

override_data {
  target = module.aws_load_balancer_controller_pod_identity.data.aws_caller_identity.current
  values = {
    account_id = "123456789012"
    arn        = "arn:aws:iam::123456789012:user/test"
    id         = "123456789012"
    user_id    = "AIDATEST"
  }
}

override_data {
  target = module.karpenter.data.aws_caller_identity.current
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

  enable_aws_load_balancer_controller = true
  enable_traefik                      = true
  enable_monitoring                   = true
  enable_karpenter                    = true
}

run "all_optional_addons" {
  command = plan

  plan_options {
    refresh = false
  }

  assert {
    condition = (
      length(helm_release.aws_load_balancer_controller) == 1 &&
      length(helm_release.traefik) == 1 &&
      length(helm_release.kube_prometheus_stack) == 1 &&
      length(helm_release.karpenter) == 1 &&
      length(helm_release.karpenter_spot_nodepool) == 1
    )
    error_message = "Enabling every optional add-on must create every optional Helm release."
  }

  assert {
    condition = (
      yamldecode(helm_release.aws_load_balancer_controller[0].values[0]).clusterName == "test-eks" &&
      yamldecode(helm_release.aws_load_balancer_controller[0].values[0]).region == "eu-west-1" &&
      yamldecode(helm_release.aws_load_balancer_controller[0].values[0]).vpcId == "vpc-0123456789"
    )
    error_message = "AWS Load Balancer Controller must receive the cluster, region, and VPC configuration."
  }

  assert {
    condition = (
      yamldecode(helm_release.traefik[0].values[0]).service.annotations["service.beta.kubernetes.io/aws-load-balancer-type"] == "external" &&
      yamldecode(helm_release.traefik[0].values[0]).service.annotations["service.beta.kubernetes.io/aws-load-balancer-nlb-target-type"] == "ip" &&
      yamldecode(helm_release.traefik[0].values[0]).service.annotations["service.beta.kubernetes.io/aws-load-balancer-scheme"] == "internet-facing"
    )
    error_message = "Traefik must request an internet-facing NLB with IP targets."
  }

  assert {
    condition = (
      yamldecode(helm_release.kube_prometheus_stack[0].values[0]).grafana.service.type == "ClusterIP" &&
      !yamldecode(helm_release.kube_prometheus_stack[0].values[0]).grafana.persistence.enabled &&
      !yamldecode(helm_release.kube_prometheus_stack[0].values[0]).grafana.ingress.enabled
    )
    error_message = "The default monitoring deployment must keep Grafana internal and ephemeral."
  }

  assert {
    condition = (
      yamldecode(helm_release.karpenter[0].values[0]).settings.clusterName == "test-eks" &&
      yamldecode(helm_release.karpenter[0].values[0]).settings.interruptionQueue == "Karpenter-test-eks" &&
      yamldecode(helm_release.karpenter[0].values[0]).serviceMonitor.enabled
    )
    error_message = "Karpenter must receive its cluster, queue, and monitoring configuration."
  }

  assert {
    condition = (
      endswith(helm_release.karpenter_spot_nodepool[0].chart, "/charts/karpenter-spot-nodepool") &&
      yamldecode(helm_release.karpenter_spot_nodepool[0].values[0]).clusterName == "test-eks" &&
      yamldecode(helm_release.karpenter_spot_nodepool[0].values[0]).nodeRole == "test-eks-karpenter"
    )
    error_message = "Karpenter must install the module-owned Spot NodePool chart with the generated node role."
  }

  assert {
    condition = (
      length(aws_ec2_tag.karpenter_subnet_discovery) == 2 &&
      alltrue([for tag in aws_ec2_tag.karpenter_subnet_discovery : tag.key == "karpenter.sh/discovery" && tag.value == "test-eks"]) &&
      toset([for tag in aws_ec2_tag.karpenter_subnet_discovery : tag.resource_id]) == toset(["subnet-0123456789", "subnet-9876543210"])
    )
    error_message = "Karpenter must tag every cluster subnet for discovery by default."
  }
}

run "karpenter_without_subnet_tags" {
  command = plan

  plan_options {
    refresh = false
  }

  variables {
    karpenter_manage_subnet_tags = false
  }

  assert {
    condition     = length(aws_ec2_tag.karpenter_subnet_discovery) == 0
    error_message = "Karpenter must not tag subnets when the caller manages the discovery tag."
  }
}

run "karpenter_without_monitoring" {
  command = plan

  plan_options {
    refresh = false
  }

  variables {
    enable_traefik    = false
    enable_monitoring = false
  }

  assert {
    condition     = !yamldecode(helm_release.karpenter[0].values[0]).serviceMonitor.enabled
    error_message = "Karpenter must not create a ServiceMonitor when monitoring is disabled."
  }
}
