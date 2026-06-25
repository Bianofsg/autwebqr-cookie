#!/usr/bin/env python3
"""
AutWebQR_Cookie local.

Modos principais:
  --pair  cadastra um celular autorizado
  --auth  solicita aprovacao de um celular ja cadastrado

Retornos do modo --auth:
  0 = aprovado
  1 = negado, expirado ou erro
"""

from __future__ import annotations

import argparse
import base64
import ctypes
import hashlib
import html
import io
import json
import os
import secrets
import shutil
import socket
import sqlite3
import subprocess
import sys
import threading
import time
import tempfile
import urllib.parse
import webbrowser
from datetime import datetime, timezone
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path


APP_NAME = "AutWebQR_Cookie"
COOKIE_NAME = "authqr_device"
COOKIE_MAX_AGE_SECONDS = 5 * 365 * 24 * 60 * 60


def agora_iso() -> str:
    return datetime.now(timezone.utc).replace(microsecond=0).isoformat()


def token_hash(token: str) -> str:
    return hashlib.sha256(token.encode("utf-8")).hexdigest()


def novo_token(bytes_len: int = 32) -> str:
    return base64.urlsafe_b64encode(secrets.token_bytes(bytes_len)).decode("ascii").rstrip("=")


def default_base_dir() -> Path:
    env_dir = os.environ.get("AUTHQR_HOME")
    if env_dir:
        return Path(env_dir)
    program_data = os.environ.get("ProgramData")
    if program_data:
        return Path(program_data) / "WinServices" / "AutWebQR_Cookie"
    return Path.cwd() / "AutWebQR_Cookie"


def default_db_path() -> Path:
    return default_base_dir() / "authqr.db"


def is_admin() -> bool:
    if os.name != "nt":
        try:
            return os.geteuid() == 0  # type: ignore[attr-defined]
        except Exception:
            return False
    try:
        return bool(ctypes.windll.shell32.IsUserAnAdmin())
    except Exception:
        return False


def init_db(db_path: Path) -> None:
    db_path.parent.mkdir(parents=True, exist_ok=True)
    with sqlite3.connect(db_path) as conn:
        conn.execute(
            """
            CREATE TABLE IF NOT EXISTS auth_devices (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                name TEXT NOT NULL,
                token_hash TEXT NOT NULL UNIQUE,
                active INTEGER NOT NULL DEFAULT 1,
                created_at TEXT NOT NULL,
                last_used_at TEXT
            )
            """
        )
        conn.execute(
            """
            CREATE TABLE IF NOT EXISTS auth_attempts (
                id TEXT PRIMARY KEY,
                nonce TEXT NOT NULL,
                action TEXT NOT NULL,
                usuario TEXT NOT NULL,
                computador TEXT NOT NULL,
                status TEXT NOT NULL,
                device_id INTEGER,
                created_at TEXT NOT NULL,
                expires_at INTEGER NOT NULL,
                decided_at TEXT
            )
            """
        )
        conn.execute(
            """
            CREATE TABLE IF NOT EXISTS auth_logs (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                created_at TEXT NOT NULL,
                usuario TEXT NOT NULL,
                computador TEXT NOT NULL,
                action TEXT NOT NULL,
                device_name TEXT,
                result TEXT NOT NULL,
                remote_addr TEXT
            )
            """
        )
        conn.commit()


def db_connect(db_path: Path) -> sqlite3.Connection:
    conn = sqlite3.connect(db_path, timeout=10)
    conn.row_factory = sqlite3.Row
    return conn


def get_lan_ip() -> str:
    override = os.environ.get("AUTHQR_HOST")
    if override:
        return override
    try:
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        s.connect(("8.8.8.8", 80))
        ip = s.getsockname()[0]
        s.close()
        return ip
    except Exception:
        pass
    try:
        return socket.gethostbyname(socket.gethostname())
    except Exception:
        return "127.0.0.1"


