variable "aws_region" {
  description = "AWS region to deploy into."
  type        = string
  default     = "us-east-1"
}

variable "project_name" {
  description = "Prefix used for AWS resource names and tags."
  type        = string
  default     = "ecommerce"
}

variable "vpc_cidr" {
  description = "IPv4 CIDR range for the project VPC."
  type        = string
  default     = "10.0.0.0/16"
}

variable "public_subnet_cidrs" {
  description = "CIDR ranges for the two public subnets."
  type        = list(string)
  default     = ["10.0.1.0/24", "10.0.2.0/24"]

  validation {
    condition     = length(var.public_subnet_cidrs) == 2
    error_message = "Exactly two public subnet CIDRs are required."
  }
}

variable "ssh_allowed_cidr" {
  description = "Your public IPv4 address with a /32 suffix, for SSH access."
  type        = string

  validation {
    condition     = can(cidrhost(var.ssh_allowed_cidr, 0)) && endswith(var.ssh_allowed_cidr, "/32")
    error_message = "Set ssh_allowed_cidr to your public IPv4 address followed by /32."
  }
}

variable "ssh_key_name" {
  description = "Name of an existing EC2 key pair in the selected region."
  type        = string
}

variable "dockerhub_username" {
  description = "Docker Hub namespace containing the four public application images."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9_-]*$", var.dockerhub_username))
    error_message = "Use a valid lowercase Docker Hub username."
  }
}

variable "image_tag_parameter_name" {
  description = "SSM String parameter containing the immutable Docker image tag used by new instances."
  type        = string
  default     = "/ecommerce/prod/image_tag"

  validation {
    condition     = can(regex("^/[A-Za-z0-9_./-]+$", var.image_tag_parameter_name))
    error_message = "Use an absolute SSM parameter name containing only letters, numbers, _, ., /, and -."
  }
}

variable "docker_compose_version" {
  description = "Docker Compose v2 release installed by the EC2 bootstrap script."
  type        = string
  default     = "v2.35.1"

  validation {
    condition     = can(regex("^v[0-9]+\\.[0-9]+\\.[0-9]+$", var.docker_compose_version))
    error_message = "Use a version in vMAJOR.MINOR.PATCH format."
  }
}

variable "db_password_parameter_name" {
  description = "Existing SSM SecureString parameter containing a URL-safe PostgreSQL password."
  type        = string
  default     = "/ecommerce/prod/db_password"

  validation {
    condition     = can(regex("^/[A-Za-z0-9_./-]+$", var.db_password_parameter_name))
    error_message = "Use an absolute SSM parameter name containing only letters, numbers, _, ., /, and -."
  }
}

variable "jwt_secret_parameter_name" {
  description = "Existing SSM SecureString parameter containing the shared JWT signing secret."
  type        = string
  default     = "/ecommerce/prod/jwt_secret"

  validation {
    condition     = can(regex("^/[A-Za-z0-9_./-]+$", var.jwt_secret_parameter_name))
    error_message = "Use an absolute SSM parameter name containing only letters, numbers, _, ., /, and -."
  }
}

variable "github_repository" {
  description = "GitHub owner/repository allowed to assume the deployment role."
  type        = string
  default     = "devlync03-dot/DevOps_Final"

  validation {
    condition     = can(regex("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$", var.github_repository))
    error_message = "Set github_repository to owner/repository."
  }
}
