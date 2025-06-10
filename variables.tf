variable "aws_region" {
  type    = string
  default = "ap-south-1"
}

variable "name_prefix" {
  type    = string
  default = "rancher-lab"
}

variable "allowed_cidr" {
  description = "Your public IP as a /32. Used for SSH, the Rancher UI and the k8s API."
  type        = string
}

variable "key_name" {
  description = "Existing EC2 key pair name"
  type        = string
}

variable "vpc_cidr" {
  type    = string
  default = "10.20.0.0/16"
}

variable "subnet_cidr" {
  type    = string
  default = "10.20.1.0/24"
}

variable "rancher_instance_type" {
  description = "Rancher + cert-manager + RKE2 on one box needs ~16 GB RAM to be comfortable"
  type        = string
  default     = "t3.xlarge"
}

variable "downstream_instance_type" {
  type    = string
  default = "t3.large"
}

variable "root_volume_size" {
  description = "GB. The 8 GB default is what caused the DiskPressure evictions, don't go below ~30."
  type        = number
  default     = 50
}

variable "rke2_version" {
  description = "RKE2 version for the Rancher (local) cluster. Must be in the Rancher support matrix."
  type        = string
  default     = "v1.36.6+rke2r1"
}

variable "downstream_k8s_version" {
  description = "RKE2 version Rancher installs on the downstream cluster"
  type        = string
  default     = "v1.36.6+rke2r1"
}

variable "rancher_chart_version" {
  description = "Rancher helm chart version. Empty = latest stable. Pin this once you know what works."
  type        = string
  default     = ""
}

variable "cert_manager_version" {
  description = "cert-manager chart version. Empty = latest."
  type        = string
  default     = ""
}

variable "ingress_class" {
  description = "RKE2 1.36 ships Traefik. Change to nginx if your RKE2 version ships ingress-nginx."
  type        = string
  default     = "traefik"
}

variable "rancher_bootstrap_password" {
  description = "Temporary password passed to the helm chart. Replaced by rancher_admin_password on bootstrap."
  type        = string
  sensitive   = true

  validation {
    condition     = !can(regex("['\"]", var.rancher_bootstrap_password))
    error_message = "No quotes in the bootstrap password, it goes through a shell script."
  }
}

variable "rancher_admin_password" {
  type      = string
  sensitive = true

  validation {
    condition     = length(var.rancher_admin_password) >= 12
    error_message = "Rancher wants at least 12 characters."
  }
}

variable "downstream_cluster_name" {
  type    = string
  default = "lab1"
}

variable "etcd_snapshot_cron" {
  type    = string
  default = "0 */6 * * *"
}

variable "etcd_snapshot_retention" {
  type    = number
  default = 5
}
