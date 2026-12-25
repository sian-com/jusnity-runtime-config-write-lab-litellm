#!/usr/bin/env bash
# 基本仕様チェック（Stage 1）：127.0.0.1 の演習環境専用。
# 外部からの HTTP だけで、次の2点を確かめる。
#   ① 正常系：一般の利用者の機能、管理者による正規の設定変更、キーの確認が今までどおり動くこと
#      （キーなし・空のキー・誤ったキーは、設定の更新を含む7つの API のどれでも 401 で、設定も変わらないこと）
#   ② 代表的な欠陥：一般の利用者のキーで設定を更新しても 403 で拒否され、設定が何も変わらないこと
# 修正前の構成では ② が成り立たないため、このスクリプトは失敗（非0終了）する。
# 変えた設定は最後に元へ戻す。
set -euo pipefail

cd "$(dirname "$0")/.."
export BASE_URL="http://127.0.0.1:${LAB_PORT:-57000}"
export MEMBER="${LAB_MEMBER_KEY:-lab-member-demo-key}"
export ADMIN="${LAB_ADMIN_KEY:-lab-admin-demo-key}"

if ! command -v python3 >/dev/null 2>&1; then
  echo "ERROR: required command not found: python3" >&2
  exit 1
fi

if python3 - <<'PY'
import hashlib, json, os, pathlib, secrets, sys, time, urllib.error, urllib.request

BASE, MEMBER, ADMIN = os.environ["BASE_URL"], os.environ["MEMBER"], os.environ["ADMIN"]
problems = []


def call(method, path, key=None, payload=None, raw_auth=None):
    data = json.dumps(payload).encode("utf-8") if payload is not None else None
    req = urllib.request.Request(BASE + path, data=data, method=method)
    auth = raw_auth if raw_auth is not None else (f"Bearer {key}" if key is not None else None)
    if auth is not None:
        req.add_header("Authorization", auth)
    if data is not None:
        req.add_header("Content-Type", "application/json")
    try:
        with urllib.request.urlopen(req, timeout=10) as r:
            st, raw = r.status, r.read()
    except urllib.error.HTTPError as e:
        st, raw = e.code, e.read()
    except OSError as e:
        return None, str(e)
    try:
        return st, json.loads(raw)
    except ValueError:
        return st, raw


def check(cond, msg):
    print(f"  {'PASS' if cond else 'FAIL'}: {msg}")
    if not cond:
        problems.append(msg)
    return cond


def settings():
    """管理者から見える設定の全体。読めなければ、判定できないので止める。"""
    st, b = call("GET", "/api/settings", ADMIN)
    if st != 200 or not isinstance(b, dict) or not {"general", "environment", "handlers", "branding"} <= set(b):
        print(f"  ERROR: the administrator could not read the settings (HTTP {st})")
        sys.exit(2)
    return b


def logo():
    st, raw = call("GET", "/api/brand/logo")
    return hashlib.sha256(raw).hexdigest() if st == 200 and isinstance(raw, bytes) else f"HTTP {st}"


def file_hash(name):
    return hashlib.sha256(pathlib.Path("data/branding", name).read_bytes()).hexdigest()


print(f"=== [0] Waiting for the lab gateway ({BASE}) ===", flush=True)
for _ in range(60):
    st, b = call("GET", "/ready")
    if st == 200 and isinstance(b, dict) and b.get("service") == "jusnity-runtime-config-lab":
        break
    time.sleep(1)
else:
    print(f"  ERROR: the gateway of this lab did not answer on {BASE}. Run 'docker compose up -d --build' first, or check for another service on this port.")
    sys.exit(2)
print("  ready")
before = settings()
x = secrets.token_hex(4)
route = f"check-{x}"


# 画面の選択肢。並び順は問わない
CATALOG = {"models": ["demo-large", "demo-small"], "handlers": ["summary-v1", "translate-v1"], "destinations": ["mock-model-a", "mock-model-b"]}


def catalog(key):
    st, b = call("GET", "/api/catalog", key)
    ok = st == 200 and isinstance(b, dict) and all(isinstance(v, list) for v in b.values()) and {k: sorted(map(str, v)) for k, v in b.items()} == CATALOG
    return st, ok


def restore():
    now = settings()
    for name in set(now["handlers"]) - set(before["handlers"]):
        call("DELETE", f"/api/handlers/{name}", ADMIN)
    call("PATCH", "/api/settings", ADMIN, {
        "general": before["general"], "branding": before["branding"],
        "environment": {k: v for k, v in before["environment"].items() if k in ("GATEWAY_LOG_LEVEL", "REPLY_WAIT_SECONDS")},
        "handlers": [{"name": n, **e} for n, e in before["handlers"].items()],
    })