def make_qr_png(data: str) -> bytes | None:
    try:
        import qrcode
    except Exception:
        return None

    img = qrcode.make(data)
    out = io.BytesIO()
    img.save(out, format="PNG")
    return out.getvalue()


class PcBrowserWindow:
    def __init__(self, process: subprocess.Popen | None = None, temp_dir: str | None = None):
        self.process = process
        self.temp_dir = temp_dir


def find_browser_exe() -> tuple[str, str]:
    if os.name != "nt":
        return "", ""

    # Chrome costuma abrir sem a tela de sincronizacao da conta Microsoft.
    # Se nao existir, usamos Edge com flags para bloquear first-run/sync.
    candidates = [
        ("chrome", os.path.join(os.environ.get("ProgramFiles", ""), "Google", "Chrome", "Application", "chrome.exe")),
        ("chrome", os.path.join(os.environ.get("ProgramFiles(x86)", ""), "Google", "Chrome", "Application", "chrome.exe")),
        ("chrome", os.path.join(os.environ.get("LocalAppData", ""), "Google", "Chrome", "Application", "chrome.exe")),
        ("edge", os.path.join(os.environ.get("ProgramFiles(x86)", ""), "Microsoft", "Edge", "Application", "msedge.exe")),
        ("edge", os.path.join(os.environ.get("ProgramFiles", ""), "Microsoft", "Edge", "Application", "msedge.exe")),
        ("edge", os.path.join(os.environ.get("LocalAppData", ""), "Microsoft", "Edge", "Application", "msedge.exe")),
    ]
    for kind, candidate in candidates:
        if candidate and os.path.isfile(candidate):
            return candidate, kind
    return "", ""


