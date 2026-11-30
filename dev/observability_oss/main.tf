# Open-source observability: Prometheus + Grafana (metrics), Loki (logs), Tempo (traces),
# Alloy (log shipper). Independent of the AWS-native module. Storage is ephemeral (sandbox).

resource "kubernetes_namespace_v1" "monitoring" {
  metadata {
    name = var.namespace
    # Istio sidecars are not needed here and would add mTLS friction for scraping
    labels = { "istio-injection" = "disabled" }
  }
}

resource "random_password" "grafana_admin" {
  length  = 20
  special = false
}

resource "aws_secretsmanager_secret" "grafana_admin" {
  name                    = "observability/${var.environment}/grafana-admin"
  recovery_window_in_days = 0
  tags                    = var.tags
}

resource "aws_secretsmanager_secret_version" "grafana_admin" {
  secret_id     = aws_secretsmanager_secret.grafana_admin.id
  secret_string = jsonencode({ username = "admin", password = random_password.grafana_admin.result })
}

# ---------- Loki (single binary, filesystem, no cache, no gateway) ----------
resource "helm_release" "loki" {
  name       = "loki"
  namespace  = kubernetes_namespace_v1.monitoring.metadata[0].name
  repository = "https://grafana-community.github.io/helm-charts"
  chart      = "loki"
  version    = var.loki_version
  wait       = false
  replace    = true # a failed first install can be re-installed under the same name

  values = [yamlencode({
    deploymentMode = "SingleBinary"
    loki = {
      auth_enabled = false
      commonConfig = { replication_factor = 1 }
      storage      = { type = "filesystem" }
      schemaConfig = {
        configs = [{
          from         = "2024-04-01"
          store        = "tsdb"
          object_store = "filesystem"
          schema       = "v13"
          index        = { prefix = "loki_index_", period = "24h" }
        }]
      }
      limits_config = { retention_period = var.loki_retention }
      compactor = {
        retention_enabled    = true
        delete_request_store = "filesystem"
      }
    }
    singleBinary = {
      replicas    = 1
      persistence = { enabled = false }
    }
    gateway      = { enabled = false }
    chunksCache  = { enabled = false }
    resultsCache = { enabled = false }
    lokiCanary   = { enabled = false }
    test         = { enabled = false }
    backend      = { replicas = 0 }
    read         = { replicas = 0 }
    write        = { replicas = 0 }
  })]
}

# ---------- Tempo (single binary, local disk) ----------
resource "helm_release" "tempo" {
  name       = "tempo"
  namespace  = kubernetes_namespace_v1.monitoring.metadata[0].name
  repository = "https://grafana-community.github.io/helm-charts"
  chart      = "tempo"
  version    = var.tempo_version
  wait       = false
  replace    = true # a failed first install can be re-installed under the same name

  values = [yamlencode({
    tempo = {
      retention = var.tempo_retention
      receivers = {
        otlp = { protocols = { grpc = { endpoint = "0.0.0.0:4317" }, http = { endpoint = "0.0.0.0:4318" } } }
      }
    }
    persistence = { enabled = false }
  })]
}

# ---------- Alloy: ships pod logs to Loki ----------
resource "helm_release" "alloy" {
  name       = "alloy"
  namespace  = kubernetes_namespace_v1.monitoring.metadata[0].name
  repository = "https://grafana.github.io/helm-charts"
  chart      = "alloy"
  version    = var.alloy_version
  wait       = false
  replace    = true # a failed first install can be re-installed under the same name

  values = [yamlencode({
    controller = { type = "daemonset" }
    alloy = {
      configMap = {
        content = <<-EOT
          discovery.kubernetes "pods" {
            role = "pod"
          }

          discovery.relabel "pods" {
            targets = discovery.kubernetes.pods.targets
            rule {
              source_labels = ["__meta_kubernetes_namespace"]
              target_label  = "namespace"
            }
            rule {
              source_labels = ["__meta_kubernetes_pod_name"]
              target_label  = "pod"
            }
            rule {
              source_labels = ["__meta_kubernetes_pod_container_name"]
              target_label  = "container"
            }
            rule {
              source_labels = ["__meta_kubernetes_pod_label_app"]
              target_label  = "app"
            }
          }

          loki.source.kubernetes "pods" {
            targets    = discovery.relabel.pods.output
            forward_to = [loki.write.default.receiver]
          }

          loki.write "default" {
            endpoint {
              url = "http://loki.${var.namespace}.svc.cluster.local:3100/loki/api/v1/push"
            }
          }
        EOT
      }
    }
  })]

  depends_on = [helm_release.loki]
}

