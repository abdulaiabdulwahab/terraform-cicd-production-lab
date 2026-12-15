# Project 3 — Secure Terraform CI/CD Pipeline on Azure

**GitHub Actions · Terraform · Microsoft Azure · Microsoft Entra ID · OIDC**

Build a standalone, production-style infrastructure deployment workflow. Every code change is validated, proposed infrastructure changes are reviewed, and updates to production require an explicit approval before Terraform can apply a saved plan.

> **🎬 YouTube video walkthrough**  
> **Video link:** `https://youtu.be/Osp0cnJ4Y2A`  
> Replace the placeholder with your published walkthrough URL.

## Architecture

```text
GitHub repository (feature branches and pull requests)
                    |
             GitHub Actions
                    |
          Terraform fmt / validate
                    |
             Terraform plan
                    |
     Protected main branch and PR checks
                    |
       Production environment approval
                    |
           Apply the saved plan
                    |
         Microsoft Azure resources

      Azure Blob Storage (remote Terraform state)
```

### What this lab deploys

- One production Azure resource group and one separate resource group for the state backend.
- An Azure Storage account and private `tfstate` container for Terraform state.
- An Azure virtual network, application subnet, network security group, inbound-deny rule, and NSG association.
- Two Microsoft Entra applications: a **planning identity** with read-only access to production resources and a separate **deployment identity** with permissions to make approved changes.
- A GitHub Actions workflow with validation, planning, a saved-plan artifact, and manual approval before production apply.

The planning identity also needs Blob data access to use Terraform's state backend and locking; its production-resource Reader role does **not** imply the backend is read-only. Protect state access carefully in real deployments.

## Repository contents

| File or folder | Purpose |
| --- | --- |
| `.github/workflows/terraform.yml` | CI/CD validation, planning, approval, and deployment jobs |
| `infra/versions.tf` | Terraform requirements and AzureRM backend/provider configuration |
| `infra/variables.tf` | Subscription, region, resource group, and change-tracking inputs |
| `infra/main.tf` | Virtual network, subnet, NSG, security rule, and association |
| `infra/outputs.tf` | IDs of provisioned infrastructure resources |
| `scripts/lock-providers.sh` | Generates official provider checksums for Windows and Linux |
| `scripts/configure-oidc.sh` | Creates/updates GitHub OIDC credentials using *current* repository IDs |
| `PROJECT_COMMANDS.md` | Complete copy-ready, ordered setup, tests, troubleshooting, and cleanup |
| `docs/TEST_EVIDENCE.md` | Checklist for capturing walkthrough and portfolio evidence |

## Prerequisites

- Azure subscription with permissions to create resource groups, storage accounts, role assignments, and Entra application/service principal registrations.
- Windows Git Bash, Azure CLI (`az`), Terraform CLI (1.10+), Git, and GitHub CLI (`gh`).
- An **empty public GitHub repository** named `terraform-cicd-production-lab` (or another name configured consistently). Public repositories make required environment-reviewer protections available on supported GitHub plans.
- A GitHub reviewer who can approve production deployments. Using a separate reviewer demonstrates real separation of duties.

**This project does not rely on resources created by other labs.** Do not commit credentials, Terraform state, or saved Terraform plans.

## Quick start

Follow **[PROJECT_COMMANDS.md](PROJECT_COMMANDS.md)** in order. The complete setup is deliberately split into independent steps, not one script, because it includes manual approvals, reviews, and checks.

1. **Create the empty GitHub repository** in your own GitHub account or organization.
2. **Authenticate** with `az login` and `gh auth login` using the accounts for this lab.
3. **Set project variables**, replacing the account placeholder with your own login:

   ```bash
   export GH_OWNER="YOUR_GITHUB_USERNAME_OR_ORG"
   export GH_REPO="terraform-cicd-production-lab"
   export REPO="$GH_OWNER/$GH_REPO"
   export LOCATION="canadacentral"
   ```

4. **Create Azure resource groups and state storage**, then assign state access permissions.
5. **Create the two Entra applications** and assign the appropriate production-resource roles.
6. **Configure OIDC** (after the GitHub repository exists):

   ```bash
   bash scripts/configure-oidc.sh
   ```

   This fetches immutable GitHub owner and repository IDs from the **current** repository; do not reuse IDs from a previously deleted repository.
7. **Set the seven GitHub Actions repository variables** and configure the `production` environment with required reviewers (see the commands guide).
8. **Create and commit cross-platform provider checksums before your first push:**

   ```bash
   bash scripts/lock-providers.sh
   git add infra/.terraform.lock.hcl
   ```

9. **Push to `main`** for the first lab deployment, inspect the plan in Actions, and **approve** the `production` deployment. Enable branch protection after checks have executed.
10. **Demonstrate a change through a pull request**, a rejected invalid change, and a rejected deployment; capture evidence and run the cleanup steps when finished.

## Expected workflow behavior

| Event | Terraform Validate | Terraform Plan | Terraform Apply |
| --- | --- | --- | --- |
| Feature branch push | Runs | Skipped | Skipped |
| Same-repository pull request to `main` | Runs | Runs | Never |
| Push to `main` | Runs | Runs | After environment approval |
| Pull request from a fork | Runs | Blocked from cloud-backed plan | Never |

**Approval is not automatic:** your GitHub repository must have an environment named `production` with **Required reviewers** configured. The workflow's `environment: production` declaration by itself does not require human approval.

## Fixes incorporated from earlier runs

- **AzureRM provider checksum mismatch:** `scripts/lock-providers.sh` creates and verifies `infra/.terraform.lock.hcl` for `windows_amd64` and `linux_amd64`; the Actions workflow installs with `-lockfile=readonly`.
- **`AADSTS700213` (OIDC subject mismatch):** `scripts/configure-oidc.sh` retrieves the *actual current* GitHub owner and repository IDs and sets matching federated credential subjects.
- **`AADSTS90002` (invalid tenant):** obtain the tenant ID from the correct Azure subscription and set the matching GitHub `AZURE_TENANT_ID` variable.
- **Missing `client-id` / `tenant-id`:** create and verify the GitHub Actions repository variables before the first push. The workflow expects `vars.*`, not only GitHub Secrets.

For runnable checks and troubleshooting commands, see **[PROJECT_COMMANDS.md](PROJECT_COMMANDS.md)**.

## Security and cost notes

Use these resources only in an Azure subscription you control or have permission to modify. Terraform plan artifacts may contain sensitive data; this public-repository exercise must use **non-secret lab resources only**. Approval, branch controls, and storage permissions should be strengthened for enterprise production environments. Even this small lab can incur Azure charges; see the cleanup instructions at the end of the commands guide.

## Documentation

- [HashiCorp — provider dependency lock](https://developer.hashicorp.com/terraform/cli/commands/providers/lock)
- [HashiCorp — AzureRM backend](https://developer.hashicorp.com/terraform/language/backend/azurerm)
- [GitHub Actions — OpenID Connect](https://docs.github.com/en/actions/concepts/security/openid-connect)
- [GitHub CLI — repository variables](https://cli.github.com/manual/gh_variable_set)
