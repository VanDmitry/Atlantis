#!/usr/bin/env python3
"""Офлайн-проверка проекта Atlantis.

Не заменяет `cargo test` и `flutter test`, но ловит то, что дороже всего
чинить после сборки: битую схему БД, разъехавшийся контракт сервер↔клиент,
потерянные импорты и рассогласованную инфраструктуру. Зависимостей нет —
нужен только Python 3.

    python3 tools/verify.py
"""
import re
import sqlite3
import subprocess
import sys
import pathlib

ROOT = pathlib.Path(__file__).resolve().parent.parent
SRV = ROOT / 'server'
CLI = ROOT / 'client'

problems = []
skipped = []


def check(label, cond, detail=''):
    print(f'  {"ok " if cond else "ПРОВАЛ"}  {label}{"" if cond else "  <- " + detail}')
    if not cond:
        problems.append(label)
    return cond


def section(title):
    print(f'\n=== {title} ===')


def read(path):
    return pathlib.Path(path).read_text(encoding='utf-8')


def strip_code(src, lang):
    """Убирает комментарии и строковые литералы, сохраняя структуру кода."""
    out, i, n = [], 0, len(src)
    while i < n:
        c = src[i]
        if src.startswith('//', i):
            j = src.find('\n', i)
            i = n if j < 0 else j
            continue
        if src.startswith('/*', i):
            j = src.find('*/', i + 2)
            i = n if j < 0 else j + 2
            continue
        if lang == 'rust' and src.startswith('r#"', i):
            j = src.find('"#', i + 3)
            i = n if j < 0 else j + 2
            out.append('""')
            continue
        if lang == 'rust' and c == "'":
            if src.startswith("'\\", i):
                j = src.find("'", i + 2)
                i = n if j < 0 else j + 1
                continue
            if i + 2 < n and src[i + 2] == "'":
                i += 3
                continue
            i += 1
            continue
        if c == '"' or (lang == 'dart' and c == "'"):
            q = c
            if src.startswith(q * 3, i):
                j = src.find(q * 3, i + 3)
                i = n if j < 0 else j + 3
                out.append('""')
                continue
            i += 1
            while i < n:
                if src[i] == '\\':
                    i += 2
                    continue
                if src[i] == q:
                    i += 1
                    break
                if src[i] == '\n':
                    break
                i += 1
            out.append('""')
            continue
        out.append(c)
        i += 1
    return ''.join(out)


# --------------------------------------------------------------- 1. Rust

def rust_syntax():
    section('Синтаксис Rust (rustfmt как парсер)')
    try:
        subprocess.run(['rustfmt', '--version'], capture_output=True, check=True)
    except (OSError, subprocess.CalledProcessError):
        print('  --   rustfmt не установлен, разбор пропущен')
        skipped.append('синтаксис Rust')
        return
    for f in sorted(SRV.glob('**/*.rs')):
        if 'target' in f.parts:
            continue
        res = subprocess.run(['rustfmt', '--edition', '2021', '--check', str(f)],
                             capture_output=True, text=True)
        errors = [ln for ln in res.stderr.splitlines() if ln.startswith('error')]
        check(str(f.relative_to(ROOT)), not errors, '; '.join(errors[:2]))


# ----------------------------------------------------------------- 2. SQL

def sql_literals(src):
    out = []
    for m in re.finditer(r'r#"(.*?)"#', src, re.S):
        out.append(m.group(1))
    for m in re.finditer(r'"((?:[^"\\]|\\.)*)"', src, re.S):
        out.append(re.sub(r'\\\s*\n\s*', ' ', m.group(1)).replace('\\"', '"'))
    return [s for s in out if re.match(r'^\s*(SELECT|INSERT|UPDATE|DELETE|WITH)\b', s, re.I)]


