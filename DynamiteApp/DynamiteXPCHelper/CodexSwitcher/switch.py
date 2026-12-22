# Adapted from codex-provider-switcher, src/codex_provider_switcher.py (MIT, see LICENSE.txt).
# Only native account selection is exposed. Dynamite supplies the exact row identity.
from __future__ import annotations

import base64
import hashlib
import json
import os
import re
import subprocess
import sys
import tempfile
import time
import tomllib
from pathlib import Path

HOME = Path.home()
NATIVE_CODEX_HOME = HOME / ".codex"
NATIVE_AUTH_PATH = NATIVE_CODEX_HOME / "auth.json"
NATIVE_CONFIG_PATH = NATIVE_CODEX_HOME / "config.toml"
NATIVE_GLOBAL_STATE_PATH = NATIVE_CODEX_HOME / ".codex-global-state.json"
# Ключи файла состояния ChatGPT/Codex, в которых новая версия приложения
# раскладывает интерфейс (в том числе список проектов) по аккаунтам.
PERSISTED_ATOMS_KEY = "electron-persisted-atom-state"
ACCOUNT_RENDERER_STATE_KEY = "electron-account-renderer-state-v1"

ORCA_USER_DATA = HOME / "Library/Application Support/orca"
ACCOUNTS_ROOT = ORCA_USER_DATA / "codex-accounts"
ORCA_DATA_PATHS = [ORCA_USER_DATA / name for name in
                   ("orca-data.json", "profiles/local-default/orca-data.json")]


def auth_identity(tokens: dict) -> tuple[str, str] | None:
    """Возвращает (userId, accountId) ChatGPT из id_token в auth.json."""
    try:
        id_token = tokens.get("id_token")
        if isinstance(id_token, dict):
            id_token = id_token.get("raw_jwt")
        _, payload, _ = str(id_token).split(".")
        payload += "=" * (-len(payload) % 4)
        claims = json.loads(base64.urlsafe_b64decode(payload))
        auth = claims.get("https://api.openai.com/auth") or {}
        user_id = auth.get("chatgpt_user_id") or auth.get("user_id")
        account_id = auth.get("chatgpt_account_id")
    except (OSError, ValueError, IndexError, AttributeError, TypeError):
        return None
    if not user_id or not account_id:
        return None
    return str(user_id), str(account_id)


def renderer_owner_key(identity: tuple[str, str]) -> str:
    # Повторяет формулу приложения: sha256(JSON.stringify([userId, accountId])).
    encoded = json.dumps(list(identity), separators=(",", ":"), ensure_ascii=False)
    return hashlib.sha256(encoded.encode("utf-8")).hexdigest()


def _mentions_account(key: str, value, identity: tuple[str, str]) -> bool:
    text = key + json.dumps(value, ensure_ascii=False)
    return any(part in text for part in identity)


def carry_projects_to_account(
    source: tuple[str, str] | None,
    target: tuple[str, str] | None,
    path: Path,
) -> bytes | None:
    """Оставляет проекты и историю интерфейса на месте при смене аккаунта.

    ChatGPT/Codex 157+ хранит проекты отдельно для каждого аккаунта и при входе
    в другой аккаунт показывает его собственный (часто пустой) список. Пока
    приложение закрыто, объявляем новый аккаунт владельцем текущего состояния:
    общие данные (проекты, порядок, история) остаются, а данные, привязанные
    к аккаунту (личность, кэш моделей, питомцы и т. п.), меняются местами.
    Возвращает новое содержимое для атомарной записи после проверки профиля.
    """
    if not source or not target or source == target or not path.is_file():
        return None
    data = json.loads(path.read_text(encoding="utf-8"))
    state = data.get(ACCOUNT_RENDERER_STATE_KEY)
    atoms = data.get(PERSISTED_ATOMS_KEY)
    if not isinstance(state, dict) or not isinstance(atoms, dict):
        return None
    inactive = state.get("inactive")
    if not isinstance(inactive, dict):
        return None
    source_key = renderer_owner_key(source)
    target_key = renderer_owner_key(target)
    if state.get("owner") != source_key:
        # Состояние принадлежит не тому аккаунту, с которого уходим, —
        # не вмешиваемся и даём приложению разобраться самому.
        return None

    target_stash = inactive.pop(target_key, None) or {}
    target_atoms = target_stash.get("atoms") if isinstance(target_stash, dict) else None

    # Полная копия для прежнего аккаунта — в том же виде, в каком её сохраняет
    # само приложение, чтобы переключение внутри Codex тоже работало.
    inactive[source_key] = {
        "atoms": dict(atoms),
        "globals": {
            key: value
            for key, value in data.items()
            if key not in (PERSISTED_ATOMS_KEY, ACCOUNT_RENDERER_STATE_KEY)
        },
    }

    carried = {
        key: value
        for key, value in atoms.items()
        if not _mentions_account(key, value, source)
    }
    if isinstance(target_atoms, dict):
        for key, value in target_atoms.items():
            if _mentions_account(key, value, target):
                carried[key] = value

    data[PERSISTED_ATOMS_KEY] = carried
    state["owner"] = target_key

    return json.dumps(data, ensure_ascii=False).encode()


