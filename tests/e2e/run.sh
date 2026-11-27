#!/usr/bin/env bash
# End-to-end test for the tf-eks-platform module.
#
# Creates a VPC, a throwaway public Route53 zone and the platform with every
# add-on enabled, waits for and verifies each component, prints a report, and
# always tears everything down (unless --keep).
set -Eeuo pipefail

usage() {
  cat <<'EOF'
Usage: tests/e2e/run.sh [AWS_PROFILE] [options]

Options:
  -p, --profile NAME     AWS profile (default: $AWS_PROFILE)
  -r, --region REGION    AWS region (default: eu-west-1)
  -n, --name NAME        Run and cluster name, max 24 chars (default: e2e-<random>)
      --zone-name ZONE   Route53 zone to create (default: <name>.platform-e2e.dev)
      --email EMAIL      Let's Encrypt account email (default: e2e@<zone>)
      --open-api         Allow 0.0.0.0/0 to the EKS API instead of this host's IP
  -k, --keep             Skip teardown and print the command to run it later
      --teardown-only    Tear down the run recorded in e2e.auto.tfvars.json
  -h, --help             Show this help
EOF
}

E2E_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TFVARS="${E2E_DIR}/e2e.auto.tfvars.json"
export KUBECONFIG="${E2E_DIR}/.kubeconfig"
export TF_IN_AUTOMATION=1 TF_INPUT=0

PROFILE="${AWS_PROFILE:-}"
REGION="eu-west-1"
NAME=""
ZONE_NAME=""
EMAIL=""
OPEN_API=false
KEEP=false
TEARDOWN_ONLY=false
NODE_COUNT=3

POLL_INTERVAL=10
CHECK_TIMEOUT=300

# ---------------------------------------------------------------- arguments --

while (($#)); do
  case "$1" in
    -p | --profile) PROFILE="$2"; shift 2 ;;
    -r | --region) REGION="$2"; shift 2 ;;
    -n | --name) NAME="$2"; shift 2 ;;
    --zone-name) ZONE_NAME="$2"; shift 2 ;;
    --email) EMAIL="$2"; shift 2 ;;
    --open-api) OPEN_API=true; shift ;;
    -k | --keep) KEEP=true; shift ;;
    --teardown-only) TEARDOWN_ONLY=true; shift ;;
    -h | --help) usage; exit 0 ;;
    -*) echo "Unknown option: $1" >&2; usage >&2; exit 2 ;;
    *) PROFILE="$1"; shift ;;
  esac
done

if [[ -z "${PROFILE}" ]]; then
  echo "An AWS profile is required: pass it as the first argument, --profile, or AWS_PROFILE." >&2
  exit 2
fi

# The profile must win over any static credentials in the environment.
unset AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN
export AWS_PROFILE="${PROFILE}"

if ${TEARDOWN_ONLY}; then
  [[ -f "${TFVARS}" ]] || { echo "No recorded run in ${TFVARS}." >&2; exit 2; }
  NAME="$(jq -r .name "${TFVARS}")"
  REGION="$(jq -r .aws_region "${TFVARS}")"
elif [[ -f "${TFVARS}" ]]; then
  echo "A previous run is recorded in ${TFVARS} ($(jq -r .name "${TFVARS}"))." >&2
  echo "Tear it down first: $0 --profile ${PROFILE} --teardown-only" >&2
  exit 2
fi

NAME="${NAME:-e2e-$(head -c3 /dev/urandom | od -An -tx1 | tr -d ' \n')}"
export AWS_REGION="${REGION}" AWS_DEFAULT_REGION="${REGION}"

LOG_DIR="${E2E_DIR}/logs/${NAME}-$(date +%Y%m%d-%H%M%S)"
mkdir -p "${LOG_DIR}"

# ------------------------------------------------------------------ logging --

if [[ -t 1 ]]; then
  C_RED=$'\e[31m' C_GREEN=$'\e[32m' C_YELLOW=$'\e[33m' C_BOLD=$'\e[1m' C_RESET=$'\e[0m'
else
  C_RED="" C_GREEN="" C_YELLOW="" C_BOLD="" C_RESET=""
fi

