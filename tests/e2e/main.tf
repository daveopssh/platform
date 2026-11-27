# End-to-end test harness: a throwaway VPC and public Route53 zone, plus the
# platform module with every optional add-on enabled. Driven by ./run.sh, which
# applies the zone and VPC first because the platform module looks the zone up
# by name at plan time.

terraform {
  required_version = ">= 1.11.2"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
    helm = {
      source  = "hashicorp/helm"
      version = "~> 3.0"
    }
  }
}

provider "aws" {
  region = var.aws_region

  default_tags {
    tags = local.tags
  }
}

provider "helm" {
  kubernetes = {
    host                   = module.platform.cluster_endpoint
    cluster_ca_certificate = base64decode(module.platform.cluster_certificate_authority_data)
    exec = {
      api_version = "client.authentication.k8s.io/v1beta1"
      command     = "aws"
      args        = ["eks", "get-token", "--cluster-name", module.platform.cluster_name, "--region", var.aws_region]
    }
  }
}

locals {
  tags = {
    E2E      = "true"
    E2ERunId = var.name
  }

  zone_name          = coalesce(var.zone_name, "${var.name}.platform-e2e.dev")
  cert_manager_email = coalesce(var.cert_manager_email, "e2e@${local.zone_name}")
}

data "aws_availability_zones" "available" {
  state = "available"

  filter {
    name   = "opt-in-status"
    values = ["opt-in-not-required"]
  }
}

module "vpc" {
  source  = "terraform-aws-modules/vpc/aws"
  version = "~> 6.0"

  name = var.name
  cidr = "10.42.0.0/16"

  azs             = slice(data.aws_availability_zones.available.names, 0, 3)
  private_subnets = ["10.42.0.0/19", "10.42.32.0/19", "10.42.64.0/19"]
  public_subnets  = ["10.42.96.0/24", "10.42.97.0/24", "10.42.98.0/24"]

  enable_nat_gateway   = true
  single_nat_gateway   = true
  enable_dns_hostnames = true
  enable_dns_support   = true

  # Subnet roles for the AWS Load Balancer Controller. The platform module adds
  # karpenter.sh/discovery to the private subnets itself.
  public_subnet_tags = {
    "kubernetes.io/role/elb" = "1"
  }
  private_subnet_tags = {
    "kubernetes.io/role/internal-elb" = "1"
  }
}

# Undelegated public zone: enough for External DNS and cert-manager to start and
# for the ACME account to register. force_destroy removes records left behind by
# External DNS (upsert-only) during teardown.
resource "aws_route53_zone" "test" {
  name          = local.zone_name
  comment       = "tf-eks-platform e2e ${var.name}"
  force_destroy = true
}

module "platform" {
  source = "../.."

  vpc_id             = module.vpc.vpc_id
  subnet_ids         = module.vpc.private_subnets
  aws_region         = var.aws_region
  environment        = "e2e"
  cluster_name       = var.name
  project_name       = "tf-eks-platform-e2e"
  route53_zone_name  = aws_route53_zone.test.name
  cert_manager_email = local.cert_manager_email

  allowed_cidr_blocks = var.allowed_cidr_blocks

  node_group_instance_types = var.node_group_instance_types
  node_group_min_size       = var.node_group_size
  node_group_desired_size   = var.node_group_size
  node_group_max_size       = var.node_group_size

  enable_aws_load_balancer_controller = true
  enable_traefik                      = true
  enable_karpenter                    = true
  enable_monitoring                   = true

  tags = local.tags
}
