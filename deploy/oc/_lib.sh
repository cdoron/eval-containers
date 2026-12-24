# shellcheck shell=bash
# shellcheck disable=SC2034  # NS_DEFAULT/REPO_DIR are read by the scripts that source this
# deploy/oc/_lib.sh — shared defaults + the name-flatten helper, sourced by the scripts.

NS_DEFAULT="exgentic-ns"
# This lib lives at deploy/oc/, so the repo root is two levels up.
REPO_DIR="${REPO_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"

# OpenShift internal registry for a namespace.
oc_registry() { echo "image-registry.openshift-image-registry.svc:5000/$1"; }

# Artifact name → flat ImageStream name (lowercase, dots→dash, `--`→`-`). Used
# for the build skip-check; the chart owns image-ref composition (flatImages).
flat() { echo "$1" | tr '[:upper:]' '[:lower:]' | tr '.' '-' | sed 's/--/-/g'; }

# Helm release name == Kubernetes Job name. Helm itself enforces the 53-character
# release-name limit, so this is also the one place that has to truncate long
# per-task names. run.sh passes the result as the positional release name, and
# the chart renders metadata.name from .Release.Name; test.sh uses the same
# function for its output path.
eval_job_name() {
  local benchmark="$1" agent="$2" task="${3:-}" dataset="${4:-false}" suffix="${5:-}"
  local name org_part rest_part safe_task hash prefix_len

  if [[ "$dataset" == true ]]; then
    name="${benchmark}-${agent}${suffix}"
  else
    # SWE-bench ids are "<org>__<repo>-<n>"; when org==repo a plain '_'→'-'
    # doubles the name. Collapse only that exact redundancy. The real task id
    # remains in labels and the output path.
    org_part="${task%%__*}"
    rest_part="${task#*__}"
    if [[ "$rest_part" == "$org_part"-* ]]; then
      safe_task="${org_part}-${rest_part#"$org_part"-}"
    else
      safe_task="${task//_/-}"
    fi
    name="${benchmark}-${agent}-task-${safe_task}${suffix}"
  fi

  if (( ${#name} > 53 )); then
    hash="$(printf '%s' "$name" | cksum | awk '{printf "%08x", $1}')"
    prefix_len=$((53 - 1 - ${#hash}))
    name="${name:0:$prefix_len}-${hash}"
  fi
  printf '%s\n' "$name"
}