def set_root_key(text: str, key: str, value: str) -> str:
    first_table = re.search(r"(?m)^\s*\[", text)
    split_at = first_table.start() if first_table else len(text)
    root, tables = text[:split_at], text[split_at:]
    line = f'{key} = {json.dumps(value, ensure_ascii=False)}'
    pattern = re.compile(rf"(?m)^\s*{re.escape(key)}\s*=.*$")
    if pattern.search(root):
        root = pattern.sub(line, root, count=1)
    else:
        model_match = re.search(r"(?m)^\s*model\s*=.*$", root)
        if model_match:
            end = model_match.end()
            root = root[:end] + "\n" + line + root[end:]
        else:
            root = line + "\n" + root
    return root + tables


def remove_root_key(text: str, key: str) -> str:
    """Drop a top-level key so a stale value cannot survive a switch."""
    first_table = re.search(r"(?m)^\s*\[", text)
    split_at = first_table.start() if first_table else len(text)
    root, tables = text[:split_at], text[split_at:]
    root = re.sub(rf"(?m)^\s*{re.escape(key)}\s*=.*\n?", "", root)
    return root + tables


def stop_desktop_codex_server() -> None:
    pids = desktop_codex_server_pids()
    for pid in pids:
        try:
            os.kill(pid, 15)
        except ProcessLookupError:
            pass
    deadline = time.time() + 5
    while time.time() < deadline and desktop_codex_server_pids():
        time.sleep(0.25)
    for pid in desktop_codex_server_pids():
        try:
            os.kill(pid, 9)
        except ProcessLookupError:
            pass


