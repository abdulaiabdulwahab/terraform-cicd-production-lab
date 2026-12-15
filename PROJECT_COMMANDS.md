# Project 3 — Commands to Run the Terraform CI/CD Pipeline

**Terminal:** Windows **Git Bash**, unless a section explicitly says **GitHub website**.  
**Audience:** Anyone recreating this lab in their own Azure subscription and GitHub repository.  
**Important:** Work through each section in order. **Do not run this entire file as a single shell script.** Approval, reviews, and cleanup are deliberate manual actions.

> **Before starting:** Create an **empty** repository in your own GitHub account or organization. For this lab, use a public repository named `terraform-cicd-production-lab` and do not initialize it with a README or `.gitignore`. You can choose a different repository name, but set the matching `GH_REPO` variable below. Never reuse immutable GitHub repository IDs from a deleted or recreated repository.

## 1. Verify the tools and sign in

```bash
# Windows Git Bash
az version
terraform version
git --version
gh --version

# Sign in to Microsoft Azure and GitHub
az login
gh auth login

# Inspect your account/subscription context
az account list --output table
az account show --query '{Subscription:name,SubscriptionID:id,TenantID:tenantId}' --output table
gh auth status
```

If necessary, select the intended subscription:

```bash
az account set --subscription "YOUR_AZURE_SUBSCRIPTION_ID"
```

Do not use a random subscription: the tenant, app registrations, resource groups, and GitHub variables must all refer to this lab's Azure tenant/subscription.

## 2. Open the project folder and define the variables

Extract the project ZIP, open **Git Bash inside the extracted project root** (the folder that contains `infra/`, `scripts/`, and `.github/`), and run:

```bash
# Remember the actual project path so later sections work from any subfolder
export PROJECT_DIR="$(pwd)"

# Avoid Git Bash converting Azure resource IDs into Windows paths
export MSYS_NO_PATHCONV=1

# REPLACE this placeholder with your own GitHub username or organization
export GH_OWNER="YOUR_GITHUB_USERNAME_OR_ORG"
export GH_REPO="terraform-cicd-production-lab"
export REPO="$GH_OWNER/$GH_REPO"

# Independent lab resource names
export LOCATION="canadacentral"
export RG_STATE="rg-tfcicd3-state"
export RG_PROD="rg-tfcicd3-prod"

# Read IDs from the ACTIVE Azure subscription (do not hard-code them)
export AZURE_SUBSCRIPTION_ID="$(az account show --query id -o tsv)"
export AZURE_TENANT_ID="$(az account show --query tenantId -o tsv)"

# Unique Azure Storage account name, 3–24 lower-case letters/digits
export STATE_SA="sttfcicd3${RANDOM}${RANDOM}"

# Confirm the repository exists and retrieve its current identifiers
# This call fails if GH_OWNER is still a placeholder or repo doesn't exist.
gh api "repos/$REPO" --jq '{owner:.owner.login,owner_id:.owner.id,repo:.name,repo_id:.id}'

# Check that the storage account name is available
az storage account check-name --name "$STATE_SA" --query nameAvailable -o tsv
```

Expected storage name availability: `true`. If it is `false`, generate a different `STATE_SA` value and check again before creating storage.

**Do not create multiple backends by rerunning this entire section with a new `STATE_SA` after resources already exist.** For a new terminal, use Section 17 to restore the existing values.

## 3. Create two Azure resource groups and register networking

```bash
az group create \
  --name "$RG_STATE" \
  --location "$LOCATION" \
  --tags Project=TerraformCICD3 Environment=state

az group create \
  --name "$RG_PROD" \
  --location "$LOCATION" \
  --tags Project=TerraformCICD3 Environment=production

# Requires suitable subscription-level permission
az provider register --namespace Microsoft.Network --wait

# Verification
az group show -n "$RG_STATE" --query '{Name:name,Location:location}' -o table
az group show -n "$RG_PROD" --query '{Name:name,Location:location}' -o table
az provider show -n Microsoft.Network --query registrationState -o tsv
```

The state backend and production workload are deliberately separate. This lab assumes both resource groups have been created specifically for Project 3.

## 4. Create the Azure Blob Storage backend