def open_pc_browser_window(url: str) -> PcBrowserWindow:
    browser, browser_kind = find_browser_exe()
    if browser:
        temp_dir = tempfile.mkdtemp(prefix="authqr_browser_")
        args = [
            browser,
            f"--app={url}",
            "--new-window",
            "--no-first-run",
            "--no-default-browser-check",
            "--disable-sync",
            "--disable-extensions",
            f"--user-data-dir={temp_dir}",
        ]
        if browser_kind == "edge":
            args.extend(
                [
                    "--inprivate",
                    "--disable-features=msEdgeEnableNurturingFramework,msEdgeOnRampFRE,msShowSigninDialog,msImplicitSignin,msSingleSignOn,msSync",
                ]
            )
        process = subprocess.Popen(
            args,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
        return PcBrowserWindow(process, temp_dir)

    webbrowser.open(url)
    return PcBrowserWindow()


def close_pc_browser_window(window: PcBrowserWindow | None) -> None:
    if not window:
        return

    process = window.process
    if process and process.poll() is None:
        try:
            if os.name == "nt":
                subprocess.run(
                    ["taskkill", "/PID", str(process.pid), "/T", "/F"],
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                    check=False,
                )
            else:
                process.terminate()
        except Exception:
            pass

    if window.temp_dir:
        shutil.rmtree(window.temp_dir, ignore_errors=True)


def page(title: str, body: str, refresh_seconds: int | None = None, close_on_done: bool = False) -> bytes:
    refresh = ""
    if refresh_seconds:
        refresh = f'<meta http-equiv="refresh" content="{int(refresh_seconds)}">'
    close_script = ""
    if close_on_done:
        close_script = """
  <script>
    async function verificarStatusAutWebQR_Cookie() {
      try {
        const resp = await fetch('/status', { cache: 'no-store' });
        const data = await resp.json();
        if (data.status && data.status !== 'pending') {
          document.body.innerHTML = '<main><h1>Processo finalizado</h1><p>Esta janela sera fechada automaticamente.</p></main>';
          setTimeout(() => {
            window.open('', '_self');
            window.close();
          }, 350);
        }
      } catch (e) {}
    }
    setInterval(verificarStatusAutWebQR_Cookie, 800);
    verificarStatusAutWebQR_Cookie();
  </script>
"""
    doc = f"""<!doctype html>
<html lang="pt-BR">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width,initial-scale=1">
  {refresh}
  <title>{html.escape(title)}</title>
  <style>
    :root {{ color-scheme: light; }}
    * {{ box-sizing: border-box; }}
    body {{
      margin: 0;
      font-family: Segoe UI, Arial, sans-serif;
      color: #16202a;
      background: #f4f6f8;
      min-height: 100vh;
      display: grid;
      place-items: center;
      padding: 24px;
    }}
    main {{
      width: min(520px, 100%);
      background: white;
      border: 1px solid #d9e0e7;
      border-radius: 8px;
      padding: 22px;
      box-shadow: 0 10px 24px rgba(20, 31, 43, .08);
    }}
    h1 {{ font-size: 22px; margin: 0 0 14px; }}
    p {{ line-height: 1.45; }}
    .muted {{ color: #5e6b78; font-size: 14px; }}
    .qr {{ width: 280px; max-width: 100%; display: block; margin: 12px auto; }}
    .url {{
      overflow-wrap: anywhere;
      background: #f0f3f6;
      border: 1px solid #dce3ea;
      border-radius: 6px;
      padding: 10px;
      font-size: 13px;
    }}
    button {{
      width: 100%;
      border: 0;
      border-radius: 6px;
      padding: 14px 16px;
      font-size: 17px;
      font-weight: 600;
      cursor: pointer;
      margin-top: 10px;
    }}
    .approve {{ background: #176b3a; color: white; }}
    .deny {{ background: #b42318; color: white; }}
    .secondary {{ background: #e8edf2; color: #17212b; }}
    code {{ background: #edf1f5; padding: 2px 4px; border-radius: 4px; }}
  </style>
</head>
<body>
  <main>{body}</main>
  {close_script}
</body>
</html>"""
    return doc.encode("utf-8")


class AuthState:
    def __init__(self, db_path: Path, mode: str, timeout: int, public_url: str):
        self.db_path = db_path
        self.mode = mode
        self.timeout = timeout
        self.public_url = public_url
        self.finished = threading.Event()
        self.result = "pending"
        self.device_name = ""


class Handler(BaseHTTPRequestHandler):
    server_version = "AutWebQR_Cookie/0.1"

    @property
    def state(self) -> AuthState:
        return self.server.state  # type: ignore[attr-defined]

    def log_message(self, fmt: str, *args: object) -> None:
        return

    def send_bytes(self, status: HTTPStatus, content: bytes, content_type: str = "text/html; charset=utf-8") -> None:
        self.send_response(status.value)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(content)))
        self.end_headers()
        self.wfile.write(content)

    def redirect(self, target: str) -> None:
        self.send_response(302)
        self.send_header("Location", target)
        self.end_headers()

    def read_form(self) -> dict[str, str]:
        size = int(self.headers.get("Content-Length", "0") or "0")
        raw = self.rfile.read(size).decode("utf-8") if size else ""
        parsed = urllib.parse.parse_qs(raw, keep_blank_values=True)
        return {k: v[-1] for k, v in parsed.items()}

    def get_cookie_token(self) -> str:
        raw = self.headers.get("Cookie", "")
        for part in raw.split(";"):
            if "=" not in part:
                continue
            name, value = part.strip().split("=", 1)
            if name == COOKIE_NAME:
                return urllib.parse.unquote(value)
        return ""

    def find_device(self) -> sqlite3.Row | None:
        token = self.get_cookie_token()
        if not token:
            return None
        with db_connect(self.state.db_path) as conn:
            return conn.execute(
                "SELECT * FROM auth_devices WHERE token_hash=? AND active=1",
                (token_hash(token),),
            ).fetchone()

    def do_GET(self) -> None:
        parsed = urllib.parse.urlparse(self.path)
        path = parsed.path

        if path == "/":
            self.redirect("/pc")
            return

        if path == "/pc":
            body = f"""
              <h1>{html.escape(APP_NAME)}</h1>
              <p>Escaneie o QR Code abaixo no celular autorizado.</p>
              <img class="qr" src="/qr.png" alt="QR Code">
              <p class="muted">Se o QR Code nao aparecer, instale a dependencia <code>qrcode[pil]</code> ou use o link:</p>
              <div class="url">{html.escape(self.state.public_url)}</div>
              <p class="muted">Esta janela expira em {self.state.timeout} segundos.</p>
            """
            self.send_bytes(HTTPStatus.OK, page(APP_NAME, body, close_on_done=True))
            return

        if path == "/status":
            payload = {
                "status": self.state.result,
                "mode": self.state.mode,
                "device_name": self.state.device_name,
            }
            self.send_bytes(
                HTTPStatus.OK,
                json.dumps(payload).encode("utf-8"),
                "application/json; charset=utf-8",
            )
            return

        if path == "/qr.png":
            png = make_qr_png(self.state.public_url)
            if not png:
                self.send_bytes(HTTPStatus.NOT_FOUND, b"qrcode package not installed", "text/plain; charset=utf-8")
                return
            self.send_bytes(HTTPStatus.OK, png, "image/png")
            return

        if path.startswith("/pair/"):
            self.show_pair(path.rsplit("/", 1)[-1])
            return

        if path.startswith("/auth/"):
            self.show_auth(path.rsplit("/", 1)[-1], parsed.query)
            return

        self.send_bytes(HTTPStatus.NOT_FOUND, page("Nao encontrado", "<h1>Nao encontrado</h1>"))

    def do_POST(self) -> None:
        parsed = urllib.parse.urlparse(self.path)
        path = parsed.path
        if path.startswith("/pair/"):
            self.finish_pair(path.rsplit("/", 1)[-1])
            return
        if path.startswith("/auth/"):
            self.finish_auth(path.rsplit("/", 1)[-1])
            return
        self.send_bytes(HTTPStatus.NOT_FOUND, page("Nao encontrado", "<h1>Nao encontrado</h1>"))

    def show_pair(self, pair_id: str) -> None:
        with db_connect(self.state.db_path) as conn:
            row = conn.execute(
                "SELECT * FROM auth_attempts WHERE id=? AND status='pairing'",
                (pair_id,),
            ).fetchone()
        if not row or int(row["expires_at"]) < int(time.time()):
            self.send_bytes(HTTPStatus.GONE, page("Expirado", "<h1>Pareamento expirado</h1>"))
            return

        body = f"""
          <h1>Cadastrar celular</h1>
          <p>Confirme para autorizar este celular no autenticador local.</p>
          <p class="muted">Computador: {html.escape(row["computador"])}<br>Usuario: {html.escape(row["usuario"])}</p>
          <form method="post">
            <button class="approve" name="decision" value="approve">Autorizar este celular</button>
            <button class="deny" name="decision" value="deny">Cancelar</button>
          </form>
        """
        self.send_bytes(HTTPStatus.OK, page("Cadastrar celular", body))

    def finish_pair(self, pair_id: str) -> None:
        form = self.read_form()
        decision = form.get("decision", "")
        with db_connect(self.state.db_path) as conn:
            row = conn.execute(
                "SELECT * FROM auth_attempts WHERE id=? AND status='pairing'",
                (pair_id,),
            ).fetchone()
            if not row or int(row["expires_at"]) < int(time.time()):
                self.send_bytes(HTTPStatus.GONE, page("Expirado", "<h1>Pareamento expirado</h1>"))
                return
            if decision != "approve":
                conn.execute("UPDATE auth_attempts SET status='denied', decided_at=? WHERE id=?", (agora_iso(), pair_id))
                conn.commit()
                self.state.result = "denied"
                self.state.finished.set()
                self.send_bytes(HTTPStatus.OK, page("Cancelado", "<h1>Pareamento cancelado</h1>"))
                return

            token = novo_token()
            device_name = row["action"].replace("pair:", "", 1) or "Celular"
            conn.execute(
                "INSERT INTO auth_devices (name, token_hash, active, created_at) VALUES (?, ?, 1, ?)",
                (device_name, token_hash(token), agora_iso()),
            )
            conn.execute("UPDATE auth_attempts SET status='approved', decided_at=? WHERE id=?", (agora_iso(), pair_id))
            conn.commit()

        cookie = urllib.parse.quote(token)
        body = f"""
          <h1>Celular autorizado</h1>
          <p>Este aparelho foi cadastrado como <strong>{html.escape(device_name)}</strong>.</p>
          <p class="muted">Mantenha este navegador no celular. Se apagar cookies, sera necessario parear novamente.</p>
        """
        content = page("Celular autorizado", body)
        self.send_response(HTTPStatus.OK.value)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header(
            "Set-Cookie",
            (
                f"{COOKIE_NAME}={cookie}; "
                "Path=/; "
                f"Max-Age={COOKIE_MAX_AGE_SECONDS}; "
                "HttpOnly; "
                "SameSite=Lax; "
                "Priority=High"
            ),
        )
        self.send_header("Content-Length", str(len(content)))
        self.end_headers()
        self.wfile.write(content)
        self.state.result = "approved"
        self.state.device_name = device_name
        self.state.finished.set()

    def show_auth(self, attempt_id: str, query: str) -> None:
        params = urllib.parse.parse_qs(query)
        nonce = (params.get("n") or [""])[-1]
        device = self.find_device()
        with db_connect(self.state.db_path) as conn:
            row = conn.execute("SELECT * FROM auth_attempts WHERE id=?", (attempt_id,)).fetchone()
        if not row or row["nonce"] != nonce:
            self.send_bytes(HTTPStatus.NOT_FOUND, page("Invalido", "<h1>Autenticacao invalida</h1>"))
            return
        if row["status"] != "pending" or int(row["expires_at"]) < int(time.time()):
            self.send_bytes(HTTPStatus.GONE, page("Expirado", "<h1>Autenticacao expirada</h1>"))
            return
        if not device:
            body = """
              <h1>Celular nao autorizado</h1>
              <p>Este celular ainda nao foi pareado com o autenticador.</p>
            """
            self.send_bytes(HTTPStatus.FORBIDDEN, page("Nao autorizado", body))
            return

        body = f"""
          <h1>Confirmar acesso</h1>
          <p>Deseja liberar esta acao no computador?</p>
          <p class="muted">
            Acao: {html.escape(row["action"])}<br>
            Usuario: {html.escape(row["usuario"])}<br>
            Computador: {html.escape(row["computador"])}<br>
            Celular: {html.escape(device["name"])}
          </p>
          <form method="post">
            <input type="hidden" name="nonce" value="{html.escape(nonce)}">
            <button class="approve" name="decision" value="approve">Aprovar</button>
            <button class="deny" name="decision" value="deny">Negar</button>
          </form>
        """
        self.send_bytes(HTTPStatus.OK, page("Confirmar acesso", body))

    def finish_auth(self, attempt_id: str) -> None:
        form = self.read_form()
        nonce = form.get("nonce", "")
        decision = form.get("decision", "")
        device = self.find_device()
        if not device:
            self.send_bytes(HTTPStatus.FORBIDDEN, page("Nao autorizado", "<h1>Celular nao autorizado</h1>"))
            return

        result = "approved" if decision == "approve" else "denied"
        with db_connect(self.state.db_path) as conn:
            row = conn.execute("SELECT * FROM auth_attempts WHERE id=?", (attempt_id,)).fetchone()
            if not row or row["nonce"] != nonce:
                self.send_bytes(HTTPStatus.NOT_FOUND, page("Invalido", "<h1>Autenticacao invalida</h1>"))
                return
            if row["status"] != "pending" or int(row["expires_at"]) < int(time.time()):
                self.send_bytes(HTTPStatus.GONE, page("Expirado", "<h1>Autenticacao expirada</h1>"))
                return

            conn.execute(
                "UPDATE auth_attempts SET status=?, device_id=?, decided_at=? WHERE id=?",
                (result, device["id"], agora_iso(), attempt_id),
            )
            conn.execute(
                "UPDATE auth_devices SET last_used_at=? WHERE id=?",
                (agora_iso(), device["id"]),
            )
            conn.execute(
                """
                INSERT INTO auth_logs (created_at, usuario, computador, action, device_name, result, remote_addr)
                VALUES (?, ?, ?, ?, ?, ?, ?)
                """,
                (
                    agora_iso(),
                    row["usuario"],
                    row["computador"],
                    row["action"],
                    device["name"],
                    result,
                    self.client_address[0],
                ),
            )
            conn.commit()

        title = "Acesso liberado" if result == "approved" else "Acesso negado"
        body = f"<h1>{title}</h1><p>Voce ja pode voltar ao computador.</p>"
        self.send_bytes(HTTPStatus.OK, page(title, body))
        self.state.result = result
        self.state.device_name = device["name"]
        self.state.finished.set()


