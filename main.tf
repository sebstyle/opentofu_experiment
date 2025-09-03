############################################################
# SSH (Public key for root access & ephemeral)
############################################################

resource "hcloud_ssh_key" "root" {
  name       = "root@zymio.nl"
  public_key = var.hcloud_pubkey
}

resource "tls_private_key" "ephemeral" {
  algorithm = "ED25519"
}

############################################################
# Network (Private network + subnet + firewall)
############################################################

resource "hcloud_network" "k8s-network" {
  name     = "k8s-network"
  ip_range = var.hcloud_network_cidr
}

resource "hcloud_network_subnet" "k8s-subnet" {
  type         = "cloud"
  network_id   = hcloud_network.k8s-network.id
  network_zone = "eu-central"
  ip_range     = var.hcloud_subnet_cidr
}

resource "hcloud_network_route" "k8s-route" {
  destination = var.hcloud_subnet_cidr
  gateway     = var.hcloud_subnet_gateway
  network_id  = hcloud_network.k8s-network.id
}

resource "hcloud_firewall" "k8s-firewall" {
  name = "k8s-firewall"
  # Ingress
  dynamic "rule" {
    for_each = var.hcloud_firewall_source_ssh
    content {
      direction  = "in"
      protocol   = "tcp"
      port       = "22"
      source_ips = [rule.value]
    }
  }
  dynamic "rule" { # K8s API (MicroK8s)
    for_each = var.hcloud_firewall_source_api
    content {
      direction  = "in"
      protocol   = "tcp"
      port       = "16443"
      source_ips = [rule.value]
    }
  }
  # Egress allow all
  rule {
    direction  = "out"
    protocol   = "icmp"
    source_ips = ["0.0.0.0/0", "::/0"]
  }
  rule {
    direction  = "out"
    protocol   = "tcp"
    port       = "1-65535"
    source_ips = ["0.0.0.0/0", "::/0"]
  }
  rule {
    direction  = "out"
    protocol   = "udp"
    port       = "1-65535"
    source_ips = ["0.0.0.0/0", "::/0"]
  }
}

############################################################
# Nodes (Join token + placement + server)
############################################################

resource "random_password" "join_token" {
  length  = 48
  special = false
}

resource "hcloud_placement_group" "microk8s-nodes" {
  name = "microk8s-nodes"
  type = "spread"
}

locals {
  controller_token           = random_password.join_token.result
  controller_url             = "${var.microk8s_controller_ips[0]}:25000/${local.controller_token}"
  microk8s_config_init       = <<-YAML
    version: 0.1.0
    persistentClusterToken: ${local.controller_token}
    extraKubeletArgs:
      --cloud-provider: external
    addons:
      - name: dns
      - name: rbac
  YAML
  microk8s_config_controller = <<-YAML
    version: 0.1.0
    join:
      url: local.controller_url
    extraKubeletArgs:
      --cloud-provider: external
  YAML
  microk8s_config_worker     = <<-YAML
    version: 0.1.0
    join:
      url: local.controller_url
      worker: true
    extraKubeletArgs:
      --cloud-provider: external
  YAML
}

locals {
  ssh_pubkey          = "${chomp(tls_private_key.ephemeral.public_key_openssh)} tf-ephemeral"
  cloud_config_init   = <<-CLOUD
    #cloud-config
    timezone: Europe/Amsterdam
    package_update: true
    package_upgrade: true
    packages: [ca-certificates, curl, gnupg, iproute2, qemu-guest-agent, open-iscsi, nvme-cli, snapd]
    users:
      - name: root
        ssh_authorized_keys:
          - ${local.ssh_pubkey}
    write_files:
      - path: /var/snap/microk8s/common/.microk8s.yaml
        permissions: "0644"
        owner: root:root
        content: |
          ${local.microk8s_config_init}
    runcmd:
      - systemctl enable --now qemu-guest-agent
      - systemctl enable --now iscsid || true
      - snap install microk8s --classic --channel=${var.microk8s_channel}
      - usermod -a -G microk8s root
      - microk8s status --wait-ready
      - microk8s.kubectl label nodes $HOSTNAME node.kubernetes.io/role=controller
  CLOUD
  cloud_config_join   = <<-CLOUD
    #cloud-config
    timezone: Europe/Amsterdam
    package_update: true
    package_upgrade: true
    packages: [ca-certificates, curl, gnupg, iproute2, qemu-guest-agent, open-iscsi, nvme-cli, snapd]
    write_files:
      - path: /var/snap/microk8s/common/.microk8s.yaml
        permissions: "0644"
        owner: root:root
        content: |
          ${local.microk8s_config_controller}
    runcmd:
      - systemctl enable --now qemu-guest-agent
      - systemctl enable --now iscsid || true
      - snap install microk8s --classic --channel=${var.microk8s_channel}
      - usermod -a -G microk8s root
      - microk8s status --wait-ready
      - microk8s.kubectl label nodes $HOSTNAME node.kubernetes.io/role=controller
  CLOUD
  cloud_config_worker = <<-CLOUD
    #cloud-config
    timezone: Europe/Amsterdam
    package_update: true
    package_upgrade: true
    packages: [ca-certificates, curl, gnupg, iproute2, qemu-guest-agent, open-iscsi, nvme-cli, snapd]
    write_files:
      - path: /var/snap/microk8s/common/.microk8s.yaml
        permissions: "0644"
        owner: root:root
        content: |
          ${local.microk8s_config_worker}
    runcmd:
      - systemctl enable --now qemu-guest-agent
      - systemctl enable --now iscsid || true
      - snap install microk8s --classic --channel=${var.microk8s_channel}
      - usermod -a -G microk8s root
      - microk8s status --wait-ready
      - microk8s.kubectl label nodes $HOSTNAME node.kubernetes.io/role=worker
  CLOUD
}

