variable "project_id" {
  description = "GCP project ID where resources will be created."
  type        = string
}

variable "region" {
  description = "Primary GCP region for regional resources (e.g. us-central1)."
  type        = string
}

variable "zone" {
  description = "Primary GCP zone (e.g. us-central1-a). Used by the provider and MIG distribution policy."
  type        = string
}

variable "ssh_allowed_ip" {
  description = "CIDR block allowed to SSH to instances (e.g. 203.0.113.10/32)."
  type        = string

  validation {
    condition     = can(cidrnetmask(var.ssh_allowed_ip))
    error_message = "ssh_allowed_ip must be a valid CIDR block (example: 203.0.113.10/32)."
  }
}

variable "machine_type" {
  description = "Machine type for instances."
  type        = string
  default     = "e2-medium"
}

variable "min_replicas" {
  description = "Minimum number of instances in the managed instance group."
  type        = number
  default     = 1
}

variable "max_replicas" {
  description = "Maximum number of instances in the managed instance group."
  type        = number
  default     = 5
}