log() { printf '%s[%s]%s %s\n' "${C_BOLD}" "$(date +%H:%M:%S)" "${C_RESET}" "$*" | tee -a "${LOG_DIR}/run.log" >&2; }
warn() { log "${C_YELLOW}WARN${C_RESET} $*"; }

fmt_secs() { printf '%dm%02ds' $(($1 / 60)) $(($1 % 60)); }

R_NAME=() R_STATUS=() R_SECS=() R_DETAIL=()
FAILS=0

record() { # record <name> <PASS|FAIL|WARN> <seconds> [detail]
  R_NAME+=("$1") R_STATUS+=("$2") R_SECS+=("$3") R_DETAIL+=("${4:-}")
  [[ "$2" == FAIL ]] && FAILS=$((FAILS + 1))
  local colour="${C_GREEN}"
  [[ "$2" == FAIL ]] && colour="${C_RED}"
  [[ "$2" == WARN ]] && colour="${C_YELLOW}"
  log "${colour}$2${C_RESET} $1 ($(fmt_secs "$3"))${4:+ - $4}"
}

# phase <name> <command...>: run once, stream output to the terminal and log.
phase() {
  local name="$1" start=${SECONDS} rc=0
  shift
  log "${C_BOLD}==> ${name}${C_RESET}"
  "$@" 2>&1 | tee -a "${LOG_DIR}/phases.log" || rc=$?
  if ((rc == 0)); then
    record "${name}" PASS $((SECONDS - start))
  else
    record "${name}" FAIL $((SECONDS - start)) "exit ${rc}, see ${LOG_DIR}/phases.log"
  fi
  return "${rc}"
}

# check <name> <timeout> <command...>: retry until the command succeeds or the
# timeout expires. The last line of output becomes the detail on failure.
check() {
  local name="$1" timeout="$2" start=${SECONDS} out=""
  shift 2
  while true; do
    if out="$("$@" 2>&1)"; then
      record "${name}" PASS $((SECONDS - start))
      return 0
    fi
    if ((SECONDS - start >= timeout)); then
      printf '### %s\n%s\n' "${name}" "${out}" >>"${LOG_DIR}/failures.log"
      record "${name}" FAIL $((SECONDS - start)) "$(tail -n1 <<<"${out}" | cut -c1-160)"
      return 1
    fi
    sleep "${POLL_INTERVAL}"
  done
}

tf() { tofu -chdir="${E2E_DIR}" "$@"; }

# ----------------------------------------------------------- check helpers --

eks_cluster_active() {
  local s
  s="$(aws eks describe-cluster --name "${NAME}" --query cluster.status --output text)" || return 1
  echo "status ${s}"
  [[ "${s}" == ACTIVE ]]
}

eks_addon_active() {
  local s
  s="$(aws eks describe-addon --cluster-name "${NAME}" --addon-name "$1" --query addon.status --output text)" || return 1
  echo "status ${s}"
  [[ "${s}" == ACTIVE ]]
}

managed_nodes_ready() {
  local n
  n="$(kubectl get nodes -l eks.amazonaws.com/nodegroup -o json |
    jq '[.items[] | select(any(.status.conditions[]; .type == "Ready" and .status == "True"))] | length')" || return 1
  echo "${n}/${NODE_COUNT} nodes Ready"
  ((n >= NODE_COUNT))
}

pod_identity_associations() {
  local got want
  got="$(aws eks list-pod-identity-associations --cluster-name "${NAME}" \
    --query 'associations[].[namespace,serviceAccount]' --output text | awk '{print $1 "/" $2}')" || return 1
  for want in external-secrets/external-secrets external-dns/external-dns cert-manager/cert-manager \
    kube-system/aws-load-balancer-controller kube-system/karpenter; do
    grep -qx "${want}" <<<"${got}" || { echo "missing association ${want}"; return 1; }
  done
}

helm_deployed() { # helm_deployed <namespace> <release>
  local out
  out="$(helm list -n "$1" --deployed -q -f "^$2\$")" || return 1
  grep -qx "$2" <<<"${out}" || { echo "release $1/$2 not in deployed state"; return 1; }
}