resource "null_resource" "controller_ready" {
  triggers = {
    ip = hcloud_server.controller.ipv4_address
  }
  connection {
    type        = "ssh"
    host        = hcloud_server.controller.ipv4_address
    user        = "root"
    private_key = tls_private_key.ephemeral.private_key_pem
  }
  provisioner "remote-exec" {
    inline = [
      "cloud-init status --wait || true",
      "timeout 480 bash -c 'until microk8s status --wait-ready >/dev/null 2>&1 || ss -ltn | grep -q \":25000\"; do sleep 5; done'"
    ]
  }
}

resource "hcloud_server" "controller" {
  name         = format("controller%02d", 1)
  image        = "ubuntu-24.04"
  server_type  = var.hcloud_small_server_type
  location     = var.hcloud_location
  ssh_keys     = [hcloud_ssh_key.root.id]
  firewall_ids = [hcloud_firewall.k8s-firewall.id]
  network {
    network_id = hcloud_network.k8s-network.id
    ip         = var.microk8s_controller_ips[0]
  }
  placement_group_id = hcloud_placement_group.microk8s-nodes.id
  user_data          = local.cloud_config_init
}

locals {
  controllers_count = max(0, var.microk8s_controller_count - 1) # Controllers minus primary controller
}

resource "hcloud_server" "controllers" {
  count        = local.controllers_count
  name         = format("controller%02d", count.index + 2)
  image        = "ubuntu-24.04"
  server_type  = var.hcloud_small_server_type
  location     = var.hcloud_location
  ssh_keys     = [hcloud_ssh_key.root.id]
  firewall_ids = [hcloud_firewall.k8s-firewall.id]
  network {
    network_id = hcloud_network.k8s-network.id
    ip         = var.microk8s_controller_ips[count.index + 1]
  }
  placement_group_id = hcloud_placement_group.microk8s-nodes.id
  user_data          = local.cloud_config_join
  depends_on         = [null_resource.controller_ready]
}

resource "hcloud_server" "workers" {
  count        = var.microk8s_worker_count
  name         = format("worker%02d", count.index + 1)
  image        = "ubuntu-24.04"
  server_type  = var.hcloud_medium_server_type
  location     = var.hcloud_location
  ssh_keys     = [hcloud_ssh_key.root.id]
  firewall_ids = [hcloud_firewall.k8s-firewall.id]
  network {
    network_id = hcloud_network.k8s-network.id
  }
  placement_group_id = hcloud_placement_group.microk8s-nodes.id
  user_data          = local.cloud_config_worker
  depends_on         = [null_resource.controller_ready]
}

############################################################
# Helm charts (HCCM + CSI + ArgoCD)
############################################################

resource "ssh_resource" "kubeconfig" {
  host        = hcloud_server.controller.ipv4_address
  user        = "root"
  private_key = tls_private_key.ephemeral.private_key_pem
  agent       = false
  commands = [
    "cloud-init status --wait || true",
    "microk8s status --wait-ready || true",
    "microk8s config"
  ]
  timeout    = "5m"
  depends_on = [hcloud_server.controller]
}

locals {
  kubeconfig_raw = chomp(ssh_resource.kubeconfig.result)
  kubeconfig     = yamldecode(local.kubeconfig_raw)

  kc_cluster = local.kubeconfig.clusters[0].cluster
  kc_user    = local.kubeconfig.users[0].user

  k8s_host = local.kc_cluster.server
  k8s_ca   = base64decode(local.kc_cluster["certificate-authority-data"])
  k8s_cert = base64decode(local.kc_user["client-certificate-data"])
  k8s_key  = base64decode(local.kc_user["client-key-data"])
}

resource "ssh_resource" "cleanup_ephemeral_key" {
  host        = hcloud_server.controller.ipv4_address
  user        = "root"
  private_key = tls_private_key.ephemeral.private_key_pem
  agent       = false
  commands = [
    "sed -i '/ tf-ephemeral$/d' /root/.ssh/authorized_keys"
  ]
  depends_on = [ssh_resource.kubeconfig]
}

provider "kubernetes" {
  host                   = local.k8s_host
  cluster_ca_certificate = local.k8s_ca
  client_certificate     = local.k8s_cert
  client_key             = local.k8s_key
}

