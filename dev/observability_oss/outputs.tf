output "grafana_secret_id" { value = aws_secretsmanager_secret.grafana_admin.name }
output "tempo_otlp_endpoint" { value = "tempo.${var.namespace}.svc.cluster.local:4317" }
output "grafana_url" { value = "https://${var.grafana_host}" }
output "grafana_tls_secret" { value = data.aws_secretsmanager_secret.grafana_tls.name }
output "grafana_nlb_dns" { value = data.aws_lb.grafana.dns_name }