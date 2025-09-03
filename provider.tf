terraform {
  required_providers {
    hcloud     = { source = "hetznercloud/hcloud", version = "1.52.0" }
    tls        = { source = "hashicorp/tls", version = "~> 4.0" }
    random     = { source = "hashicorp/random", version = "~> 3.6" }
    ssh        = { source = "loafoe/ssh", version = "~> 2.7" }
    kubernetes = { source = "hashicorp/kubernetes", version = "~> 2.30" }
    helm       = { source = "hashicorp/helm", version = ">= 3.0.0, < 4.0.0" }
  }
  backend "http" {}
}

provider "hcloud" {
  token = var.hcloud_token
}