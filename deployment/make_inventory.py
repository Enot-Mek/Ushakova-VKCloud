import json
import sys

cloud = json.load(sys.stdin)
gateway = cloud["public_ip"]
inventory = {
    "all": {
        "vars": {
            "ansible_user": "ubuntu",
            "public_ip": gateway,
            "admin_cidr": cloud["admin_cidr"],
            "gateway_private_ip": cloud["gateway_ip"],
            "db_host": cloud["db_host"],
            "db_name": cloud["db_name"],
            "db_user": cloud["db_user"],
        },
        "children": {
            "edge": {"hosts": {"gateway": {"ansible_host": gateway}}},
            "apps": {
                "vars": {"ansible_ssh_common_args": f"-o ProxyJump=ubuntu@{gateway}"},
                "hosts": {
                    node: {"ansible_host": address}
                    for node, address in cloud["app_ips"].items()
                },
            },
        },
    },
}
json.dump(inventory, sys.stdout, indent=2)
print()
