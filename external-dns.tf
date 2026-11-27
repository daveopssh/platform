data "aws_route53_zone" "this" {
  name         = var.route53_zone_name
  private_zone = false
}

module "external_dns_pod_identity" {
  source  = "terraform-aws-modules/eks-pod-identity/aws"
  version = "2.11.0"

  name = "${var.cluster_name}-external-dns"

  attach_external_dns_policy    = true
  external_dns_hosted_zone_arns = [data.aws_route53_zone.this.arn]

  associations = {
    this = {
      cluster_name    = module.eks.cluster_name
      namespace       = "external-dns"
      service_account = "external-dns"
    }
  }

  tags = local.tags
}

resource "helm_release" "external_dns" {
  name             = "external-dns"
  repository       = "https://kubernetes-sigs.github.io/external-dns/"
  chart            = "external-dns"
  version          = var.external_dns_version
  namespace        = "external-dns"
  create_namespace = true

  values = [
    yamlencode({
      serviceAccount = {
        create = true
        name   = "external-dns"
      }
      provider = {
        name = "aws"
      }
      env = [
        {
          name  = "AWS_DEFAULT_REGION"
          value = var.aws_region
        }
      ]
      # Create and update records but never delete them; required since chart 1.22.
      policy        = "upsert-only"
      txtOwnerId    = var.cluster_name
      domainFilters = [trimsuffix(data.aws_route53_zone.this.name, ".")]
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
    module.external_dns_pod_identity,
    helm_release.aws_load_balancer_controller,
  ]
}
