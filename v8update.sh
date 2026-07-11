#!/usr/bin/env bash
# ==============================================================================
# v8update.sh - Автоматическое обновление платформы 1С:Предприятие на Linux
# ==============================================================================
# Описание: Скрипт обновляет платформу 1С, регистрирует службы, обновляет
# конфигурацию Apache, устанавливает тонкие клиенты и копирует дистрибутивы на вебсервер.
#
# ВАЖНО: Требует прав root. Перед запуском убедитесь, что дистрибутивы
# находятся в указанной директории. 
# Например, /opt/setup/8.3.27.1936/setup-full-8.3.27.1936-x86_64.run
# Скрипт поддерживает автоматический откат при критических ошибках. 
# Файлы setup-full-8.X.X.x-x86_64.run и all-clients-distr-8.X.X.X-x86_64.run
# должны быть исполняемыми
#
# Использование:
# С переменными по умолчанию (замените на свои перед запуском)
#   sudo ./v8update.sh
# С переменными в строке запуска
#   sudo V8OLD=8.3.25.1234 V8NEW=8.3.27.1234 DIR_SETUP=/opt/setup APACHE_CONF=/etc/apache2/conf.1c/base.conf ./v8update.sh
#
# ==============================================================================

set -euo pipefail

# Параметры обновления
V8OLD="${V8OLD:-8.3.27.1936}"
V8NEW="${V8NEW:-8.3.27.1989}"
DIR_SETUP="${DIR_SETUP:-/opt/setup}"
APACHE_CONF="${APACHE_CONF:-/etc/apache2/conf.1c/base.conf}" # файл конфигурации Apache, где прописано расширение вебсервера 1С
WSDISTR="${WSDISTR:-/var/www/1C/distr/}" # папка на вебсервере для раздачи дистрибутивов тонких клиентов на рабочие места

LOGFILE="/var/log/v8update.log"

# Лог и вывод сообщений
log_run_header() {
    local ts
    ts=$(date '+%Y-%m-%d %H:%M:%S')
    local border
    border=$(printf '%*s' 60 '' | tr ' ' '=')
    echo -e "\n$border\n[$ts] === ЗАПУСК v8update.sh ===\n$border" | tee -a "$LOGFILE"
}

log_run_footer() {
    local status="$1"
    local ts
    ts=$(date '+%Y-%m-%d %H:%M:%S')
    local border
    border=$(printf '%*s' 60 '' | tr ' ' '=')
    echo -e "\n$border\n[$ts] === РЕЗУЛЬТАТ: $status ===\n$border" | tee -a "$LOGFILE"
}

s_message() {
    local msg="$1"
    local ts
    ts=$(date '+%Y-%m-%d %H:%M:%S')
    echo -e "\n[$ts] $msg\n[$ts] $(echo "$msg" | sed 's/./-/g')" | tee -a "$LOGFILE"
}

# Если обновление упало, возвращаем старые службы.
ROLLBACK=false
trap 'if $ROLLBACK; then
    s_message "Критическая ошибка. Выполняется откат к версии $V8OLD..."
    systemctl enable "srv1cv8-$V8OLD@default.service" 2>/dev/null || true
    systemctl start "srv1cv8-$V8OLD@default.service" 2>/dev/null || true
    systemctl enable "ras-$V8OLD.service" 2>/dev/null || true
    systemctl start "ras-$V8OLD.service" 2>/dev/null || true
    s_message "Откат завершён. Проверьте статус служб."
fi' EXIT

#Информационное сообщение
log_run_header
s_message "Обновление платформы 1С с версии $V8OLD на $V8NEW"
s_message "Проверка окружения..."

# Проверка прав root
if [[ $EUID -ne 0 ]]; then
    s_message "ОШИБКА: Скрипт должен запускаться от root (sudo)."
    exit 1
fi

# Проверка наличия дистрибутивов
SETUP_FILE="$DIR_SETUP/$V8NEW/setup-full-$V8NEW-x86_64.run"
CLIENTS_FILE="$DIR_SETUP/$V8NEW/all-clients-distr-$V8NEW-x86_64.run"

if [[ ! -f "$SETUP_FILE" ]]; then
    s_message "ОШИБКА: Не найден дистрибутив платформы: $SETUP_FILE"
    exit 1
fi
if [[ ! -f "$CLIENTS_FILE" ]]; then
    s_message "ОШИБКА: Не найден дистрибутив клиентов: $CLIENTS_FILE"
    exit 1
fi

# Включаем откат перед началом критических изменений
ROLLBACK=true

#Останавливаем и удаляем из автозапуска старую службу
s_message "Остановка и удаление из автозапуска старой службы $V8OLD"
systemctl stop "srv1cv8-$V8OLD@default.service" 2>/dev/null || true
systemctl disable "srv1cv8-$V8OLD@default.service" 2>/dev/null || true

#Останавливаем RAS
s_message "Остановка и удаление из автозапуска службы RAS"
systemctl stop "ras-$V8OLD.service" 2>/dev/null || true
systemctl disable "ras-$V8OLD.service" 2>/dev/null || true

#Устанавливаем новую платформу
s_message "Установка новой платформы $V8NEW"
"$SETUP_FILE" --mode unattended --disable-components client_full --enable-components server,ru,server_admin,ws

#Регистрация службы
s_message "Регистрация службы $V8NEW"
systemctl link /opt/1cv8/x86_64/$V8NEW/srv1cv8-$V8NEW@.service
systemctl enable srv1cv8-$V8NEW@.service
systemctl start srv1cv8-$V8NEW@default.service
systemctl status srv1cv8-$V8NEW@default.service

#Регистрация службы администрирования
s_message "Регистрация службы RAS версии $V8NEW"
systemctl link /opt/1cv8/x86_64/$V8NEW/ras-$V8NEW.service
systemctl enable ras-$V8NEW.service
systemctl start ras-$V8NEW.service
systemctl status ras-$V8NEW.service

#Замена вебрасширения в Apache
s_message "Замена параметров запуска Apache"
if [[ -f "$APACHE_CONF" ]]; then
    cp "$APACHE_CONF" "${APACHE_CONF}.bak.$(date +%Y%m%d%H%M%S)"
    sed -i "s/\b$V8OLD\b/$V8NEW/g" "$APACHE_CONF"
    s_message "Конфигурация Apache обновлена. Бэкап: ${APACHE_CONF}.bak.*"
else
    s_message "Файл $APACHE_CONF не найден. Пропускаем обновление Apache."
fi

#Установка клиентов
s_message "Установка тонких клиентов"
"$CLIENTS_FILE" --mode unattended

#Копирование дистрибутивов тонких клиентов
s_message "Копирование дистрибутивов тонких клиентов"
mkdir -p $WSDISTR
cp -a "/opt/1cv8/x86_64/$V8NEW/distr/." $WSDISTR

#Перезапуск Apache и Nginx
s_message "Перезапуск вебсерверов"
systemctl restart apache2
systemctl restart nginx

ROLLBACK=false
s_message "Установка завершена"
log_run_footer "SUCCESS"

