# Конвергентная инфраструктура VK Cloud — Ушакова Марина

Terraform описывает три ВМ Ubuntu 22.04 в зонах **GZ1**, **ME1** и **MS1**, управляемую MySQL 8.0, частную сеть и правила доступа. Ansible настраивает SSH, UFW и fail2ban, клонирует [simple-webapp-flask](https://github.com/mmumshad/simple-webapp-flask) и разворачивает расширенное Flask-приложение «Доска заметок». HAProxy распределяет запросы между двумя приложениями и проверяет их доступность и соединение с общей БД.

```mermaid
flowchart TB
    client["Пользователь"] -->|"HTTPS 443"| proxy["HAProxy · GZ1"]
    proxy -->|"HTTP 80; /health"| app1["Flask web-a · ME1"]
    proxy -->|"HTTP 80; /health"| app2["Flask web-b · MS1"]
    app1 -->|"MySQL 3306"| db["Managed MySQL 8.0"]
    app2 -->|"MySQL 3306"| db
```

| Компонент | Частный адрес | Правила входящего доступа |
| --- | --- | --- |
| HAProxy | `10.67.30.10` | 80, 443 от клиентов; SSH 22 только с адреса администратора |
| web-a | `10.67.30.21` | 22, 80 только от HAProxy |
| web-b | `10.67.30.22` | 22, 80 только от HAProxy |
| MySQL 8.0 | Выдаёт VK Cloud | 3306 только от web-a и web-b |

Публичный IP получает только HAProxy. Параметры класса MySQL и объёма диска задаются в `infra/variables.tf` и `infra/account.auto.tfvars`. Terraform создаёт БД `service_board` и пользователя `board_writer`. При отказе одного web-сервера HAProxy переключается на второй; один HAProxy и один экземпляр MySQL остаются одиночными точками отказа в этом учебном стенде.

## Состав репозитория

| Путь | Назначение |
| --- | --- |
| `infra/` | Terraform: сеть, три ВМ, Security Groups, MySQL, БД и пользователь |
| `deployment/roles/hardening/` | Обновления безопасности, SSH только по ключу, UFW и fail2ban |
| `deployment/roles/app/` | Клонирование закреплённого upstream, Gunicorn, MySQL и служба systemd |
| `deployment/roles/haproxy/` | Балансировка roundrobin, проверка `/health`, HTTPS и продление сертификата |
| `service/` | Исходный код расширенного приложения, форма и зависимости |

## Подготовка

Нужны Terraform, Ansible, Python 3 и SSH на управляющем Linux-компьютере. Задайте SSH-ключ и реквизиты сервисного пользователя текущего проекта VK Cloud. Проверьте UUID образа Ubuntu 22.04, поддерживаемые flavor, зону MySQL, имя внешней сети и доступность биллинга. Укажите публичный адрес администратора как IPv4 `/32`. Три ВМ и MySQL оплачиваются отдельно по тарифам облака.

```bash
cp infra/account.tfvars.example infra/account.auto.tfvars
ansible-galaxy collection install -r deployment/requirements.yml
ansible-vault create deployment/vault.yml
```

Заполните `infra/account.auto.tfvars`, а в Vault задайте `vault_db_password: "длинный-случайный-пароль"`. Этот же пароль передайте Terraform через `TF_VAR_db_password`. Vault, пароль от Vault, OpenRC, реальный inventory, закрытые SSH-ключи и Terraform state **не публикуйте**: Terraform state может содержать пароль БД.

```bash
read -rsp 'MySQL password: ' TF_VAR_db_password
printf '\n'
export TF_VAR_db_password
terraform -chdir=infra init
terraform -chdir=infra fmt -check
terraform -chdir=infra validate
terraform -chdir=infra plan
terraform -chdir=infra apply
unset TF_VAR_db_password
terraform -chdir=infra output -json deployment | python3 deployment/make_inventory.py > deployment/inventory.json
ansible-inventory -i deployment/inventory.json --graph
ansible-playbook -i deployment/inventory.json deployment/site.yml --ask-vault-pass
```

Для авторизации провайдера задайте `OS_USERNAME` и `OS_PASSWORD` из сервисной учётной записи VK Cloud только в локальном окружении. Vault создайте заранее; `vault_db_password` должен совпасть с `TF_VAR_db_password`. В `deployment/inventory.json` адреса генерируются из реальных выходных значений Terraform. Вход к внутренним web-серверам идёт через HAProxy по SSH ProxyJump; до запуска playbook сверьте отпечатки SSH-ключей с консолью ВМ и загрузите закрытый ключ в `ssh-agent`.

## Приложение и TLS

Роль app клонирует закреплённый коммит исходного `simple-webapp-flask` и поверх него устанавливает исходники `service/`. Приложение обслуживает `/`, добавляет записи в MySQL и выводит имя web-сервера. `/health` проверяет таблицу в БД, поэтому HAProxy исключает сервер при недоступности приложения или MySQL. Пароль хранится в Ansible Vault; на ВМ Ansible создаёт конфигурацию с правами `0600`.

При первом запуске HAProxy получает временный самоподписанный сертификат, после чего Certbot выпускает доверенный сертификат Let's Encrypt **для публичного IP**. Домен для этого не требуется. Порт 80 обслуживает проверку HTTP-01 через локальный ACME-сервис; остальной HTTP перенаправляется на HTTPS. Продление короткоживущего IP-сертификата проверяет таймер systemd дважды в день и загружает новый сертификат без остановки HAProxy. [Описание механизма Let's Encrypt](https://letsencrypt.org/2026/03/11/shorter-certs-certbot/).

## Проверка после применения

Откройте `https://PUBLIC_IP/`, добавьте заметку и обновите страницу несколько раз: имя сервера должно чередоваться, а заметка сохраняться в общей MySQL.

```bash
curl -fsSI http://PUBLIC_IP/
for i in 1 2 3 4; do curl -fsS https://PUBLIC_IP/health; done
openssl s_client -connect PUBLIC_IP:443 -verify_ip PUBLIC_IP -verify_return_error
```

Для проверки переключения остановите `service-board` на одном web-сервере, дождитесь исключения из проверки HAProxy и повторите запросы; затем снова запустите службу. Результаты реального запуска и доступность HTTPS подтвердите после применения в VK Cloud.

## Источники

- [VK Cloud Terraform provider](https://registry.terraform.io/providers/vk-cs/vkcs/latest/docs)
- [Ansible](https://docs.ansible.com/projects/ansible/latest/)
- [Исходное Flask-приложение](https://github.com/mmumshad/simple-webapp-flask/tree/9cbf47d743437b09750fcb16548a382d2a3e37c1)
- [Let's Encrypt: сертификаты для IP](https://letsencrypt.org/2026/03/11/shorter-certs-certbot/)
