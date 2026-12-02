# CRDs come from their own chart so their lifecycle is separate from the controller
resource "helm_release" "crd" {
  name       = "karpenter-crd"
  namespace  = "kube-system"
  repository = "oci://public.ecr.aws/karpenter"
  chart      = "karpenter-crd"
  version    = var.karpenter_version
  wait       = true
  timeout    = 600
}

resource "helm_release" "karpenter" {
  name       = "karpenter"
  namespace  = "kube-system"
  repository = "oci://public.ecr.aws/karpenter"
  chart      = "karpenter"
  version    = var.karpenter_version
  skip_crds  = true
  wait       = true
  timeout    = 600

  values = [yamlencode({
    replicas = 1

    serviceAccount = {
      create      = true
      name        = "karpenter"
      annotations = { "eks.amazonaws.com/role-arn" = aws_iam_role.controller.arn }
    }

    controller = {
      image = {
        repository = "${local.account_id}.dkr.ecr.${var.aws_region}.amazonaws.com/karpenter"
        tag        = var.karpenter_image_tag
        digest     = ""
      }
      resources = {
        requests = { cpu = "100m", memory = "256Mi" }
        limits   = { memory = "512Mi" }
      }
    }

    settings = {
      clusterName     = var.cluster_name
      clusterEndpoint = var.cluster_endpoint
      # no VPC endpoint exists for the pricing API, so do not call it
      isolatedVPC = true
    }
  })]

  lifecycle {
    precondition {
      condition     = !var.cluster_autoscaler_enabled
      error_message = "Karpenter and Cluster Autoscaler cannot both run. Set enable_cluster_autoscaler = false when enable_karpenter = true."
    }
  }

  depends_on = [helm_release.crd, aws_iam_role_policy.controller]
}

# The EC2NodeClass (how nodes are built) and NodePool (what and how many) are shipped as a small local chart,
# so no CRD has to exist at plan time.
resource "helm_release" "nodepool" {
  name      = "karpenter-nodepool"
  namespace = "kube-system"
  chart     = "${path.module}/charts/nodepool"
  wait      = true # on destroy, waits for Karpenter to drain and terminate its nodes before the controller goes
  timeout   = 900

  values = [yamlencode({
    name             = "default"
    amiAlias         = "al2023@latest"
    instanceProfile  = aws_iam_instance_profile.node.name
    subnetIds        = var.subnet_ids
    securityGroupIds = [var.node_security_group_id]
    instanceTypes    = var.instance_types
    capacityTypes    = var.capacity_types
    cpuLimit         = var.cpu_limit
    consolidateAfter = var.consolidate_after
    volumeSize       = var.node_volume_size
    expireAfter      = "720h"
    labels           = { "node-pool" = "karpenter" }
    tags             = merge(var.tags, { Name = "${var.cluster_name}-karpenter-node" })
  })]

  depends_on = [helm_release.karpenter]
}
