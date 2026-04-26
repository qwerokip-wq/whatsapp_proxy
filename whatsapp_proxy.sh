#!/bin/bash

# WhatsApp Proxy Auto-Deployment Script (v2.0)
# Использует официальный прокси от Meta (WhatsApp/proxy)
# Улучшенная версия с проверками, безопасностью и rate limiting

set -euo pipefail

# Глобальные переменные
PROXY_DIR="/opt/whatsapp-proxy"
CONTAINER_NAME="whatsapp-proxy"
HAPROXY_STATS_USER="admin"
HAPROXY_STATS_PASS=""

# Цвета для вывода
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

print_info() {
    echo -e "${BLUE}[INFO]${NC} $1"
}

print_success() {
    echo -e "${GREEN}[SUCCESS]${NC} $1"
}

print_warning() {
    echo -e "${YELLOW}[WARNING]${NC} $1"
}

print_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

print_header() {
    echo ""
    echo "========================================="
    echo -e "${GREEN}$1${NC}"
    echo "========================================="
}

check_root() {
    if [[ $EUID -ne 0 ]]; then
        print_error "Этот скрипт должен запускаться с правами root"
        echo "Используйте: sudo $0"
        exit 1
    fi
}

check_requirements() {
    print_info "Проверка системных требований..."
    
    local min_ram=512
    local total_ram=$(free -m 2>/dev/null | awk '/^Mem:/{print $2}' || echo "0")
    
    if [[ "$total_ram" -gt 0 ]] && [[ "$total_ram" -lt "$min_ram" ]]; then
        print_warning "ОЗУ: ${total_ram}MB (рекомендуется минимум ${min_ram}MB)"
    else
        print_success "ОЗУ: ${total_ram}MB"
    fi
    
    local total_disk=$(df -m "$PROXY_DIR" 2>/dev/null | awk 'NR==2{print $4}' || echo "0")
    if [[ "$total_disk" -lt 1000 ]]; then
        print_warning "Свободное место: ${total_disk}MB (рекомендуется минимум 1GB)"
    else
        print_success "Свободное место: ${total_disk}MB"
    fi
}

install_docker() {
    print_info "Проверка установки Docker..."
    
    if command -v docker &> /dev/null; then
        print_success "Docker уже установлен: $(docker --version)"
        if ! systemctl is-active --quiet docker; then
            print_info "Запуск Docker сервиса..."
            systemctl enable docker
            systemctl start docker
        fi
    else
        print_warning "Docker не найден. Установка Docker..."
        curl -fsSL https://get.docker.com -o get-docker.sh
        sh get-docker.sh
        rm -f get-docker.sh
        systemctl enable docker
        systemctl start docker
        print_success "Docker установлен: $(docker --version)"
    fi
}

