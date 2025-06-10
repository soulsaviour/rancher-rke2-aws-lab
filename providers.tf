provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Project   = "rancher-rke2-lab"
      ManagedBy = "terraform"
    }
  }
}

# Only used once, to log in with the bootstrap password and set the real admin password.
provider "rancher2" {
  alias     = "bootstrap"
  api_url   = "https://${local.rancher_hostname}"
  bootstrap = true
  insecure  = true # self-signed cert from Rancher's own CA
}

# Everything after bootstrap uses the admin token.
provider "rancher2" {
  alias     = "admin"
  api_url   = rancher2_bootstrap.admin.url
  token_key = rancher2_bootstrap.admin.token
  insecure  = true
}
