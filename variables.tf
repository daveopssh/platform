variable "vpc_id" {
  description = "VPC ID where the EKS cluster will be deployed"
  type        = string
  nullable    = false

  validation {
    condition     = trimspace(var.vpc_id) != ""
    error_message = "VPC ID must not be empty."
  }
}

variable "subnet_ids" {
  description = "Subnet IDs for the EKS cluster and managed node group"
  type        = list(string)
  nullable    = false

  validation {
    condition     = length(var.subnet_ids) > 0
    error_message = "At least one subnet ID must be provided."
  }
}

variable "aws_region" {
  description = "AWS region"
  type        = string
  nullable    = false

  validation {
    condition     = trimspace(var.aws_region) != ""
    error_message = "AWS region must not be empty."
  }
}

variable "environment" {
  description = "Environment name used for tagging"
  type        = string
  nullable    = false

  validation {
    condition     = trimspace(var.environment) != ""
    error_message = "Environment must not be empty."
  }
}

variable "cluster_name" {
  description = "EKS cluster name"
  type        = string
  nullable    = false

  validation {
    condition     = trimspace(var.cluster_name) != ""
    error_message = "Cluster name must not be empty."
  }

  # Pod Identity role names are "<cluster_name>-<addon>-" prefixes, and IAM caps
  # role name prefixes at 38 characters; the longest suffix is "-cert-manager-".
  validation {
    condition     = length(var.cluster_name) <= 24
    error_message = "Cluster name must be at most 24 characters so derived IAM role name prefixes fit IAM's 38-character limit."
  }
}

variable "project_name" {
  description = "Project name used for tagging"
  type        = string
  nullable    = false

  validation {
    condition     = trimspace(var.project_name) != ""
    error_message = "Project name must not be empty."
  }
}

variable "route53_zone_name" {
  description = "Public Route53 hosted zone name"
  type        = string
  nullable    = false

  validation {
    condition     = trimspace(var.route53_zone_name) != ""
    error_message = "Route53 hosted zone name must not be empty."
  }
}

variable "cluster_version" {
  description = "Kubernetes version for the EKS cluster"
  type        = string
  default     = "1.36"
  nullable    = false
}

variable "allowed_cidr_blocks" {
  description = "CIDR blocks allowed to access the public EKS API endpoint"
  type        = list(string)
  default     = ["0.0.0.0/0"]
  nullable    = false


  validation {
    condition = (
      length(var.allowed_cidr_blocks) > 0 &&
      alltrue([for cidr in var.allowed_cidr_blocks : can(cidrhost(cidr, 0))])
    )
    error_message = "At least one valid IPv4 or IPv6 CIDR block must be provided."
  }
}

variable "node_group_instance_types" {
  description = "Instance types for the baseline EKS managed node group"
  type        = list(string)
  default     = ["t3.medium"]
  nullable    = false


  validation {
    condition     = length(var.node_group_instance_types) > 0 && alltrue([for instance_type in var.node_group_instance_types : trimspace(instance_type) != ""])
    error_message = "At least one non-empty managed node instance type must be provided."
  }
}

variable "node_group_min_size" {
  description = "Minimum number of nodes in the baseline managed node group"
  type        = number
  default     = 1
  nullable    = false


  validation {
    condition     = var.node_group_min_size >= 0 && floor(var.node_group_min_size) == var.node_group_min_size
    error_message = "Managed node group minimum size must be a non-negative integer."
  }
}

variable "node_group_max_size" {
  description = "Maximum number of nodes in the baseline managed node group"
  type        = number
  default     = 3
  nullable    = false


  validation {
    condition = (
      var.node_group_max_size > 0 &&
      floor(var.node_group_max_size) == var.node_group_max_size &&
      var.node_group_max_size >= var.node_group_min_size
    )
    error_message = "Managed node group maximum size must be a positive integer greater than or equal to the minimum size."
  }
}

variable "node_group_desired_size" {
  description = "Desired number of nodes in the baseline managed node group"
  type        = number
  default     = 2
  nullable    = false


  validation {
    condition = (
      var.node_group_desired_size >= var.node_group_min_size &&
      var.node_group_desired_size <= var.node_group_max_size &&
      floor(var.node_group_desired_size) == var.node_group_desired_size
    )
    error_message = "Managed node group desired size must be an integer between the minimum and maximum sizes."
  }
}

variable "coredns_version" {
  description = "CoreDNS EKS add-on version; null selects the EKS module default"
  type        = string
  default     = null
}

variable "external_secrets_version" {
  description = "External Secrets Helm chart version"
  type        = string
  default     = "2.10.0"
  nullable    = false
}

variable "external_secrets_manager_arns" {
  description = "Secrets Manager ARNs that External Secrets may read"
  type        = list(string)
  default     = ["arn:aws:secretsmanager:*:*:secret:*"]
  nullable    = false


  validation {
    condition     = length(var.external_secrets_manager_arns) > 0 && alltrue([for arn in var.external_secrets_manager_arns : trimspace(arn) != ""])
    error_message = "At least one non-empty Secrets Manager ARN must be provided."
  }
}

variable "external_dns_version" {
  description = "External DNS Helm chart version"
  type        = string
  default     = "1.21.1"
  nullable    = false
}

variable "cert_manager_version" {
  description = "cert-manager Helm chart version"
  type        = string
  default     = "v1.21.1"
  nullable    = false
}

variable "cert_manager_email" {
  description = "Email address used to register the Let's Encrypt ACME account"
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$", var.cert_manager_email))
    error_message = "cert-manager email must be a valid email address."
  }
}

variable "enable_aws_load_balancer_controller" {
  description = "Install the AWS Load Balancer Controller and its Pod Identity permissions"
  type        = bool
  default     = false
  nullable    = false
}

variable "aws_load_balancer_controller_version" {
  description = "AWS Load Balancer Controller Helm chart version"
  type        = string
  default     = "3.5.0"
  nullable    = false
}

variable "enable_traefik" {
  description = "Install Traefik as a lightweight ingress controller that can use cert-manager TLS Secrets"
  type        = bool
  default     = false
  nullable    = false


  validation {
    condition     = !var.enable_traefik || var.enable_aws_load_balancer_controller
    error_message = "Traefik requires enable_aws_load_balancer_controller to be true."
  }
}

variable "traefik_version" {
  description = "Traefik Helm chart version"
  type        = string
  default     = "41.4.0"
  nullable    = false
}

variable "enable_monitoring" {
  description = "Install kube-prometheus-stack (Prometheus, Alertmanager, Grafana) in the monitoring namespace"
  type        = bool
  default     = false
  nullable    = false
}

variable "kube_prometheus_stack_version" {
  description = "kube-prometheus-stack Helm chart version"
  type        = string
  default     = "88.1.5"
  nullable    = false
}

variable "enable_karpenter" {
  description = "Install Karpenter and create its IAM, Pod Identity, and interruption queue resources"
  type        = bool
  default     = false
  nullable    = false
}

variable "karpenter_manage_subnet_tags" {
  description = "Tag every subnet in subnet_ids with karpenter.sh/discovery when Karpenter is enabled; disable if the caller already manages that tag"
  type        = bool
  default     = true
  nullable    = false
}

variable "karpenter_version" {
  description = "Karpenter Helm chart version"
  type        = string
  default     = "1.14.1"
  nullable    = false
}

variable "tags" {
  description = "Additional tags to apply to AWS resources"
  type        = map(string)
  default     = {}
  nullable    = false
}