# ---------- Alloy (1 replica): Kubernetes events -> Loki ----------
resource "helm_release" "alloy_events" {
  name       = "alloy-events"
  namespace  = kubernetes_namespace_v1.monitoring.metadata[0].name
  repository = "https://grafana.github.io/helm-charts"
  chart      = "alloy"
  version    = var.alloy_version
  wait       = false
  replace    = true # a failed first install can be re-installed under the same name

  values = [yamlencode({
    controller = { type = "deployment", replicas = 1 }
    alloy = {
      configMap = {
        content = <<-EOT
          loki.source.kubernetes_events "events" {
            log_format = "logfmt"
            forward_to = [loki.write.default.receiver]
          }

          loki.write "default" {
            endpoint {
              url = "http://loki.${var.namespace}.svc.cluster.local:3100/loki/api/v1/push"
            }
          }
        EOT
      }
    }
  })]

  depends_on = [helm_release.loki]
}

# ---------- Grafana -> CloudWatch (IRSA, read only) ----------
locals {
  oidc_host = replace(var.oidc_provider_url, "https://", "")
}

data "aws_iam_policy_document" "grafana_assume" {
  statement {
    effect  = "Allow"
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [var.oidc_provider_arn]
    }
    condition {
      test     = "StringEquals"
      variable = "${local.oidc_host}:sub"
      values   = ["system:serviceaccount:${var.namespace}:kps-grafana"]
    }
    condition {
      test     = "StringEquals"
      variable = "${local.oidc_host}:aud"
      values   = ["sts.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "grafana" {
  name               = "${var.cluster_name}-grafana-role"
  assume_role_policy = data.aws_iam_policy_document.grafana_assume.json
  tags               = var.tags
}

resource "aws_iam_role_policy_attachment" "grafana_cloudwatch" {
  role       = aws_iam_role.grafana.name
  policy_arn = "arn:aws:iam::aws:policy/CloudWatchReadOnlyAccess"
}

# ---------- Wildcard cert for the Grafana pod (NLB TCP passthrough, TLS ends at the pod) ----------
# The import-grafana-tls workflow creates this secret and puts the cert and key in it.
# Run that workflow BEFORE the apply; if the secret is missing the plan stops here.
data "aws_secretsmanager_secret" "grafana_tls" {
  name = "observability/${var.environment}/grafana-tls"
}

resource "aws_iam_role_policy" "grafana_read_tls" {
  name = "read-grafana-tls"
  role = aws_iam_role.grafana.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["secretsmanager:GetSecretValue", "secretsmanager:DescribeSecret"]
      Resource = data.aws_secretsmanager_secret.grafana_tls.arn
    }]
  })
}

# Which Secrets Manager secret becomes files in the pod (/etc/grafana/tls/tls.crt and tls.key)
resource "helm_release" "grafana_spc" {
  name      = "grafana-spc"
  namespace = kubernetes_namespace_v1.monitoring.metadata[0].name
  chart     = "${path.module}/grafana-spc"
  wait      = false
  replace   = true # a failed first install can be re-installed under the same name

  values = [yamlencode({
    region     = var.aws_region
    secretName = data.aws_secretsmanager_secret.grafana_tls.name
  })]
}

# NLB (TCP 443) reaches the pod directly: internet -> node security group on 3000
resource "aws_security_group_rule" "internet_to_grafana" {
  type              = "ingress"
  protocol          = "tcp"
  from_port         = 3000
  to_port           = 3000
  cidr_blocks       = ["0.0.0.0/0"]
  security_group_id = var.node_security_group_id
  description       = "Internet to Grafana pod through the NLB (TLS ends at the pod)"
}