def run_server(state: AuthState, host: str, port: int) -> ThreadingHTTPServer:
    server = ThreadingHTTPServer((host, port), Handler)
    server.state = state  # type: ignore[attr-defined]
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    return server


def create_attempt(db_path: Path, mode: str, action: str, usuario: str, computador: str, timeout: int) -> tuple[str, str]:
    attempt_id = novo_token(18)
    nonce = novo_token(18)
    status = "pairing" if mode == "pair" else "pending"
    expires_at = int(time.time()) + timeout
    with db_connect(db_path) as conn:
        conn.execute(
            """
            INSERT INTO auth_attempts (id, nonce, action, usuario, computador, status, created_at, expires_at)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?)
            """,
            (attempt_id, nonce, action, usuario, computador, status, agora_iso(), expires_at),
        )
        conn.commit()
    return attempt_id, nonce


def cleanup_expired_attempts(db_path: Path) -> None:
    with db_connect(db_path) as conn:
        conn.execute(
            "UPDATE auth_attempts SET status='expired', decided_at=? WHERE status IN ('pending','pairing') AND expires_at < ?",
            (agora_iso(), int(time.time())),
        )
        conn.commit()


def list_devices(db_path: Path) -> int:
    with db_connect(db_path) as conn:
        rows = conn.execute(
            "SELECT id, name, active, created_at, last_used_at FROM auth_devices ORDER BY id"
        ).fetchall()
    if not rows:
        print("Nenhum celular cadastrado.")
        return 0
    for row in rows:
        status = "ativo" if row["active"] else "inativo"
        last_used = row["last_used_at"] or "-"
        print(f'{row["id"]:>3}  {row["name"]}  {status}  criado={row["created_at"]}  ultimo_uso={last_used}')
    return 0


