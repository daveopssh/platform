module "external_secrets_pod_identity" {
  source  = "terraform-aws-modules/eks-pod-identity/aws"
  version = "2.11.0"

  name = "${var.cluster_name}-ext-secrets"

  attach_external_secrets_policy        = true
  external_secrets_secrets_manager_arns = var.external_secrets_manager_arns

  associations = {
    this = {
      cluster_name    = module.eks.cluster_name
      namespace       = "external-secrets"
      service_account = "external-secrets"
    }
  }

  tags = local.tags
}

resource "helm_release" "external_secrets" {
  name             = "external-secrets"
  repository       = "https://charts.external-secrets.io"
  chart            = "external-secrets"
  version          = var.external_secrets_version
  namespace        = "external-secrets"
  create_namespace = true

  values = [
    yamlencode({
      serviceAccount = {
        create = true
        name   = "external-secrets"
      }
      resources = {
        limits = {
          memory = "128Mi"
        }
        requests = {
          cpu    = "10m"
          memory = "32Mi"
        }
      }
      webhook = {
        create = true
      }
      certController = {
        create = true
      }
    })
  ]

  depends_on = [
    module.eks,
    module.external_secrets_pod_identity,
    helm_release.aws_load_balancer_controller,
  ]
}

resource "helm_release" "external_secrets_config" {
  name      = "external-secrets-config"
  chart     = "${path.module}/charts/external-secrets-config"
  namespace = "external-secrets"

  values = [
    yamlencode({
      awsRegion = var.aws_region
    })
  ]

  depends_on = [helm_release.external_secrets]
}
