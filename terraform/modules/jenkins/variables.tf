variable "vpc_id" {
  type = string
}

variable "subnet_id" {
  type = string
}

variable "admin_cidr" {
  type        = string
  description = "Your public IP as a /32, the only address allowed to reach Jenkins"

  validation {
    condition     = var.admin_cidr != "0.0.0.0/0"
    error_message = "admin_cidr must not be open to the whole internet."
  }
}

variable "instance_type" {
  type    = string
  default = "t3.small"
}

variable "webhook_cidrs" {
  type    = list(string)
  default = []
}
