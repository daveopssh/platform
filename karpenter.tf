module "karpenter" {
  count = var.enable_karpenter ? 1 : 0

  source  = "terraform-aws-modules/eks/aws//modules/karpenter"
  version = "21.25.0"

  cluster_name = module.eks.cluster_name

  create_pod_identity_association = true
  node_iam_role_use_name_prefix   = false
  node_iam_role_name              = "${var.cluster_name}-karpenter"

  tags = local.tags
}

# count rather than for_each so the plan works when subnet IDs are not yet known.
resource "aws_ec2_tag" "karpenter_subnet_discovery" {
  count = var.enable_karpenter && var.karpenter_manage_subnet_tags ? length(var.subnet_ids) : 0

  resource_id = var.subnet_ids[count.index]
  key         = "karpenter.sh/discovery"
  value       = var.cluster_name
}

resource "helm_release" "karpenter" {
  count = var.enable_karpenter ? 1 : 0

  name       = "karpenter"
  repository = "oci://public.ecr.aws/karpenter"
  chart      = "karpenter"
  version    = var.karpenter_version
  namespace  = "kube-system"

  values = [
    yamlencode({
      settings = {
        clusterName       = module.eks.cluster_name
        interruptionQueue = module.karpenter[0].queue_name
      }
      serviceAccount = {
        create = true
        name   = "karpenter"
      }
      serviceMonitor = {
        enabled = var.enable_monitoring
        additionalLabels = {
          release = "kube-prometheus-stack"
        }
      }
    })
  ]

  depends_on = [
    module.eks,
    module.karpenter,
    helm_release.kube_prometheus_stack,
  ]
}

resource "helm_release" "karpenter_spot_nodepool" {
  count = var.enable_karpenter ? 1 : 0

  name      = "karpenter-spot-nodepool"
  chart     = "${path.module}/charts/karpenter-spot-nodepool"
  namespace = "kube-system"

  values = [
    yamlencode({
      clusterName = module.eks.cluster_name
      nodeRole    = module.karpenter[0].node_iam_role_name
    })
  ]

  depends_on = [helm_release.karpenter]
}