def sql_layer():
    section('Схема и запросы к БД (на живой SQLite)')
    migration = read(SRV / 'migrations/001_init.sql')
    conn = sqlite3.connect(':memory:')
    conn.execute('PRAGMA foreign_keys = ON')
    try:
        conn.executescript(migration)
        conn.executescript(migration)  # миграция обязана быть идемпотентной
        check('миграция применяется и повторяется без ошибок', True)
    except sqlite3.Error as e:
        check('миграция применяется', False, str(e))
        return

    tables = {r[0] for r in conn.execute("SELECT name FROM sqlite_master WHERE type='table'")}
    check('таблицы созданы', {'users', 'chats', 'chat_members', 'messages'} <= tables,
          f'есть только {sorted(tables)}')

    conn.execute("INSERT INTO users (username, password_hash) VALUES ('probe','x')")
    ts = conn.execute("SELECT created_at FROM users WHERE username='probe'").fetchone()[0]
    check('время по умолчанию в ISO-8601 UTC',
          re.fullmatch(r'\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z', ts) is not None, ts)
    conn.execute('DELETE FROM users')

    total = bad = 0
    for f in sorted(SRV.glob('src/**/*.rs')):
        for sql in sql_literals(read(f)):
            total += 1
            try:
                conn.execute('EXPLAIN ' + sql, tuple([1] * sql.count('?')))
            except sqlite3.Error as e:
                bad += 1
                check(f'{f.relative_to(ROOT)}: запрос готовится', False,
                      f'{e}: {" ".join(sql.split())[:120]}')
    check(f'все SQL-запросы из кода корректны против схемы ({total} шт.)', bad == 0)
    conn.close()


# ------------------------------------------------- 2b. Сценарий на данных

def sql_scenario():
    """Прогон реального сценария теми же запросами, что выполняет сервер."""
    section('Сценарий работы с данными')

    src = '\n'.join(read(f) for f in sorted(SRV.glob('src/**/*.rs')))
    cands = [m.group(1) for m in re.finditer(r'r#"(.*?)"#', src, re.S)]
    cands += [re.sub(r'\\\s*\n\s*', ' ', m.group(1)).replace('\\"', '"')
              for m in re.finditer(r'"((?:[^"\\]|\\.)*)"', src, re.S)]

    def q(*marks):
        hits = [c for c in cands if all(mark in c for mark in marks)]
        if not hits:
            raise LookupError(f'в исходниках нет запроса с {marks}')
        return max(hits, key=len)

    try:
        Q = {
            'add_user':   q('INSERT INTO users'),
            'user_taken': q('EXISTS', 'FROM users WHERE username'),
            'login':      q('password_hash', 'FROM users WHERE username'),
            'users':      q('FROM users ORDER BY username'),
            'find_chat':  q('JOIN chat_members a', 'COUNT(*)'),
            'add_chat':   q('INSERT INTO chats'),
            'add_members': q('INSERT INTO chat_members'),
            'list_chats': q('AS chat_id', 'LEFT JOIN messages'),
            'history':    q('FROM messages WHERE chat_id = ? ORDER BY id DESC LIMIT ?'),
            'older':      q('id < ? ORDER BY id DESC'),
            'is_member':  q('EXISTS', 'FROM chat_members WHERE chat_id = ? AND user_id = ?'),
            'file_acl':   q('m.file_id = ?'),
            'add_msg':    q('INSERT INTO messages'),
        }
    except LookupError as e:
        check('все ожидаемые запросы найдены в коде', False, str(e))
        return

    conn = sqlite3.connect(':memory:')
    conn.execute('PRAGMA foreign_keys = ON')
    conn.executescript(read(SRV / 'migrations/001_init.sql'))

    for name in ('alice', 'bob', 'carol'):
        conn.execute(Q['add_user'], (name, f'hash_{name}', '2026-01-01T10:00:00.000Z'))
    check('повторная регистрация отбивается проверкой занятости',
          conn.execute(Q['user_taken'], ('alice',)).fetchone()[0] == 1)
    ids = {r[1]: r[0] for r in conn.execute(Q['users']).fetchall()}
    alice, bob, carol = ids['alice'], ids['bob'], ids['carol']
    check('логин отдаёт id, имя, хеш и дату',
          len(conn.execute(Q['login'], ('alice',)).fetchone()) == 4)

    check('парного чата ещё нет', conn.execute(Q['find_chat'], (alice, bob)).fetchone() is None)
    chat = conn.execute(Q['add_chat'], ('2026-01-01T11:00:00.000Z',)).lastrowid
    conn.execute(Q['add_members'], (chat, alice, chat, bob))
    again = conn.execute(Q['find_chat'], (alice, bob)).fetchone()
    check('повторное создание находит тот же чат', again is not None and again[0] == chat)
    check('чат находится при обратном порядке участников',
          conn.execute(Q['find_chat'], (bob, alice)).fetchone()[0] == chat)

    photo = 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee.jpg'
    msgs = [conn.execute(Q['add_msg'], row).lastrowid for row in [
        (chat, alice, 'привет', None, 'text', '2026-01-01T12:00:00.000Z'),
        (chat, bob, 'и тебе', None, 'text', '2026-01-01T12:00:00.000Z'),
        (chat, bob, 'photo.jpg', photo, 'image', '2026-01-01T12:00:01.000Z'),
    ]]
    hist = conn.execute(Q['history'], (chat, 50)).fetchall()
    check('история отдаёт все сообщения', len(hist) == 3)
    check('порядок стабилен по id, а не по времени',
          [r[0] for r in hist] == sorted(msgs, reverse=True))
    check('пагинация before отдаёт только более старые',
          [r[0] for r in conn.execute(Q['older'], (chat, msgs[1], 50))] == [msgs[0]])

    rows = conn.execute(Q['list_chats'], (alice,)).fetchall()
    check('у alice ровно один чат', len(rows) == 1)
    if rows:
        check('собеседник определён верно', rows[0][3] == 'bob')
        check('последнее сообщение — самое новое', rows[0][5] == msgs[2])
    check('посторонний чатов не видит', not conn.execute(Q['list_chats'], (carol,)).fetchall())

    broken = conn.execute(Q['add_chat'], ('2026-01-01T13:00:00.000Z',)).lastrowid
    conn.execute('INSERT INTO chat_members (chat_id, user_id) VALUES (?, ?)', (broken, alice))
    check('чат без собеседника не ломает список',
          len(conn.execute(Q['list_chats'], (alice,)).fetchall()) == 1)

    check('участник проходит проверку доступа',
          conn.execute(Q['is_member'], (chat, alice)).fetchone()[0] == 1)
    check('посторонний не проходит',
          conn.execute(Q['is_member'], (chat, carol)).fetchone()[0] == 0)
    check('файл доступен участнику чата',
          conn.execute(Q['file_acl'], (photo, alice)).fetchone()[0] == 1)
    check('файл недоступен постороннему',
          conn.execute(Q['file_acl'], (photo, carol)).fetchone()[0] == 0)

    conn.execute('DELETE FROM users WHERE id = ?', (bob,))
    check('удаление пользователя не оставляет битых ссылок',
          conn.execute('SELECT COUNT(*) FROM chat_members WHERE user_id = ?', (bob,)).fetchone()[0] == 0
          and conn.execute('SELECT COUNT(*) FROM messages WHERE sender_id = ?', (bob,)).fetchone()[0] == 0)
    conn.close()

