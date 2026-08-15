# terraform-aws-three-tier-app

A production-shaped three-tier AWS workload: an autoscaling application tier behind an HTTPS
load balancer, backed by a Multi-AZ PostgreSQL instance in an isolated data tier with no route
to the internet.

Built from [`terraform-modules-library`](https://github.com/Saikiran6650/terraform-modules-library),
deployed into [`terraform-aws-network-foundation`](https://github.com/Saikiran6650/terraform-aws-network-foundation),
running the container from [`sample-service`](https://github.com/Saikiran6650/sample-service).

## Problem

"Three-tier" is usually claimed and rarely built. The common version is three EC2 instances in a
default VPC, security groups open to `0.0.0.0/0`, a database with a password in a tfvars file,
and no answer to what happens when an availability zone fails.

The tiers are only real if the isolation between them is enforced by something. Here it is
enforced twice: by security groups that reference each other rather than CIDR ranges, and by
routing — the data subnets have no route to a NAT gateway, so the database has no outbound path
to the internet regardless of what any security group says.

## Architecture

```
                        Internet
                            │
                    ┌───────▼────────┐
                    │  ALB  :443     │  public subnets, 2-3 AZs
                    │  :80 → 301     │  alb_sg: 443 from 0.0.0.0/0
                    └───────┬────────┘
                            │  only alb_sg may reach app_sg
                    ┌───────▼────────┐
                    │  ASG :8080     │  private subnets, egress via NAT
                    │  2-12 instances│  app_sg: 8080 from alb_sg only
                    │  target track  │  no SSH — Session Manager only
                    └───────┬────────┘
                            │  only app_sg may reach db_sg
                    ┌───────▼────────┐
                    │  RDS :5432     │  isolated data subnets
                    │  Multi-AZ      │  db_sg: 5432 from app_sg only
                    │  encrypted     │  NO egress rules, NO NAT route
                    └────────────────┘

  Secrets Manager ── RDS-managed master password, rotated, never in state
  S3 assets bucket ─ versioned, encrypted, TLS-only, public access blocked
  CloudWatch ─────── application logs, RDS alarms, instance memory/disk
```

## What each environment gets

| | dev | prod |
|---|---|---|
| Instances | 2 × t3.small | 3-12 × t3.medium |
| TLS | plain HTTP (no certificate) | HTTPS required, HTTP redirects |
| Database | db.t4g.micro, single-AZ | db.t4g.medium, **Multi-AZ** |
| Backups | 7 days | 30 days |
| Deletion protection | off | **on** (ALB and RDS) |
| Final snapshot | skipped | **required** |
| Scaling signal | CPU | CPU + requests per target |
| Log retention | 7 days | 90 days |

Setting `environment = "prod"` is what arms those interlocks. They are `precondition` blocks in
the modules, not documentation — a production plan that violates one fails before it applies.

## Relationship to the previous version of this repository

This repository began as `test-repo-interview`. Its original commits are preserved. What that
version got right — chained security groups and a resource-scoped IAM policy — is the design
this one is built around. What it got wrong has been fixed:

| Original | Now |
|---|---|
| SSH (22) open to `0.0.0.0/0` | no inbound SSH at all; Session Manager over the SSM agent's outbound channel |
| HTTP (80) open, no TLS | HTTPS with a modern TLS policy; port 80 redirects and never forwards |
| RDS unencrypted, single-AZ, `skip_final_snapshot = true` | encrypted, Multi-AZ in prod, final snapshot enforced, deletion protection |
| DB password as a Terraform variable | RDS-managed password in Secrets Manager, never in state |
| `"rds:Connect"` — not a real IAM action | `rds-db:connect` on an `rds-db` ARN built from the instance resource ID |
| S3 bucket with no versioning, encryption or public access block | all three, plus a TLS-only bucket policy and ACLs disabled |
| Hardcoded region-specific AMI | `aws_ami` data source resolved at plan time |
| No VPC — default VPC implied | deployed into the network foundation's three-tier VPC |
| No provider pinning, no backend | pinned providers, S3 backend with DynamoDB locking |
| Two standalone EC2 instances | autoscaling group with target tracking and rolling instance refresh |

## Repository structure

```
modules/three-tier/        Composition module. Owns the relationships between tiers.
  main.tf                  Security group chain, IAM, ALB, ASG, RDS, S3
  templates/               Instance bootstrap
environments/dev/          Root module. Own state key. Cost-optimised.
environments/prod/         Root module. Own state key. Availability-optimised.
.github/workflows/         fmt, tflint, Checkov, plan on PR, gated apply, drift detection
docs/architecture.md       Design decisions, failure modes, recovery procedures
```

The composition lives in a module rather than being duplicated per environment, so a change to
the architecture is made once and the environment roots stay short enough to read in full.

## Prerequisites

1. `terraform-aws-network-foundation` applied — this stack reads its state for VPC and subnets
2. `terraform-modules-library` tagged `v0.2.0` — the environments pin that tag
3. An ACM certificate in the deployment region, for prod
4. A container image published by `sample-service`
5. Terraform >= 1.6

## Setup

```bash
# Replace the placeholder bucket in both versions.tf files with the bootstrap output
terraform -chdir=environments/dev init
terraform -chdir=environments/dev plan
```

Normally this happens through a pull request: CI plans both environments and posts the diffs;
merging to `main` applies dev, then waits for a reviewer before prod.

### One manual step Terraform cannot do

IAM database authentication needs a database user that exists inside PostgreSQL. Terraform
manages AWS, not the contents of the database, so this is run once by hand:

```sql
CREATE USER app_user;
GRANT rds_iam TO app_user;
GRANT CONNECT ON DATABASE appdb TO app_user;
```

Until that user exists, the `rds-db:connect` permission grants access to nothing. This is
documented rather than automated because automating it means giving CI a database superuser
credential, which is a worse trade.

## Design decisions

**Security groups reference each other, never CIDR ranges.** A rule saying "5432 from the app
tier's security group" keeps holding as autoscaling replaces instances. A rule saying "5432 from
10.20.64.0/20" is correct only until the subnet layout changes, and it silently grants access to
anything else that lands in that range.

**The data tier has no egress rules and no NAT route.** Two independent controls on the same
risk. If a compromised application host reaches the database, there is still no outbound path
from that tier to move data off the network.

**No SSH.** The previous version opened port 22 to the internet. Session Manager tunnels over
the SSM agent's outbound connection: no inbound rule, no key material to distribute or rotate,
and every session recorded in CloudTrail. The IAM policy that enables it grants no data-plane
access.

**The database password never enters Terraform.** `manage_master_user_password` has RDS
generate it, store it in Secrets Manager and rotate it. A password passed as a Terraform
variable ends up in state in plaintext, in shell history, and usually in a tfvars file that is
eventually committed.

**IMDSv2 required, hop limit 1.** IMDSv1 answers an unauthenticated GET, so any SSRF in the
application can read the instance's IAM credentials. Requiring a token PUT first closes that,
and a hop limit of 1 stops a container on the host from reaching metadata at all.

**Health checks point at readiness, not liveness.** The `alb` module refuses `/healthz`.
Liveness stays healthy while an instance is deliberately draining, so a load balancer checking
it keeps routing to a target that is shutting down — which is the 502-during-deploy everyone has
seen. Deregistration delay is also set shorter than the application's own drain window, so the
ALB stops sending before the application stops accepting.

**Instance refresh with auto-rollback.** A launch template change — new AMI, new image tag —
triggers a rolling replacement that keeps 90% of capacity healthy and rolls back automatically
if replacements fail. Without it, an AMI update applies only to instances launched later by a
scaling event, so the fleet silently runs two versions.

**AMI resolved at plan time.** A hardcoded AMI ID is region-specific and stale within weeks,
which pins the fleet to an unpatched image. The trade-off is that `terraform plan` can show a
change when Amazon publishes a new image; that is the mechanism working, and the instance
refresh is what makes it safe.

**Environment directories, not workspaces.** dev and prod differ structurally — Multi-AZ,
instance classes, TLS. Workspaces share one root module and make structural differences awkward
to express and easy to apply to the wrong target.

## Security

| Control | Where |
|---|---|
| No inbound SSH anywhere | `app_sg` has no port 22 rule; access via Session Manager |
| Tier isolation by SG reference | `modules/three-tier/main.tf` |
| Data tier has no egress path | empty `egress_rules` + no NAT route in the data subnets |
| TLS 1.2+ enforced, HTTP redirects | `alb` module, `ELBSecurityPolicy-TLS13-1-2-2021-06` |
| Plain HTTP refused in prod | `precondition` on the HTTP listener |
| RDS encrypted at rest, always | `storage_encrypted` is not configurable |
| DB password in Secrets Manager | `manage_master_user_password` |
| IAM auth to the database | `rds-db:connect` scoped to one user on one instance |
| IAM scoped to own bucket, own secret | `data.aws_iam_policy_document.app` |
| `AdministratorAccess` refused | validation in the `iam-role` module |
| IMDSv2 required, hop limit 1 | `asg` module metadata options |
| EBS encrypted | `asg` module, not configurable |
| S3: versioned, encrypted, TLS-only, ACLs disabled, public access blocked | `s3` module |
| Request smuggling defence | `drop_invalid_header_fields` on the ALB |
| No secrets in user data | password fetched at boot from Secrets Manager |
| IaC scanning, secret scanning | Checkov, tfsec and gitleaks in CI |

## Cost

Rough `us-east-1` list prices at idle, excluding data transfer and the network foundation's NAT
gateways (which the network repository accounts for).

| | dev | prod |
|---|---|---|
| EC2 | 2 × t3.small ≈ $30/mo | 3 × t3.medium ≈ $90/mo |
| RDS | db.t4g.micro ≈ $12/mo | db.t4g.medium Multi-AZ ≈ $120/mo |
| ALB | ≈ $16/mo + LCU | ≈ $16/mo + LCU |
| Storage, logs, secrets | a few dollars | ~$10-20/mo |
| **Approximate total** | **~$60/mo** | **~$250/mo** |

Multi-AZ roughly doubles the database cost. That is the price of an automatic failover instead
of a restore-from-backup, and it is why dev does not pay it.

**Nothing here has been applied.** These are list-price estimates, not an observed bill.

## Testing

```bash
terraform fmt -recursive -check
terraform -chdir=environments/dev init -backend=false
terraform -chdir=environments/dev validate
tflint --recursive
checkov -d . --framework terraform
```

CI runs all of the above on every pull request, then plans against real AWS using a read-only
role obtained through OIDC.

## Troubleshooting

**`Error: Unsupported argument` on `data.terraform_remote_state.network`** — the network
foundation has not been applied, or `state_bucket` points at the wrong bucket. This stack cannot
be planned before the network exists.

**Instances launch, then terminate in a loop** — the ASG health check is failing. Check
`/var/log/user-data.log` via Session Manager. Usual causes: the container image tag does not
exist, the readiness gate timed out, or `health_check_grace_period` is shorter than the image
pull plus application start.

**Targets show as unhealthy but the instance is running** — the application is not answering
`/readyz` on port 8080, or `app_sg` does not permit the ALB. Check the target group health
detail for the specific reason.

**Application cannot reach the database** — confirm the app is using the instance role and not
static credentials, that `app_user` exists in PostgreSQL with `rds_iam` granted, and that the
IAM policy references the database **resource ID**, not the identifier.

**`terraform destroy` fails on the production database** — deletion protection is on, by design.
Disabling it is a deliberate two-step, which is the point.

**Plan wants to replace every instance after an AMI update** — expected. That is the instance
refresh doing its job; capacity stays at 90% and rolls back automatically if the new image fails.

## Known limitations

- **Single AWS account.** Real separation puts dev and prod in different accounts, giving a hard
  IAM boundary rather than a policy-based one. Documented in the network foundation as the next
  structural step.
- **No Route53 or ACM management.** The certificate ARN is an input. DNS and certificate
  lifecycle belong in a repository that owns the domain.
- **The IAM database user is created manually.** Automating it means giving CI a database
  superuser credential.
- **No WAF.** The previous version had a WAF resource that was invalid Terraform and attached to
  nothing. Rather than carry that forward broken, WAF is deferred to a repository that can do it
  properly — managed rule groups, rate limiting, logging and false-positive tuning.
- **No blue/green or canary.** Instance refresh is a rolling deployment. Weighted target groups
  are the natural next step and belong with the delivery repositories.
- **Never applied.** No `terraform apply` has been run against a real account. All validation to
  date is static — see Testing.
- **`modules/` contains two implementations of the same architecture.** `modules/three-tier`
  is wired up; `tier-security-groups`, `web-tier`, `data-tier` and `app-storage` are not
  referenced by anything. This is a deliberate, deferred decision, not an oversight — see
  [ORPHANED-MODULES.md](ORPHANED-MODULES.md). CI fails if a new orphan appears or an existing
  one changes size without that file being updated.

## License

MIT — see [LICENSE](LICENSE).