```bash
# Create secure storage for Terraform state
az storage account create \
  --name "$STATE_SA" \
  --resource-group "$RG_STATE" \
  --location "$LOCATION" \
  --sku Standard_LRS \
  --kind StorageV2 \
  --min-tls-version TLS1_2 \
  --allow-blob-public-access false \
  --allow-shared-key-access false

export STATE_SA_ID="$(az storage account show \
  --name "$STATE_SA" --resource-group "$RG_STATE" --query id -o tsv)"

# Give your current user permission to create and inspect the state container
export MY_OBJECT_ID="$(az ad signed-in-user show --query id -o tsv)"

az role assignment create \
  --assignee-object-id "$MY_OBJECT_ID" \
  --assignee-principal-type User \
  --role 'Storage Blob Data Contributor' \
  --scope "$STATE_SA_ID"

# Container will hold the production.tfstate blob
az storage container create \
  --name tfstate \
  --account-name "$STATE_SA" \
  --auth-mode login

# Optional recovery safeguard for the backend
az storage account blob-service-properties update \
  --account-name "$STATE_SA" \
  --resource-group "$RG_STATE" \
  --enable-versioning true
```

**If `az storage container create` returns HTTP 403:** confirm your `Storage Blob Data Contributor` assignment, allow for RBAC propagation, then retry the container creation command. Do not re-create the storage account.

```bash
az role assignment list --assignee "$MY_OBJECT_ID" \
  --scope "$STATE_SA_ID" --output table
```

## 5. Create the Entra applications and Azure role assignments

Run this section only once for a new project. The two applications are deliberately separate:

```bash
# Register applications
export PLAN_APP_ID="$(az ad app create \
  --display-name 'app-tfcicd3-plan' --query appId -o tsv)"

export APPLY_APP_ID="$(az ad app create \
  --display-name 'app-tfcicd3-apply' --query appId -o tsv)"

# Create service principals in the tenant
az ad sp create --id "$PLAN_APP_ID"
az ad sp create --id "$APPLY_APP_ID"

# Resolve object IDs for role assignments
export PLAN_OBJECT_ID="$(az ad sp show --id "$PLAN_APP_ID" --query id -o tsv)"
export APPLY_OBJECT_ID="$(az ad sp show --id "$APPLY_APP_ID" --query id -o tsv)"
export PROD_RG_ID="$(az group show --name "$RG_PROD" --query id -o tsv)"

# Plan identity can inspect production resources
az role assignment create \
  --assignee-object-id "$PLAN_OBJECT_ID" \
  --assignee-principal-type ServicePrincipal \
  --role Reader \
  --scope "$PROD_RG_ID"

# Apply identity can modify resources in the dedicated production RG
az role assignment create \
  --assignee-object-id "$APPLY_OBJECT_ID" \
  --assignee-principal-type ServicePrincipal \
  --role Contributor \
  --scope "$PROD_RG_ID"

# Both identities need backend data-plane access, including state locking
for OBJECT_ID in "$PLAN_OBJECT_ID" "$APPLY_OBJECT_ID"; do
  az role assignment create \
    --assignee-object-id "$OBJECT_ID" \
    --assignee-principal-type ServicePrincipal \
    --role 'Storage Blob Data Contributor' \
    --scope "$STATE_SA_ID"
done
```

**Security note:** The planning identity is only Reader on production resources, **but** its Blob role permits modifying the state backend. In a real production environment, isolate and monitor backend write access carefully.

## 6. Configure GitHub OIDC with the NEW repository's immutable IDs

The bundled script queries GitHub for the current repository's owner and repository IDs. It configures three federated credentials: `github-plan-main`, `github-plan-pr`, and `github-apply-production`.

```bash
cd "$PROJECT_DIR"

# Must show the actual repository you just created
gh api "repos/$REPO" --jq '{owner:.owner.login,owner_id:.owner.id,repo:.name,repo_id:.id}'

# Requires GH_OWNER, GH_REPO, PLAN_APP_ID, APPLY_APP_ID
bash scripts/configure-oidc.sh

# Verify credentials match the new immutable owner/repository IDs
az ad app federated-credential list --id "$PLAN_APP_ID" \
  --query '[].{Name:name,Subject:subject}' -o table

az ad app federated-credential list --id "$APPLY_APP_ID" \
  --query '[].{Name:name,Subject:subject}' -o table
```

The expected subject prefix is `repo:OWNER@OWNER_ID/REPOSITORY@REPOSITORY_ID` with the appropriate suffix for `main`, `pull_request`, or `environment:production`. The script does not require a long-lived Azure client secret.

## 7. Create all GitHub Actions repository variables

The bundled workflow uses **repository Variables** with `${{ vars.NAME }}`, not only Secrets. Setting these before your first push avoids empty-client-ID and invalid-tenant errors.