# ------------------------------------------------------------ 3. Контракт

def struct_fields(models, name):
    m = re.search(r'pub struct ' + name + r'\s*\{(.*?)\n\}', models, re.S)
    return set(re.findall(r'pub (\w+):', m.group(1))) if m else set()


def enum_variants(models, enum_name, structs):
    m = re.search(r'pub enum ' + enum_name + r'\s*\{(.*)', models, re.S)
    if not m:
        return {}
    body, depth, end = m.group(1), 0, None
    for i, ch in enumerate(body):
        if ch == '{':
            depth += 1
        elif ch == '}':
            if depth == 0:
                end = i
                break
            depth -= 1
    body = body[:end]
    variants = {}
    for v in re.finditer(r'\n\s{4}(\w+)\s*(\{(?:[^{}]|\{[^{}]*\})*\}|\(\s*(\w+)\s*\))?', body):
        name, payload, newtype = v.group(1), v.group(2), v.group(3)
        tag = re.sub(r'(?<!^)(?=[A-Z])', '_', name).lower()
        if newtype:
            variants[tag] = structs.get(newtype, set())
        elif payload:
            variants[tag] = set(re.findall(r'(\w+):', payload))
        else:
            variants[tag] = set()
    return variants


def contract():
    section('Контракт сервер ↔ клиент')
    models = read(SRV / 'src/models.rs')
    router = read(SRV / 'src/lib.rs')
    structs = {n: struct_fields(models, n) for n in
               ('User', 'Chat', 'Message', 'ChatInfo', 'AuthResponse', 'UploadResponse')}
    out = enum_variants(models, 'WsOutgoing', structs)
    inc = enum_variants(models, 'WsIncoming', structs)

    ws = read(CLI / 'lib/services/ws_service.dart')
    handled = []
    for block in re.split(r"\n\s*case '", ws)[1:]:
        tag = block.split("'", 1)[0]
        keys = set(re.findall(r"msg\['(\w+)'\]", block.split('break;', 1)[0])) - {'type'}
        handled.append(tag)
        if tag not in out:
            check(f"клиент разбирает существующий тип '{tag}'", False, 'сервер такого не шлёт')
            continue
        check(f"'{tag}' ← поля {sorted(keys) or '—'}", keys <= out[tag],
              f'сервер не отдаёт {sorted(keys - out[tag])}')
    check('клиент обрабатывает все типы сервера',
          not (set(out) - set(handled) - {'ping', 'pong'}),
          f'не обработаны {sorted(set(out) - set(handled) - {"ping", "pong"})}')

    for m in re.finditer(r'_send\(\{(.*?)\}\)', ws, re.S):
        body = m.group(1)
        tm = re.search(r"'type':\s*'(\w+)'", body)
        if not tm:
            continue
        tag = tm.group(1)
        keys = set(re.findall(r"'(\w+)':", body)) - {'type'}
        if tag not in inc:
            check(f"сервер принимает '{tag}'", False, 'нет такого варианта')
            continue
        check(f"'{tag}' → поля {sorted(keys) or '—'}", keys <= inc[tag],
              f'сервер не ждёт {sorted(keys - inc[tag])}')

    def keys_of(rel, pattern=r"json\['(\w+)'\]"):
        return set(re.findall(pattern, read(CLI / 'lib' / rel)))

    check('Message.fromJson ⊆ Message', keys_of('models/message.dart') <= structs['Message'])
    check('User.fromJson ⊆ User', keys_of('models/user.dart') <= structs['User'])
    check('Chat.fromJson ⊆ ChatInfo', keys_of('models/chat.dart') <= structs['ChatInfo'])
    check('вложенный chat ⊆ Chat',
          keys_of('models/chat.dart', r"chatPart\['(\w+)'\]") <= structs['Chat'])
    check('AuthService ⊆ AuthResponse',
          keys_of('services/auth_service.dart', r"data\['(\w+)'\]") <= structs['AuthResponse'])
    check('загрузка файла ⊆ UploadResponse',
          keys_of('services/chat_service.dart', r"decoded\['(\w+)'\]") - {'error'}
          <= structs['UploadResponse'])

    routes = {re.sub(r'\{[^}]+\}', '{}', m.group(1))
              for m in re.finditer(r'\.route\(\s*"([^"]+)"', router)}
    paths = set()
    for f in CLI.glob('lib/**/*.dart'):
        for m in re.finditer(r"'(/api/[^']*)'", read(f)):
            # строка Dart может содержать интерполяцию: '/api/chats/$chatId/messages'
            path = m.group(1).split('?')[0]
            path = re.sub(r'\$\{?\w+\}?', '{}', path).rstrip('/')
            paths.add(path)
    for path in sorted(paths):
        check(f'{path} есть в роутере сервера', path in routes,
              f'сервер знает {sorted(routes)}')


