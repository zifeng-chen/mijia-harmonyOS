#!/usr/bin/env python3
"""从 Windows 远程操作 Mac 构建机（当前 192.168.100.138，IP 由 DHCP 分配、会变）。

    python scripts/mac.py run "命令"                 # 执行 shell 命令
    python scripts/mac.py put  本地文件 远端路径      # 上传单文件
    python scripts/mac.py get  远端文件 本地路径      # 下载单文件
    python scripts/mac.py sync 本地目录 远端目录      # 递归上传（自动跳过构建产物与签名材料）
    python scripts/mac.py ping                       # 连通性 + 环境自检
    python scripts/mac.py find [网段]                # 扫 LAN 上开 22 端口的机器（IP 变了先跑这个）

认证优先级：SSH 密钥（~/.ssh/id_ed25519_mac）> 环境变量 MAC_PW。
IP 变了就用 MAC_HOST=192.168.100.x 覆盖，或先跑 find。
凭据不落盘。
"""

from __future__ import annotations

import os
import posixpath
import sys

import paramiko

HOST = os.environ.get("MAC_HOST", "192.168.100.138")
PORT = int(os.environ.get("MAC_PORT", "22"))
USER = os.environ.get("MAC_USER", "chen")
PW = os.environ.get("MAC_PW", "")
KEY = os.path.expanduser(os.environ.get("MAC_KEY", "~/.ssh/id_ed25519_mac"))

# 同步目录时跳过的产物
SKIP_DIRS = {
    ".git", "node_modules", "oh_modules", ".hvigor", "build", ".gradle",
    "DerivedData", ".idea", ".dart_tool", "Pods", "__pycache__", ".vs",
    ".workbuddy", ".auth", ".edge-profile", ".preview", ".cxx",
}
SKIP_EXTS = (".pyc", ".log", ".p12", ".cer", ".p7b", ".hap", ".app", ".hsp")

DEVECO = "/Applications/DevEco-Studio.app/Contents"
BASE_PATH = (
    f"export DEVECO_SDK_HOME={DEVECO}/sdk; "
    f"export PATH={DEVECO}/tools/hvigor/bin:{DEVECO}/tools/ohpm/bin:"
    f"{DEVECO}/sdk/default/openharmony/toolchains:"
    "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin:$PATH; "
)


def connect_for(host: str) -> paramiko.SSHClient:
    """连指定主机（find 用它逐台试），凭据仍是同一套。"""
    c = paramiko.SSHClient()
    c.set_missing_host_key_policy(paramiko.AutoAddPolicy())
    kw = dict(
        hostname=host, port=PORT, username=USER,
        timeout=6, banner_timeout=6, auth_timeout=6,
        allow_agent=False,
    )
    if os.path.exists(KEY):
        kw["key_filename"] = KEY
        kw["look_for_keys"] = False
        if PW:
            kw["passphrase"] = PW
    else:
        kw["password"] = PW
        kw["look_for_keys"] = False
    c.connect(**kw)
    return c


def connect() -> paramiko.SSHClient:
    return connect_for(HOST)


def _exec(c: paramiko.SSHClient, cmd: str, timeout: int = 3600):
    _, out, err = c.exec_command(BASE_PATH + cmd, timeout=timeout, get_pty=False)
    return out, err


def run(cmd: str) -> int:
    c = connect()
    try:
        out, err = _exec(c, cmd)
        for line in iter(out.readline, ""):
            sys.stdout.write(line)
            sys.stdout.flush()
        e = err.read().decode("utf-8", "replace")
        if e:
            sys.stderr.write(e)
        return out.channel.recv_exit_status()
    finally:
        c.close()


def _norm_remote(p: str) -> str:
    """挡住 Git Bash 把 /Users/... 翻译成 C:/Program Files/... 的坑。"""
    if len(p) > 2 and p[1] == ":" and p[0].isalpha():
        raise SystemExit(
            f"远端路径被 MSYS 翻译成了 {p!r}。请在这条命令前加 MSYS_NO_PATHCONV=1"
        )
    return p


def _mkdirs(sftp, remote: str) -> None:
    parts = [p for p in remote.split("/") if p]
    cur = "/" if remote.startswith("/") else ""
    for p in parts:
        cur = posixpath.join(cur, p) if cur else p
        try:
            sftp.stat(cur)
        except IOError:
            sftp.mkdir(cur)


def put(local: str, remote: str) -> int:
    c = connect()
    try:
        remote = _norm_remote(remote)
        sftp = c.open_sftp()
        _mkdirs(sftp, posixpath.dirname(remote))
        sftp.put(local, remote)
        print(f"{local} -> {remote}")
        return 0
    finally:
        c.close()


def get(remote: str, local: str) -> int:
    c = connect()
    try:
        remote = _norm_remote(remote)
        sftp = c.open_sftp()
        os.makedirs(os.path.dirname(os.path.abspath(local)), exist_ok=True)
        sftp.get(remote, local)
        print(f"{remote} -> {local}")
        return 0
    finally:
        c.close()


def _remote_has_signing(sftp, remote: str) -> bool:
    """远端 build-profile.json5 已写入签名（storePassword）时不允许本地覆盖。"""
    try:
        with sftp.open(remote, "r") as fh:
            text = fh.read().decode("utf-8", "replace")
        return "storePassword" in text
    except Exception:
        return False


