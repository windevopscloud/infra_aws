# Karpenter: node autoscaler that launches EC2 instances directly (no Auto Scaling group).
# Switch it with enable_karpenter in dev.tfvars. Cluster Autoscaler and Karpenter must not run together,
# so turning Karpenter on needs enable_cluster_autoscaler = false.

variable "enable_karpenter" {
  type        = bool
  description = "Install Karpenter (needs enable_cluster_autoscaler = false)"
  default     = false
}

variable "enable_cluster_autoscaler" {
  type        = bool
  description = "Install Cluster Autoscaler on the managed node group"
  default     = true
}

module "karpenter" {
  source = "./karpenter"
  count  = var.enable_karpenter ? 1 : 0

  environment                = var.environment
  aws_region                 = var.aws_region
  cluster_name               = var.eks_cluster_name
  cluster_endpoint           = module.eks.cluster_endpoint
  oidc_provider_arn          = module.eks.oidc_provider_arn
  oidc_provider_url          = module.eks.oidc_provider_url
  node_role_name             = module.eks.node_role_name
  node_role_arn              = module.eks.node_role_arn
  node_security_group_id     = module.eks.node_security_group_id
  subnet_ids                 = local.private_subnets
  cluster_autoscaler_enabled = var.enable_cluster_autoscaler

  tags = { Environment = var.environment, Terraform = "true" }

  # nodes must exist to host the controller, and the ECR repo (with its pull policy) must exist for the image
  depends_on = [module.eks, module.ecr]
}
