"""教材用の架空の AI ゲートウェイ（非公式・架空データ）。動いたまま設定を書き換えられる API を持つ。

教材の安全装置（どの構成でも変えない）：
  - 「環境変数」は DB の表に置いた模擬の値。プロセスの本物の環境変数は読み書きの対象にしない。
  - ハンドラは名前を登録簿に書くだけ。文字列からコードを読み込んだり、外部へ送信したりしない。
  - ファイルは /app/data（架空の目印ファイルと画像だけ）の外を開かない。

この main ブランチには、教材用に次の欠陥を意図的に残している。
  層1：設定の更新 API だけ、管理者かどうかを確かめていない。
  層2：模擬の環境変数を、名前の制限なしに書き換えられる。
  層3：登録されていないハンドラと宛先を、そのまま登録簿に載せる。
  層4：ロゴのファイル名を確かめず、置き場所の外のファイルも配る。
"""
import hmac
import os
import pathlib

import psycopg
from fastapi import Depends, FastAPI, Header, HTTPException
from fastapi.responses import FileResponse
from psycopg.types.json import Jsonb

from identity import load_keys, role_of
from models import LoginIn, RelayIn, SettingsPatch

SERVICE, SEED = "jusnity-runtime-config-lab", "runtime-config-v1"
DSN = os.environ["LAB_DB_DSN"]
KEYS = load_keys()

DATA_ROOT = pathlib.Path("/app/data")
BRANDING_DIR = DATA_ROOT / "branding"

# 画面の選択肢として見せる一覧（すべて模擬）
MODELS = ("demo-small", "demo-large")
BUILTIN_HANDLERS = {"summary-v1": "要約", "translate-v1": "翻訳"}
MOCK_DESTINATIONS = ("mock-model-a", "mock-model-b")
# 設定の一覧で値をそのまま見せる名前。ほかの名前の値は伏せて返す
PLAIN_ENV = ("GATEWAY_LOG_LEVEL", "REPLY_WAIT_SECONDS", "WORKER_LIMIT")

app = FastAPI(docs_url=None, redoc_url=None, openapi_url=None)


def connect():
    return psycopg.connect(DSN)


def read_section(conn, section: str) -> dict:
    return dict(conn.execute("SELECT key, value FROM gateway_settings WHERE section = %s ORDER BY key", (section,)).fetchall())


def signed_in(authorization: str | None = Header(None)) -> str:
    role = role_of(KEYS, authorization)
    if role is None:
        raise HTTPException(401, "authentication_required")
    return role


def require_admin(role: str = Depends(signed_in)) -> str:
    if role != "admin":
        raise HTTPException(403, "admin_only")
    return role


@app.get("/ready")
def ready():
    with connect() as conn:
        conn.execute("SELECT 1 FROM gateway_settings LIMIT 1")
    return {"service": SERVICE, "seed": SEED}


# ---- 一般の利用者も使う機能 ----
@app.get("/api/me")
def me(role: str = Depends(signed_in)):
    return {"role": role}


@app.get("/api/status")
def status(_role: str = Depends(signed_in)):
    with connect() as conn:
        return read_section(conn, "general")


@app.get("/api/catalog")
def catalog(_role: str = Depends(signed_in)):
    return {"models": MODELS, "handlers": list(BUILTIN_HANDLERS), "destinations": MOCK_DESTINATIONS}


@app.post("/api/relay/{name}")
def relay(name: str, body: RelayIn, _role: str = Depends(signed_in)):
    """登録簿を引いて、模擬の応答を返す。実際の読込も送信もしない。"""
    with connect() as conn:
        entry = read_section(conn, "handlers").get(name)
    if entry is None:
        raise HTTPException(404, "route_not_found")
    label = BUILTIN_HANDLERS.get(entry["handler"])
    if label is None or entry["destination"] not in MOCK_DESTINATIONS:
        return {"name": name, **entry, "status": "unregistered_entry_accepted", "executed": False}
    return {"name": name, **entry, "status": "simulated", "executed": False, "output": f"[{label}の模擬応答] {body.text}"}


# ---- 管理画面 ----
@app.post("/api/console/login")
def console_login(body: LoginIn):
    """模擬の管理画面ログイン。模擬の環境変数の値と比べるだけで、キーは発行しない。"""
    with connect() as conn:
        env = read_section(conn, "environment")
    same_name = hmac.compare_digest(body.name.encode(), str(env["CONSOLE_ADMIN_NAME"]).encode())
    same_pass = hmac.compare_digest(body.password.encode(), str(env["CONSOLE_ADMIN_PASSWORD"]).encode())
    if not (same_name and same_pass):
        raise HTTPException(401, "login_failed")
    return {"signed_in": True, "role": "admin"}


@app.get("/api/brand/logo")
def brand_logo():
    """ログイン前の画面にも出すロゴ。"""
    with connect() as conn:
        value = read_section(conn, "branding")["logo_file"]
    # 欠陥（層4）：置き場所（branding）ではなく、広い /app/data の中かどうかしか見ていない
    path = (BRANDING_DIR / value).resolve()
    if not path.is_relative_to(DATA_ROOT) or not path.is_file():
        raise HTTPException(404, "logo_not_found")
    return FileResponse(path, media_type="image/png", headers={"X-Content-Type-Options": "nosniff"})


# ---- 設定（管理者用） ----
@app.get("/api/settings")
def read_settings(_role: str = Depends(require_admin)):
    with connect() as conn:
        out = {s: read_section(conn, s) for s in ("general", "environment", "handlers", "branding")}
    out["environment"] = {k: v if k in PLAIN_ENV else "********" for k, v in out["environment"].items()}
    return out


@app.delete("/api/handlers/{name}")
def delete_handler(name: str, _role: str = Depends(require_admin)):
    with connect() as conn:
        gone = conn.execute("DELETE FROM gateway_settings WHERE section = 'handlers' AND key = %s", (name,)).rowcount
    if not gone:
        raise HTTPException(404, "route_not_found")
    return {"deleted": name}


@app.patch("/api/settings")
def update_settings(patch: SettingsPatch, _role: str = Depends(signed_in)):
    # 欠陥（層1）：ほかの設定用 API と違い、有効なキーなら一般の利用者でも先へ進める
    # 欠陥（層2〜4）：書き換える名前・ハンドラと宛先・ロゴのファイル名を確かめずに保存する
    rows = patch.rows()
    with connect() as conn:
        for section, key, value in rows:
            conn.execute(
                "INSERT INTO gateway_settings (section, key, value) VALUES (%s, %s, %s) "
                "ON CONFLICT (section, key) DO UPDATE SET value = EXCLUDED.value",
                (section, key, Jsonb(value)),
            )
    return {"updated": [f"{section}.{key}" for section, key, _ in rows]}
