variable "environment" { type = string }
variable "aws_region" { type = string }
variable "cluster_name" { type = string }
variable "cluster_endpoint" { type = string }
variable "oidc_provider_arn" { type = string }
variable "oidc_provider_url" { type = string }
variable "node_role_name" { type = string }
variable "node_role_arn" { type = string }
variable "node_security_group_id" { type = string }
variable "subnet_ids" { type = list(string) }
variable "tags" { type = map(string) }

variable "cluster_autoscaler_enabled" {
  type        = bool
  description = "Set from the root module; Karpenter and Cluster Autoscaler must not run together"
}

variable "karpenter_version" {
  type        = string
  description = "Karpenter Helm chart version (exact). 1.9 or later is needed for Kubernetes 1.35; 1.14 is an LTS release"
  default     = "1.14.0"
}

variable "karpenter_image_tag" {
  type        = string
  description = "Controller image tag mirrored into private ECR; keep equal to the chart version"
  default     = "1.14.0"
}

variable "instance_types" {
  type        = list(string)
  description = "Instance types Karpenter may launch"
  default     = ["m5.large", "m5.xlarge"]
}

variable "capacity_types" {
  type        = list(string)
  description = "on-demand and/or spot (spot without an interruption queue gets no 2-minute warning)"
  default     = ["on-demand"]
}

variable "cpu_limit" {
  type        = number
  description = "Total vCPU Karpenter may add across all its nodes (stops runaway scale-up)"
  default     = 16
}

variable "consolidate_after" {
  type        = string
  description = "How long a node must be empty or under-used before Karpenter removes or replaces it"
  default     = "5m"
}

variable "node_volume_size" {
  type        = number
  description = "Root disk size in GiB for Karpenter nodes"
  default     = 20
}
