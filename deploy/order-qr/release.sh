#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
# Use exact Jenkins image.txt tags or immutable digests, separately for each job.
validate_ref() {
  [[ $1 =~ ^ci-[0-9]+-[0-9a-f]{12,40}$ || $1 =~ ^sha256:[0-9a-f]{64}$ ]] || {
    echo 'Usage: bash release.sh FRONTEND_TAG_OR_DIGEST BACKEND_TAG_OR_DIGEST' >&2
    exit 1
  }
}
validate_ref "${1:-}"
validate_ref "${2:-}"
image_ref() {
  local component=$1 version=$2 separator=:
  [[ $version != sha256:* ]] || separator=@
  printf 'harbor.phanhuukhoinguyen.id.vn/order-qr-dev/%s%s%s' "$component" "$separator" "$version"
}
frontend=$(image_ref frontend "$1")
backend=$(image_ref backend "$2")
render() {
  sed -e "s|image: harbor.phanhuukhoinguyen.id.vn/order-qr-dev/frontend$|image: $frontend|" \
      -e "s|image: harbor.phanhuukhoinguyen.id.vn/order-qr-dev/backend$|image: $backend|" apps.yaml
}
kubectl -n order-qr get secret harbor-pull qr-runtime -o name
render | kubectl -n order-qr apply --dry-run=server -f -
render | kubectl -n order-qr apply -f -
kubectl -n order-qr rollout status deploy/backend --timeout=8m
kubectl -n order-qr rollout status deploy/frontend --timeout=4m
kubectl -n order-qr get pods,svc,endpointslice