def sync(local_root: str, remote_root: str) -> int:
    """递归上传，只覆盖内容有变化的文件；远端已含签名的 build-profile.json5 永不被覆盖。"""
    local_root = os.path.abspath(local_root)
    remote_root = _norm_remote(remote_root)
    c = connect()
    n_new = n_skip = n_protect = 0
    try:
        sftp = c.open_sftp()
        _mkdirs(sftp, remote_root)
        for dirpath, dirnames, filenames in os.walk(local_root):
            dirnames[:] = [d for d in dirnames if d not in SKIP_DIRS]
            rel = os.path.relpath(dirpath, local_root).replace("\\", "/")
            rdir = remote_root if rel == "." else posixpath.join(remote_root, rel)
            _mkdirs(sftp, rdir)
            for f in filenames:
                if f in {".DS_Store", "Thumbs.db"} or f.endswith(SKIP_EXTS):
                    continue
                if f == "signing.json":
                    continue
                lp = os.path.join(dirpath, f)
                rp = posixpath.join(rdir, f)
                if f == "build-profile.json5" and _remote_has_signing(sftp, rp):
                    n_protect += 1
                    continue
                try:
                    if sftp.stat(rp).st_size == os.path.getsize(lp):
                        age_l = os.path.getmtime(lp)
                        age_r = sftp.stat(rp).st_mtime
                        if abs(age_l - age_r) < 2:
                            n_skip += 1
                            continue
                except IOError:
                    pass
                sftp.put(lp, rp)
                try:
                    sftp.utime(rp, (os.path.getmtime(lp), os.path.getmtime(lp)))
                except Exception:
                    pass
                n_new += 1
                if n_new % 40 == 0:
                    print(f"  ... 已传 {n_new} 个")
        protected = f"，保护签名配置 {n_protect}" if n_protect else ""
        print(f"同步完成：上传 {n_new}，跳过 {n_skip}{protected}  ->  {USER}@{HOST}:{remote_root}")
        return 0
    finally:
        c.close()


def ping() -> int:
    probe = (
        'echo "user=$(whoami) host=$(hostname)";'
        ' sw_vers -productVersion; uname -m;'
        ' echo "--- xcode ---"; xcodebuild -version 2>&1 | head -3;'
        ' echo "--- DevEco / 鸿蒙 ---";'
        ' ls -d /Applications/DevEco-Studio*.app 2>/dev/null;'
        ' DEV=/Applications/DevEco-Studio.app/Contents; '
        ' for t in "$DEV/tools/hvigor/bin/hvigorw" "$DEV/tools/ohpm/bin/ohpm" '
        ' "$DEV/sdk/default/openharmony/toolchains/hdc" "$DEV/tools/hvigor/bin/devecocli"; do '
        '   [ -x "$t" ] && echo "found: $t"; done;'
        ' which node java hvigorw ohpm hdc devecocli 2>/dev/null;'
        ' echo "--- 模拟器 ---";'
        ' ls "$DEV/tools/emulator" 2>/dev/null | head -5;'
        ' pgrep -fl "Emulator|qemu" 2>/dev/null | head -3;'
        ' "$DEV/sdk/default/openharmony/toolchains/hdc" list targets 2>/dev/null | head -3;'
        ' echo "--- 签名 ---"; security find-identity -v -p codesigning 2>&1 | tail -4'
    )
    return run(probe)


def find(prefix: str = "192.168.100") -> int:
    """扫网段里开了 22 端口、并且能用当前凭据登进去的主机。"""
    import socket
    from concurrent.futures import ThreadPoolExecutor

    def open22(n: int) -> str | None:
        ip = f"{prefix}.{n}"
        s = socket.socket()
        s.settimeout(0.25)
        try:
            return ip if s.connect_ex((ip, PORT)) == 0 else None
        finally:
            s.close()

    print(f"扫 {prefix}.1-254 的 {PORT} 端口 …")
    with ThreadPoolExecutor(max_workers=96) as pool:
        hits = [ip for ip in pool.map(open22, range(1, 255)) if ip]
    if not hits:
        print("没有开 SSH 的主机。确认 Mac 醒着、和这台机器在同一网段。")
        return 1
    print(f"发现 {len(hits)} 台：")
    for ip in sorted(hits, key=lambda x: int(x.rsplit(".", 1)[1])):
        who = "?"
        try:
            c = connect_for(ip)
            _, out, _ = c.exec_command("hostname; sw_vers -productVersion 2>/dev/null")
            info = [x.strip() for x in out.read().decode("utf-8", "replace").splitlines() if x.strip()]
            c.close()
            who = " / ".join(info[:2])
        except Exception as e:
            who = f"（登不上：{type(e).__name__}）"
        mark = "  <= 当前默认" if ip == HOST else ""
        print(f"  {ip:<15} {who}{mark}")
    return 0


def main() -> int:
    if len(sys.argv) < 2:
        print(__doc__)
        return 2
    mode = sys.argv[1]
    if mode == "run":
        return run(" ".join(sys.argv[2:]))
    if mode == "put" and len(sys.argv) == 4:
        return put(sys.argv[2], sys.argv[3])
    if mode == "get" and len(sys.argv) == 4:
        return get(sys.argv[2], sys.argv[3])
    if mode == "sync" and len(sys.argv) == 4:
        return sync(sys.argv[2], sys.argv[3])
    if mode == "ping":
        return ping()
    if mode == "find":
        return find(sys.argv[2] if len(sys.argv) > 2 else "192.168.100")
    print(__doc__)
    return 2


if __name__ == "__main__":
    raise SystemExit(main())
