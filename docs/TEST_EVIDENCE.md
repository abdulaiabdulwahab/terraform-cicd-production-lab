# Test evidence checklist

Capture screenshots and timestamps for:

- [ ] `terraform providers lock -platform=windows_amd64 -platform=linux_amd64` succeeded locally
- [ ] Lock file tracked in Git (`git ls-files infra/.terraform.lock.hcl`)
- [ ] Three immutable subject federated credentials present in Entra ID
- [ ] Terraform Validate passed in GitHub Actions
- [ ] Terraform Plan passed with Azure OIDC login
- [ ] Pull request with syntax error blocked by required checks
- [ ] GitHub environment required review pending
- [ ] Approved production deployment with exact saved plan
- [ ] Azure resource group contains new VNet and NSG
- [ ] Change ticket LAB-0001 updated to LAB-0002 in a PR
- [ ] Deliberately rejected production deployment did not apply
- [ ] Azure activity logs and GitHub run evidence saved
- [ ] Terraform-managed resources destroyed and independent state resource group removed

Do not commit saved `tfplan` or any local state files.
