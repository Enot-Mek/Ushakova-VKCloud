terraform {
  required_version = ">= 1.5"
  required_providers {
    vkcs = {
      source  = "vk-cs/vkcs"
      version = "0.19.1"
    }
  }
}

provider "vkcs" {
  project_id       = var.project_id
  auth_url         = "https://infra.mail.ru:35357/v3/"
  region           = var.region
  user_domain_name = var.user_domain_name
}

locals {
  nodes = {
    gateway = { zone = "GZ1", ip = "10.67.30.10", group = "edge" }
    web-a   = { zone = "ME1", ip = "10.67.30.21", group = "web" }
    web-b   = { zone = "MS1", ip = "10.67.30.22", group = "web" }
  }
  ingress = {
    web_http  = { group = "edge", port = 80, source = "0.0.0.0/0" }
    web_https = { group = "edge", port = 443, source = "0.0.0.0/0" }
    admin     = { group = "edge", port = 22, source = var.admin_cidr }
    jump      = { group = "web", port = 22, source = "${local.nodes.gateway.ip}/32" }
    upstream  = { group = "web", port = 80, source = "${local.nodes.gateway.ip}/32" }
    mysql_a   = { group = "db", port = 3306, source = "${local.nodes.web-a.ip}/32" }
    mysql_b   = { group = "db", port = 3306, source = "${local.nodes.web-b.ip}/32" }
  }
}

data "vkcs_networking_network" "public" {
  name     = var.external_network
  external = true
}

resource "vkcs_networking_network" "private" {
  name = "ushakova-service-net"
}

resource "vkcs_networking_subnet" "private" {
  name            = "ushakova-service-subnet"
  network_id      = vkcs_networking_network.private.id
  cidr            = "10.67.30.0/24"
  enable_dhcp     = true
  dns_nameservers = ["1.1.1.1", "8.8.8.8"]
}

resource "vkcs_networking_router" "outbound" {
  name                = "ushakova-egress"
  external_network_id = data.vkcs_networking_network.public.id
}

resource "vkcs_networking_router_interface" "private" {
  router_id = vkcs_networking_router.outbound.id
  subnet_id = vkcs_networking_subnet.private.id
}

resource "vkcs_networking_secgroup" "tier" {
  for_each = toset(["edge", "web", "db"])
  name     = "ushakova-${each.key}"
}

resource "vkcs_networking_secgroup_rule" "ingress" {
  for_each          = local.ingress
  security_group_id = vkcs_networking_secgroup.tier[each.value.group].id
  direction         = "ingress"
  protocol          = "tcp"
  port_range_min    = each.value.port
  port_range_max    = each.value.port
  remote_ip_prefix  = each.value.source
}

data "vkcs_compute_flavor" "web" {
  name = var.vm_flavor
}

resource "vkcs_compute_keypair" "operator" {
  name       = "ushakova-operator"
  public_key = var.ssh_public_key
}

resource "vkcs_networking_port" "node" {
  for_each           = local.nodes
  name               = "ushakova-${each.key}"
  network_id         = vkcs_networking_network.private.id
  security_group_ids = [vkcs_networking_secgroup.tier[each.value.group].id]
  fixed_ip {
    subnet_id  = vkcs_networking_subnet.private.id
    ip_address = each.value.ip
  }
}

resource "vkcs_compute_instance" "node" {
  for_each          = local.nodes
  name              = "Ubuntu-${each.key}-Ushakova"
  availability_zone = each.value.zone
  flavor_id         = data.vkcs_compute_flavor.web.id
  key_pair          = vkcs_compute_keypair.operator.name
  block_device {
    uuid                  = var.image_id
    source_type           = "image"
    destination_type      = "volume"
    volume_size           = 20
    volume_type           = "ceph-ssd"
    boot_index            = 0
    delete_on_termination = true
  }
  network {
    port = vkcs_networking_port.node[each.key].id
  }
  depends_on = [vkcs_networking_router_interface.private]
}

resource "vkcs_networking_floatingip" "gateway" {
  pool       = var.external_network
  port_id    = vkcs_networking_port.node["gateway"].id
  depends_on = [vkcs_networking_router_interface.private]
}