# ---------------------------------------------------------------- 4. Dart

def dart_static():
    section('Статический разбор Dart')
    files = sorted(list((CLI / 'lib').glob('**/*.dart')) + list((CLI / 'test').glob('*.dart')))
    src = {f: read(f) for f in files}
    code = {f: strip_code(s, 'dart') for f, s in src.items()}

    imports = {}
    for f in files:
        deps = set()
        for m in re.finditer(r"import\s+'([^']+)'", src[f]):
            t = m.group(1)
            if t.startswith('package:atlantis/'):
                p = CLI / 'lib' / t[len('package:atlantis/'):]
            elif t.startswith(('package:', 'dart:')):
                continue
            else:
                p = (f.parent / t).resolve()
            if not p.exists():
                check(f'{f.relative_to(ROOT)}: импорт «{t}»', False, 'файл не найден')
            else:
                deps.add(p)
        imports[f] = deps
    check(f'все относительные импорты разрешаются ({len(files)} файлов)', True)

    decl = {}
    for f in files:
        for m in re.finditer(r'^(?:abstract\s+)?(?:class|enum|mixin|extension)\s+(\w+)',
                             code[f], re.M):
            decl.setdefault(m.group(1), set()).add(f)

    missing = 0
    for f in files:
        visible = {f} | imports[f]
        for sym in set(re.findall(r'\b([A-Z]\w+)\b', code[f])):
            owners = decl.get(sym)
            if owners and not (owners & visible):
                missing += 1
                check(f'{f.relative_to(ROOT)}: {sym} импортирован', False,
                      'объявлен в ' + ', '.join(str(o.relative_to(ROOT)) for o in owners))
    check(f'каждый тип проекта импортирован там, где используется ({len(decl)} типов)',
          missing == 0)

    def ctor_named(body, cls):
        cm = re.search(r'(?:const\s+)?' + cls + r'\s*\(\s*\{(.*?)\}\s*\)', body, re.S)
        if not cm:
            return set(), set()
        names, required = set(), set()
        for part in re.split(r',(?![^<>]*>)', cm.group(1)):
            part = part.strip()
            if not part:
                continue
            pm = re.search(r'(?:this\.|super\.)?(\w+)\s*$', part.split('=')[0].strip())
            if pm:
                names.add(pm.group(1))
                if 'required' in part:
                    required.add(pm.group(1))
        return names, required

    params = {}
    for f in files:
        for m in re.finditer(r'^(?:abstract\s+)?class\s+(\w+)', code[f], re.M):
            params[(f, m.group(1))] = ctor_named(code[f][m.start():], m.group(1))

    def call_args(text, paren):
        depth, i, names, buf = 1, paren + 1, [], ''
        while i < len(text):
            c = text[i]
            if c in '([{':
                depth += 1
            elif c in ')]}':
                depth -= 1
                if depth == 0:
                    break
            elif depth == 1 and c == ',':
                buf = ''
                i += 1
                continue
            if depth == 1 and c not in '([{)]}':
                buf += c
                am = re.match(r'\s*(\w+):(?!:)', buf)
                if am and am.group(1) not in names:
                    names.append(am.group(1))
            i += 1
        return names

    calls = wrong = 0
    for f in files:
        text = code[f]
        visible = {f} | imports[f]
        for m in re.finditer(r'\b([A-Z_]\w+)\s*\(', text):
            cls = m.group(1)
            owners = [o for o in decl.get(cls, set()) if o in visible]
            if not owners or (owners[0], cls) not in params:
                continue
            paren = m.end() - 1
            if text[paren + 1:paren + 40].lstrip().startswith('{'):
                continue  # объявление конструктора, а не вызов
            if re.search(r'class\s+$', text[max(0, m.start() - 80):m.start()]):
                continue
            declared, required = params[(owners[0], cls)]
            if not declared:
                continue
            calls += 1
            passed = call_args(text, paren)
            unknown = [a for a in passed if a not in declared]
            absent = required - set(passed)
            if unknown:
                wrong += 1
                check(f'{f.relative_to(ROOT)}: {cls}(...)', False,
                      f'неизвестные параметры {unknown}')
            if absent:
                wrong += 1
                check(f'{f.relative_to(ROOT)}: {cls}(...)', False,
                      f'не переданы обязательные {sorted(absent)}')
    check(f'вызовы конструкторов проекта согласованы ({calls} шт.)', wrong == 0)


def main():
    print('Проверка проекта Atlantis —', ROOT)
    rust_syntax()
    sql_layer()
    sql_scenario()
    contract()
    dart_static()

    print()
    if problems:
        print(f'ИТОГ: замечаний — {len(problems)}')
        for p in problems:
            print(f'  · {p}')
        return 1
    note = f' (пропущено: {", ".join(skipped)})' if skipped else ''
    print(f'ИТОГ: все проверки пройдены{note}')
    return 0


if __name__ == '__main__':
    sys.exit(main())
