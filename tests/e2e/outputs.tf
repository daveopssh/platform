output "cluster_name" {
  value = module.platform.cluster_name
}

output "vpc_id" {
  value = module.vpc.vpc_id
}

output "zone_id" {
  value = aws_route53_zone.test.zone_id
}

output "zone_name" {
  value = aws_route53_zone.test.name
}

output "karpenter_node_role_arn" {
  value = module.platform.karpenter_node_role_arn
}
