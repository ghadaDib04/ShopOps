provider "aws" {
  region = var.region

  default_tags {
    tags = merge({ Project = "shopops" }, var.tags)
  }
}

data "aws_iam_role" "lab_role" {
  name = "LabRole"
}


module "network" {
  source       = "../../modules/network"
  cluster_name = var.cluster_name
  az_names     = var.az_names
}

module "ecr" {
  source = "../../modules/ecr"
}


data "aws_caller_identity" "current" {}

module "eks" {
  source              = "../../modules/eks"
  cluster_name        = var.cluster_name
  kubernetes_version  = var.kubernetes_version
  lab_role_arn        = data.aws_iam_role.lab_role.arn
  public_subnet_ids   = module.network.public_subnet_ids
  admin_principal_arn = "arn:aws:iam::${data.aws_caller_identity.current.account_id}:role/voclabs"
}

module "data" {
  source = "../../modules/data"
}
module "jenkins" {
  source     = "../../modules/jenkins"
  vpc_id     = module.network.vpc_id
  subnet_id  = module.network.public_subnet_ids[0]
  admin_cidr = var.admin_cidr
  webhook_cidrs = [
    "9.234.106.48/28",
    "9.234.98.160/28",
    "9.234.98.176/28",
    "192.30.252.0/22",
    "185.199.108.0/22",
    "140.82.112.0/20",
    "143.55.64.0/20",
  ]
}
