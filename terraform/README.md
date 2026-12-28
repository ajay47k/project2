# Chapter 6 - Step 2: Terraform for staging

Two independent Terraform root modules are provided. **Choose one, not both.**

| Directory | Purpose |
| --- | --- |
| `terraform/` | Book's App Runner approach, corrected for private ECR and port 8080. Requires an AWS account already eligible for App Runner. |
| `terraform/ecs-express/` | AWS's recommended replacement for new App Runner customers. Use this for the CD pipeline if App Runner is unavailable. |

Both modules use Ohio (`us-east-2`), the existing private `simple-flask-app` ECR repository, and an image URI supplied through `ecr_image_identifier`. The AWS provider checks that its account matches the image registry account. Use a unique tag or digest for each release. No permanent access keys are required or stored here.

The App Runner access role and ECS execution/infrastructure roles are separate from the existing GitHub Actions OIDC role. That role only pushes images to ECR. The deployment role and dedicated IaC role are separate OIDC roles. ECS service roles are pre-created and read as Terraform data sources; the GitHub deploy role cannot create IAM roles.

## Validate from the Project 2 directory

Terraform CLI 1.14.8 and AWS provider 6.43.0 were installed locally and their downloaded ZIP packages were checked against HashiCorp's published SHA-256 checksums. Both modules passed `terraform init -backend=false`, `terraform validate`, and the recursive formatting check on Windows. Both provider lock files include hashes generated for `windows_amd64` and `linux_amd64`, ready for local Windows and GitHub's Linux runners. No deployment resources were created by local validation.

From the DevOps workspace root, activate the local CLI and offline AWS provider mirror in the current PowerShell session (useful when direct downloads from the terminal are unavailable):

```powershell
./Enable-Terraform.ps1 -Offline
Set-Location -LiteralPath 'projects/project 2'
```

The workspace-local activation script avoids requiring administrator permissions or modifying the permanent Windows PATH.

For the book module:

```powershell
terraform -chdir=terraform init -backend=false
terraform -chdir=terraform fmt -check
terraform -chdir=terraform validate
```

For the ECS Express module:

```powershell
terraform -chdir=terraform/ecs-express init -backend=false
terraform -chdir=terraform/ecs-express fmt -check
terraform -chdir=terraform/ecs-express validate
```

## Before deploying

- Confirm AWS account and region, and push the Docker image to ECR first.
- Configure the necessary deployment permissions and persistent remote Terraform state before running CD from an ephemeral GitHub runner.
- ECS Express uses default VPC networking in this example; verify the default VPC and suitable subnets exist before planning.
- Deployment provisions billable AWS resources and a service endpoint. Do not run `terraform apply` until the deployment setup is complete and the cost has been reviewed.

## Chapter 6 - Step 3: Continuous Delivery workflow

The workflow is in `.github/workflows/cd.yml`. A push to `main` runs the reusable CI workflow, builds and pushes a commit-tagged Docker image to private ECR, and passes its exact digest to the ECS Express staging deployment job. The staging job initializes the S3 backend, validates and plans the infrastructure, applies the saved plan and smoke-tests the application endpoint when `ENABLE_STAGING_DEPLOYMENT=true` or in the explicitly selected temporary deployment mode. By default, CD performs a live plan without starting billable ECS resources. App and deployment changes trigger CD; infrastructure-only changes trigger the independent IaC workflow.

Repository variables required by the workflow:

| Variable | Status / purpose |
| --- | --- |
| `AWS_ROLE_ARN` | Existing OIDC role scoped to ECR push. |
| `AWS_DEPLOY_ROLE_ARN` | Configured and verified: separate main-branch OIDC deployment role, scoped IAM pass-role and state access. |
| `TF_STATE_BUCKET` | Configured and verified: private, versioned, encrypted S3 backend in `us-east-2`. |

The backend state key is `project2/staging/terraform.tfstate`. Enable S3 versioning, encryption and public-access blocking, and grant the deployment role `s3:ListBucket`, `s3:GetObject` and `s3:PutObject` for the relevant state path, plus `s3:GetObject`, `s3:PutObject`, and `s3:DeleteObject` for the `.tflock` object. The deployment role also needs scoped ECS task-definition registration/tagging for the generated staging family and service-deployment/revision read access for the steady-state waiter. The ECR role remains separate and is not granted deployment privileges. The backend bucket, deployment role, IaC role, and GitHub variables were bootstrapped and verified separately.

