data "vkcs_compute_flavor" "database" {
  name = var.db_flavor
}

resource "vkcs_db_instance" "mysql" {
  name                = "ushakova-mysql"
  availability_zone   = var.db_zone
  flavor_id           = data.vkcs_compute_flavor.database.id
  size                = var.db_disk_gb
  volume_type         = "ceph-ssd"
  floating_ip_enabled = false
  datastore {
    type    = "mysql"
    version = "8.0"
  }
  network {
    uuid            = vkcs_networking_network.private.id
    subnet_id       = vkcs_networking_subnet.private.id
    security_groups = [vkcs_networking_secgroup.tier["db"].id]
  }
  depends_on = [vkcs_networking_router_interface.private]
}

resource "vkcs_db_database" "service" {
  dbms_id = vkcs_db_instance.mysql.id
  name    = "service_board"
  charset = "utf8mb4"
}

resource "vkcs_db_user" "service" {
  dbms_id   = vkcs_db_instance.mysql.id
  name      = "board_writer"
  password  = var.db_password
  databases = [vkcs_db_database.service.name]
}

output "deployment" {
  value = {
    public_ip  = vkcs_networking_floatingip.gateway.address
    admin_cidr = var.admin_cidr
    gateway_ip = local.nodes.gateway.ip
    app_ips    = { for name, node in local.nodes : name => node.ip if node.group == "web" }
    db_host    = one(vkcs_db_instance.mysql.ip)
    db_name    = vkcs_db_database.service.name
    db_user    = vkcs_db_user.service.name
  }
}