provider "helm" {
  kubernetes = {
    host                   = local.k8s_host
    cluster_ca_certificate = local.k8s_ca
    client_certificate     = local.k8s_cert
    client_key             = local.k8s_key
  }
}

resource "kubernetes_secret" "hcloud" {
  metadata {
    name      = "hcloud"
    namespace = "kube-system"
  }
  data = {
    token   = var.hcloud_token              # HCloud API token for both CCM/CSI
    network = hcloud_network.k8s-network.id # CCM reads this if routing/LBs use the private network
  }
  type = "Opaque"
}

resource "helm_release" "hccm" {
  name       = "hccm"
  repository = "https://charts.hetzner.cloud"
  chart      = "hcloud-cloud-controller-manager"
  namespace  = "kube-system"
  wait       = true
  set = [
    # Enable HCloud networking / routes + set Pod CIDR
    { name = "networking.enabled", value = "true" },
    { name = "networking.clusterCIDR", value = var.microk8s_cluster_cidr },
    # Token from Secret
    { name = "env.HCLOUD_TOKEN.valueFrom.secretKeyRef.name", value = kubernetes_secret.hcloud.metadata[0].name },
    { name = "env.HCLOUD_TOKEN.valueFrom.secretKeyRef.key", value = "token" },
    # Network ID/Name from Secret (optional but recommended when using HCloud Networks)
    { name = "env.HCLOUD_NETWORK.valueFrom.secretKeyRef.name", value = kubernetes_secret.hcloud.metadata[0].name },
    { name = "env.HCLOUD_NETWORK.valueFrom.secretKeyRef.key", value = "network" },
  ]
  depends_on = [kubernetes_secret.hcloud]
}

resource "helm_release" "hcloud_csi" {
  name       = "hcloud-csi"
  repository = "https://charts.hetzner.cloud"
  chart      = "hcloud-csi"
  namespace  = "kube-system"
  wait       = true
  set = [
    { name = "controller.hcloudToken.existingSecret.name", value = kubernetes_secret.hcloud.metadata[0].name },
    { name = "controller.hcloudToken.existingSecret.key", value = "token" },
    { name = "node.kubeletDir", value = "/var/snap/microk8s/common/var/lib/kubelet" },
    { name = "storageClasses[0].name", value = "hcloud-volumes" },
    { name = "storageClasses[0].defaultStorageClass", value = "true" },
    { name = "storageClasses[0].reclaimPolicy", value = "Retain" }
  ]
  depends_on = [helm_release.hccm]
}

resource "helm_release" "argocd" {
  name             = "argocd"
  namespace        = "argocd"
  create_namespace = true
  repository       = "https://argoproj.github.io/argo-helm"
  chart            = "argo-cd"
  version          = "8.3.1" # pin from ArtifactHub
  set = [
    { name = "server.service.type", value = "ClusterIP" },
    { name = "applicationSet.enabled", value = "true" },
    { name = "configs.repositories[0].name", value = "workwise-argocd" },
    { name = "configs.repositories[0].type", value = "git" },
    { name = "configs.repositories[0].url", value = "https://gitlab.com/zymio/workwise/argocd" },
    { name = "configs.repositories[0].username", value = var.argocd_git_user },
    { name  = "configs.secret.argocdServerAdminPassword", value = bcrypt(var.argocd_admin_password) },
    { name  = "configs.secret.argocdServerAdminPasswordMtime", value = timestamp() }
  ]
  set_sensitive = [{ name = "configs.repositories[0].password", value = var.argocd_git_token }]
}

resource "helm_release" "argocd_apps" {
  name       = "argocd-apps"
  repository = "https://argoproj.github.io/argo-helm"
  chart      = "argocd-apps"
  version    = "2.0.2"
  namespace  = "argocd"
  create_namespace = false
  depends_on = [helm_release.argocd] # wacht tot Argo CD + CRDs er zijn
  # 1 root Application die je GitLab map deployed (app-of-apps of plain manifests)
  set = [
    { name = "applications[0].name", value = "root-app" },
    { name = "applications[0].namespace", value = "argocd" },
    { name = "applications[0].project", value = "default" },
    { name = "applications[0].destination.server", value = "https://kubernetes.default.svc" },
    { name = "applications[0].destination.namespace", value = "argocd" },
    { name = "applications[0].source.repoURL", value = "https://gitlab.com/zymio/workwise/argocd.git" },
    { name = "applications[0].source.targetRevision", value = "main" },
    { name = "applications[0].source.path", value = "apps/argocd" },  # pas aan naar jouw map
    { name = "applications[0].source.directory.recurse", value = "true" },
    { name = "applications[0].syncPolicy.automated.prune", value = "true" },
    { name = "applications[0].syncPolicy.automated.selfHeal", value = "true" },
    { name = "applications[0].syncPolicy.syncOptions[0]", value = "CreateNamespace=true" },
    # (optioneel) finalizer zodat ArgoCD resources opruimt bij delete
    { name = "applications[0].finalizers[0]", value = "resources-finalizer.argocd.argoproj.io" },
  ]
}


