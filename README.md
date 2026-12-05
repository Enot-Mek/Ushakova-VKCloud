# Веб-приложение в VK Cloud — проект Ушаковой Марины

Цель работы — подготовить сайт, который работает на двух серверах в VK Cloud. Terraform описывает облачные ресурсы: сеть, три виртуальные машины и MySQL 8.0. Ansible описывает настройку этих машин: защиту SSH, запуск приложения и работу HAProxy.

Готовый сайт называется «Доска заметок». Пользователь добавляет заметку, а сайт показывает, какой сервер обработал запрос. Заметки хранятся в общей базе MySQL, поэтому при переходе между серверами они не пропадают.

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

Публичный IP получает только HAProxy. Оба сервера приложения и база работают в частной сети. Если один из серверов сайта перестаёт отвечать, HAProxy направляет запросы на второй. В проекте по одному HAProxy и экземпляру MySQL: отказ любого из них остановит весь сайт.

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

За основу роли приложения взят [simple-webapp-flask](https://github.com/mmumshad/simple-webapp-flask). Ansible клонирует закреплённую версию этого проекта и устанавливает поверх неё код из папки `service/`. Приложение само создаёт таблицу для заметок при запуске. Terraform отдельно создаёт базу `service_board` и пользователя `board_writer`.

Доступ между частями проекта ограничен: посетители подключаются к HAProxy по 80 и 443; SSH к нему разрешён только с адреса администратора. HAProxy обращается к серверам сайта по порту 80, а управляющий компьютер подключается к ним по SSH через машину HAProxy. К MySQL по 3306 могут обращаться только два сервера приложения. Эти правила описаны и на уровне сети VK Cloud, и через UFW на виртуальных машинах. Парольный вход по SSH отключён; от перебора ключей и учётных записей защищает fail2ban.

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

## Проверка после запуска

Подставьте вместо `PUBLIC_IP` публичный адрес, который выдал Terraform:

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

В Git нет настоящих паролей, закрытых SSH-ключей, файла `deployment/vault.yml` и состояния Terraform. Пароль приложения задаётся через зашифрованный Ansible Vault; на сервере Ansible создаёт файл настроек с доступом только для администратора ОС. Terraform state может содержать пароль базы, поэтому его нельзя публиковать.

Исходный код и файлы настройки подготовлены. Локально проверены синтаксис Python и конфигурация Terraform командами `terraform fmt -check` и `terraform validate`. Команды и результаты в разделе выше описывают **проверку после запуска**: в VK Cloud этот вариант пока не развёрнут, поэтому работа сайта, сертификата и переключения серверов в облаке ещё не подтверждена.

## Источники

- [Документация провайдера VK Cloud для Terraform](https://registry.terraform.io/providers/vk-cs/vkcs/latest/docs)
- [Документация Ansible](https://docs.ansible.com/projects/ansible/latest/)
- [Исходное Flask-приложение](https://github.com/mmumshad/simple-webapp-flask/tree/9cbf47d743437b09750fcb16548a382d2a3e37c1)
- [Let's Encrypt: сертификаты для IP](https://letsencrypt.org/2026/03/11/shorter-certs-certbot/)