# ---------- Prometheus + Grafana ----------
resource "helm_release" "kps" {
  name       = "kps"
  namespace  = kubernetes_namespace_v1.monitoring.metadata[0].name
  repository = "https://prometheus-community.github.io/helm-charts"
  chart      = "kube-prometheus-stack"
  version    = var.kube_prometheus_stack_version
  wait       = false
  replace    = true # a failed first install can be re-installed under the same name
  depends_on = [helm_release.grafana_spc]

  values = [yamlencode({
    # EKS control plane components are not scrapeable
    kubeEtcd              = { enabled = false }
    kubeScheduler         = { enabled = false }
    kubeControllerManager = { enabled = false }
    kubeProxy             = { enabled = false }
    alertmanager          = { enabled = false }

    prometheus = {
      prometheusSpec = {
        retention = var.prometheus_retention
        # pick up every ServiceMonitor / PodMonitor in the cluster, not only this release's
        serviceMonitorSelectorNilUsesHelmValues = false
        podMonitorSelectorNilUsesHelmValues     = false
        ruleSelectorNilUsesHelmValues           = false
        resources = {
          requests = { cpu = "200m", memory = "512Mi" }
          limits   = { memory = "1536Mi" }
        }
        # Istio sidecar metrics (port 15090 on every injected pod)
        additionalScrapeConfigs = [{
          job_name              = "istio-envoy"
          metrics_path          = "/stats/prometheus"
          kubernetes_sd_configs = [{ role = "pod" }]
          relabel_configs = [
            { source_labels = ["__meta_kubernetes_pod_container_name"], action = "keep", regex = "istio-proxy" },
            { source_labels = ["__address__"], action = "replace", regex = "([^:]+)(?::\\d+)?", replacement = "$1:15090", target_label = "__address__" },
            { source_labels = ["__meta_kubernetes_namespace"], target_label = "namespace" },
            { source_labels = ["__meta_kubernetes_pod_name"], target_label = "pod" },
          ]
        }]
      }
    }

    grafana = {
      admin = {
        existingSecret = kubernetes_secret_v1.grafana_admin.metadata[0].name
        userKey        = "admin-user"
        passwordKey    = "admin-password"
      }
      persistence = { enabled = false }

      # only the Grafana UI pod speaks HTTPS; everything it talks to inside the cluster stays HTTP
      # NLB with a TCP listener: no TLS on the NLB, the browser's TLS session ends at this pod
      service = {
        type       = "LoadBalancer"
        port       = 443
        targetPort = 3000
        annotations = {
          "service.beta.kubernetes.io/aws-load-balancer-type"                              = "external"
          "service.beta.kubernetes.io/aws-load-balancer-nlb-target-type"                   = "ip"
          "service.beta.kubernetes.io/aws-load-balancer-scheme"                            = "internet-facing"
          "service.beta.kubernetes.io/aws-load-balancer-name"                              = "${var.environment}-grafana-nlb"
          "service.beta.kubernetes.io/aws-load-balancer-subnets"                           = join(",", var.public_subnet_ids)
          "service.beta.kubernetes.io/aws-load-balancer-cross-zone-load-balancing-enabled" = "true"
          "service.beta.kubernetes.io/aws-load-balancer-healthcheck-protocol"              = "https"
          "service.beta.kubernetes.io/aws-load-balancer-healthcheck-path"                  = "/api/health"
        }
      }
      # the pod volume (CSI) is declared here, the mount below points at it by name
      extraContainerVolumes = [{
        name = "tls"
        csi = {
          driver           = "secrets-store.csi.k8s.io"
          readOnly         = true
          volumeAttributes = { secretProviderClass = "grafana-tls" }
        }
      }]
      extraVolumeMounts = [{
        name      = "tls"
        mountPath = "/etc/grafana/tls"
        readOnly  = true
      }]
      readinessProbe = { httpGet = { path = "/api/health", port = 3000, scheme = "HTTPS" } }
      livenessProbe = {
        httpGet             = { path = "/api/health", port = 3000, scheme = "HTTPS" }
        initialDelaySeconds = 60
        timeoutSeconds      = 30
        failureThreshold    = 10
      }
      # the sidecars and Prometheus reach Grafana over HTTPS but cannot verify the self-signed cert
      sidecar = {
        dashboards  = { skipTlsVerify = true }
        datasources = { skipTlsVerify = true }
      }
      serviceMonitor = {
        enabled   = true
        scheme    = "https"
        tlsConfig = { insecureSkipVerify = true }
      }
      "grafana.ini" = {
        server = {
          protocol  = "https"
          cert_file = "/etc/grafana/tls/tls.crt"
          cert_key  = "/etc/grafana/tls/tls.key"
          domain    = var.grafana_host
          root_url  = "https://${var.grafana_host}"
        }
        users = { allow_sign_up = false }
      }
      serviceAccount = {
        annotations = { "eks.amazonaws.com/role-arn" = aws_iam_role.grafana.arn }
      }
      additionalDataSources = [
        {
          name     = "CloudWatch"
          uid      = "cloudwatch"
          type     = "cloudwatch"
          jsonData = { authType = "default", defaultRegion = var.aws_region }
        },
        {
          name     = "Loki"
          uid      = "loki"
          type     = "loki"
          access   = "proxy"
          url      = "http://loki.${var.namespace}.svc.cluster.local:3100"
          jsonData = { derivedFields = [{ name = "trace_id", matcherRegex = "trace_?id[=: \"]+(\\w+)", url = "$${__value.raw}", datasourceUid = "tempo" }] }
        },
        {
          name     = "Tempo"
          uid      = "tempo"
          type     = "tempo"
          access   = "proxy"
          url      = "http://tempo.${var.namespace}.svc.cluster.local:3200"
          jsonData = { tracesToLogsV2 = { datasourceUid = "loki" }, serviceMap = { datasourceUid = "prometheus" } }
        },
      ]
    }
  })]
}

