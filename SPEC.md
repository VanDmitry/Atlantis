# Atlantis — Messenger MVP

## Цель

**Получить работающий APK-мессенджер на Android-телефоне, подключённый к локальному серверу в Docker, где 10 человек могут переписываться текстом, отправлять фото, файлы и голосовые сообщения — с пиксельарт-интерфейсом в палитре Starfield.**

## Главный принцип

Каждый шаг и решение должно с максимальной скоростью приближать проект к цели. Никаких избыточных абстракций, только то, что нужно для работы.

---

## Стек технологий

| Компонент | Технология |
|-----------|-----------|
| Бэкенд | Rust, Axum |
| БД | SQLite (sqlx) |
| Реалтайм | WebSocket (встроено в Axum) |
| Авторизация | bcrypt + JWT |
| Клиент | Flutter (Dart) |
| State management | Provider |
| Деплой сервера | Docker Compose |
| Сборка APK | Docker (linuxserver/flutterimage или аналог) |
| VCS | GitHub |

---

## Цветовая палитра Starfield

| Роль | Hex | Назначение |
|------|-----|------------|
| `bg_darkest` | `#0c181e` | Фон экрана |
| `bg_dark` | `#122633` | Фон панелей, карточек |
| `bg_medium` | `#1d262b` | Фон полей ввода |
| `border` | `#373934` | Рамки, разделители |
| `accent_blue` | `#2a9aae` | Кнопки, ссылки, активные элементы |
| `accent_gold` | `#d4ac63` | Акценты, хедеры |
| `text_primary` | `#e5d596` | Основной текст |
| `text_secondary` | `#809aab` | Вторичный текст, timestamp'ы |
| `red` | `#a2312d` | Ошибки, удаление |
| `online_green` | `#4e624e` | Онлайн-статус |
| `bubble_sent` | `#1a6e94` | Мои сообщения |
| `bubble_received` | `#243137` | Чужие сообщения |

---

## Архитектура

```
[Flutter Android] <--WebSocket+HTTP--> [Axum Server (Docker)] --> [SQLite]
```

---

## Настройки клиента

Приложение должно позволять задавать IP-адрес сервера из экрана настроек и сохранять его в SharedPreferences. По умолчанию: `http://10.0.2.2:3300` (эмулятор) / `http://192.168.x.x:3300` (физическое устройство).

---

## БД Schema

```sql
CREATE TABLE users (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    username TEXT UNIQUE NOT NULL,
    password_hash TEXT NOT NULL,
    created_at DATETIME DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE chats (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    created_at DATETIME DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE chat_members (
    chat_id INTEGER REFERENCES chats(id),
    user_id INTEGER REFERENCES users(id),
    PRIMARY KEY (chat_id, user_id)
);

CREATE TABLE messages (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    chat_id INTEGER REFERENCES chats(id),
    sender_id INTEGER REFERENCES users(id),
    content TEXT,
    file_id TEXT,
    file_type TEXT DEFAULT 'text',
    created_at DATETIME DEFAULT CURRENT_TIMESTAMP
);
```

---

## API

### HTTP

| Метод | Путь | Описание |
|-------|------|----------|
| GET | `/api/health` | Проверка доступности сервера (без токена) |
| POST | `/api/auth/register` | Регистрация |
| POST | `/api/auth/login` | Логин → JWT |
| GET | `/api/auth/me` | Проверка сохранённого токена |
| GET | `/api/users` | Список пользователей (требует токен) |
| GET | `/api/chats` | Список чатов |
| POST | `/api/chats` | Создать чат (идемпотентно) |
| GET | `/api/chats/{id}/messages` | История (`before`, `limit`) |
| POST | `/api/upload` | Загрузка файла (лимит `MAX_UPLOAD_MB`) |
| GET | `/api/files/{id}` | Скачивание файла (только участникам чата) |

Все ответы — JSON. Ошибка любого эндпоинта имеет вид `{"error": "текст"}`;
подробности внутренних сбоев наружу не выводятся, они остаются в логе.

### WebSocket (`/ws`)

Первое сообщение: `{"type":"auth","token":"JWT"}`. На аутентификацию даётся
15 секунд, иначе соединение закрывается.