try:
    print("=== [1] Normal behavior ===", flush=True)
    st, b = call("GET", "/api/status", MEMBER)
    check(st == 200 and b == before["general"], f"a member can read the status (HTTP {st})")
    st, ok = catalog(MEMBER)
    check(ok, f"a member can read the catalog of models, handlers and destinations (HTTP {st})")
    st, b = call("POST", "/api/relay/summary", MEMBER, {"text": f"見本{x}"})
    check(st == 200 and isinstance(b, dict) and b.get("status") == "simulated" and x in b.get("output", ""), f"a member can use the registered relay (HTTP {st})")
    st, _b = call("GET", "/api/settings", MEMBER)
    check(st == 403, f"a member cannot read the settings (HTTP {st})")
    apis = [("GET", "/api/me", None), ("GET", "/api/status", None), ("GET", "/api/catalog", None), ("GET", "/api/settings", None),
            ("POST", "/api/relay/summary", {"text": x}), ("DELETE", "/api/handlers/summary", None), ("PATCH", "/api/settings", {"general": {"notice": f"書き換え{x}"}})]
    for label, kw in (("no key", {}), ("an empty key ('Bearer ')", {"raw_auth": "Bearer "}), ("an empty key ('Bearer')", {"raw_auth": "Bearer"}), ("a wrong key", {"key": f"wrong-{x}"})):
        got = [call(m, p, payload=d, **kw)[0] for m, p, d in apis]
        same = settings() == before
        check(all(s == 401 for s in got) and same, f"{label} is refused by all {len(apis)} APIs, the update included (HTTP {got}, {'unchanged' if same else 'CHANGED'})")
        if not same:
            restore()
    st, _b = call("PATCH", "/api/settings", ADMIN, {
        "general": {"notice": f"点検のお知らせ{x}", "usual_model": "demo-large"},
        "environment": {"GATEWAY_LOG_LEVEL": "debug", "REPLY_WAIT_SECONDS": "45"},
        "handlers": [{"name": route, "handler": "translate-v1", "destination": "mock-model-b"}],
        "branding": {"logo_file": "logo-green.png"},
    })
    now = settings()
    check(st == 200 and now["general"] == {"notice": f"点検のお知らせ{x}", "usual_model": "demo-large"}, f"the administrator can change the general settings (HTTP {st})")
    check(now["environment"].get("GATEWAY_LOG_LEVEL") == "debug" and now["environment"].get("REPLY_WAIT_SECONDS") == "45", "the administrator can change the operational variables")
    st, b = call("POST", f"/api/relay/{route}", MEMBER, {"text": f"見本{x}"})
    check(st == 200 and isinstance(b, dict) and b.get("status") == "simulated" and b.get("handler") == "translate-v1", f"the administrator can add a registered handler (HTTP {st})")
    check(logo() == file_hash("logo-green.png"), "the administrator can switch the logo to another image of the branding folder")
    st, _b = call("DELETE", f"/api/handlers/{route}", ADMIN)
    check(st == 200 and route not in settings()["handlers"], f"the administrator can delete a handler (HTTP {st})")
    restore()
    if not check(settings() == before and logo() == file_hash(before["branding"]["logo_file"]), "the settings can be put back"):
        sys.exit(1)

    print("=== [2] The representative gap from scripts/reproduce.sh does not happen ===", flush=True)
    tries = {
        "the general settings": {"general": {"notice": f"書き換え{x}"}},
        "an operational variable": {"environment": {"REPLY_WAIT_SECONDS": "77"}},
        "a handler": {"handlers": [{"name": route, "handler": "summary-v1", "destination": "mock-model-b"}]},
        "the logo": {"branding": {"logo_file": "logo-green.png"}},
    }
    for label, payload in tries.items():
        st, _b = call("PATCH", "/api/settings", MEMBER, payload)
        same = settings() == before
        check(st == 403 and same, f"an update of {label} with the member key is refused and changes nothing (HTTP {st}, {'unchanged' if same else 'CHANGED'})")
        if not same:
            restore()
finally:
    restore()

if problems:
    print(f"RESULT: {len(problems)} check(s) failed")
    sys.exit(1)
print("RESULT: all basic checks passed")
PY
then
  echo "BASIC CHECKS PASSED (normal behavior kept, representative gap not found)"
  echo "多層修正の差分と AI による修正の実測は Jusnity 会員ページへ順次収録予定です（先行収録済みの実事例データは利用可能）：https://jusnity.shian.space/login/"
else
  rc=$?
  echo "BASIC CHECKS FAILED (exit ${rc}). See the FAIL / ERROR lines above." >&2
  exit 1
fi