```bash
gh variable set AZURE_SUBSCRIPTION_ID --body "$AZURE_SUBSCRIPTION_ID" --repo "$REPO"
gh variable set AZURE_TENANT_ID --body "$AZURE_TENANT_ID" --repo "$REPO"
gh variable set AZURE_PLAN_CLIENT_ID --body "$PLAN_APP_ID" --repo "$REPO"
gh variable set AZURE_APPLY_CLIENT_ID --body "$APPLY_APP_ID" --repo "$REPO"
gh variable set TF_STATE_RG --body "$RG_STATE" --repo "$REPO"
gh variable set TF_STATE_SA --body "$STATE_SA" --repo "$REPO"
gh variable set TF_DEPLOY_RG --body "$RG_PROD" --repo "$REPO"

# Verify all seven variables are present and nonempty
for NAME in AZURE_SUBSCRIPTION_ID AZURE_TENANT_ID AZURE_PLAN_CLIENT_ID AZURE_APPLY_CLIENT_ID TF_STATE_RG TF_STATE_SA TF_DEPLOY_RG; do
  VALUE="$(gh variable get "$NAME" --repo "$REPO" 2>/dev/null || true)"
  if [[ -z "$VALUE" ]]; then echo "MISSING: $NAME"; else echo "OK: $NAME"; fi
done

# Additional check: repo tenant/subscription must match your intended Azure account
az account show --query '{SubscriptionID:id,TenantID:tenantId}' -o table
```

**Do not put** a literal placeholder, `***`, or a GitHub secret name into these variables. The tenant and subscription variables must contain the actual IDs for your selected Azure subscription.

## 8. Configure the production environment (GitHub website)

In your repository, open **Settings → Environments → New environment** and create an environment named exactly **`production`**.

- Enable **Required reviewers** and choose an authorized reviewer.
- For true separation of duties, use a reviewer other than the deployment author and enable self-review prevention if available.
- Set deployment branches to **selected branches → `main`**.
- Save the environment settings.

The `environment: production` YAML setting does **not** automatically enforce approval. Required reviewers must be enabled, and feature availability depends on your GitHub plan and repository visibility. For common GitHub Free/Pro/Team setups, use a public repository for this exercise.

## 9. Generate provider checksums for Windows and Linux — before first Git push

```bash
cd "$PROJECT_DIR"

# Downloads official checksum information for Windows and Ubuntu runners.
# Also checks terraform init, fmt and validate locally.
bash scripts/lock-providers.sh

# Verify lock file is present, not accidentally ignored
ls -l infra/.terraform.lock.hcl

# Optional independent checks
cd infra
terraform fmt -check -recursive
terraform init -backend=false -lockfile=readonly -input=false
terraform validate -no-color
cd "$PROJECT_DIR"
```

The workflow installs AzureRM with `-lockfile=readonly`. **Always commit `infra/.terraform.lock.hcl`**, including the official `windows_amd64` and `linux_amd64` checksums, to avoid the earlier provider-package checksum mismatch.

## 10. Initialize Git and trigger your first pipeline

**Run only for a new, empty remote repository.** If this directory is already a Git checkout, do not reinitialize or add a second `origin` remote.

```bash
cd "$PROJECT_DIR"

git init -b main
git add .
git status --short

# This must print infra/.terraform.lock.hcl
git ls-files infra/.terraform.lock.hcl

git commit -m 'Initial Terraform production CI/CD with OIDC and locked providers'
git remote add origin "https://github.com/$REPO.git"
git push -u origin main
```

Open **GitHub → Actions → Terraform Production CI-CD**. The expected stages are **Terraform Validate**, **Terraform Plan**, and **Terraform Apply Production** awaiting review.

The first plan should propose creating the VNet, subnet, NSG, NSG security rule, and NSG/subnet association. **Manually inspect the plan** before approval.

## 11. Approve production and verify the Azure deployment

**Manual GitHub website action:** In the workflow run, choose **Review deployments → production → Approve and deploy** (only if the plan targets the intended lab).

After Terraform Apply succeeds, inspect Azure from Git Bash:

```bash
az network vnet list --resource-group "$RG_PROD" --output table
az network nsg list --resource-group "$RG_PROD" --output table

az network vnet subnet list \
  --resource-group "$RG_PROD" \
  --vnet-name vnet-tfcicd3-prod --output table

az network nsg rule list \
  --resource-group "$RG_PROD" \
  --nsg-name nsg-tfcicd3-prod --output table

az storage blob list \
  --account-name "$STATE_SA" \
  --container-name tfstate \
  --auth-mode login --output table
```

The blob `production.tfstate` should be present after Terraform creates/writes its state. Record the workflow run URL and screenshot evidence in `docs/TEST_EVIDENCE.md`.

