#!/usr/bin/env bash
# Run from Git Bash AFTER setting PLAN_APP_ID, APPLY_APP_ID.
# Re-run safely to create or update the three credentials.
set -euo pipefail
: "${PLAN_APP_ID:?Set PLAN_APP_ID to the planning application/client ID}"
: "${APPLY_APP_ID:?Set APPLY_APP_ID to the deployment application/client ID}"
# Fetch fresh immutable IDs from the actual NEW repository. Never reuse an old
# numeric repository ID: deleting/recreating a repo allocates a new ID.
: "${GH_OWNER:?Set GH_OWNER (GitHub account/org name)}"
: "${GH_REPO:?Set GH_REPO (new GitHub repository name)}"
if ! command -v gh >/dev/null 2>&1; then
  echo 'GitHub CLI (gh) is required; install it and run gh auth login.' >&2
  exit 1
fi
GH_OWNER_CANONICAL="$(gh api "repos/$GH_OWNER/$GH_REPO" --jq '.owner.login')"
GH_REPO_CANONICAL="$(gh api "repos/$GH_OWNER/$GH_REPO" --jq '.name')"
GH_OWNER_ID="$(gh api "repos/$GH_OWNER/$GH_REPO" --jq '.owner.id')"
GH_REPO_ID="$(gh api "repos/$GH_OWNER/$GH_REPO" --jq '.id')"
[[ "$GH_OWNER_ID" =~ ^[0-9]+$ && "$GH_REPO_ID" =~ ^[0-9]+$ ]] || {
  echo 'Cannot determine immutable GitHub owner/repo IDs.' >&2; exit 1;
}
REPO_SUB="repo:${GH_OWNER_CANONICAL}@${GH_OWNER_ID}/${GH_REPO_CANONICAL}@${GH_REPO_ID}"
echo "Using new repository: ${GH_OWNER_CANONICAL}/${GH_REPO_CANONICAL}"
echo "Using immutable OIDC prefix: $REPO_SUB"

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

ensure_credential() {
  local appid="$1" name="$2" subject="$3" file="$TMP_DIR/$2.json"
  cat > "$file" <<EOF
{
  "name": "$name",
  "issuer": "https://token.actions.githubusercontent.com",
  "subject": "$subject",
  "audiences": ["api://AzureADTokenExchange"]
}
EOF
  if az ad app federated-credential show --id "$appid" --federated-credential-id "$name" --output none 2>/dev/null; then
    az ad app federated-credential update --id "$appid" --federated-credential-id "$name" --parameters "$(cat "$file")" --output none
    echo "Updated $name"
  else
    az ad app federated-credential create --id "$appid" --parameters "$(cat "$file")" --output none
    echo "Created $name"
  fi
}

ensure_credential "$PLAN_APP_ID"  github-plan-main        "$REPO_SUB:ref:refs/heads/main"
ensure_credential "$PLAN_APP_ID"  github-plan-pr          "$REPO_SUB:pull_request"
ensure_credential "$APPLY_APP_ID" github-apply-production "$REPO_SUB:environment:production"

printf '
Planning subjects:
'
az ad app federated-credential list --id "$PLAN_APP_ID" --query '[].{Name:name,Subject:subject}' -o table
printf '
Deployment subjects:
'
az ad app federated-credential list --id "$APPLY_APP_ID" --query '[].{Name:name,Subject:subject}' -o table
