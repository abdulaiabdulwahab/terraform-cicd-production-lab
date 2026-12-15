#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT/infra"

# Remove only the downloaded local provider cache; never remove your backend state.
rm -rf .terraform

# Create/refresh official checksums BEFORE init, even if an older lock file is wrong.
terraform providers lock -platform=windows_amd64 -platform=linux_amd64

# Test the exact policy that the GitHub Actions job enforces.
rm -rf .terraform
terraform init -backend=false -lockfile=readonly -input=false
terraform fmt -check -recursive
terraform validate -no-color

test -s .terraform.lock.hcl
printf '
LOCK FILE READY: %s
' "$ROOT/infra/.terraform.lock.hcl"
printf 'Next: git add infra/.terraform.lock.hcl && git commit -m "Lock AzureRM provider for Linux and Windows"
'
