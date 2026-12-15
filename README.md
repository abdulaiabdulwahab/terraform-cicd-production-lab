# Project 3 — Corrected Production Terraform CI/CD on Azure

A fully isolated learning lab: GitHub Actions + Terraform + Azure remote state + workload identity federation (OIDC), with protected production manual approval. **This is the corrected December 2026 revision.**

## Corrections (do these before the first push)

1. **Cross-platform provider lock:** in **Windows Git Bash**, run `bash scripts/lock-providers.sh`, which generates `infra/.terraform.lock.hcl` with official hashes for `windows_amd64` and `linux_amd64`. **Commit that lock file.** Never delete or ignore it.
2. **Immutable OIDC subjects:** use `bash scripts/configure-oidc.sh` after setting `PLAN_APP_ID` and `APPLY_APP_ID`. It retrieves the immutable owner and repository IDs **from the newly created repository** using `gh api`. It does **not** reuse values from an old deleted repository.

## Repository layout

```text
.github/workflows/terraform.yml   CI + plan + approved production apply
infra/versions.tf                  Terraform and AzureRM versions, remote backend
infra/variables.tf                 Independent environment inputs
infra/main.tf                      VNet, subnet, NSG, deny rule, association
infra/outputs.tf                   Azure resource IDs
scripts/lock-providers.sh          Generate cross-platform checksums
scripts/configure-oidc.sh          Idempotent Entra OIDC credentials configuration
docs/TEST_EVIDENCE.md               Portfolio evidence checklist
```

## Azure prerequisites

Azure CLI with `az login`, GitHub CLI with `gh auth login`; permission for `Microsoft.Network` provider registration, two RGs, one storage account, app registrations, and Azure RBAC role assignments. No previous lab resources are required.

First create a NEW public GitHub repository at https://github.com/new named `terraform-cicd-production-lab` **without initial files**, then run `gh auth login` and sign into Azure. The new repository must exist before any OIDC credentials are created.

Run in Git Bash:

```bash
export MSYS_NO_PATHCONV=1
export GH_OWNER=abdulaiabdulwahab GH_REPO=terraform-cicd-production-lab
export LOCATION=canadacentral
export RG_STATE=rg-tfcicd3-state RG_PROD=rg-tfcicd3-prod
export AZURE_SUBSCRIPTION_ID=$(az account show --query id -o tsv)
export AZURE_TENANT_ID=$(az account show --query tenantId -o tsv)
export STATE_SA="sttfcicd3${RANDOM}${RANDOM}"
```

Create backend and destination RGs:

```bash
az group create -n "$RG_STATE" -l "$LOCATION" --output none
az group create -n "$RG_PROD" -l "$LOCATION" --output none
az provider register -n Microsoft.Network --wait
az storage account create -n "$STATE_SA" -g "$RG_STATE" -l "$LOCATION" --sku Standard_LRS --kind StorageV2 --min-tls-version TLS1_2 --allow-blob-public-access false --allow-shared-key-access false --output none
export STATE_SA_ID=$(az storage account show -g "$RG_STATE" -n "$STATE_SA" --query id -o tsv)
export MY_OBJECT_ID=$(az ad signed-in-user show --query id -o tsv)
az role assignment create --assignee-object-id "$MY_OBJECT_ID" --assignee-principal-type User --role 'Storage Blob Data Contributor' --scope "$STATE_SA_ID" --output none
az storage container create -n tfstate --account-name "$STATE_SA" --auth-mode login
az storage account blob-service-properties update --account-name "$STATE_SA" --resource-group "$RG_STATE" --enable-versioning true --output none
```

Create identities and assign roles. **If they already exist, retrieve their application IDs instead of creating duplicates.**

```bash
export PLAN_APP_ID=$(az ad app create --display-name app-tfcicd3-plan --query appId -o tsv)
export APPLY_APP_ID=$(az ad app create --display-name app-tfcicd3-apply --query appId -o tsv)
az ad sp create --id "$PLAN_APP_ID" --output none
az ad sp create --id "$APPLY_APP_ID" --output none
export PLAN_OBJECT_ID=$(az ad sp show --id "$PLAN_APP_ID" --query id -o tsv)
export APPLY_OBJECT_ID=$(az ad sp show --id "$APPLY_APP_ID" --query id -o tsv)
export PROD_RG_ID=$(az group show -n "$RG_PROD" --query id -o tsv)
az role assignment create --assignee-object-id "$PLAN_OBJECT_ID" --assignee-principal-type ServicePrincipal --role Reader --scope "$PROD_RG_ID" --output none
az role assignment create --assignee-object-id "$APPLY_OBJECT_ID" --assignee-principal-type ServicePrincipal --role Contributor --scope "$PROD_RG_ID" --output none
for oid in "$PLAN_OBJECT_ID" "$APPLY_OBJECT_ID"; do
  az role assignment create --assignee-object-id "$oid" --assignee-principal-type ServicePrincipal --role 'Storage Blob Data Contributor' --scope "$STATE_SA_ID" --output none
done
bash scripts/configure-oidc.sh  # queries freshly created repo owner and repo IDs
```

