# Migration from `test-repo-interview`

This repository is the same repository, renamed and rebuilt. The Git history is preserved —
the original two commits are still the first two commits here. Nothing was squashed, rewritten
or backdated.

This document records what changed and why, because "I hardened it" is not an interview answer
and "here are the fourteen specific defects and what each one would have caused" is.

## What the original got right

Worth stating first, because it is the reason this repository was promoted rather than replaced:

- **Tier-chained security groups.** `db_sg` accepted 3306 only from `app_sg`; `app_sg` accepted
  8080 only from `web_sg`. Referencing a security group instead of a CIDR block is not a
  beginner pattern, and the same idea is the backbone of `modules/tier-security-groups`.
- **A resource-scoped IAM policy.** S3 actions were granted on a specific bucket ARN and
  `${bucket}/*`, not `*`. That structure is preserved almost verbatim in the web tier module.
- **`sensitive = true`** on the database password variable.
- **Typed variables with descriptions** throughout.

## Defects corrected

| # | Original | Consequence | Now |
|---|---|---|---|
| 1 | `ingress 22 from 0.0.0.0/0` | SSH exposed to the internet on every web instance | **No port 22 anywhere.** Shell access via SSM Session Manager — no inbound rule, no key material, every session in CloudTrail |
| 2 | `ingress 80 from 0.0.0.0/0` direct to instances | Plaintext straight to compute, no load balancer | ALB terminates TLS; instances accept traffic only from the ALB security group |
| 3 | `"rds:Connect"` in the IAM policy | **Not a valid IAM action.** The policy looked like it granted database access and granted nothing | `rds-db:connect` on `dbuser:${resource_id}/${username}` — note the *resource id*, not the identifier |
| 4 | RDS with no `storage_encrypted` | Unencrypted at rest; **cannot be changed in place**, only via snapshot restore | `storage_encrypted = true` from the first apply |
| 5 | `skip_final_snapshot = true` | An accidental `destroy` is unrecoverable | `false` in prod, with a generated final snapshot name |
| 6 | No `backup_retention_period` | No point-in-time recovery at all | 30 days in prod, 1 in dev; a precondition forbids Multi-AZ with zero backups |
| 7 | No `db_subnet_group_name` | Instance lands in the default VPC, outside the intended network | Explicit subnet group in the isolated data subnets, which have no NAT route |
| 8 | `db_password` as a Terraform variable | Password appears in plan output, in state, and in any CI log that prints a plan | `manage_master_user_password = true` — Secrets Manager generates and rotates it; Terraform never sees it |
| 9 | No `multi_az`, no `deletion_protection` | A zone failure is an outage; an accidental delete is permanent | Multi-AZ and deletion protection in prod, enforced by a precondition when `is_production` |
| 10 | Bare `aws_s3_bucket` | No versioning, no encryption, no public access block, no lifecycle | All four, plus `BucketOwnerEnforced`, a TLS-only policy, and a deny on unencrypted uploads |
| 11 | Hardcoded AMI `ami-0c02fb55956c7d316` | Region-locked, and ages out of patch support silently | `aws_ssm_parameter` for the current Amazon Linux 2023 image |
| 12 | Two standalone `aws_instance` resources | No autoscaling, no self-healing, no rolling replacement | ASG across three AZs, ELB health checks, target-tracking scaling, rolling instance refresh |
| 13 | No `required_providers`, no `required_version` | A provider major version bump silently changes behaviour | Pinned `~> 5.0`, `>= 1.6.0` |
| 14 | No backend | State on one laptop; nobody else can apply, and a disk failure loses the record | S3 backend with DynamoDB locking, separate key per environment |
| 15 | No `vpc_security_group_ids` on the instances | Security groups created and never attached | Attached via the launch template |
| 16 | No IMDS configuration | IMDSv1 answers unauthenticated GETs, so any SSRF reads the instance's IAM credentials | `http_tokens = "required"`, hop limit 1 |
| 17 | No root volume encryption | Data at rest on the instance unprotected | `encrypted = true`, gp3 |
| 18 | No outputs | Nothing downstream can consume the stack | Full outputs from every module and both environments |
| 19 | No tags beyond `Name` | No cost attribution, no ownership | `default_tags` on the provider plus per-module tags |
| 20 | No README, no CI | Nothing validated anything | README, this document, and a workflow running fmt, validate, tflint, Checkov, Trivy and a plan on every pull request |

## Structural changes

**Default branch renamed `first-commit` → `main`.** The original name was accidental.

**Root module split into purpose-specific modules.** The original was one flat `main.tf`. It is
now `tier-security-groups`, `web-tier`, `data-tier` and `app-storage`, each with its own
variables, outputs and validation. These are deliberately *not* generic modules — a three-tier
security group topology is a specific shape, not a reusable primitive. The generic
`security-group` and `iam-role` modules belong in `terraform-modules-library` and are scheduled
for Phase 4, where EKS needs them.

**The network moved out.** The original implied the default VPC. This stack now reads
`terraform_remote_state` from `terraform-aws-network-foundation`, so it fails loudly if the
network has not been applied rather than silently building somewhere unintended.

**Environments separated into directories.** `dev` and `prod` differ structurally — single-AZ
versus Multi-AZ, plaintext versus enforced HTTPS, `force_destroy` versus protected — and those
differences are stated in code rather than hidden behind a workspace conditional.

## What is deliberately still open

- **No WAF.** It belongs in front of the ALB, and is scheduled with the edge work rather than
  bolted on here.
- **No Route53 record or ACM certificate creation.** The certificate ARN is an input, because
  the hosted zone is an account-level concern this stack should not own.
- **No CloudFront.** Same reasoning as WAF.
- **The application itself is not deployed by this stack.** User data installs the SSM agent
  and writes configuration; the container image and deployment pipeline arrive in later phases.
  Baking application code into user data would make every deploy an instance replacement and
  every rollback a Terraform apply, which is the wrong shape.
