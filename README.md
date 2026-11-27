# Terraform EKS Platform Baseline

Reusable OpenTofu module for an Amazon EKS platform cluster with managed nodes, core platform add-ons, and opt-in ingress and Karpenter capacity.

## What it creates

Always enabled:

- EKS `1.36` with CoreDNS, VPC CNI, kube-proxy, and EKS Pod Identity Agent
- One EKS managed node group, configurable by instance types and min/desired/max size
- EKS Pod Identity for External Secrets, External DNS, and cert-manager
- External Secrets Operator and an AWS Secrets Manager `ClusterSecretStore`
- External DNS restricted to the supplied public Route53 hosted zone, in `upsert-only` mode so it never deletes records
- cert-manager and Let's Encrypt Route53 DNS-01 `ClusterIssuer`s: `letsencrypt-prod` and `letsencrypt-staging`
- Node-to-node security-group traffic required for Kubernetes pod networking

Optional:

- AWS Load Balancer Controller
- Traefik behind an internet-facing NLB; Traefik terminates cert-manager TLS Secrets
- Karpenter, including its IAM roles, interruption queue, subnet discovery tags, Spot `NodePool`, and `EC2NodeClass`
- kube-prometheus-stack (Prometheus, Alertmanager, Grafana) with ClusterIP Grafana and no persistent storage

The module does not install ingress-nginx.

## Layout

```text
main.tf                  # EKS module and shared tags
providers.tf             # Provider requirements (configurations come from the caller)
variables.tf             # Module inputs
outputs.tf               # Module outputs
external-secrets.tf      # External Secrets and ClusterSecretStore chart
external-dns.tf          # External DNS and Route53 lookup
cert-manager.tf          # cert-manager and ClusterIssuer chart
aws-lb-controller.tf     # Optional AWS Load Balancer Controller
traefik.tf               # Optional Traefik ingress controller
prometheus.tf            # Optional kube-prometheus-stack
karpenter.tf             # Optional Karpenter and Spot NodePool
charts/                  # Local Helm charts for custom resources
tests/                   # Offline OpenTofu module tests
scripts/                 # Local validation commands
```

The charts under `charts/` are private implementation assets of this module. They are installed through `helm_release` resources using `${path.module}`, so callers do not deploy or manage them separately.

## Requirements

| Component | Constraint |
|---|---|
| OpenTofu | `>= 1.11.2` (`1.13.x` recommended) |
| AWS provider | `~> 6.0` |
| Helm provider | `~> 3.0` |
| Helm CLI | Required for local chart validation |
| kubeconform | Required for local manifest validation |

The caller supplies AWS provider credentials, a Helm provider configuration (see Usage), an existing VPC, subnets, and a public Route53 hosted zone. The Helm example authenticates through `aws eks get-token`, so the AWS CLI must be on the `PATH`; unlike a static `aws_eks_cluster_auth` token, it does not expire during long applies.

## Usage

The module does not configure providers, so it can be used with `count`, `for_each`, and `depends_on`. The caller configures the AWS provider and a Helm provider pointed at the cluster through the module outputs:

```hcl
provider "aws" {
  region = "eu-west-1"
}

provider "helm" {
  kubernetes = {
    host                   = module.platform.cluster_endpoint
    cluster_ca_certificate = base64decode(module.platform.cluster_certificate_authority_data)
    exec = {
      api_version = "client.authentication.k8s.io/v1beta1"
      command     = "aws"
      args        = ["eks", "get-token", "--cluster-name", module.platform.cluster_name, "--region", "eu-west-1"]
    }
  }
}

module "platform" {
  source = "./"

  vpc_id             = "vpc-xxxxx"
  subnet_ids         = ["subnet-xxxxx", "subnet-yyyyy"]
  aws_region         = "eu-west-1"
  environment        = "demo"
  cluster_name       = "demo-eks"
  project_name       = "demo"
  route53_zone_name  = "demo.example.com"
  cert_manager_email = "admin@example.com"

  node_group_instance_types = ["t3.medium"]
  node_group_min_size       = 2
  node_group_desired_size   = 2
  node_group_max_size       = 2

  enable_aws_load_balancer_controller = true
  enable_traefik                      = true
  enable_karpenter                    = true
  enable_monitoring                   = true
}
```

On the first apply the cluster does not exist yet, so the Helm provider's connection is unknown at plan time. Helm provider 3.x then fails with `Provider produced inconsistent final plan` on the `helm_release` resources. Create the cluster first, then apply everything:

```bash
tofu init
tofu apply -target=module.platform.module.eks
tofu plan -out=tfplan
tofu apply tfplan
```

Later applies, once the cluster exists, need only the plan and apply steps.

## Key inputs