## 12. Configure protected `main` after the checks exist (GitHub website)

In **Repository → Settings → Rules → Rulesets**, add a branch ruleset:

- Ruleset name: **Production Infrastructure Protection**.
- Target branch: **`main`**.
- Enable required pull requests and reviews as supported.
- Require passing status checks named **Terraform Validate** and **Terraform Plan**.
- Block force pushes and branch deletion; avoid broad bypass permissions.

Run the workflow once before selecting these exact job names as required checks. GitHub plan and repository visibility may affect which features are available.

## 13. Demonstrate an approved infrastructure change through a PR

```bash
cd "$PROJECT_DIR"
git switch main
git pull --ff-only origin main
git switch -c feature/update-change-ticket

# Edit one tag value in the lab variables file
# Works with different whitespace around '='
sed -i 's/LAB-0001/LAB-0002/' infra/variables.tf

git diff -- infra/variables.tf
git add infra/variables.tf
git commit -m 'Update production change ticket to LAB-0002'
git push -u origin feature/update-change-ticket

# Create a pull request targeting main
gh pr create --repo "$REPO" --base main --head feature/update-change-ticket \
  --title 'Update production change ticket' \
  --body 'Review Terraform validation and plan before merging.'
```

**Manual:** Review PR checks and the proposed plan, obtain review approval, merge, inspect the fresh `main` plan, then approve the production deployment.

Verify the change was applied:

```bash
az network vnet show \
  --resource-group "$RG_PROD" \
  --name vnet-tfcicd3-prod \
  --query tags --output json
```

Look for `"ChangeTicket": "LAB-0002"`.

## 14. Demonstrate that an invalid Terraform change is blocked

```bash
cd "$PROJECT_DIR"
git switch main
git pull --ff-only origin main
git switch -c feature/invalid-terraform-test

# This intentionally breaks Terraform syntax. Do not merge it.
printf '\nthis_is_not_valid_terraform\n' >> infra/main.tf

git add infra/main.tf
git commit -m 'Test required Terraform validation check'
git push -u origin feature/invalid-terraform-test

gh pr create --repo "$REPO" --base main --head feature/invalid-terraform-test \
  --title 'Demo: block invalid Terraform' \
  --body 'Intentional failing PR for demonstration only. Do not merge.'
```

Observe the failing **Terraform Validate** check. Remove the invalid line to demonstrate recovery:

```bash
sed -i '/^this_is_not_valid_terraform$/d' infra/main.tf
git add infra/main.tf
git commit -m 'Fix invalid Terraform syntax'
git push
```

Close the demonstration PR without merging if you prefer.

## 15. Demonstrate a rejected production deployment

Create another valid change through a feature branch, open a PR, review and merge it. When the main-branch run reaches the `production` environment approval, **reject** the deployment. Confirm that the Terraform Apply job did not run and Azure resources did not receive the proposed update.

## 16. Record evidence

Document the following in `docs/TEST_EVIDENCE.md`: passing validation, saved production plan, successful OIDC login, branch protection, approval/rejection decision, successful Terraform Apply, and Azure Portal verification.

## 17. Restore environment variables in a NEW Git Bash session

**Use this section for later testing or cleanup instead of recreating Azure resources.** Open Git Bash in the project root and set your GitHub account/organization placeholder again:

```bash
export PROJECT_DIR="$(pwd)"
export MSYS_NO_PATHCONV=1

export GH_OWNER="YOUR_GITHUB_USERNAME_OR_ORG"
export GH_REPO="terraform-cicd-production-lab"
export REPO="$GH_OWNER/$GH_REPO"
export LOCATION="canadacentral"

az login
gh auth status

export AZURE_SUBSCRIPTION_ID="$(gh variable get AZURE_SUBSCRIPTION_ID --repo "$REPO")"
export AZURE_TENANT_ID="$(gh variable get AZURE_TENANT_ID --repo "$REPO")"
export PLAN_APP_ID="$(gh variable get AZURE_PLAN_CLIENT_ID --repo "$REPO")"
export APPLY_APP_ID="$(gh variable get AZURE_APPLY_CLIENT_ID --repo "$REPO")"
export RG_STATE="$(gh variable get TF_STATE_RG --repo "$REPO")"
export STATE_SA="$(gh variable get TF_STATE_SA --repo "$REPO")"
export RG_PROD="$(gh variable get TF_DEPLOY_RG --repo "$REPO")"

az account set --subscription "$AZURE_SUBSCRIPTION_ID"
az account show --query '{SubscriptionID:id,TenantID:tenantId}' --output table
```

