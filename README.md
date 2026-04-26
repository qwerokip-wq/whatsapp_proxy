# WhatsApp Proxy

Автоматический скрипт развёртывания официального прокси WhatsApp от Meta.

## Возможности

- Автоматическая установка Docker и Docker Compose
- Настройка портов с возможностью кастомной конфигурации
- Интеграция с файрволом (UFW, firewalld)
- HAProxy статистика с аутентификацией
- Healthcheck и мониторинг
- Systemd сервис для автозапуска
- Поддержка медиа-трафика (фото, видео)

## Требования

- Linux сервер с bash
- Root права
- Минимум 512MB ОЗУ
- минимум 1GB свободного места на диске

## Клонирование и запуск

```bash
# Клонирование репозитория
git clone https://github.com/<ваш-username>/whatsapp_proxy.git
cd whatsapp_proxy

# Запуск
chmod +x whatsapp_proxy.sh
sudo ./whatsapp_proxy.sh
```

Скрипт проведёт вас через все этапы настройки.

## Порты

| Порт | Назначение |
|------|-------------|
| 443 | HTTPS (основной для чатов) |
| 80 | HTTP |
| 5222 | Jabber/XMPP |
| 8080 | HTTP + PROXY протокол |
| 8443 | HTTPS + PROXY протокол |
| 8222 | Jabber + PROXY протокол |
| 8199 | Статистика HAProxy |
| 587 | Медиа порт |
| 7777 | Альтернативный медиа порт |

## Подключение

1. Откройте WhatsApp
2. Перейдите в **Настройки → Хранилище и данные → Прокси**
3. Включите "Использовать прокси"
4. Введите адрес вашего сервера и порт 443

## Команды управления

```bash
# Просмотр логов
docker logs -f whatsapp-proxy

# Остановка/запуск
docker stop whatsapp-proxy
docker start whatsapp-proxy

# Перезапуск
docker restart whatsapp-proxy

# Статус
docker ps | grep whatsapp-proxy

# Удаление
docker rm -f whatsapp-proxy
```

## Статистика HAProxy

Доступна по адресу: `http://<IP>:<PORT_8199>`

## Лицензия

MIT