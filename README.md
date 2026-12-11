# Portainer CE для Stvor

Проект устанавливает Portainer CE 2.45.5 LTS на робота с Docker Engine. После входа в интерфейсе уже есть окружение `primary` с контейнерами этого робота. Релиз проекта — `1.0.0`, варианты — Linux `amd64` и `arm64`. Нужен агент Stvor от `5.13.0`.

## Публикация вручную

1. Создайте проект в Stvor со слагом `portainer`. На вкладке «Публикация» выдайте личный ключ проекта.
2. Клонируйте этот репозиторий. На машине для публикации нужны Linux, Bash, Make, Git, jq, curl, GNU coreutils и Skopeo, а также доступ к Docker Hub, порталу и его реестру. Для `make check` нужны ещё Docker Compose и ShellCheck.
3. Из корня репозитория запустите в Bash следующие команды. Введите ключ при запросе. Если слаг отличается, передайте свой через `STVOR_STACK`.

```bash
export STVOR_URL=https://stvor.example.com  # замените на адрес своего портала
export STVOR_STACK=portainer
read -rsp 'Ключ публикации Stvor: ' STVOR_STACK_KEY && echo
export STVOR_STACK_KEY
make publish
unset STVOR_STACK_KEY
```

Команда копирует два официальных манифеста Portainer и их слои в `registry.<домен>/projects/<слаг>/portainer`, сохраняя исходные digest. Затем штатный скрипт Stvor регистрирует оба варианта релиза. При обрыве связи повторите публикацию из того же коммита с тем же слагом. Для портала с собственным центром сертификации настройте доверие к нему для curl и Skopeo.

Для предварительной проверки есть две отдельные команды:

```bash
make check   # ShellCheck, оба варианта Compose, контрольные суммы и самопроверка скрипта Stvor
make render  # только подготовить dist/amd64 и dist/arm64, без ключа и сети
```

## Назначение роботу

Выберите релиз в Stvor и в параметрах робота задайте:

| Поле | Значение |
|---|---|
| `PORTAINER_HTTPS_PORT` | Свободный TCP-порт от 1 до 65535, по умолчанию `9443`. Публикуется на всех IPv4-интерфейсах робота. |
| `admin_password` | Обязательный секрет с отдельным для этого робота начальным паролем администратора. Используйте длинный случайный пароль. |

После установки откройте `https://<IP-робота>:<PORTAINER_HTTPS_PORT>` и войдите как `admin`. Portainer при первом запуске создаёт самоподписанный сертификат. При внешнем порте `19443` контейнер по-прежнему принимает HTTPS на `9443`. Единственный опубликованный порт — HTTPS.

Portainer получает административный доступ к Docker робота через `/var/run/docker.sock`. Ограничьте сетевой доступ к выбранному порту доверенной сетью администраторов. Учётные записи, настройки и сертификат хранятся в именованном томе `portainer-data`, смонтированном в `/data`. Начальный пароль читается из файла секрета при создании учётной записи. Для уже созданной учётной записи меняйте пароль в самом Portainer.

## Состав релиза

- [release/compose.release.yaml](release/compose.release.yaml) задаёт сервис, том, сокет и публикацию HTTPS.
- [release/parameters.yaml](release/parameters.yaml) описывает поля формы назначения.
- [release/upstream.json](release/upstream.json) фиксирует версию Portainer и digest манифеста каждой архитектуры.
- [scripts/release.sh](scripts/release.sh) готовит файлы релиза и выполняет ручную публикацию.
- [stvor-stack-publish.sh](stvor-stack-publish.sh) — скрипт публикации из примера Stvor. При обновлении контракта скачайте актуальную версию во вкладке «Публикация» проекта.

[Официальный выпуск Portainer CE 2.45.5](https://github.com/portainer/portainer/releases/tag/2.45.5) · [Установка Portainer на Docker](https://docs.portainer.io/start/install-ce/server/docker/linux) · [Исходный пример проекта Stvor](https://github.com/iamletenkov/stvor-stack-example)
