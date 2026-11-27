locals {
  tags = merge(var.tags, {
    Environment = var.environment
    Project     = var.project_name
    Terraform   = "true"
  })
}
module "eks" {
  source  = "terraform-aws-modules/eks/aws"
  version = "21.30.2"

  name               = var.cluster_name
  kubernetes_version = var.cluster_version

  addons = {
    coredns = {
      addon_version = var.coredns_version
    }
    eks-pod-identity-agent = {
      before_compute = true
    }
    kube-proxy = {
      before_compute = true
    }
    vpc-cni = {
      before_compute = true
    }
  }

  vpc_id     = var.vpc_id
  subnet_ids = var.subnet_ids

  authentication_mode                      = "API"
  endpoint_public_access                   = true
  enable_cluster_creator_admin_permissions = true
  endpoint_public_access_cidrs             = var.allowed_cidr_blocks

  eks_managed_node_groups = {
    default = {
      instance_types = var.node_group_instance_types

      min_size     = var.node_group_min_size
      max_size     = var.node_group_max_size
      desired_size = var.node_group_desired_size
    }
  }

  node_security_group_additional_rules = {
    ingress_nodes_all = {
      description = "Allow all node-to-node traffic for Kubernetes pod networking"
      protocol    = "-1"
      from_port   = 0
      to_port     = 0
      self        = true
    }
  }

  node_security_group_tags = var.enable_karpenter ? {
    "karpenter.sh/discovery" = var.cluster_name
  } : {}

  tags = local.tags
}