def revoke_device(db_path: Path, device_id: int) -> int:
    with db_connect(db_path) as conn:
        cur = conn.execute("UPDATE auth_devices SET active=0 WHERE id=?", (device_id,))
        conn.commit()
    if cur.rowcount == 0:
        print(f"Dispositivo {device_id} nao encontrado.")
        return 1
    print(f"Dispositivo {device_id} revogado.")
    return 0


def run_interactive(args: argparse.Namespace, mode: str) -> int:
    db_path = Path(args.db)
    init_db(db_path)
    cleanup_expired_attempts(db_path)

    host = args.bind
    port = int(args.port)
    public_host = args.public_host or get_lan_ip()
    usuario = args.usuario or os.environ.get("USERNAME") or os.environ.get("USER") or "usuario"
    computador = args.computador or socket.gethostname()
    timeout = int(args.timeout)
    action = f"pair:{args.name}" if mode == "pair" else args.acao
    attempt_id, nonce = create_attempt(db_path, mode, action, usuario, computador, timeout)

    route = "pair" if mode == "pair" else "auth"
    public_url = f"http://{public_host}:{port}/{route}/{attempt_id}?n={urllib.parse.quote(nonce)}"
    pc_url = f"http://127.0.0.1:{port}/pc"
    state = AuthState(db_path, mode, timeout, public_url)
    server = run_server(state, host, port)

    print(f"Banco: {db_path}")
    print(f"Pagina no PC: {pc_url}")
    print(f"Link para celular: {public_url}")
    print(f"Aguardando por ate {timeout} segundos...")
    pc_window = None
    if not args.no_browser:
        try:
            pc_window = open_pc_browser_window(pc_url)
        except Exception:
            pass

    state.finished.wait(timeout)
    if not state.finished.is_set():
        state.result = "expired"
        with db_connect(db_path) as conn:
            conn.execute("UPDATE auth_attempts SET status='expired', decided_at=? WHERE id=?", (agora_iso(), attempt_id))
            if mode == "auth":
                conn.execute(
                    """
                    INSERT INTO auth_logs (created_at, usuario, computador, action, device_name, result, remote_addr)
                    VALUES (?, ?, ?, ?, ?, ?, ?)
                    """,
                    (agora_iso(), usuario, computador, args.acao, None, "expired", None),
                )
            conn.commit()

    time.sleep(1.0)
    close_pc_browser_window(pc_window)
    server.shutdown()
    server.server_close()

    print(f"Resultado: {state.result}")
    if state.device_name:
        print(f"Dispositivo: {state.device_name}")
    return 0 if state.result == "approved" else 1


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="AutWebQR_Cookie local por QR Code")
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--pair", action="store_true", help="cadastra um celular autorizado")
    mode.add_argument("--auth", action="store_true", help="solicita aprovacao para uma acao")
    mode.add_argument("--list-devices", action="store_true", help="lista celulares cadastrados")
    mode.add_argument("--revoke-device", type=int, help="revoga um celular pelo ID")
    parser.add_argument("--db", default=str(default_db_path()), help="caminho do banco SQLite do autenticador")
    parser.add_argument("--name", default="Celular autorizado", help="nome do celular no pareamento")
    parser.add_argument("--acao", default="acesso", help="nome da acao protegida")
    parser.add_argument("--usuario", default="", help="usuario associado a tentativa")
    parser.add_argument("--computador", default="", help="computador associado a tentativa")
    parser.add_argument("--timeout", type=int, default=60, help="tempo maximo em segundos")
    parser.add_argument("--bind", default="0.0.0.0", help="interface do servidor local")
    parser.add_argument("--port", type=int, default=8787, help="porta do servidor local")
    parser.add_argument("--public-host", default="", help="IP/nome que o celular deve acessar")
    parser.add_argument("--no-browser", action="store_true", help="nao abre a pagina do PC automaticamente")
    return parser.parse_args()


def main() -> int:
    args = parse_args()
    db_path = Path(args.db)
    init_db(db_path)
    if args.list_devices:
        return list_devices(db_path)
    if args.revoke_device is not None:
        if not is_admin():
            print("ERRO: revogar celular exige executar como Administrador.", file=sys.stderr)
            return 1
        return revoke_device(db_path, args.revoke_device)
    if args.pair:
        if not is_admin():
            print("ERRO: pareamento de celular exige executar como Administrador.", file=sys.stderr)
            return 1
        return run_interactive(args, "pair")
    if args.auth:
        return run_interactive(args, "auth")
    return 1


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except KeyboardInterrupt:
        print("\nCancelado.")
        raise SystemExit(1)
    except OSError as exc:
        print(f"Erro de sistema: {exc}", file=sys.stderr)
        raise SystemExit(1)
    except Exception as exc:
        print(f"Erro: {exc}", file=sys.stderr)
        raise SystemExit(1)
