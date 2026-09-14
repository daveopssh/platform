output "cluster_id" {
  description = "EKS cluster ID; populated only for EKS local clusters on Outposts"
  value       = module.eks.cluster_id
}

output "cluster_name" {
  description = "EKS cluster name"
  value       = module.eks.cluster_name
}

output "cluster_endpoint" {
  description = "EKS Kubernetes API endpoint"
  value       = module.eks.cluster_endpoint
}

output "cluster_security_group_id" {
  description = "Security group ID attached to the EKS cluster"
  value       = module.eks.cluster_security_group_id
}

output "cluster_certificate_authority_data" {
  description = "Base64-encoded certificate authority data required to communicate with the cluster"
  value       = module.eks.cluster_certificate_authority_data
  sensitive   = true
}

output "cluster_oidc_issuer_url" {
  description = "EKS cluster OIDC issuer URL"
  value       = module.eks.cluster_oidc_issuer_url
}

output "external_secrets_role_arn" {
  description = "IAM role ARN for External Secrets"
  value       = module.external_secrets_pod_identity.iam_role_arn
}

output "external_dns_role_arn" {
  description = "IAM role ARN for External DNS"
  value       = module.external_dns_pod_identity.iam_role_arn
}

output "cert_manager_role_arn" {
  description = "IAM role ARN for cert-manager"
  value       = module.cert_manager_pod_identity.iam_role_arn
}

output "aws_load_balancer_controller_role_arn" {
  description = "IAM role ARN for the optional AWS Load Balancer Controller"
  value       = try(module.aws_load_balancer_controller_pod_identity[0].iam_role_arn, null)
}

output "karpenter_controller_role_arn" {
  description = "IAM role ARN for the optional Karpenter controller"
  value       = try(module.karpenter[0].iam_role_arn, null)
}

output "karpenter_node_role_arn" {
  description = "IAM role ARN for nodes launched by optional Karpenter"
  value       = try(module.karpenter[0].node_iam_role_arn, null)
}

output "karpenter_interruption_queue_name" {
  description = "SQS interruption queue name for optional Karpenter"
  value       = try(module.karpenter[0].queue_name, null)
}
