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

# Provider configurations belong to the caller. Configuring the Helm provider here
# would make this a legacy module that cannot be used with count, for_each, or
# depends_on. See the README for a Helm provider wired to this module's outputs.
