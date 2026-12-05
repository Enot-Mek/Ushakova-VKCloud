# Проект VK Cloud — Ушакова Марина

Я подготовила проект для запуска небольшого сайта в VK Cloud. Terraform создаёт серверы, сеть и базу данных. Ansible устанавливает нужные программы и настраивает серверы.

В задании это названо *конвергентной инфраструктурой*: серверы, сеть, база и приложение описаны вместе. В этом README я просто называю всё **проектом**.

## Как устроен сайт

```mermaid
flowchart TB
    visitor["Посетитель сайта"] -->|"HTTPS"| proxy["HAProxy: принимает запросы"]
    proxy -->|"по очереди"| web1["Сервер приложения 1"]
    proxy -->|"по очереди"| web2["Сервер приложения 2"]
    web1 --> db["Общая база MySQL"]
    web2 --> db
```

Terraform создаёт три виртуальные машины Ubuntu 22.04: HAProxy в зоне GZ1, сервер приложения `web-a` в ME1 и `web-b` в MS1. MySQL 8.0 создаётся отдельно как облачная база данных. У HAProxy есть публичный IP. Оба сервера приложения и база используют частные адреса.

Приложение «Доска заметок» показывает, какой из двух серверов обработал запрос. Заметки хранятся в одной базе, поэтому они видны при переключении между серверами. HAProxy проверяет адрес `/health`: если один сервер приложения не отвечает, запросы идут на другой.

## Что находится в репозитории

| Папка или файл | Для чего нужен |
| --- | --- |
| `infra/` | Terraform создаёт три ВМ, сеть, правила доступа, MySQL, базу и пользователя |
| `service/` | Код сайта, страница с заметками и список библиотек Python |
| `deployment/site.yml` | Главный файл для запуска Ansible |
| `deployment/roles/hardening/` | Защита SSH, UFW и fail2ban |
| `deployment/roles/app/` | Загрузка исходного Flask-проекта, установка нашего сайта и запуск службы |
| `deployment/roles/haproxy/` | Балансировка, проверка серверов и HTTPS |
| `deployment/make_inventory.py` | Получает адреса серверов из результатов Terraform |

Роль приложения клонирует закреплённую версию [simple-webapp-flask](https://github.com/mmumshad/simple-webapp-flask), а затем помещает на сервер мои файлы из `service/`. Приложение запускается через Gunicorn и подключается к MySQL.

## Доступ между серверами

| Откуда | Куда | Разрешённый порт |
| --- | --- | --- |
| Посетители | HAProxy | 80, 443 |
| Администратор со своего IP | HAProxy | 22 |
| HAProxy | Два сервера приложения | 22, 80 |
| Два сервера приложения | MySQL | 3306 |

Правила задаются в Terraform и дополнительно на ВМ через UFW. Вход по SSH с паролем отключён: используются ключи. Fail2ban блокирует повторные неудачные попытки входа.

## Как запустить

Для запуска нужны работающий проект VK Cloud с доступным балансом, Linux-компьютер с Terraform, Ansible и SSH, а также ключ SSH. Создание трёх ВМ и MySQL расходует деньги на облачном счёте.

1. Скопируйте пример настроек и заполните файл `infra/account.auto.tfvars` своими данными: ID проекта, образом Ubuntu 22.04, типами ВМ и MySQL, публичным SSH-ключом и своим IP с `/32`.

   ```bash
   cp infra/account.tfvars.example infra/account.auto.tfvars
   ```

2. Настройте доступ Terraform к VK Cloud через переменные окружения `OS_USERNAME` и `OS_PASSWORD` сервисного пользователя. Установите нужный модуль Ansible и создайте зашифрованный файл для пароля базы:

   ```bash
   ansible-galaxy collection install -r deployment/requirements.yml
   ansible-vault create deployment/vault.yml
   ```

   Содержимое Vault заполняется по образцу `deployment/vault.yml.example`. Пароль `vault_db_password` должен совпадать с паролем, который будет передан Terraform. Созданный файл `vault.yml` не добавляйте в Git.

3. Проверьте конфигурацию и создайте облачные ресурсы:

   ```bash
   read -rsp 'Пароль пользователя MySQL: ' TF_VAR_db_password
   printf '\n'
   export TF_VAR_db_password
   terraform -chdir=infra init
   terraform -chdir=infra validate
   terraform -chdir=infra plan
   terraform -chdir=infra apply
   unset TF_VAR_db_password
   ```

   Сначала просмотрите план Terraform. При запуске `apply` на счёте VK Cloud начнут появляться платные ресурсы.

4. Создайте список серверов для Ansible по фактическим адресам из Terraform. Перед подключением проверьте SSH-ключи серверов и загрузите свой закрытый ключ в `ssh-agent`.

   ```bash
   terraform -chdir=infra output -json deployment | python3 deployment/make_inventory.py > deployment/inventory.json
   ansible-inventory -i deployment/inventory.json --graph
   ansible-playbook -i deployment/inventory.json deployment/site.yml --ask-vault-pass
   ```

Ansible устанавливает приложение, HAProxy и защиту ОС. Для HAProxy Certbot выпускает сертификат Let's Encrypt на **публичный IP**, даже если своего домена нет. Сначала используется временный сертификат; после проверки через порт 80 он заменяется доверенным. Проверка продления запускается автоматически дважды в день.

## Как проверить результат

Подставьте публичный адрес HAProxy вместо `PUBLIC_IP`.

```bash
curl -I http://PUBLIC_IP/
curl https://PUBLIC_IP/health
```

Первый запрос должен перенаправить на HTTPS, второй — сообщить, что сайт и база доступны. Откройте `https://PUBLIC_IP/`, добавьте заметку и обновите страницу несколько раз: надпись с сервером должна меняться, а заметка сохраняться. Для проверки переключения остановите службу `service-board` на одном сервере приложения, повторите запросы и запустите службу обратно.

## Что проверено и что осталось

**В репозитории есть исходники для всех пунктов задания.** Я проверила синтаксис Python, а также `terraform fmt -check` и `terraform validate`. В репозитории нет действующих паролей, ключей, реального файла Vault и Terraform state.

**Развёртывание в VK Cloud пока не выполнялось.** Поэтому созданные ВМ, доступность MySQL, работа Ansible, выпуск сертификата и переключение между серверами ещё нужно проверить после `terraform apply` и `ansible-playbook`. Также здесь только один HAProxy и один экземпляр MySQL: отказ любого из них остановит весь сайт.

## Источники

- [VK Cloud: провайдер Terraform](https://registry.terraform.io/providers/vk-cs/vkcs/latest/docs)
- [Ansible](https://docs.ansible.com/projects/ansible/latest/)
- [Исходное Flask-приложение](https://github.com/mmumshad/simple-webapp-flask/tree/9cbf47d743437b09750fcb16548a382d2a3e37c1)
- [Let's Encrypt: сертификаты для IP](https://letsencrypt.org/2026/03/11/shorter-certs-certbot/)
