resource "aws_vpc" "lab" {
  cidr_block           = var.vpc_cidr
  enable_dns_hostnames = true
  enable_dns_support   = true

  tags = { Name = "${var.name_prefix}-vpc" }
}

resource "aws_internet_gateway" "lab" {
  vpc_id = aws_vpc.lab.id
  tags   = { Name = "${var.name_prefix}-igw" }
}

resource "aws_subnet" "public" {
  vpc_id                  = aws_vpc.lab.id
  cidr_block              = var.subnet_cidr
  map_public_ip_on_launch = true

  tags = { Name = "${var.name_prefix}-public" }
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.lab.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.lab.id
  }

  tags = { Name = "${var.name_prefix}-public-rt" }
}

resource "aws_route_table_association" "public" {
  subnet_id      = aws_subnet.public.id
  route_table_id = aws_route_table.public.id
}

resource "aws_security_group" "nodes" {
  name        = "${var.name_prefix}-nodes"
  description = "Rancher server and downstream RKE2 nodes"
  vpc_id      = aws_vpc.lab.id
}

locals {
  admin_ports = {
    ssh   = 22
    http  = 80
    https = 443
    kube  = 6443
  }
}

resource "aws_vpc_security_group_ingress_rule" "admin" {
  for_each = local.admin_ports

  security_group_id = aws_security_group.nodes.id
  cidr_ipv4         = var.allowed_cidr
  from_port         = each.value
  to_port           = each.value
  ip_protocol       = "tcp"
  description       = "${each.key} from my IP"
}

# Node to node on private IPs (9345, 6443, 10250, etcd, CNI etc.)
resource "aws_vpc_security_group_ingress_rule" "self" {
  security_group_id            = aws_security_group.nodes.id
  referenced_security_group_id = aws_security_group.nodes.id
  ip_protocol                  = "-1"
  description                  = "all traffic between lab nodes"
}

# The agents talk to Rancher through its public sslip.io hostname, so the traffic
# arrives from the nodes' public IPs and the self rule above doesn't match it.
# This was why registration hung the first time.
resource "aws_vpc_security_group_ingress_rule" "rancher_from_eips" {
  for_each = {
    downstream = aws_eip.downstream.public_ip
    rancher    = aws_eip.rancher.public_ip
  }

  security_group_id = aws_security_group.nodes.id
  cidr_ipv4         = "${each.value}/32"
  from_port         = 443
  to_port           = 443
  ip_protocol       = "tcp"
  description       = "443 from ${each.key} public IP"
}

resource "aws_vpc_security_group_egress_rule" "all" {
  security_group_id = aws_security_group.nodes.id
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"
}
