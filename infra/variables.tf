variable "project_id" { type = string }
variable "image_id" { type = string }
variable "ssh_public_key" { type = string }
variable "vm_flavor" { type = string }
variable "db_flavor" { type = string }
variable "admin_cidr" {
  type = string
  validation {
    condition     = can(cidrnetmask(var.admin_cidr)) && endswith(var.admin_cidr, "/32")
    error_message = "Use the operator's public IPv4 address with /32."
  }
}
variable "db_password" {
  type      = string
  sensitive = true
}
variable "region" {
  type    = string
  default = "RegionOne"
}
variable "user_domain_name" {
  type    = string
  default = "service-users"
}
variable "external_network" {
  type    = string
  default = "ext-net"
}
variable "db_zone" {
  type    = string
  default = "GZ1"
}
variable "db_disk_gb" {
  type    = number
  default = 10
}
