provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Environment = "dev"
      Project     = "three-tier-app"
      ManagedBy   = "terraform"
      Repository  = "Saikiran6650/terraform-aws-three-tier-app"
    }
  }
}

/**
 * The network comes from terraform-aws-network-foundation's state rather than being
 * duplicated here.
 *
 * A data source rather than a module call: the network has its own lifecycle and its own
 * apply cadence, and this stack must not be able to change it. Reading outputs makes the
 * dependency explicit and one-directional — this stack breaks if the network is missing,
 * and the network is unaffected by anything done here.
 */
data "terraform_remote_state" "network" {
  backend = "s3"

  config = {
    bucket = var.state_bucket
    key    = "network-foundation/dev/terraform.tfstate"
    region = var.region
  }
}

module "app" {
  source = "../../modules/three-tier"

  name        = var.name
  environment = "dev"

  vpc_id             = data.terraform_remote_state.network.outputs.vpc_id
  public_subnet_ids  = data.terraform_remote_state.network.outputs.public_subnet_ids
  private_subnet_ids = data.terraform_remote_state.network.outputs.private_subnet_ids
  data_subnet_ids    = data.terraform_remote_state.network.outputs.data_subnet_ids

  container_image = var.container_image
  app_port        = 8080

  # No ACM certificate in dev, so the load balancer serves plain HTTP. The module's
  # production interlock permits this only because is_internet_facing_production is false.
  enable_https    = false
  certificate_arn = null

  # Smallest viable footprint. Two instances rather than one, because a single instance
  # makes every deployment an outage and hides the rolling-update behaviour this
  # environment exists to rehearse.
  instance_type    = "t3.small"
  min_size         = 2
  max_size         = 4
  desired_capacity = 2

  db_instance_class    = "db.t4g.micro"
  db_allocated_storage = 20

  log_retention_days = 7

  tags = {
    CostCentre = "engineering"
  }
}
