#!/usr/bin/env bash
set -euo pipefail

root_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
kubernetes_version="1.36.0"
schema_commit="ad3b08c5045129d7bb1eeffd8e61719b2c8dd1e2"
schema_location="https://raw.githubusercontent.com/datreeio/CRDs-catalog/${schema_commit}/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json"

validate_render() {
  helm template "$@" --kube-version "${kubernetes_version}" |
    kubeconform \
      -strict \
      -summary \
      -kubernetes-version "${kubernetes_version}" \
      -schema-location default \
      -schema-location "${schema_location}"
}

helm lint --strict "${root_dir}/charts/cert-manager-config" \
  --kube-version "${kubernetes_version}" \
  --set-string acmeEmail=platform@example.com \
  --set-string awsRegion=eu-west-1
validate_render cert-manager-config "${root_dir}/charts/cert-manager-config" \
  --namespace cert-manager \
  --set-string acmeEmail=platform@example.com \
  --set-string awsRegion=eu-west-1

helm lint --strict "${root_dir}/charts/external-secrets-config" \
  --kube-version "${kubernetes_version}" \
  --set-string awsRegion=eu-west-1
validate_render external-secrets-config "${root_dir}/charts/external-secrets-config" \
  --namespace external-secrets \
  --set-string awsRegion=eu-west-1

helm lint --strict "${root_dir}/charts/karpenter-spot-nodepool" \
  --kube-version "${kubernetes_version}" \
  --set-string clusterName=test-eks \
  --set-string nodeRole=test-eks-karpenter
validate_render karpenter-spot-nodepool "${root_dir}/charts/karpenter-spot-nodepool" \
  --namespace kube-system \
  --set-string clusterName=test-eks \
  --set-string nodeRole=test-eks-karpenter