resource "kubernetes_secret_v1" "grafana_admin" {
  metadata {
    name      = "grafana-admin"
    namespace = kubernetes_namespace_v1.monitoring.metadata[0].name
  }
  data = {
    "admin-user"     = "admin"
    "admin-password" = random_password.grafana_admin.result
  }
}

# ---------- Mesh tracing: only when the AWS stack (which owns the Telemetry resource) is off ----------
resource "helm_release" "mesh_telemetry" {
  count     = var.create_mesh_telemetry ? 1 : 0
  name      = "mesh-telemetry"
  namespace = "istio-system"
  chart     = "${path.module}/mesh-telemetry"
  wait      = false
  replace   = true # a failed first install can be re-installed under the same name

  values = [yamlencode({ samplingPercentage = var.trace_sampling_percentage })]
}

# ---------- NLB DNS name for the CNAME ----------
data "aws_region" "current" {}

resource "terraform_data" "wait_grafana_nlb" {
  provisioner "local-exec" {
    interpreter = ["/bin/bash", "-c"]
    command     = <<-EOT
      for i in $(seq 1 90); do
        state=$(aws elbv2 describe-load-balancers --names ${var.environment}-grafana-nlb --region ${data.aws_region.current.region} --query 'LoadBalancers[0].State.Code' --output text 2>/dev/null || true)
        if [ "$state" = "active" ]; then echo "NLB ${var.environment}-grafana-nlb is active"; exit 0; fi
        echo "waiting for NLB ... $i/90"; sleep 10
      done
      echo "NLB ${var.environment}-grafana-nlb not active after 15 min. Check the AWS Load Balancer Controller and: kubectl -n monitoring describe svc kps-grafana" >&2
      exit 1
    EOT
  }
  depends_on = [helm_release.kps]
}

data "aws_lb" "grafana" {
  name       = "${var.environment}-grafana-nlb"
  depends_on = [terraform_data.wait_grafana_nlb]
}