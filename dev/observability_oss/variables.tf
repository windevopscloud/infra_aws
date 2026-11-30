variable "environment" { type = string }
variable "cluster_name" { type = string }
variable "aws_region" { type = string }
variable "oidc_provider_arn" { type = string }
variable "oidc_provider_url" { type = string }

variable "namespace" {
  type    = string
  default = "monitoring"
}

# Exact versions only: the Helm provider rejects ranges (as shown by the first plan).
variable "kube_prometheus_stack_version" {
  type    = string
  default = "86.3.2"
}
variable "loki_version" {
  type    = string
  default = "18.17.1"
}
variable "tempo_version" {
  type    = string
  default = "3.2.1"
}
variable "alloy_version" {
  type        = string
  default     = null
  description = "null = latest chart. Pin it to the exact version the plan shows, like the others"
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