# PaaS + IaaS VK Cloud — проект Ушаковой Марины

В этой работе я подготовила проект сайта для VK Cloud: описала в Terraform сеть, три виртуальные машины и MySQL 8.0, а в Ansible — настройку серверов, защиту SSH, запуск приложения и HAProxy. Я разделила серверы по трём зонам доступности и оставила публичный IP только у HAProxy.

Для демонстрации я сделала приложение «Доска заметок». В нём можно добавить заметку и увидеть, какой сервер обработал запрос. Оба сервера приложения используют одну базу MySQL, поэтому заметки должны оставаться доступными при переключении между ними.

## Как устроен проект

```mermaid
flowchart TB
    client["Пользователь"] -->|"HTTPS"| proxy["HAProxy · зона GZ1"]
    proxy -->|"HTTP и проверка /health"| app1["Сайт web-a · зона ME1"]
    proxy -->|"HTTP и проверка /health"| app2["Сайт web-b · зона MS1"]
    app1 -->|"MySQL 3306"| db["Общая база MySQL 8.0"]
    app2 -->|"MySQL 3306"| db
```

| Сервер | Частный адрес | Задача |
| --- | --- | --- |
| HAProxy | `10.67.30.10` | Принимает запросы и распределяет их между двумя серверами сайта |
| web-a | `10.67.30.21` | Запускает Flask-приложение |
| web-b | `10.67.30.22` | Запускает такую же копию приложения |
| MySQL 8.0 | Адрес назначает VK Cloud | Хранит заметки в общей базе `service_board` |

Я оставила серверы приложения и базу в частной сети: посетители обращаются только к HAProxy. В его конфигурации я предусмотрела проверку обоих серверов сайта и переключение запросов на доступный сервер. По условию задания я описала по одному HAProxy и экземпляру MySQL, поэтому после развёртывания отказ любого из них остановит сайт.

## Что сделано в репозитории

| Путь | Что там находится |
| --- | --- |
| `infra/` | Terraform для трёх ВМ в разных зонах, сети, правил доступа, MySQL, базы и пользователя |
| `service/` | Мой код сайта, HTML-страница с заметками и зависимости Python |
| `deployment/site.yml` | Основной файл запуска Ansible |
| `deployment/roles/hardening/` | Настройка SSH по ключам, UFW и fail2ban |
| `deployment/roles/app/` | Загрузка исходного Flask-проекта, установка моей версии сайта и запуск Gunicorn |
| `deployment/roles/haproxy/` | Балансировка, проверка серверов, HTTPS и обновление сертификата |
| `deployment/make_inventory.py` | Создание списка серверов по адресам из Terraform |