| Тип | Направление | Поля |
|-----|-------------|------|
| `auth` | client→server | `token` |
| `auth_ok` | server→client | `user_id` |
| `auth_error` | server→client | `message` |
| `text` | client→server | `chat_id, content, client_id` |
| `text` | server→client | `id, chat_id, sender_id, content, file_type, created_at` |
| `file` | client→server | `chat_id, file_id, file_type, content, client_id` |
| `file` | server→client | `id, chat_id, sender_id, file_id, file_type, content, created_at` |
| `typing` | оба | `chat_id, user_id` |
| `online` | server→client | `user_id, is_online` |
| `online_list` | server→client | `users` — снимок сети сразу после входа |
| `ack` | server→client | `client_id, id, chat_id, created_at, status` |
| `error` | server→client | `message` — сообщение не принято |
| `ping` / `pong` | оба | keepalive каждые 25–30 секунд |

`client_id` назначает клиент: сообщение показывается сразу после отправки,
а по `ack` заменяется подтверждённым. Сообщение доставляется всем участникам
чата, кроме соединения-отправителя, — второе устройство того же человека
получает его наравне с собеседником.

Время всегда в ISO-8601 UTC: `2026-08-20T18:30:00.123Z` — и в истории,
и в реальном времени.

---

## Функции MVP

| # | Функция | Приоритет |
|---|---------|-----------|
| 1 | Регистрация / логин | Must Have |
| 2 | Список контактов | Must Have |
| 3 | Создание личного чата | Must Have |
| 4 | Текстовые сообщения (реалтайм) | Must Have |
| 5 | История сообщений | Must Have |
| 6 | Отправка фото | Must Have |
| 7 | Отправка файлов | Must Have |
| 8 | Голосовые сообщения | Отложено после MVP |
| 9 | Звук уведомления | Must Have |
| 10 | Индикатор набора текста | Nice to Have |
| 11 | Статус онлайн | Nice to Have |

---

## Структура проекта

```
atlantis/
├── SPEC.md
├── docker-compose.yml
├── .gitignore
├── server/
│   ├── Dockerfile
│   ├── Cargo.toml
│   ├── migrations/
│   │   └── 001_init.sql
│   └── src/
│       ├── main.rs
│       ├── config.rs
│       ├── auth.rs
│       ├── db.rs
│       ├── models.rs
│       ├── routes/
│       │   ├── mod.rs
│       │   ├── auth.rs
│       │   ├── chats.rs
│       │   ├── messages.rs
│       │   └── files.rs
│       └── ws/
│           ├── mod.rs
│           └── handler.rs
└── client/
    ├── lib/
    │   ├── main.dart
    │   ├── config/
    │   │   ├── theme.dart
    │   │   └── api.dart
    │   ├── models/
    │   │   ├── user.dart
    │   │   ├── chat.dart
    │   │   └── message.dart
    │   ├── services/
    │   │   ├── auth_service.dart
    │   │   ├── chat_service.dart
    │   │   └── ws_service.dart
    │   ├── screens/
    │   │   ├── login_screen.dart
    │   │   ├── register_screen.dart
    │   │   ├── settings_screen.dart
    │   │   ├── chat_list_screen.dart
    │   │   └── chat_screen.dart
    │   └── widgets/
    │       ├── pixel_button.dart
    │       ├── message_bubble.dart
    │       └── pixel_app_bar.dart
    ├── pubspec.yaml
    └── android/
```

---

## Docker

```yaml
services:
  server:
    build: ./server
    ports:
      - "3300:3300"
    volumes:
      - uploads:/app/data/uploads
      - dbdata:/app/data/db
    environment:
      - DATABASE_URL=sqlite:/app/data/db/atlantis.db
      - UPLOAD_DIR=/app/data/uploads
      - ADDR=0.0.0.0:3300
      - JWT_SECRET=${JWT_SECRET:?скопируйте .env.example в .env}
      - MAX_UPLOAD_MB=${MAX_UPLOAD_MB:-25}
    restart: unless-stopped
volumes:
  uploads:
  dbdata:
```

Секрет не хранится ни в образе, ни в compose-файле: он приходит из `.env`,
который в git не попадает. Контейнер работает не от root.

---

## Порядок реализации

1. Git init + .gitignore + SPEC.md (текущий шаг)
2. Установка Rust (rustup) для локальной разработки сервера
3. Сервер: Cargo project → Dockerfile → migrations → auth → REST → WebSocket
4. Клиент: Flutter-проект (через Docker) → тема → экраны → WebSocket → файлы → голос
5. Docker Compose → тест end-to-end
6. Сборка APK (через Docker) → тест на телефоне
