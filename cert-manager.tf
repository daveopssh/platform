module "cert_manager_pod_identity" {
  source  = "terraform-aws-modules/eks-pod-identity/aws"
  version = "2.11.0"

  name = "${var.cluster_name}-cert-manager"

  attach_cert_manager_policy    = true
  cert_manager_hosted_zone_arns = [data.aws_route53_zone.this.arn]

  associations = {
    this = {
      cluster_name    = module.eks.cluster_name
      namespace       = "cert-manager"
      service_account = "cert-manager"
    }
  }

  tags = local.tags
}
resource "helm_release" "cert_manager" {
  name             = "cert-manager"
  repository       = "https://charts.jetstack.io"
  chart            = "cert-manager"
  version          = var.cert_manager_version
  namespace        = "cert-manager"
  create_namespace = true

  values = [
    yamlencode({
      serviceAccount = {
        create = true
        name   = "cert-manager"
      }
      crds = {
        enabled = true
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
    })
  ]

  depends_on = [
    module.eks,
    module.cert_manager_pod_identity,
    helm_release.aws_load_balancer_controller,
  ]
}

resource "helm_release" "cert_manager_config" {
  name      = "cert-manager-config"
  chart     = "${path.module}/charts/cert-manager-config"
  namespace = "cert-manager"

  values = [
    yamlencode({
      acmeEmail = var.cert_manager_email
      awsRegion = var.aws_region
    })
  ]

  depends_on = [helm_release.cert_manager]
}