def launch_environment() -> dict[str, str]:
    env = os.environ.copy()
    for key in list(env):
        if key.startswith("ORCA_") or key in {
            "CODEX_HOME",
            "CODEX_THREAD_ID",
            "ORCA_PANE_KEY",
            "ORCA_TERMINAL_HANDLE",
            "OPENCODE_CONFIG",
            "OPENCODE_CONFIG_DIR",
            "TERM_PROGRAM",
            "TERM_PROGRAM_VERSION",
        }:
            env.pop(key, None)
    env["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin:/usr/local/bin:/opt/homebrew/bin"
    return env


def desktop_codex_server_pids() -> list[int]:
    output = subprocess.check_output(["/bin/ps", "-axo", "pid=,command="], text=True, timeout=5)
    resources = str(DESKTOP / "Contents/Resources")
    binaries = ("codex", "codex-cli/bin/codex", "codex-cli/CodexCLI.app/Contents/MacOS/codex")
    prefixes = tuple(f"{resources}/{binary} app-server" for binary in binaries)
    matches = []
    for line in output.splitlines():
        parts = line.split(None, 1)
        if len(parts) == 2 and any((parts[1] + " ").startswith(p + " ") for p in prefixes):
            matches.append(int(parts[0]))
    return matches


def require(condition):
    if not condition:
        raise ValueError("Invalid profile or configuration")


def registry():
    for path in ORCA_DATA_PATHS:
        if path.exists():
            records = json.loads(path.read_bytes())["settings"].get("codexManagedAccounts")
            if records is not None:
                require(isinstance(records, list))
                return records
    return []


def managed_auth(record):
    key = record["id"]
    require(key and key not in (".", "..") and "/" not in key)
    require(record.get("managedHomeRuntime") in (None, "host"))
    home = Path(record.get("managedHomePath") or ACCOUNTS_ROOT / key / "home")
    require(home.resolve() == ACCOUNTS_ROOT.resolve() / key / "home")
    path = home / "auth.json"
    require(not path.is_symlink())
    return path


def credentials(path):
    snapshot = path.read_bytes()
    data = json.loads(snapshot)
    tokens = data["tokens"]
    require(data.get("auth_mode", "chatgpt") == "chatgpt" and not data.get("OPENAI_API_KEY"))
    require(all(isinstance(tokens.get(k), str) and tokens[k].strip()
                for k in ("account_id", "access_token", "refresh_token")))
    identity = auth_identity(tokens)
    require(identity and identity[1] == tokens["account_id"])
    return identity, snapshot


def native_config(expected):
    original = NATIVE_CONFIG_PATH.read_text(encoding="utf-8")
    config = tomllib.loads(original)
    require(config.get("forced_login_workspace_id", expected) == expected)
    require(config.get("cli_auth_credentials_store", "file") == "file")
    require(not config.get("profile") and config.get("forced_login_method", "chatgpt") == "chatgpt")
    updated = original
    require(isinstance(config.get("model_provider", "openai"), str))
    if config.get("model_provider", "openai") != "openai":
        updated = set_root_key(updated, "model_provider", "openai")
        updated = set_root_key(updated, "model", "gpt-5.6-luna")
        config.update(model_provider="openai", model="gpt-5.6-luna")
    if "model_catalog_json" in config:
        updated = remove_root_key(updated, "model_catalog_json")
        del config["model_catalog_json"]
    require(tomllib.loads(updated) == config)
    return updated.encode() if original != updated else None


def prepare(key, expected):
    require(not any(p.is_symlink() for p in (NATIVE_CONFIG_PATH, NATIVE_AUTH_PATH, NATIVE_GLOBAL_STATE_PATH)))
    config = native_config(expected)
    current, native_snapshot = credentials(NATIVE_AUTH_PATH)
    records = registry()

    def owner(provider_id):
        matches = [r for r in records if (r.get("providerAccountId") or r.get("workspaceAccountId")) == provider_id]
        require(len(matches) <= 1)
        return matches[0] if matches else None

    target = owner(expected)
    if key:
        require(target and target["id"] == key and sum(r["id"] == key for r in records) == 1)
        if current[1] == expected:
            # Never restore an older snapshot over refreshed native credentials.
            saved = managed_auth(target)
            require(not saved.exists() or credentials(saved)[0] == current)
    else:
        require(current[1] == expected)
    changes = {}
    if current[1] != expected:
        selected = managed_auth(target)
        identity, selected_snapshot = credentials(selected)
        require(identity[1] == expected)
        previous = owner(current[1])
        if previous:
            saved = managed_auth(previous)
            require(saved != selected and saved.parent.is_dir())
            require(not saved.exists() or credentials(saved)[0] == current)
            changes[saved] = native_snapshot
        state = carry_projects_to_account(current, identity, NATIVE_GLOBAL_STATE_PATH)
        if state:
            changes[NATIVE_GLOBAL_STATE_PATH] = state
        changes[NATIVE_AUTH_PATH] = selected_snapshot
    if config:
        changes[NATIVE_CONFIG_PATH] = config
    return current, changes, native_snapshot


def replace(path, content):
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as temp:
        try:
            temp.write(content)
            temp.flush()
            os.fsync(temp.fileno())
            os.replace(temp.name, path)
        finally:
            Path(temp.name).unlink(missing_ok=True)


def select_account(key, expected, quit_desktop):
    require(expected)
    current, changes, native_snapshot = prepare(key, expected)
    if changes:
        quit_desktop()
        stop_desktop_codex_server()
        require(not desktop_codex_server_pids())
        # Desktop can flush newer tokens and renderer state while quitting.
        latest, changes, native_snapshot = prepare(key, expected)
        require(latest == current)

    originals = {}
    try:
        for path, content in changes.items():
            original = path.read_bytes() if path.exists() else None
            if path == NATIVE_AUTH_PATH:
                require(original == native_snapshot)
            if original is not None:
                replace(path.with_name(path.name + ".switcher-bak"), original)
            replace(path, content)
            originals[path] = original
        require(credentials(NATIVE_AUTH_PATH)[0][1] == expected and native_config(expected) is None)
        subprocess.run(["/usr/bin/open", str(DESKTOP)], check=True, timeout=15, env=launch_environment())
    except Exception:
        for path, original in reversed(originals.items()):
            if path.read_bytes() == changes[path]:
                if original is None:
                    path.unlink()
                else:
                    replace(path, original)
        raise


def request_quit():
    print("quit", flush=True)
    require(sys.stdin.readline() == "stopped\n")


if __name__ == "__main__":
    try:
        DESKTOP = Path(sys.argv[1])
        select_account(sys.argv[2], sys.argv[3], request_quit)
    except Exception:
        # Never forward exception text, file contents or subprocess diagnostics.
        sys.exit(1)