Confirm that the selected subscription's actual tenant ID matches `AZURE_TENANT_ID` before continuing.

## 18. Troubleshooting

### Missing `client-id` or `tenant-id` in `azure/login@v2`

```bash
gh variable list --repo "$REPO"
gh variable get AZURE_TENANT_ID --repo "$REPO"
gh variable get AZURE_PLAN_CLIENT_ID --repo "$REPO"
gh variable get AZURE_APPLY_CLIENT_ID --repo "$REPO"
```

If any is empty or missing, rerun the variable commands from Section 7. The workflow expects GitHub repository **Variables**, not merely Secrets.

### `AADSTS90002` — wrong or unrecognized tenant

```bash
az account show --query '{SubscriptionID:id,TenantID:tenantId}' -o table
gh variable get AZURE_TENANT_ID --repo "$REPO"
gh variable get AZURE_SUBSCRIPTION_ID --repo "$REPO"
```

Ensure the correct Azure subscription is selected and the planning/deployment applications exist in that Entra tenant.

### `AADSTS700213` — federated subject mismatch

```bash
gh api "repos/$REPO" --jq '{owner_id:.owner.id,repo_id:.id}'

az ad app federated-credential list --id "$PLAN_APP_ID" \
  --query '[].{Name:name,Subject:subject}' -o table

az ad app federated-credential list --id "$APPLY_APP_ID" \
  --query '[].{Name:name,Subject:subject}' -o table

# The script refreshes the subjects using the current repository IDs
cd "$PROJECT_DIR"
bash scripts/configure-oidc.sh
```

Compare the actual subject in the failed Actions log with the configured Entra subject character-for-character.

### Provider checksum mismatch

```bash
cd "$PROJECT_DIR"
bash scripts/lock-providers.sh

git add infra/.terraform.lock.hcl
git commit -m 'Refresh Windows and Linux provider checksums'
# Push your current branch, and merge via PR if main is protected.
```

### Terraform state access returns HTTP 403

```bash
az storage blob list --account-name "$STATE_SA" \
  --container-name tfstate --auth-mode login --output table

az role assignment list --assignee "$PLAN_APP_ID" --all --output table
az role assignment list --assignee "$APPLY_APP_ID" --all --output table
```

Check backend permissions, app identity, and role assignment propagation. Don't grant subscription-wide Owner permissions just to bypass this error.

## 19. Clean up the project (DESTRUCTIVE)

**First disable the GitHub Actions deployment workflow.** Restore variables using Section 17, then verify subscription, region, and resource group names. Delete the state backend **only after** Terraform destroys the managed resources successfully.

```bash
cd "$PROJECT_DIR/infra"

export TF_VAR_subscription_id="$AZURE_SUBSCRIPTION_ID"
export TF_VAR_resource_group_name="$RG_PROD"
export TF_VAR_location="$LOCATION"

# For this local cleanup, use your interactive az login, not GitHub OIDC
unset ARM_CLIENT_ID ARM_USE_OIDC ARM_CLIENT_SECRET
export ARM_USE_CLI=true
export ARM_USE_AZUREAD=true

terraform init -reconfigure -lockfile=readonly \
  -backend-config="resource_group_name=$RG_STATE" \
  -backend-config="storage_account_name=$STATE_SA" \
  -backend-config="container_name=tfstate" \
  -backend-config="key=production.tfstate"

# Review destruction before confirming it
terraform plan -destroy -lock-timeout=5m
terraform destroy -lock-timeout=5m
```

**After** Terraform reports successful destruction:

```bash
az group delete --name "$RG_PROD" --yes
az group delete --name "$RG_STATE" --yes

az ad app delete --id "$PLAN_APP_ID"
az ad app delete --id "$APPLY_APP_ID"

# Resource-group deletion may be asynchronous; confirm it completed
az group exists --name "$RG_PROD"
az group exists --name "$RG_STATE"
```

Keep the GitHub repository as a portfolio artifact, with the deployment workflow disabled, or delete it separately if you no longer need it.

## References

- [Terraform provider lock](https://developer.hashicorp.com/terraform/cli/commands/providers/lock)
- [Terraform AzureRM backend](https://developer.hashicorp.com/terraform/language/backend/azurerm)
- [GitHub OIDC documentation](https://docs.github.com/en/actions/concepts/security/openid-connect)
- [Microsoft Entra workload identity federation](https://learn.microsoft.com/en-us/entra/workload-id/workload-identity-federation)
- [GitHub CLI variables](https://cli.github.com/manual/gh_variable_set)