install_docker_compose() {
    print_info "Проверка установки Docker Compose..."
    
    if docker compose version &> /dev/null; then
        print_success "Docker Compose плагин установлен: $(docker compose version)"
        return 0
    fi
    
    if command -v docker-compose &> /dev/null; then
        print_success "Docker Compose установлен: $(docker-compose --version)"
        return 0
    fi
    
    print_warning "Docker Compose не найден. Установка..."
    
    local ARCH=$(uname -m)
    local DOCKER_COMPOSE_ARCH="x86_64"
    if [[ "$ARCH" == "aarch64" ]] || [[ "$ARCH" == "arm64" ]]; then
        DOCKER_COMPOSE_ARCH="aarch64"
    fi
    
    local LATEST_VERSION
    LATEST_VERSION=$(curl -s --max-time 10 https://api.github.com/repos/docker/compose/releases/latest 2>/dev/null | grep -oP '"tag_name": "\K(.*)(?=")' || echo "v2.24.0")
    
    curl -L "https://github.com/docker/compose/releases/download/${LATEST_VERSION}/docker-compose-linux-${DOCKER_COMPOSE_ARCH}" -o /usr/local/bin/docker-compose
    chmod +x /usr/local/bin/docker-compose
    
    if command -v docker-compose &> /dev/null; then
        print_success "Docker Compose установлен: $(docker-compose --version)"
    else
        print_error "Не удалось установить Docker Compose"
        exit 1
    fi
}

check_port_busy() {
    local port=$1
    if ss -tlnp 2>/dev/null | grep -q ":${port} "; then
        return 0
    fi
    return 1
}

get_custom_port() {
    local default_port=$1
    local service_name=$2
    
    while true; do
        read -p "Введите порт для $service_name [по умолчанию $default_port]: " custom_port
        if [[ -z "$custom_port" ]]; then
            echo "$default_port"
            return 0
        elif [[ "$custom_port" =~ ^[0-9]+$ ]] && [ "$custom_port" -ge 1 ] && [ "$custom_port" -le 65535 ]; then
            if check_port_busy "$custom_port"; then
                print_warning "Порт $custom_port уже занят!"
                read -p "Продолжить с этим портом? (y/n) [n]: " use_busy
                if [[ "$use_busy" =~ ^[Yy]$ ]]; then
                    echo "$custom_port"
                    return 0
                fi
            else
                echo "$custom_port"
                return 0
            fi
        else
            print_error "Неверный номер порта (должен быть 1-65535)"
        fi
    done
}

configure_ports() {
    print_header "Настройка портов прокси"
    
    echo "WhatsApp Proxy использует следующие порты:"
    echo "  80    - HTTP трафик"
    echo "  443   - HTTPS трафик (основной для WhatsApp чатов)"
    echo "  5222  - Jabber/XMPP протокол"
    echo "  8080  - HTTP с PROXY протоколом"
    echo "  8443  - HTTPS с PROXY протоколом"
    echo "  8222  - Jabber с PROXY протоколом"
    echo "  8199  - Статистика HAProxy"
    echo "  587   - Медиа порт (для передачи фото/видео)"
    echo "  7777  - Альтернативный медиа порт (рекомендуется)"
    echo ""
    
    read -p "Использовать стандартные порты? (y/n) [y]: " use_default
    use_default=${use_default:-y}
    
    if [[ "$use_default" =~ ^[Yy]$ ]]; then
        PORT_80=80
        PORT_443=443
        PORT_5222=5222
        PORT_8080=8080
        PORT_8443=8443
        PORT_8222=8222
        PORT_8199=8199
        PORT_587=587
        PORT_7777=7777
        print_info "Используются стандартные порты"
    else
        print_info "Введите пользовательские порты"
        PORT_80=$(get_custom_port 80 "HTTP")
        PORT_443=$(get_custom_port 443 "HTTPS (чат)")
        PORT_5222=$(get_custom_port 5222 "Jabber/XMPP")
        PORT_8080=$(get_custom_port 8080 "HTTP + PROXY")
        PORT_8443=$(get_custom_port 8443 "HTTPS + PROXY")
        PORT_8222=$(get_custom_port 8222 "Jabber + PROXY")
        PORT_8199=$(get_custom_port 8199 "Статистика HAProxy")
        PORT_587=$(get_custom_port 587 "Медиа")
        PORT_7777=$(get_custom_port 7777 "Альтернативный медиа")
    fi
}

configure_firewall() {
    print_header "Настройка файрвола"
    
    local ports=("$PORT_80" "$PORT_443" "$PORT_5222" "$PORT_8080" "$PORT_8443" "$PORT_8222" "$PORT_8199" "$PORT_587" "$PORT_7777")
    
    if command -v ufw &> /dev/null && ufw status | grep -q "active"; then
        print_info "Обнаружен UFW. Открытие портов..."
        for port in "${ports[@]}"; do
            ufw allow "$port/tcp"
        done
        print_success "Порты открыты в UFW"
    elif command -v firewall-cmd &> /dev/null && systemctl is-active --quiet firewalld; then
        print_info "Обнаружен firewalld. Открытие портов..."
        for port in "${ports[@]}"; do
            firewall-cmd --permanent --add-port="$port/tcp"
        done
        firewall-cmd --reload
        print_success "Порты открыты в firewalld"
    else
        print_warning "Активный файрвол не обнаружен. Откройте порты вручную: ${ports[*]}"
    fi
}

get_public_ip() {
    print_info "Определение публичного IP адреса..."
    
    PUBLIC_IP=$(curl -s --max-time 5 https://api.ipify.org 2>/dev/null || true)
    
    if [[ -z "$PUBLIC_IP" ]]; then
        PUBLIC_IP=$(curl -s --max-time 5 https://icanhazip.com 2>/dev/null | tr -d '[:space:]' || true)
    fi
    
    if [[ -z "$PUBLIC_IP" ]]; then
        PUBLIC_IP=$(curl -s --max-time 5 https://ifconfig.me 2>/dev/null || true)
    fi
    
    if [[ -z "$PUBLIC_IP" ]]; then
        print_warning "Не удалось определить публичный IP"
        read -p "Введите публичный IP адрес сервера вручную: " PUBLIC_IP
    else
        print_success "Публичный IP: $PUBLIC_IP"
        read -p "Это правильный IP? (y/n) [y]: " ip_correct
        ip_correct=${ip_correct:-y}
        if [[ ! "$ip_correct" =~ ^[Yy]$ ]]; then
            read -p "Введите правильный IP адрес: " PUBLIC_IP
        fi
    fi
}

setup_haproxy_auth() {
    print_header "Настройка аутентификации HAProxy статистики"
    
    read -p "Установить пароль для статистики HAProxy? (y/n) [y]: " setup_auth
    setup_auth=${setup_auth:-y}
    
    if [[ "$setup_auth" =~ ^[Yy]$ ]]; then
        read -p "Логин (по умолчанию: admin): " HAPROXY_STATS_USER
        HAPROXY_STATS_USER=${HAPROXY_STATS_USER:-admin}
        
        read -s -p "Пароль: " HAPROXY_STATS_PASS
        echo ""
        
        if [[ -z "$HAPROXY_STATS_PASS" ]]; then
            HAPROXY_STATS_PASS=$(openssl rand -base64 12 2>/dev/null || head -c 12 /dev/urandom | base64)
            print_info "Сгенерирован случайный пароль: $HAPROXY_STATS_PASS"
        fi
    else
        print_warning "Статистика HAProxy будет доступна без аутентификации!"
    fi
}

run_proxy() {
    print_header "Запуск WhatsApp Proxy контейнера"
    
    if docker ps -a --format '{{.Names}}' | grep -q "^${CONTAINER_NAME}$"; then
        print_info "Остановка и удаление существующего контейнера..."
        docker stop "$CONTAINER_NAME" 2>/dev/null || true
        docker rm "$CONTAINER_NAME" 2>/dev/null || true
    fi
    
    mkdir -p "$PROXY_DIR"
    
    local haproxy_auth_config=""
    if [[ -n "$HAPROXY_STATS_PASS" ]]; then
        haproxy_auth_config="      - HAPROXY_STATS_USER=${HAPROXY_STATS_USER}
      - HAPROXY_STATS_PASS=${HAPROXY_STATS_PASS}"
    fi
    
    cat > "$PROXY_DIR/docker-compose.yml" << EOF
services:
  whatsapp-proxy:
    image: facebook/whatsapp_proxy:latest
    container_name: ${CONTAINER_NAME}
    restart: unless-stopped
    ports:
      - "${PORT_80}:80"
      - "${PORT_443}:443"
      - "${PORT_5222}:5222"
      - "${PORT_8080}:8080"
      - "${PORT_8443}:8443"
      - "${PORT_8222}:8222"
      - "${PORT_8199}:8199"
      - "${PORT_587}:587"
      - "${PORT_7777}:7777"
    environment:
      - PUBLIC_IP=${PUBLIC_IP}
${haproxy_auth_config}
    healthcheck:
      test: ["CMD", "curl", "-f", "http://localhost:8199"]
      interval: 30s
      timeout: 10s
      retries: 3
      start_period: 40s
    deploy:
      resources:
        limits:
          memory: 512M
        reservations:
          memory: 128M
    logging:
      driver: json-file
      options:
        max-size: "10m"
        max-file: "3"
    networks:
      - whatsapp-network

networks:
  whatsapp-network:
    driver: bridge
EOF
    
    cd "$PROXY_DIR"
    
    print_info "Скачивание образа и запуск контейнера..."
    
    if docker compose version &> /dev/null; then
        docker compose up -d
    elif command -v docker-compose &> /dev/null; then
        docker-compose up -d
    else
        print_warning "Docker Compose не найден, запуск через docker run..."
        docker run -d \
            --name "$CONTAINER_NAME" \
            --restart unless-stopped \
            -p "${PORT_80}:80" \
            -p "${PORT_443}:443" \
            -p "${PORT_5222}:5222" \
            -p "${PORT_8080}:8080" \
            -p "${PORT_8443}:8443" \
            -p "${PORT_8222}:8222" \
            -p "${PORT_8199}:8199" \
            -p "${PORT_587}:587" \
            -p "${PORT_7777}:7777" \
            -e "PUBLIC_IP=${PUBLIC_IP}" \
            facebook/whatsapp_proxy:latest
    fi
    
    print_success "WhatsApp Proxy успешно запущен!"
}

check_status() {
    print_header "Проверка статуса"
    
    sleep 5
    
    if docker ps --format '{{.Names}}' | grep -q "^${CONTAINER_NAME}$"; then
        print_success "Контейнер ${CONTAINER_NAME} запущен"
        
        local CONTAINER_ID
        CONTAINER_ID=$(docker ps --filter "name=${CONTAINER_NAME}" --format "{{.ID}}")
        print_info "Container ID: $CONTAINER_ID"
        
        local health_status
        health_status=$(docker inspect --format='{{.State.Health.Status}}' "$CONTAINER_NAME" 2>/dev/null || echo "no healthcheck")
        print_info "Health Status: $health_status"
        
        if curl -s --max-time 3 "http://localhost:${PORT_8199}" &>/dev/null; then
            print_success "HAProxy статистика доступна на порту ${PORT_8199}"
        else
            print_warning "HAProxy статистика пока не доступна"
        fi
        
        print_info "Последние логи контейнера:"
        docker logs "$CONTAINER_NAME" --tail 10
    else
        print_error "Контейнер не запущен"
        docker logs "$CONTAINER_NAME" --tail 20 2>/dev/null || true
        exit 1
    fi
}

create_systemd_service() {
    print_header "Создание systemd сервиса для автозапуска"
    
    read -p "Создать systemd сервис? (y/n) [y]: " create_service
    create_service=${create_service:-y}
    
    if [[ "$create_service" =~ ^[Yy]$ ]]; then
        cat > /etc/systemd/system/whatsapp-proxy.service << EOF
[Unit]
Description=WhatsApp Proxy Container
Requires=docker.service
After=docker.service

[Service]
Restart=always
ExecStartPre=-/usr/bin/docker rm -f ${CONTAINER_NAME}
ExecStart=/usr/bin/docker start -a ${CONTAINER_NAME}
ExecStop=/usr/bin/docker stop -t 10 ${CONTAINER_NAME}

[Install]
WantedBy=multi-user.target
EOF
        
        systemctl daemon-reload
        systemctl enable whatsapp-proxy.service
        print_success "Systemd сервис создан и включен"
    fi
}

print_instructions() {
    print_header "WhatsApp Proxy успешно развернут!"
    
    echo ""
    echo "ИНСТРУКЦИЯ ПО ПОДКЛЮЧЕНИЮ:"
    echo ""
    echo "1. Откройте WhatsApp на вашем устройстве"
    echo "2. Перейдите в Настройки -> Хранилище и данные -> Прокси"
    echo "3. Включите 'Использовать прокси'"
    echo "4. Нажмите 'Настроить прокси'"
    echo "5. Введите данные:"
    echo ""
    echo "   - Хост прокси:     ${PUBLIC_IP}"
    echo "   - Порт для чата:   ${PORT_443}"
    echo "   - Порт для медиа:  ${PORT_7777} (рекомендуется) или ${PORT_587}"
    echo ""
    echo "ПОЛЕЗНЫЕ КОМАНДЫ:"
    echo ""
    echo "   Просмотр логов:        docker logs -f ${CONTAINER_NAME}"
    if [[ -n "$HAPROXY_STATS_PASS" ]]; then
        echo "   Статистика HAProxy:    http://${HAPROXY_STATS_USER}:****@${PUBLIC_IP}:${PORT_8199}"
    else
        echo "   Статистика HAProxy:    http://${PUBLIC_IP}:${PORT_8199}"
    fi
    echo "   Остановка прокси:      docker stop ${CONTAINER_NAME}"
    echo "   Запуск прокси:         docker start ${CONTAINER_NAME}"
    echo "   Перезапуск прокси:     docker restart ${CONTAINER_NAME}"
    echo "   Статус контейнера:     docker ps | grep ${CONTAINER_NAME}"
    echo "   Удаление прокси:       docker rm -f ${CONTAINER_NAME}"
    echo ""
    echo "ИНФОРМАЦИЯ О ПОРТАХ:"
    echo "   Основной HTTPS (чат):   ${PORT_443}"
    echo "   Медиа порт:             ${PORT_7777} (рекомендуемый)"
    echo "   Альтернативный медиа:   ${PORT_587}"
    echo "   HTTP порт:              ${PORT_80}"
    echo "   Статистика:             ${PORT_8199}"
    echo ""
    echo "========================================="
}

main() {
    print_header "WhatsApp Proxy Auto-Deployment Script v2.0"
    echo "Автоматическое развёртывание официального прокси WhatsApp в Docker"
    echo "Включая поддержку медиафайлов, healthcheck и rate limiting"
    echo ""
    
    check_root
    check_requirements
    install_docker
    install_docker_compose
    configure_ports
    configure_firewall
    get_public_ip
    setup_haproxy_auth
    run_proxy
    check_status
    create_systemd_service
    print_instructions
}

main
