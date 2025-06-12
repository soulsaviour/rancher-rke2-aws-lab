data "aws_ami" "ubuntu" {
  most_recent = true
  owners      = ["099720109477"] # Canonical

  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd-gp3/ubuntu-noble-24.04-amd64-server-*"]
  }
}

# EIPs are created first so the Rancher hostname is known before the server boots,
# and so the IP doesn't change on stop/start (the hostname is built from it).
resource "aws_eip" "rancher" {
  domain = "vpc"
  tags   = { Name = "${var.name_prefix}-rancher" }
}

resource "aws_eip" "downstream" {
  domain = "vpc"
  tags   = { Name = "${var.name_prefix}-${var.downstream_cluster_name}" }
}

locals {
  rancher_hostname = "${aws_eip.rancher.public_ip}.sslip.io"
}

resource "aws_instance" "rancher_server" {
  ami                    = data.aws_ami.ubuntu.id
  instance_type          = var.rancher_instance_type
  subnet_id              = aws_subnet.public.id
  vpc_security_group_ids = [aws_security_group.nodes.id]
  key_name               = var.key_name

  root_block_device {
    volume_size = var.root_volume_size
    volume_type = "gp3"
  }

  user_data = templatefile("${path.module}/templates/rancher-server.sh.tftpl", {
    rke2_version         = var.rke2_version
    public_ip            = aws_eip.rancher.public_ip
    rancher_hostname     = local.rancher_hostname
    ingress_class        = var.ingress_class
    bootstrap_password   = var.rancher_bootstrap_password
    rancher_version      = var.rancher_chart_version
    cert_manager_version = var.cert_manager_version
  })

  tags = { Name = "${var.name_prefix}-rancher-server" }
}

resource "aws_eip_association" "rancher" {
  instance_id   = aws_instance.rancher_server.id
  allocation_id = aws_eip.rancher.id
}

resource "aws_instance" "downstream" {
  ami                    = data.aws_ami.ubuntu.id
  instance_type          = var.downstream_instance_type
  subnet_id              = aws_subnet.public.id
  vpc_security_group_ids = [aws_security_group.nodes.id]
  key_name               = var.key_name

  root_block_device {
    volume_size = var.root_volume_size
    volume_type = "gp3"
  }

  user_data = templatefile("${path.module}/templates/downstream-node.sh.tftpl", {
    rancher_hostname     = local.rancher_hostname
    registration_command = rancher2_cluster_v2.downstream.cluster_registration_token[0].insecure_node_command
  })

  tags = { Name = "${var.name_prefix}-${var.downstream_cluster_name}-node" }
}

resource "aws_eip_association" "downstream" {
  instance_id   = aws_instance.downstream.id
  allocation_id = aws_eip.downstream.id
}