В роли приложения я использовала [simple-webapp-flask](https://github.com/mmumshad/simple-webapp-flask) как исходную основу: Ansible клонирует его закреплённую версию и устанавливает поверх неё мою «Доску заметок» из `service/`. В коде я добавила работу с MySQL и создание таблицы заметок при запуске. В Terraform отдельно описала базу `service_board` и пользователя `board_writer`.

Я ограничила соединения между серверами: посетителям доступны только порты 80 и 443 у HAProxy, а SSH к нему — только с IP администратора. К серверам сайта HAProxy обращается по порту 80; управляющий компьютер подключается к ним по SSH через машину HAProxy. Порт 3306 у MySQL открыт только для двух серверов приложения. Для дополнительной защиты я настроила UFW, отключила вход по паролю и добавила fail2ban.

## Как я выполняла работу

Сначала я описала сеть, три ВМ и управляемую MySQL в Terraform. Для машин выбрала разные зоны, назначила им частные адреса и отдельно задала правила доступа. Базу и пользователя приложения добавила в манифест, чтобы их не приходилось создавать вручную.

Затем я разделила настройку серверов на три роли Ansible. Общая роль отвечает за доступ по SSH и защиту от перебора паролей. Роль приложения устанавливает пакеты, получает исходный Flask-проект и запускает мою версию сайта как службу. Третья роль настраивает HAProxy, проверку /health и получение сертификата. Адреса для Ansible берутся из вывода Terraform с помощью make_inventory.py, поэтому список машин не нужно переносить вручную.

В конце я проверила формат и структуру Terraform, синтаксис Python и скрипта обновления сертификата, а также работу генератора списка серверов на тестовых адресах. Конкретные результаты записала ниже.

## Как развернуть

Для повторения нужен работающий аккаунт VK Cloud с доступным балансом, компьютер с Linux, Terraform, Ansible, Python 3 и SSH-ключ. Облачные виртуальные машины и MySQL являются платными ресурсами.

### 1. Подготовить настройки

Скопируйте пример и заполните `infra/account.auto.tfvars`: ID проекта VK Cloud, образ Ubuntu 22.04, типы ВМ и MySQL, публичный SSH-ключ и свой публичный IP с маской `/32`. Имена типов машин и внешней сети должны существовать в выбранном проекте.

```bash
cp infra/account.tfvars.example infra/account.auto.tfvars
ansible-galaxy collection install -r deployment/requirements.yml
ansible-vault create deployment/vault.yml
```

При создании зашифрованного файла `deployment/vault.yml` задайте в нём `vault_db_password` по образцу `deployment/vault.yml.example`. Укажите длинный случайный пароль. Для Terraform используйте тот же пароль; передавать его нужно через переменную окружения, а не записывать в Git. Данные сервисного пользователя VK Cloud также задаются только локально:

```bash
read -rp 'Логин VK Cloud: ' OS_USERNAME
read -rsp 'Пароль VK Cloud: ' OS_PASSWORD
printf '\n'
export OS_USERNAME OS_PASSWORD
```

### 2. Создать облачные ресурсы

```bash
read -rsp 'Пароль пользователя MySQL: ' TF_VAR_db_password
printf '\n'
export TF_VAR_db_password
terraform -chdir=infra init
terraform -chdir=infra fmt -check
terraform -chdir=infra validate
terraform -chdir=infra plan -out=deploy.tfplan
terraform -chdir=infra show deploy.tfplan
terraform -chdir=infra apply deploy.tfplan
unset TF_VAR_db_password OS_USERNAME OS_PASSWORD
```

Перед `apply` проверьте список создаваемых ресурсов в плане. После применения Terraform выдаст публичный IP HAProxy и частные адреса остальных компонентов.

### 3. Настроить серверы через Ansible

Проверьте отпечатки SSH-ключей созданных серверов и загрузите свой закрытый ключ в `ssh-agent`. Список серверов для Ansible строится из фактического вывода Terraform; к внутренним машинам он подключается через HAProxy.

```bash
terraform -chdir=infra output -json deployment | python3 deployment/make_inventory.py > deployment/inventory.json
ansible-inventory -i deployment/inventory.json --graph
ansible-playbook -i deployment/inventory.json deployment/site.yml --ask-vault-pass
```

Роль HAProxy настраивает распределение запросов по очереди и проверяет путь `/health` на обоих серверах. Для HTTPS Certbot выпускает сертификат Let's Encrypt на публичный IP HAProxy — отдельный домен не нужен. Таймер проверяет необходимость продления сертификата дважды в день. Порт 80 также используется для подтверждения владения IP при выпуске сертификата.

## Проверки, которые я выполнила

Я запустила проверки в папке проекта до развёртывания облачных ресурсов:

| Проверка | Результат |
| --- | --- |
| `terraform -chdir=infra fmt -check` | Форматирование манифестов прошло проверку |
| `terraform -chdir=infra validate` | Terraform вывел `Success! The configuration is valid.` |
| Разбор двух Python-файлов через `ast.parse` | Оба файла прошли проверку синтаксиса |
| `sh -n deployment/roles/haproxy/files/update-haproxy-cert` | Ошибок синтаксиса не обнаружено |
| Запуск `deployment/make_inventory.py` с тестовым JSON | В результате оказались оба адреса приложений, адрес БД и подключение к внутренним машинам через HAProxy |

## Что проверить после запуска в VK Cloud

Подставьте вместо `PUBLIC_IP` публичный адрес, который выдаст Terraform:

```bash
curl -I http://PUBLIC_IP/
curl https://PUBLIC_IP/health
```

| Действие | Ожидаемый результат |
| --- | --- |
| Открыть `http://PUBLIC_IP/` | Перенаправление на HTTPS |
| Открыть `https://PUBLIC_IP/health` | Ответ `status: ok`, если сайт и MySQL работают |
| Несколько раз открыть `https://PUBLIC_IP/` | Запросы обрабатывают оба сервера сайта |
| Добавить заметку и обновить страницу | Заметка остаётся в общей MySQL |
| Остановить приложение на одном сервере | Второй сервер продолжает отвечать |

После проверки остановленную службу `service-board` нужно снова запустить.

## Хранение паролей и состояние проверки

Настоящие пароли, закрытые SSH-ключи, файл `deployment/vault.yml` и состояние Terraform я не добавляла в Git. Для пароля приложения предусмотрела зашифрованный Ansible Vault; на сервере Ansible создаёт файл настроек, доступный только администратору ОС. Terraform state тоже нельзя публиковать: в нём может оказаться пароль базы.


## Источники

- [Документация провайдера VK Cloud для Terraform](https://registry.terraform.io/providers/vk-cs/vkcs/latest/docs)
- [Документация Ansible](https://docs.ansible.com/projects/ansible/latest/)
- [Исходное Flask-приложение](https://github.com/mmumshad/simple-webapp-flask/tree/9cbf47d743437b09750fcb16548a382d2a3e37c1)
- [Let's Encrypt: сертификаты для IP](https://letsencrypt.org/2026/03/11/shorter-certs-certbot/)