| Input | Default | Purpose |
|---|---|---|
| `cluster_name` | required | EKS cluster name, at most 24 characters; also prefixes add-on IAM role names |
| `cluster_version` | `"1.36"` | EKS Kubernetes version |
| `allowed_cidr_blocks` | `["0.0.0.0/0"]` | Public EKS API access CIDRs |
| `node_group_instance_types` | `["t3.medium"]` | Managed node instance types |
| `node_group_min_size` | `1` | Minimum managed nodes |
| `node_group_desired_size` | `2` | Desired managed nodes |
| `node_group_max_size` | `3` | Maximum managed nodes |
| `cert_manager_email` | required | Let's Encrypt ACME account email |
| `external_secrets_manager_arns` | All account Secrets Manager secrets | Secrets readable by External Secrets |
| `enable_aws_load_balancer_controller` | `false` | Install AWS Load Balancer Controller |
| `enable_traefik` | `false` | Install Traefik ingress controller |
| `enable_karpenter` | `false` | Install Karpenter and Spot capacity configuration |
| `enable_monitoring` | `false` | Install kube-prometheus-stack (Prometheus, Alertmanager, Grafana) |
| `karpenter_manage_subnet_tags` | `true` | Tag `subnet_ids` with `karpenter.sh/discovery` when Karpenter is enabled |

Traefik requires the AWS Load Balancer Controller for its NLB, so enable both options together.

Use the `letsencrypt-staging` issuer while iterating on a demo to stay clear of Let's Encrypt production rate limits, then switch the `cert-manager.io/cluster-issuer` annotation to `letsencrypt-prod`.

The defaults favour quick demos: the EKS API is reachable from `0.0.0.0/0` and External Secrets may read every Secrets Manager secret in the account. Narrow `allowed_cidr_blocks` and `external_secrets_manager_arns` for anything longer-lived.

Monitoring is ephemeral: Grafana is ClusterIP-only (`kubectl -n monitoring port-forward svc/kube-prometheus-stack-grafana 3000:80`) and Prometheus has no PVC.

The built-in Karpenter `spot` NodePool permits Linux/amd64 Spot instances from C, M, and R families, generation greater than 3, up to 20 vCPUs. Schedule workloads onto it with:

```yaml
spec:
  nodeSelector:
    karpenter.sh/nodepool: spot
```

Karpenter discovers subnets and security groups carrying the tag `karpenter.sh/discovery = <cluster_name>`. When Karpenter is enabled the module tags the node security group and every subnet in `subnet_ids`. If the caller already manages that tag on the subnets (for example in its VPC module), set `karpenter_manage_subnet_tags = false` so the two configurations do not fight over it.

## Outputs

- Cluster name, endpoint, security group, certificate authority data, and OIDC issuer URL
- Pod Identity role ARNs for External Secrets, External DNS, and cert-manager
- Nullable AWS Load Balancer Controller and Karpenter IAM role outputs
- Karpenter interruption queue name

## Testing

Initialize providers and modules, validate the OpenTofu configuration, run the offline plan tests, and validate the module-owned Helm charts:

```bash
tofu init -backend=false
tofu fmt -check -recursive
tofu validate
tofu test -no-color
./scripts/validate-charts.sh
```

The OpenTofu tests use fake AWS credentials, override AWS data-source reads, and mock Helm operations. They do not create infrastructure or require an AWS account. The tests cover the complete EKS and Pod Identity module plan graphs, default and optional add-on behavior, Helm value wiring, local chart paths, output nullability, tags, and invalid input combinations.

These tests do not prove live IAM authorization, Kubernetes controller reconciliation, DNS propagation, ACME certificate issuance, load-balancer creation, or Karpenter Spot provisioning. Those behaviors require a separately controlled integration environment.

### End-to-end test

`tests/e2e/` holds a root module that creates a VPC (`terraform-aws-modules/vpc`), a throwaway public Route53 zone, and the platform with every add-on enabled. `run.sh` drives it against a real AWS account:

```bash
tests/e2e/run.sh my-aws-profile                # or AWS_PROFILE=... tests/e2e/run.sh
tests/e2e/run.sh my-aws-profile --region eu-central-1 --keep
tests/e2e/run.sh my-aws-profile --teardown-only
```

The script applies the zone and VPC first (the platform reads the zone at plan time), then the EKS cluster (see the Helm provider note under Usage), then the add-ons, and checks that each component is installed and healthy: EKS cluster and add-ons, managed nodes, Pod Identity associations, every Helm release, workload rollouts, the Traefik NLB, `ClusterIssuer`s, the `ClusterSecretStore`, Karpenter's `EC2NodeClass` and `NodePool`, Prometheus and Alertmanager, and controller logs free of AWS authorization errors. It prints a report and writes it, with logs, to `tests/e2e/logs/`.

Teardown always runs, unless `--keep` is passed, including after a failure or Ctrl-C. It first deletes Karpenter NodeClaims and EC2NodeClasses and LoadBalancer Services while the controllers still run, so instances, instance profiles, NLBs, and security groups do not block the VPC or IAM role deletion. It then removes Helm resources from state and runs `tofu destroy`. If the destroy fails, the script sweeps the remaining controller-created resources and retries the destroy once.

A run takes roughly 35–45 minutes and needs `tofu`, `aws`, `kubectl`, `helm`, `jq`, and `curl`. The EKS API is restricted to the caller's public IP unless `--open-api` is passed. The zone is not delegated, so the run checks that the add-ons install, but not that DNS resolves or certificates are issued.

## License

MIT