workloads_ready() { # workloads_ready <namespace> [kind/name...]; all workloads when none given
  local ns="$1" res
  shift
  if (($#)); then
    res="$*"
  else
    res="$(kubectl -n "${ns}" get deploy,sts,ds -o name)" || return 1
    [[ -n "${res}" ]] || { echo "no workloads in ${ns}"; return 1; }
  fi
  for r in ${res}; do
    kubectl -n "${ns}" rollout status "${r}" --timeout=5s || return 1
  done
}

condition_true() { # condition_true <condition> <resource> [kubectl args...]
  local cond="$1"
  shift
  kubectl wait --for=condition="${cond}" --timeout=5s "$@"
}

no_aws_auth_errors() { # no_aws_auth_errors <namespace> <label selector>
  local logs hit
  logs="$(kubectl -n "$1" logs -l "$2" --all-containers --tail=500 --prefix)" || return 1
  [[ -n "${logs}" ]] || { echo "no logs yet"; return 1; }
  hit="$(grep -iE 'AccessDenied|UnauthorizedOperation|not authorized|InvalidClientTokenId|NoCredentialProviders|failed to refresh cached credentials' <<<"${logs}" | tail -n1)"
  [[ -z "${hit}" ]] || { echo "${hit}"; return 1; }
}

traefik_nlb_active() {
  local host state
  host="$(kubectl -n traefik get svc traefik -o jsonpath='{.status.loadBalancer.ingress[0].hostname}')" || return 1
  [[ -n "${host}" ]] || { echo "no load balancer hostname yet"; return 1; }
  state="$(aws elbv2 describe-load-balancers \
    --query "LoadBalancers[?DNSName=='${host}'].State.Code | [0]" --output text)" || return 1
  echo "${host} ${state}"
  [[ "${state}" == active ]]
}

# ------------------------------------------------------------------- verify --

verify() {
  set +e
  log "${C_BOLD}==> verify${C_RESET}"

  check "EKS cluster ACTIVE" "${CHECK_TIMEOUT}" eks_cluster_active
  for addon in coredns kube-proxy vpc-cni eks-pod-identity-agent; do
    check "EKS add-on ${addon} ACTIVE" "${CHECK_TIMEOUT}" eks_addon_active "${addon}"
  done
  check "Managed node group: ${NODE_COUNT} nodes Ready" "${CHECK_TIMEOUT}" managed_nodes_ready
  check "Pod Identity associations (5)" "${CHECK_TIMEOUT}" pod_identity_associations

  local rel
  for rel in kube-system/aws-load-balancer-controller external-secrets/external-secrets \
    external-secrets/external-secrets-config external-dns/external-dns cert-manager/cert-manager \
    cert-manager/cert-manager-config traefik/traefik monitoring/kube-prometheus-stack \
    kube-system/karpenter kube-system/karpenter-spot-nodepool; do
    check "Helm release ${rel} deployed" 60 helm_deployed "${rel%%/*}" "${rel#*/}"
  done

  check "kube-system workloads ready" "${CHECK_TIMEOUT}" workloads_ready kube-system \
    deploy/coredns deploy/aws-load-balancer-controller deploy/karpenter \
    ds/aws-node ds/kube-proxy ds/eks-pod-identity-agent
  local ns
  for ns in external-secrets external-dns cert-manager traefik monitoring; do
    check "${ns} workloads ready" "${CHECK_TIMEOUT}" workloads_ready "${ns}"
  done

  # AWS Load Balancer Controller + Traefik
  check "Traefik NLB provisioned and active" 600 traefik_nlb_active
  check "AWS Load Balancer Controller: no AWS auth errors" 60 \
    no_aws_auth_errors kube-system app.kubernetes.io/name=aws-load-balancer-controller

  # cert-manager
  check "ClusterIssuer letsencrypt-staging Ready" "${CHECK_TIMEOUT}" condition_true Ready clusterissuer/letsencrypt-staging
  check "ClusterIssuer letsencrypt-prod Ready" "${CHECK_TIMEOUT}" condition_true Ready clusterissuer/letsencrypt-prod

  # External Secrets
  check "ClusterSecretStore aws-secrets-manager Ready" "${CHECK_TIMEOUT}" \
    condition_true Ready clustersecretstore/aws-secrets-manager

  # External DNS
  check "External DNS: no AWS auth errors" 60 no_aws_auth_errors external-dns app.kubernetes.io/name=external-dns

  # Karpenter
  check "Karpenter EC2NodeClass spot Ready" "${CHECK_TIMEOUT}" condition_true Ready ec2nodeclass/spot
  check "Karpenter NodePool spot Ready" "${CHECK_TIMEOUT}" condition_true Ready nodepool/spot
  check "Karpenter: no AWS auth errors" 60 no_aws_auth_errors kube-system app.kubernetes.io/name=karpenter

  # Monitoring
  check "Prometheus Available" "${CHECK_TIMEOUT}" condition_true Available prometheus --all -n monitoring
  check "Alertmanager Available" "${CHECK_TIMEOUT}" condition_true Available alertmanager --all -n monitoring
  check "Karpenter ServiceMonitor present" 60 kubectl -n kube-system get servicemonitor karpenter

  set -e
}

# ----------------------------------------------------------------- teardown --

vpc_id() {
  aws ec2 describe-vpcs --filters "Name=tag:E2ERunId,Values=${NAME}" \
    --query 'Vpcs[0].VpcId' --output text 2>/dev/null | grep '^vpc-' || true
}

cluster_exists() { aws eks describe-cluster --name "${NAME}" >/dev/null 2>&1; }

no_nodeclaims() {
  local n
  n="$(kubectl get nodeclaims.karpenter.sh -o name 2>/dev/null)" || return 0 # CRD gone
  [[ -z "${n}" ]] || { echo "${n}"; return 1; }
}

vpc_load_balancers() {
  aws elbv2 describe-load-balancers --query "LoadBalancers[?VpcId=='$1'].LoadBalancerArn" --output text
}

no_vpc_load_balancers() {
  local lbs
  lbs="$(vpc_load_balancers "$1")" || return 1
  [[ -z "${lbs}" ]] || { echo "${lbs}"; return 1; }
}

karpenter_instances() {
  aws ec2 describe-instances --filters "Name=vpc-id,Values=$1" Name=tag-key,Values=karpenter.sh/nodepool \
    Name=instance-state-name,Values=pending,running,stopping,stopped \
    --query 'Reservations[].Instances[].InstanceId' --output text
}

no_karpenter_instances() {
  local ids
  ids="$(karpenter_instances "$1")" || return 1
  [[ -z "${ids}" ]] || { echo "${ids}"; return 1; }
}

# Delete what in-cluster controllers created in AWS while they are still
# running, because their Helm releases are dropped from state, not uninstalled.
k8s_pre_destroy() {
  log "Deleting Karpenter NodePools, NodeClaims and EC2NodeClasses"
  kubectl delete nodepools.karpenter.sh --all --wait=false --request-timeout=30s
  check "teardown: Karpenter NodeClaims removed" 600 no_nodeclaims
  # The EC2NodeClass finalizer removes Karpenter's instance profile and launch templates.
  kubectl delete ec2nodeclasses.karpenter.k8s.aws --all --timeout=300s

  log "Deleting LoadBalancer Services and Ingresses"
  kubectl get svc -A -o json |
    jq -r '.items[] | select(.spec.type == "LoadBalancer") | "\(.metadata.namespace) \(.metadata.name)"' |
    while read -r ns svc; do
      kubectl -n "${ns}" delete svc "${svc}" --timeout=300s
    done
  kubectl delete ingress --all-namespaces --all --timeout=300s
}

delete_karpenter_instance_profiles() {
  local role="${NAME}-karpenter" profile
  for profile in $(aws iam list-instance-profiles-for-role --role-name "${role}" \
    --query 'InstanceProfiles[].InstanceProfileName' --output text 2>/dev/null); do
    warn "Removing leftover instance profile ${profile}"
    aws iam remove-role-from-instance-profile --instance-profile-name "${profile}" --role-name "${role}"
    aws iam delete-instance-profile --instance-profile-name "${profile}"
  done
}

# Last resort after a failed destroy: remove controller-created resources that
# block VPC, subnet, security group or IAM role deletion.
sweep_orphans() {
  local vpc="$1" ids arn sg eni
  log "Sweeping orphaned resources in ${vpc:-<no vpc>}"
  delete_karpenter_instance_profiles
  [[ -n "${vpc}" ]] || return 0

  ids="$(karpenter_instances "${vpc}")"
  if [[ -n "${ids}" ]]; then
    warn "Terminating Karpenter instances: ${ids}"
    # shellcheck disable=SC2086
    aws ec2 terminate-instances --instance-ids ${ids} >/dev/null &&
      aws ec2 wait instance-terminated --instance-ids ${ids}
  fi

  for arn in $(vpc_load_balancers "${vpc}"); do
    warn "Deleting load balancer ${arn}"
    aws elbv2 delete-load-balancer --load-balancer-arn "${arn}"
  done
  check "teardown: sweep load balancers deleted" 300 no_vpc_load_balancers "${vpc}"
  for arn in $(aws elbv2 describe-target-groups --query "TargetGroups[?VpcId=='${vpc}'].TargetGroupArn" --output text); do
    warn "Deleting target group ${arn}"
    aws elbv2 delete-target-group --target-group-arn "${arn}"
  done

  for eni in $(aws ec2 describe-network-interfaces --filters "Name=vpc-id,Values=${vpc}" Name=status,Values=available \
    --query 'NetworkInterfaces[].NetworkInterfaceId' --output text); do
    warn "Deleting detached ENI ${eni}"
    aws ec2 delete-network-interface --network-interface-id "${eni}"
  done

  for sg in $(aws ec2 describe-security-groups --filters "Name=vpc-id,Values=${vpc}" \
    --query "SecurityGroups[?GroupName!='default' && (starts_with(GroupName, 'k8s-') || Tags[?Key=='elbv2.k8s.aws/cluster'])].GroupId" \
    --output text); do
    warn "Deleting controller security group ${sg}"
    aws ec2 delete-security-group --group-id "${sg}"
  done
}

teardown() {
  set +e
  log "${C_BOLD}==> teardown ${NAME}${C_RESET}"
  local start=${SECONDS} vpc
  vpc="$(vpc_id)"

  if cluster_exists; then
    aws eks update-kubeconfig --name "${NAME}" --kubeconfig "${KUBECONFIG}" >/dev/null
    if kubectl version --request-timeout=15s >/dev/null 2>&1; then
      k8s_pre_destroy
    else
      warn "Cluster API unreachable; skipping in-cluster cleanup"
    fi
  fi

  if [[ -n "${vpc}" ]]; then
    check "teardown: controller load balancers removed" 600 no_vpc_load_balancers "${vpc}"
    check "teardown: Karpenter instances terminated" 600 no_karpenter_instances "${vpc}"
  fi
  delete_karpenter_instance_profiles

  if [[ -d "${E2E_DIR}/.terraform" ]]; then
    local addrs=()
    mapfile -t addrs < <(tf state list 2>/dev/null | grep -E '(^|\.)(helm_release|kubernetes_[a-z_]+|kubectl_[a-z_]+)\.')
    if ((${#addrs[@]})); then
      phase "teardown: remove Helm/Kubernetes resources from state (${#addrs[@]})" tf state rm "${addrs[@]}"
    fi

    if ! phase "teardown: tofu destroy" tf destroy -auto-approve -no-color; then
      sweep_orphans "$(vpc_id)"
      phase "teardown: tofu destroy (retry after sweep)" tf destroy -auto-approve -no-color
    fi
  else
    warn "OpenTofu not initialised in ${E2E_DIR}; nothing to destroy"
  fi

  # Confirm nothing is left behind.
  local left=()
  cluster_exists && left+=("EKS cluster ${NAME}")
  [[ -n "$(vpc_id)" ]] && left+=("VPC $(vpc_id)")
  [[ -n "$(aws route53 list-hosted-zones --query "HostedZones[?Comment=='tf-eks-platform e2e ${NAME}'].Id" --output text)" ]] &&
    left+=("Route53 zone")
  if ((${#left[@]})); then
    record "teardown: all resources removed" FAIL $((SECONDS - start)) "left behind: ${left[*]}"
  else
    record "teardown: all resources removed" PASS $((SECONDS - start))
    rm -f "${TFVARS}" "${KUBECONFIG}"
  fi
}

# ------------------------------------------------------------------- report --

report() {
  local i total=${#R_NAME[@]} passed=0 failed=0 warned=0 colour
  {
    printf '\n%sE2E report: %s (%s, profile %s)%s\n' "${C_BOLD}" "${NAME}" "${REGION}" "${PROFILE}" "${C_RESET}"
    printf '%-62s %-6s %8s  %s\n' CHECK RESULT TIME DETAIL
    for ((i = 0; i < total; i++)); do
      case "${R_STATUS[i]}" in
        PASS) colour="${C_GREEN}"; passed=$((passed + 1)) ;;
        FAIL) colour="${C_RED}"; failed=$((failed + 1)) ;;
        *) colour="${C_YELLOW}"; warned=$((warned + 1)) ;;
      esac
      printf '%-62s %s%-6s%s %8s  %s\n' "${R_NAME[i]:0:62}" "${colour}" "${R_STATUS[i]}" "${C_RESET}" \
        "$(fmt_secs "${R_SECS[i]}")" "${R_DETAIL[i]}"
    done
    printf '\n%d passed, %d failed, %d warnings, total %s\nLogs: %s\n' \
      "${passed}" "${failed}" "${warned}" "$(fmt_secs ${SECONDS})" "${LOG_DIR}"
  } | tee >(sed 's/\x1b\[[0-9;]*m//g' >"${LOG_DIR}/report.txt")
}

on_exit() {
  local rc=$?
  trap - EXIT INT TERM
  set +e
  if ${KEEP}; then
    warn "--keep set; infrastructure left running. Tear down with:"
    warn "  $0 --profile ${PROFILE} --teardown-only"
  else
    teardown
  fi
  report
  ((rc == 0 && FAILS > 0)) && rc=1
  exit "${rc}"
}

# --------------------------------------------------------------------- main --

preflight() {
  local tool
  for tool in tofu aws kubectl helm jq curl; do
    command -v "${tool}" >/dev/null || { echo "Missing required tool: ${tool}" >&2; exit 2; }
  done
  local identity
  identity="$(aws sts get-caller-identity --query Arn --output text)" ||
    { echo "AWS profile ${PROFILE} has no valid credentials (try: aws sso login --profile ${PROFILE})" >&2; exit 2; }
  log "Run ${NAME} in ${REGION} as ${identity}"
}

write_tfvars() {
  local cidr="0.0.0.0/0" ip
  if ! ${OPEN_API}; then
    if ip="$(curl -fsS --max-time 10 https://checkip.amazonaws.com | tr -d '[:space:]')" && [[ "${ip}" =~ ^[0-9.]+$ ]]; then
      cidr="${ip}/32"
    else
      warn "Could not detect public IP; EKS API will allow 0.0.0.0/0"
    fi
  fi
  log "EKS API allowed from ${cidr}"

  jq -n --arg name "${NAME}" --arg region "${REGION}" --arg cidr "${cidr}" \
    --arg zone "${ZONE_NAME}" --arg email "${EMAIL}" --argjson nodes "${NODE_COUNT}" '
    {name: $name, aws_region: $region, allowed_cidr_blocks: [$cidr], node_group_size: $nodes}
    + (if $zone == "" then {} else {zone_name: $zone} end)
    + (if $email == "" then {} else {cert_manager_email: $email} end)' >"${TFVARS}"
}

main() {
  preflight
  trap on_exit EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM

  ${TEARDOWN_ONLY} && exit 0

  write_tfvars
  phase "tofu init" tf init -input=false -no-color
  # The platform module reads the zone with a data source at plan time, so the
  # zone (and the VPC it is wired to) must exist before the full plan.
  phase "apply: VPC and Route53 zone" tf apply -auto-approve -no-color -target=module.vpc -target=aws_route53_zone.test
  # Helm provider 3.x fails with "Provider produced inconsistent final plan"
  # when its Kubernetes connection is unknown at plan time, so the cluster must
  # exist before any helm_release is planned.
  phase "apply: EKS cluster" tf apply -auto-approve -no-color -target=module.platform.module.eks
  phase "apply: platform add-ons" tf apply -auto-approve -no-color
  phase "kubeconfig" aws eks update-kubeconfig --name "${NAME}" --kubeconfig "${KUBECONFIG}"
  verify
}

main
