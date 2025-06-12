output "rancher_url" {
  value = "https://${local.rancher_hostname}"
}

output "rancher_server_ip" {
  value = aws_eip.rancher.public_ip
}

output "downstream_node_ip" {
  value = aws_eip.downstream.public_ip
}

output "ssh_rancher_server" {
  value = "ssh ubuntu@${aws_eip.rancher.public_ip}"
}

output "ssh_downstream_node" {
  value = "ssh ubuntu@${aws_eip.downstream.public_ip}"
}

output "downstream_cluster_name" {
  value = rancher2_cluster_v2.downstream.name
}

output "rancher_admin_token" {
  value     = rancher2_bootstrap.admin.token
  sensitive = true
}
