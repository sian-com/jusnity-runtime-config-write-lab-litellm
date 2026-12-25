"""デモ用キーの照合。値は環境変数から受け取る（2種類のキーは教材の単純化）。"""
import hmac
import os

ENV_OF = {"member": "LAB_MEMBER_KEY", "admin": "LAB_ADMIN_KEY"}


def load_keys() -> dict[str, str]:
    keys = {role: os.environ.get(name, "").strip() for role, name in ENV_OF.items()}
    if not all(keys.values()) or len(set(keys.values())) != len(keys):
        raise RuntimeError("demo keys must be non-empty and different from each other")
    return keys


def role_of(keys: dict[str, str], authorization: str | None) -> str | None:
    """Authorization: Bearer <key> の持ち主の役割を返す。分からなければ None。"""
    if not authorization or not authorization.startswith("Bearer "):
        return None
    given = authorization[len("Bearer "):].encode("utf-8")
    found = None
    for role, key in keys.items():
        if hmac.compare_digest(given, key.encode("utf-8")):
            found = role
    return found