References: [AWS App Runner availability change](https://docs.aws.amazon.com/apprunner/latest/dg/apprunner-availability-change.html), [App Runner IAM roles](https://docs.aws.amazon.com/apprunner/latest/dg/security_iam_service-with-iam.html), [ECS Express Terraform resource](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/ecs_express_gateway_service).

## Chapter 7 - Independent staging infrastructure

`terraform/infrastructure/` manages a private staging S3 bucket independently of the application deployment. The `terraform-staging.yml` workflow runs on changes to that module or its workflow, and authenticates with `AWS_IAC_ROLE_ARN`. It uses the shared backend bucket, a distinct state key (`project2/infra/staging.tfstate`), native S3 lockfile, and a dedicated concurrency group. It runs init, format/validate, plan and apply. The Terraform backend bucket itself is never managed by either application or infrastructure module.

## Chapter 7 - Protected production infrastructure

`terraform/production/` is a separate root module with `production.tfvars`. It manages a private production application-infrastructure S3 bucket (not the running Flask service). The production state key is `project2/infra/production.tfstate`; the staging state keys remain unchanged. The production bucket has public access blocked and Terraform destroy prevention.

Run **Deploy Production Infrastructure** manually on `main` from GitHub Actions. The plan job assumes the read-only `project2-production-plan` OIDC role, reads production state, validates the module, and creates an exact saved plan. Review the plan in the job summary. The dependent apply job targets the protected `production` environment and waits for approval by `ajay47k` before obtaining the `project2-production-apply` OIDC role. Administrator bypass is disabled; deployment is restricted to `main`. Self-review is permitted for this single-user learning project. Apply locks production state and executes only the approved plan. If the state has changed, the saved plan is stale and must be regenerated. A plan artifact expires after one day; start a new complete run if it expires (or if rerunning only apply). No permanent access keys are used.

The repository is public, so the PR check deliberately uses credential-free `terraform validate` and a mocked Terraform plan for the production module; it does not expose production state or AWS roles to untrusted PR code. The real authenticated production plan is generated only on the manual main-branch workflow. The current plan has no secrets; revisit plan artifact handling before adding sensitive resources because artifacts in public repositories may be readable by others.

Production approval provisions only the sample S3 application-infrastructure bucket. Production ECS application rollout is not included in this independent IaC exercise. Do not approve a run unless you intend to provision the resources shown in its plan.

## Chapter 9 - Continuous Deployment

An eligible push to protected `main` enters automatic deployment when `ENABLE_CONTINUOUS_DEPLOYMENT=true`. GitHub Actions verifies a digest on temporary ECS Express staging, checks its cleanup, then promotes that same digest. The production workflow checks that the originating commit is still the tip of `main`, applies its stored plan, and verifies the active ECS revision and HTTPS response.

| Terraform root | Backend key | Owner |
|---|---|---|
| `terraform/production-app-foundation/` | `project2/app/foundation.tfstate` | AWS administrator |
| `terraform/production-app/` | `project2/app/production.tfstate` | Production app release workflow |
| `terraform/ecs-express/` in temporary mode | `project2/app/staging-runs/<run-id>-<attempt>.tfstate` | Scoped staging OIDC role |

### Bootstrap and verification

1. Configure the GitHub environment `production-app` with exactly one custom deployment rule for branch `main`. The app environment uses branch protection and automatic checks in place of a reviewer pause. The Chapter 7 S3 infrastructure workflow still uses the separate `production` environment and its review gate.
2. From the Project 2 root and an authorized AWS session, initialize and review the foundation. It creates the production VPC, cluster, CloudWatch log group and scoped IAM roles. It also creates the run-owned staging role.

   ```powershell
   terraform -chdir=terraform/production-app-foundation init -input=false -lockfile=readonly -backend-config="bucket=project2-tfstate-490084508871-us-east-2" -backend-config="key=project2/app/foundation.tfstate" -backend-config="region=us-east-2" -backend-config="encrypt=true" -backend-config="use_lockfile=true"
   terraform -chdir=terraform/production-app-foundation plan -input=false -out=foundation.tfplan
   ```

3. Apply the reviewed foundation plan and verify the prerequisites. Express Mode in public subnets assigns public IP addresses to the tasks. Its managed security groups allow HTTPS at the load balancer and allow the application port from the load balancer to the tasks. Production starts with three Fargate tasks and can scale to six. [AWS Express networking defaults](https://docs.aws.amazon.com/AmazonECS/latest/developerguide/express-service-work.html)
4. Rehearse staging from **Application Continuous Deployment** on `main`. Select `temporary_deployment` and set `rehearsal_baseline_digest` to an existing working ECR digest distinct from the candidate. The rehearsal verifies the old revision and the new revision, samples failing canary HTTP traffic, checks restoration of the working digest and verifies temporary cleanup.
5. Set `ENABLE_CONTINUOUS_DEPLOYMENT=true` when the foundation and live rehearsal are verified. Observe a new eligible push trigger staging and production without a dispatch or reviewer click. A successful initial release establishes the baseline. A subsequent release exercises ECS Express traffic shifting.

### Staging and release failure handling

Temporary staging uses cluster and service names `project2-stage-<run-id>-<attempt>`. The initial plan must create exactly those tagged resources. Cleanup compares the live cluster and service with the run identity, checks state ownership and applies a saved destroy plan. A live service missing its state entry requires reconciliation before cleanup. The historic shared staging root retains its established resource and state names.

A failed staging or cleanup step stops production promotion. Production accepts a saved plan containing creates, updates or no-ops, checks the plan checksum, serializes updates and rejects superseded main commits. It verifies the expected digest and app response before saving a known-good release record. ECS Express handles alarm-based rollback during an update. For an operator-initiated restore, dispatch **Release Production App** on `main` with a previously verified production run ID.

The workflow stores saved plans under `project2/app/production-plans/` and known-good release records under `project2/app/production-releases/` in the private state bucket. Retain the relevant ECR digests and release records for rollback. Scope any saved-plan expiration rule to the plan prefix.

## Temporary staging smoke test

On the GitHub Actions **Application Continuous Deployment** page, dispatch from `main` and select `temporary_deployment`. The run validates its dedicated plan, applies it, checks HTTPS and verifies cleanup. Leave the rehearsal digest blank for a smoke test alone. With automatic deployment disabled, eligible pushes use the historical staging plan unless persistent staging is explicitly enabled.