The OIDC script automatically queries `gh api repos/$GH_OWNER/$GH_REPO` for the *new* immutable IDs; do not paste the numeric IDs from a deleted repository.

In GitHub repository Settings > Secrets and variables > Actions > **Variables**, create:

| Variable | Value |
| --- | --- |
| AZURE_SUBSCRIPTION_ID | `$AZURE_SUBSCRIPTION_ID` |
| AZURE_TENANT_ID | `$AZURE_TENANT_ID` |
| AZURE_PLAN_CLIENT_ID | `$PLAN_APP_ID` |
| AZURE_APPLY_CLIENT_ID | `$APPLY_APP_ID` |
| TF_STATE_RG | `rg-tfcicd3-state` |
| TF_STATE_SA | `$STATE_SA` |
| TF_DEPLOY_RG | `rg-tfcicd3-prod` |

In Settings > Environments, create **production** with required reviewers and deployment branches limited to main. For a GitHub Free/Pro/Team plan, use a **public** repository to access required reviewers. The setup will not enforce a gate unless required reviewers are configured! Use selected deployment branch `main` before enabling branch protection.

## Lock file step: mandatory before first push

```bash
bash scripts/lock-providers.sh
git add infra/.terraform.lock.hcl
git status
```

## Push and test

```bash
git init -b main
git add .
git commit -m 'Initial production Terraform CI/CD, immutable OIDC, cross-platform lock'
git remote add origin https://github.com/abdulaiabdulwahab/terraform-cicd-production-lab.git
git push -u origin main
```

**Existing repo?** Do not `git init` or add the remote again. Instead create a branch, commit changes, push it, and open a PR to main. Confirm the workflow checks pass before merging.

1. Actions → Terraform Production CI-CD → observe `Terraform Validate`, `Terraform Plan`, then `Terraform Apply Production` awaiting required reviewer.
2. Approve and deploy; verify Azure VNet/NSG and the state blob.
3. PR test: edit `infra/variables.tf` change_ticket default from LAB-0001 to LAB-0002; create a PR, review plan, merge, approve main deployment.
4. Negative test: put invalid Terraform in a feature branch; PR checks must fail and prevent merge.
5. Reject a main deployment to prove approval gates stop apply.

## Local-only cleanup

Disable the GitHub workflow first. From a Git Bash session with an appropriate Azure admin identity:

```bash
cd infra
export TF_VAR_subscription_id="$AZURE_SUBSCRIPTION_ID"
export TF_VAR_resource_group_name="$RG_PROD"
export TF_VAR_location="$LOCATION"
export ARM_USE_CLI=true
terraform init -reconfigure \
  -backend-config="resource_group_name=$RG_STATE" \
  -backend-config="storage_account_name=$STATE_SA" \
  -backend-config="container_name=tfstate" \
  -backend-config="key=production.tfstate"
terraform destroy
az group delete -n "$RG_PROD" --yes
az group delete -n "$RG_STATE" --yes
az ad app delete --id "$PLAN_APP_ID"
az ad app delete --id "$APPLY_APP_ID"
```

## Security caveats

- Planning is read-only on production resources, but the plan identity still needs data-plane write permission on the Terraform state for locks. The state backend must be trusted and independently protected.
- A public repository must not contain credentials or secret-bearing Terraform state or plans. Plan artifacts have short retention but are still sensitive in real projects.
- Only same-repository PRs can run cloud-backed plans in this lab; forks fail the plan job.
- Environment gating is enforced by GitHub settings, not only by `environment: production` in YAML.
- For production systems, consider stronger separation of duties, secured runners, audit-log export, artifact signing, policy-as-code, and protected environments.

## References

- HashiCorp dependency lock: https://developer.hashicorp.com/terraform/cli/commands/providers/lock
- GitHub immutable claims: https://docs.github.com/en/actions/reference/security/oidc
- Microsoft immutable credential migration: https://learn.microsoft.com/en-us/entra/workload-id/workload-identities-github-immutable-subjects
- Terraform AzureRM backend: https://developer.hashicorp.com/terraform/language/backend/azurerm
