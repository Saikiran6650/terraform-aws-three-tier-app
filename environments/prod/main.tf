provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Environment = "prod"
      Project     = "three-tier-app"
      ManagedBy   = "terraform"
      Repository  = "Saikiran6650/terraform-aws-three-tier-app"
    }
  }
}

data "terraform_remote_state" "network" {
  backend = "s3"

  config = {
    bucket = var.state_bucket
    key    = "network-foundation/prod/terraform.tfstate"
    region = var.region
  }
}

module "app" {
  source = "../../modules/three-tier"

  name = var.name

  # Setting this to "prod" is what arms the interlocks in every underlying module:
  # Multi-AZ RDS, 30-day backups, deletion protection on the database and the load
  # balancer, a mandatory final snapshot, at least two instances across at least two
  # availability zones, no spot, and a refusal to serve plain HTTP.
  environment = "prod"

  vpc_id             = data.terraform_remote_state.network.outputs.vpc_id
  public_subnet_ids  = data.terraform_remote_state.network.outputs.public_subnet_ids
  private_subnet_ids = data.terraform_remote_state.network.outputs.private_subnet_ids
  data_subnet_ids    = data.terraform_remote_state.network.outputs.data_subnet_ids

  container_image = var.container_image
  app_port        = 8080

  enable_https    = true
  certificate_arn = var.certificate_arn

  instance_type    = "t3.medium"
  min_size         = 3
  max_size         = 12
  desired_capacity = 3

  # Scale on request rate as well as CPU. For an I/O-bound service CPU can stay flat while
  # latency climbs, so CPU alone reacts late.
  enable_request_scaling = true
  cpu_target_value       = 55

  db_instance_class        = "db.t4g.medium"
  db_allocated_storage     = 50
  db_max_allocated_storage = 500

  log_retention_days = 90

  access_logs_bucket   = var.access_logs_bucket
  alarm_sns_topic_arns = var.alarm_sns_topic_arns

  tags = {
    CostCentre = "engineering"
    DataClass  = "internal"
  }
}
