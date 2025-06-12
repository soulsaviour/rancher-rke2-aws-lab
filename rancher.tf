# cloud-init on the server takes 10-15 min (RKE2 -> helm -> cert-manager -> Rancher).
# Block here until /ping answers, otherwise rancher2_bootstrap fails.
resource "terraform_data" "wait_for_rancher" {
  triggers_replace = [aws_instance.rancher_server.id]

  provisioner "local-exec" {
    interpreter = ["bash", "-c"]
    command     = <<-EOT
      for i in $(seq 1 90); do
        if curl -ksf https://${local.rancher_hostname}/ping >/dev/null; then
          echo "rancher is up"
          exit 0
        fi
        echo "waiting for rancher ($i/90)"
        sleep 20
      done
      echo "rancher never came up - check /var/log/rancher-bootstrap.log on the server"
      exit 1
    EOT
  }

  depends_on = [
    aws_eip_association.rancher,
    aws_vpc_security_group_ingress_rule.admin,
  ]
}

resource "rancher2_bootstrap" "admin" {
  provider = rancher2.bootstrap

  initial_password = var.rancher_bootstrap_password
  password         = var.rancher_admin_password

  depends_on = [terraform_data.wait_for_rancher]
}

# Custom cluster: Rancher creates the cluster object and a registration command,
# the node runs that command and rancher-system-agent installs RKE2 from Rancher's plan.
resource "rancher2_cluster_v2" "downstream" {
  provider = rancher2.admin

  name               = var.downstream_cluster_name
  kubernetes_version = var.downstream_k8s_version

  rke_config {
    machine_global_config = yamlencode({
      cni = "canal"
    })

    etcd {
      snapshot_schedule_cron = var.etcd_snapshot_cron
      snapshot_retention     = var.etcd_snapshot_retention
    }
  }
}
