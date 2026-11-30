variable "environment" { type = string }
variable "cluster_name" { type = string }
variable "aws_region" { type = string }
variable "oidc_provider_arn" { type = string }
variable "oidc_provider_url" { type = string }

variable "namespace" {
  type    = string
  default = "monitoring"
}

# Helm accepts ranges here. Pin to the exact version once you have seen it install.
variable "kube_prometheus_stack_version" {
  type    = string
  default = ">=86.0.0 <87.0.0"
}
variable "loki_version" {
  type    = string
  default = ">=18.7.0 <19.0.0"
}
variable "tempo_version" {
  type    = string
  default = ">=1.0.0"
}
variable "alloy_version" {
  type    = string
  default = ">=1.0.0"
}

variable "prometheus_retention" {
  type    = string
  default = "24h"
}
variable "loki_retention" {
  type    = string
  default = "72h"
}
variable "tempo_retention" {
  type    = string
  default = "72h"
}

variable "tags" { type = map(string) }

variable "grafana_host" {
  type    = string
  default = "grafana.windevopscloud.com"
}

variable "public_subnet_ids" { type = list(string) }
variable "node_security_group_id" { type = string }

variable "create_mesh_telemetry" {
  type        = bool
  default     = false
  description = "Create the mesh-wide Istio Telemetry (tracing) resource. Off when the AWS stack already owns it"
}

variable "trace_sampling_percentage" {
  type    = number
  default = 100
}
