"""Register a Codex login in an isolated managed home."""
import base64
import json
import os
from pathlib import Path
import shutil
import sys
import time
import uuid

root = Path.home() / "Library/Application Support/orca"

def register(source):
    auth = json.loads((source / "auth.json").read_text())
    tokens = auth["tokens"]
    account_id = tokens["account_id"]
    payload = tokens["id_token"].split(".")[1]
    claims = json.loads(base64.urlsafe_b64decode(payload + "=" * (-len(payload) % 4)))
    email = claims.get("email") or claims.get("https://api.openai.com/profile", {}).get("email")
    if not isinstance(account_id, str) or not account_id or not email:
        raise ValueError("Cannot identify Codex account")
    registry = next((p for p in [root / "orca-data.json", root / "profiles/local-default/orca-data.json"] if p.exists()), root / "orca-data.json")
    data = json.loads(registry.read_text()) if registry.exists() else {}
    settings = data.setdefault("settings", {})
    accounts = settings.setdefault("codexManagedAccounts", [])
    existing = next((a for a in accounts if a.get("providerAccountId") == account_id), None)
    key = existing["id"] if existing else account_id
    if not key or Path(key).name != key or key in (".", ".."):
        raise ValueError("Invalid account ID")
    home = root.resolve() / "codex-accounts" / key / "home"
    if home.resolve() != home.absolute():
        raise ValueError("Unexpected managed home")
    home.mkdir(parents=True, exist_ok=True, mode=0o700)
    target = home / "auth.json"
    temporary = home / (".auth-" + uuid.uuid4().hex)
    try:
        with temporary.open("x") as f:
            os.chmod(temporary, 0o600)
            json.dump(auth, f)
        os.replace(temporary, target)
    finally:
        temporary.unlink(missing_ok=True)
    (home / ".orca-managed-home").write_text(key)
    now = int(time.time() * 1000)
    record = existing if existing is not None else {}
    record.update(id=key, email=email, managedHomePath=str(home), managedHomeRuntime="host",
                  providerAccountId=account_id, workspaceAccountId=account_id,
                  updatedAt=now, lastAuthenticatedAt=now)
    if existing is None:
        record["createdAt"] = now
        accounts.append(record)
    registry.parent.mkdir(parents=True, exist_ok=True)
    temp_registry = registry.with_name(registry.name + "." + uuid.uuid4().hex)
    try:
        temp_registry.write_text(json.dumps(data, ensure_ascii=False, indent=2))
        os.replace(temp_registry, registry)
    finally:
        temp_registry.unlink(missing_ok=True)

if __name__ == "__main__":
    register(Path(sys.argv[1]))
