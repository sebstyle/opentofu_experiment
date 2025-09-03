############################################################
# hcloud
############################################################

variable "hcloud_pubkey" {
  description = "Root SSH Public key"
  type        = string
  default     = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMtFOPiMcxGadi6BcBeEft9CtxCuQcZczDa80+Gy7FO8 root@zymio.nl"
}

variable "hcloud_token" {
  description = "The API token (ENV)"
  type        = string
}

variable "hcloud_location" {
  description = "The Hetzner Cloud region / location"
  type        = string
  default     = "nbg1" # fsn1 | nbg1 | hel1
}

variable "hcloud_network_cidr" {
  description = "The private network CIDR"
  type        = string
  default     = "172.31.0.0/16"
}

variable "hcloud_subnet_cidr" {
  description = "The subnet CIDR"
  type        = string
  default     = "172.31.31.0/24"
}

variable "hcloud_subnet_gateway" {
  description = "The subnet gateway address"
  type        = string
  default     = "172.31.31.1"
}

variable "hcloud_firewall_source_ssh" {
  description = "The allowed CIDR sources for SSH (22)"
  type        = list(string)
  default     = ["0.0.0.0/0", "::/0"]
}

variable "hcloud_firewall_source_api" {
  description = "The allowed CIDR sources for (Micro)K8s API (16443)"
  type        = list(string)
  default     = []
}

variable "hcloud_small_server_type" {
  description = "The small server type (4vcpu/8gb)"
  type        = string
  default     = "cax21"
}

variable "hcloud_medium_server_type" {
  description = "The medium server type (8vcpu/16gb)"
  type        = string
  default     = "cax31"
}

variable "hcloud_large_server_type" {
  description = "The large server type (16vcpu/32gb)"
  type        = string
  default     = "cax41"
}

############################################################
# microk8s
############################################################

variable "microk8s_controller_count" {
  description = "The amount of control plane nodes"
  type        = number
  default     = 3
}

variable "microk8s_controller_ips" {
  description = "The control plane node IP addresses"
  type        = list(string)
  default     = ["10.100.1.254", "10.100.1.253", "10.100.1.252"]
}

variable "microk8s_worker_count" {
  description = "The amount of worker nodes"
  type        = number
  default     = 0
}

variable "microk8s_cluster_cidr" {
  description = "The clusterCIDR (microk8s detault 10.1.0.0/16)"
  type        = string
  default     = "10.1.0.0/16"
}

variable "microk8s_channel" {
  description = "The microk8s channel to install from"
  type        = string
  default     = "1.33/stable"
}

############################################################
# argocd
############################################################

variable "argocd_version" {
  description = "Argo CD chart version from https://artifacthub.io/packages/helm/argo/argo-cd"
  type        = string
  default     = "8.3.1"
}

variable "argocd_git_user" {
  description = "GitLab deploy token user (ENV)"
  type        = string
}

variable "argocd_git_token" {
  description = "GitLab deploy token value (ENV)"
  type        = string
  sensitive   = true
}

variable "argocd_admin_password" {
  description = "Argo CD admin password (ENV)"
  type        = string
  sensitive   = true
  default     = "GT5kJT2Npy#DFIDI"
}