variable "name" {
  description = "Run name; used as the cluster name, VPC name, and zone label"
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{0,23}$", var.name))
    error_message = "Name must be lowercase alphanumeric/hyphens, start with a letter, and be at most 24 characters."
  }
}

variable "aws_region" {
  description = "AWS region for the test"
  type        = string
  default     = "eu-west-1"
}

variable "zone_name" {
  description = "Public Route53 zone to create; defaults to <name>.platform-e2e.dev"
  type        = string
  default     = null
}

variable "cert_manager_email" {
  description = "Let's Encrypt ACME account email; defaults to e2e@<zone_name>"
  type        = string
  default     = null
}

variable "allowed_cidr_blocks" {
  description = "CIDR blocks allowed to reach the EKS API"
  type        = list(string)
  default     = ["0.0.0.0/0"]
}

# Every add-on is enabled, and Karpenter alone requests 1 vCPU per replica, so
# the default is three 2-vCPU/8GiB nodes.
variable "node_group_instance_types" {
  description = "Managed node group instance types"
  type        = list(string)
  default     = ["t3.large"]
}

variable "node_group_size" {
  description = "Fixed managed node group size (min = desired = max)"
  type        = number
  default     = 3
}
