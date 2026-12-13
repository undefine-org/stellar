#!/usr/bin/env python3
"""Loom workspace commands and Pocket Harness pairing."""

import base64
import getpass
import hashlib
import json
import os
import re
import secrets
import select
import termios
import tty
import urllib.parse
import shutil
import socket
import subprocess
import sys
import time
from collections import defaultdict
from pathlib import Path

HARNESSES = {
    'agy': 'Agy',
    'claude': 'Claude',
    'codex': 'Codex',
    'opencode': 'OpenCode',
    'gemini': 'Gemini',
    'shell': 'Shell',
}

STATE_LABELS = {
    'blocked': 'Needs me',
    'working': 'Running',
    'done': 'Done',
    'idle': 'Idle',
}

def loom_mux_socket(session=None):
    override = os.environ.get('LOOM_MUX_SOCKET')
    if override and not session:
        return Path(override)
    sess = session or os.environ.get('LOOM_MUX_SESSION') or 'loom'
    xdg = os.environ.get('XDG_RUNTIME_DIR')
    base = Path(xdg) / 'loom-mux' if xdg else Path(f'/tmp/loom-mux-{getpass.getuser()}')
    return base / f'{sess}.sock'


def loom_mux_active(session=None):
    return loom_mux_socket(session).is_socket()


def loom_mux_rpc(op, params=None, session=None, timeout=5.0):
    sock_path = loom_mux_socket(session)
    payload = {'op': op}
    if params:
        payload.update(params)
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as conn:
        conn.settimeout(timeout)
        conn.connect(str(sock_path))
        conn.sendall((json.dumps(payload) + '\n').encode('utf-8'))
        buf = b''
        while b'\n' not in buf:
            chunk = conn.recv(65536)
            if not chunk:
                break
            buf += chunk
    if not buf:
        return {'ok': False, 'error': 'loom-mux closed socket'}
    return json.loads(buf.split(b'\n', 1)[0].decode('utf-8'))


def short_title(value):
    clean = (value or '').strip()
    return clean if len(clean) <= 22 else clean[:21] + '…'


def require_mux_reply(op, params=None):
    reply = loom_mux_rpc(op, params)
    if not reply.get('ok'):
        raise RuntimeError(reply.get('error') or f'Loom rejected {op}')
    return reply


def cmd_switch():
    if not loom_mux_active():
        workspace = shutil.which('loom-workspace') or 'loom-workspace'
        os.execvp(workspace, [workspace, '--work'])
    require_mux_reply('open-buffers')
    return 0


def cmd_start(kind, rest):
    cwd = Path.cwd().resolve()
    args = list(rest)
    if args and args[0] != '--' and not args[0].startswith('-'):
        candidate = Path(args[0]).expanduser()
        if candidate.is_dir():
            cwd = candidate.resolve()
            args.pop(0)
    if args and args[0] == '--':
        args.pop(0)

    cmd = kind
    if kind == 'agy':
        args.insert(0, '--foreground')
    if kind == 'shell':
        cmd = os.environ.get('SHELL') or '/bin/sh'
    require_mux_reply('new-tab', {
        'name': f'{HARNESSES[kind]} · {short_title(cwd.name)}',
        'cmd': cmd,
        'args': args,
        'cwd': str(cwd),
        'project': cwd.name,
        'harness': kind,
    })
    return 0


def cmd_ls(as_json=False):
    tabs = require_mux_reply('tabs')['tabs'] if loom_mux_active() else []
    grouped = defaultdict(list)
    for tab in tabs:
        if tab.get('kind') == 'work':
            continue
        harness = tab.get('harness') or 'shell'
        grouped[tab.get('project') or 'other'].append({
            'pane_id': tab.get('active_pane'),
            'harness': HARNESSES.get(harness, harness.capitalize()),
            'state': STATE_LABELS.get(tab.get('state'), 'Open'),
            'title': tab['name'],
            'attached': True,
            'tab_id': tab['id'],
        })
    if as_json:
        out = [{'project': proj, 'sessions': items} for proj, items in sorted(grouped.items())]
        print(json.dumps({'projects': out}, indent=2))
        return 0

    if not grouped:
        print('No active Loom sessions.')
        return 0

    home = str(Path.home())
    for proj, items in sorted(grouped.items()):
        display = '~' + proj[len(home):] if proj.startswith(home + '/') else proj
        print(f'\n{display}')
        for item in items:
            loc = 'in tab' if item['attached'] else 'parked'
            mark = '!' if item['state'] == 'Needs me' else ('●' if item['attached'] else '○')
            ref = item['tab_id'] if 'workspace_id' not in item else item['pane_id']
            print(f"  {mark} {ref:<8} {item['harness']:<10} {item['state']:<10} [{loc}]  {item['title']}")
    return 0


def cmd_attach(pane_id):
    require_mux_reply('focus-tab', {'tab': pane_id})
    return 0


def cmd_detach():
    require_mux_reply('detach-client')
    return 0


def cmd_stop(pane_id):
    require_mux_reply('close-tab', {'tab': pane_id})
    return 0


def cmd_work():
    if loom_mux_active():
        require_mux_reply('focus-tab', {'tab': 'Work'})
        return 0
    ws = shutil.which('loom-workspace') or 'loom-workspace'
    os.execvp(ws, [ws, '--work'])


def cmd_layout(args):
    if not args or args == ['list']:
        print(json.dumps(require_mux_reply('layout-list')['layouts'], indent=2))
        return 0
    if len(args) != 2 or args[0] not in ('save', 'load'):
        raise RuntimeError('Usage: loom layout [list | save NAME | load NAME]')
    require_mux_reply(f'layout-{args[0]}', {'name': args[1]})
    return 0


def cmd_theme(args):
    if not args:
        print(require_mux_reply('status')['theme'])
        return 0
    if args not in (['dark'], ['light']):
        raise RuntimeError('Usage: loom theme [dark|light]')
    print(require_mux_reply('set-theme', {'theme': args[0]})['theme'])
    return 0


# ─── Pocket Harness QR Pairing (zero-dependency ISO/IEC 18004 QR + TCP window) ──

_QR_VERSIONS_L = {
    # version: (total_data_cw, ec_cw_per_block, g1_blocks, g1_data_cw, g2_blocks, g2_data_cw)
    1:  (19,  7,  1, 19, 0, 0),
    2:  (34,  10, 1, 34, 0, 0),
    3:  (55,  15, 1, 55, 0, 0),
    4:  (80,  20, 1, 80, 0, 0),
    5:  (108, 26, 1, 108, 0, 0),
    6:  (136, 18, 2, 68, 0, 0),
    7:  (156, 20, 2, 78, 0, 0),
    8:  (194, 24, 2, 97, 0, 0),
    9:  (232, 30, 2, 116, 0, 0),
    10: (274, 18, 2, 68, 2, 69),
    11: (324, 20, 4, 81, 0, 0),
    12: (370, 24, 2, 92, 2, 93),
}

_QR_ALIGN = {
    1: [], 2: [6, 18], 3: [6, 22], 4: [6, 26], 5: [6, 30], 6: [6, 34],
    7: [6, 22, 38], 8: [6, 24, 42], 9: [6, 26, 46], 10: [6, 28, 50],
    11: [6, 30, 54], 12: [6, 32, 58],
}


def _gf_mul(a, b):
    r = 0
    for _ in range(8):
        if b & 1:
            r ^= a
        hi = a & 0x80
        a = (a << 1) & 0xFF
        if hi:
            a ^= 0x1D
        b >>= 1
    return r


def _rs_gen_poly(degree):
    poly = [1]
    root = 1
    for _ in range(degree):
        nxt = [0] * (len(poly) + 1)
        for i, c in enumerate(poly):
            nxt[i] ^= c
            nxt[i + 1] ^= _gf_mul(c, root)
        poly = nxt
        root = _gf_mul(root, 2)
    return poly[1:]  # omit leading 1


def _rs_remainder(data, degree):
    gen = _rs_gen_poly(degree)
    rem = [0] * degree
    for b in data:
        factor = b ^ rem[0]
        rem = rem[1:] + [0]
        if factor:
            for i, g in enumerate(gen):
                rem[i] ^= _gf_mul(g, factor)
    return rem


def _qr_bch(val, poly, shift):
    d = val << shift
    rem = d
    poly_bits = poly.bit_length()
    while rem.bit_length() >= poly_bits:
        rem ^= poly << (rem.bit_length() - poly_bits)
    return d | rem


def qr_encode_matrix(text):
    """Encode UTF-8 text into a boolean QR code matrix (ISO/IEC 18004, EC Level L)."""
    raw = text.encode('utf-8')
    version = None
    for v in range(1, 13):
        total_data, *_ = _QR_VERSIONS_L[v]
        count_bits = 8 if v <= 9 else 16
        if 4 + count_bits + len(raw) * 8 <= total_data * 8:
            version = v
            break
    if version is None:
        raise RuntimeError(f'QR payload too long ({len(raw)} bytes)')

    total_data, ec_cw, g1_blk, g1_cw, g2_blk, g2_cw = _QR_VERSIONS_L[version]
    count_bits = 8 if version <= 9 else 16

    bits = []
    def push_bits(val, n):
        for i in range(n - 1, -1, -1):
            bits.append((val >> i) & 1)

    push_bits(0b0100, 4)  # Byte mode
    push_bits(len(raw), count_bits)
    for b in raw:
        push_bits(b, 8)
    # Terminator (up to 4 zeros)
    cap_bits = total_data * 8
    push_bits(0, min(4, cap_bits - len(bits)))
    while len(bits) % 8 != 0:
        bits.append(0)
    codewords = [
        sum(bits[i + k] << (7 - k) for k in range(8))
        for i in range(0, len(bits), 8)
    ]
    pad_cycle = (0xEC, 0x11)
    pi = 0
    while len(codewords) < total_data:
        codewords.append(pad_cycle[pi & 1])
        pi += 1

    # Split into RS blocks & interleave
    data_blocks = []
    ec_blocks = []
    off = 0
    for _ in range(g1_blk):
        blk = codewords[off:off + g1_cw]
        off += g1_cw
        data_blocks.append(blk)
        ec_blocks.append(_rs_remainder(blk, ec_cw))
    for _ in range(g2_blk):
        blk = codewords[off:off + g2_cw]
        off += g2_cw
        data_blocks.append(blk)
        ec_blocks.append(_rs_remainder(blk, ec_cw))

    stream = []
    max_data = max(len(b) for b in data_blocks)
    for i in range(max_data):
        for blk in data_blocks:
            if i < len(blk):
                stream.append(blk[i])
    for i in range(ec_cw):
        for blk in ec_blocks:
            stream.append(blk[i])

    size = 17 + 4 * version
    mat = [[False] * size for _ in range(size)]
    func = [[False] * size for _ in range(size)]

    def set_fn(r, c, dark):
        if 0 <= r < size and 0 <= c < size:
            mat[r][c] = dark
            func[r][c] = True

    # Finder patterns + separators
    for fr, fc in ((0, 0), (0, size - 7), (size - 7, 0)):
        for dr in range(-1, 8):
            for dc in range(-1, 8):
                r, c = fr + dr, fc + dc
                if 0 <= r < size and 0 <= c < size:
                    in_outer = (0 <= dr <= 6 and 0 <= dc <= 6)
                    on_border = in_outer and (dr in (0, 6) or dc in (0, 6))
                    in_core = (2 <= dr <= 4 and 2 <= dc <= 4)
                    set_fn(r, c, on_border or in_core)

    # Alignment patterns
    centers = _QR_ALIGN[version]
    for ar in centers:
        for ac in centers:
            if func[ar][ac]:
                continue
            for dr in range(-2, 3):
                for dc in range(-2, 3):
                    dark = (max(abs(dr), abs(dc)) != 1)
                    set_fn(ar + dr, ac + dc, dark)

    # Timing patterns
    for i in range(8, size - 8):
        set_fn(6, i, i % 2 == 0)
        set_fn(i, 6, i % 2 == 0)

    # Dark module + reserve format areas
    set_fn(size - 8, 8, True)
    for i in range(9):
        if i != 6:
            func[8][i] = True
            func[i][8] = True
    for i in range(8):
        func[8][size - 1 - i] = True
        func[size - 1 - i][8] = True

    # Version info for V7+
    if version >= 7:
        vinfo = _qr_bch(version, 0x1F25, 12)
        for i in range(18):
            bit = bool((vinfo >> i) & 1)
            a, b = size - 11 + (i % 3), i // 3
            set_fn(a, b, bit)
            set_fn(b, a, bit)

    # Place data bits (zigzag right-to-left)
    bit_idx = 0
    total_bits = len(stream) * 8
    up = True
    col = size - 1
    while col > 0:
        if col == 6:
            col -= 1
        rows = range(size - 1, -1, -1) if up else range(size)
        for r in rows:
            for dc in (0, -1):
                c = col + dc
                if not func[r][c]:
                    if bit_idx < total_bits:
                        bit = bool((stream[bit_idx >> 3] >> (7 - (bit_idx & 7))) & 1)
                    else:
                        bit = False
                    mat[r][c] = bit
                    bit_idx += 1
        col -= 2
        up = not up

    def apply_format(m, mask_id):
        fmt = _qr_bch((0b01 << 3) | mask_id, 0x537, 10) ^ 0x5412
        for i in range(6):
            b = bool((fmt >> i) & 1)
            m[8][i] = b
            m[size - 1 - i][8] = b
        b6 = bool((fmt >> 6) & 1)
        m[8][7] = b6
        m[size - 7][8] = b6
        b7 = bool((fmt >> 7) & 1)
        m[8][8] = b7
        m[8][size - 8] = b7
        b8 = bool((fmt >> 8) & 1)
        m[7][8] = b8
        m[8][size - 7] = b8
        for i in range(9, 15):
            b = bool((fmt >> i) & 1)
            m[14 - i][8] = b
            m[8][size - 15 + i] = b

    def mask_cond(mid, r, c):
        if mid == 0: return (r + c) % 2 == 0
        if mid == 1: return r % 2 == 0
        if mid == 2: return c % 3 == 0
        if mid == 3: return (r + c) % 3 == 0
        if mid == 4: return ((r // 2) + (c // 3)) % 2 == 0
        if mid == 5: return ((r * c) % 2) + ((r * c) % 3) == 0
        if mid == 6: return (((r * c) % 2) + ((r * c) % 3)) % 2 == 0
        return (((r + c) % 2) + ((r * c) % 3)) % 2 == 0

    def penalty(m):
        score = 0
        for r in range(size):
            run_c = 1
            for c in range(1, size):
                if m[r][c] == m[r][c - 1]:
                    run_c += 1
                else:
                    if run_c >= 5:
                        score += 3 + (run_c - 5)
                    run_c = 1
            if run_c >= 5:
                score += 3 + (run_c - 5)
        for c in range(size):
            run_c = 1
            for r in range(1, size):
                if m[r][c] == m[r - 1][c]:
                    run_c += 1
                else:
                    if run_c >= 5:
                        score += 3 + (run_c - 5)
                    run_c = 1
            if run_c >= 5:
                score += 3 + (run_c - 5)
        for r in range(size - 1):
            for c in range(size - 1):
                v = m[r][c]
                if v == m[r][c + 1] == m[r + 1][c] == m[r + 1][c + 1]:
                    score += 3
        dark = sum(1 for row in m for cell in row if cell)
        pct = abs(dark * 100 // (size * size) - 50)
        score += (pct // 5) * 10
        return score

    best_mat = None
    best_score = 1 << 30
    for mid in range(8):
        cand = [
            [mat[r][c] ^ (not func[r][c] and mask_cond(mid, r, c)) for c in range(size)]
            for r in range(size)
        ]
        apply_format(cand, mid)
        sc = penalty(cand)
        if sc < best_score:
            best_score = sc
            best_mat = cand
    return best_mat


def qr_render_utf8(text, border=2, ansi=True):
    """Render a scannable UTF-8 half-block QR code (black modules on white quiet zone)."""
    mat = qr_encode_matrix(text)
    size = len(mat)
    full_w = size + 2 * border
    grid = [[False] * full_w for _ in range(size + 2 * border)]
    for r in range(size):
        for c in range(size):
            grid[r + border][c + border] = mat[r][c]
    # Half-block glyphs with black foreground (30) on bright-white background (107)
    lines = []
    h = len(grid)
    prefix = '\x1b[30;107m' if ansi else ''
    suffix = '\x1b[0m' if ansi else ''
    for r in range(0, h, 2):
        row_chars = []
        top = grid[r]
        bot = grid[r + 1] if (r + 1) < h else [False] * full_w
        for c in range(full_w):
            t, b = top[c], bot[c]
            if t and b:
                row_chars.append('█')
            elif t and not b:
                row_chars.append('▀')
            elif not t and b:
                row_chars.append('▄')
            else:
                row_chars.append(' ')
        lines.append(f'{prefix}{"".join(row_chars)}{suffix}')
    return '\n'.join(lines)


_SSH_KEY_TYPES = (
    'ssh-ed25519',
    'ssh-rsa',
    'ecdsa-sha2-nistp256',
    'ecdsa-sha2-nistp384',
    'ecdsa-sha2-nistp521',
)
_SSH_KEY_RE = re.compile(r'(ssh-(?:ed25519|rsa)|ecdsa-sha2-nistp(?:256|384|521))\s+([A-Za-z0-9+/=]{20,8192})')


def _extract_ssh_key(line):
    m = _SSH_KEY_RE.search(line or '')
    return (m.group(1), m.group(2)) if m else (None, None)


def ssh_key_fingerprint(key_line):
    parts = key_line.strip().split()
    if len(parts) < 2 or parts[0] not in _SSH_KEY_TYPES:
        raise RuntimeError('Not a valid SSH public key line')
    try:
        raw = base64.b64decode(parts[1], validate=True)
    except Exception as exc:
        raise RuntimeError('Malformed SSH public key base64') from exc
    if len(raw) < 16:
        raise RuntimeError('Truncated SSH public key')
    digest = hashlib.sha256(raw).digest()
    return 'SHA256:' + base64.b64encode(digest).decode('ascii').rstrip('=')


def detect_tailnet_ip():
    for cmd in (['tailscale', 'ip', '-4'],):
        try:
            r = subprocess.run(cmd, capture_output=True, text=True, timeout=2)
            if r.returncode == 0:
                for line in r.stdout.splitlines():
                    ip = line.strip()
                    if re.match(r'^\d+\.\d+\.\d+\.\d+$', ip):
                        return ip
        except (OSError, subprocess.SubprocessError):
            pass
    try:
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
            s.connect(('100.100.100.100', 53))
            ip = s.getsockname()[0]
            if ip and not ip.startswith('127.'):
                return ip
    except OSError:
        pass
    return '127.0.0.1'


def authorized_keys_path():
    return Path.home() / '.ssh' / 'authorized_keys'


def list_paired_phones(auth_path=None):
    p = Path(auth_path) if auth_path else authorized_keys_path()
    if not p.is_file():
        return []
    phones = []
    seen = set()
    for line in p.read_text(encoding='utf-8', errors='replace').splitlines():
        s = line.strip()
        if not s or s.startswith('#') or 'pocket-harness:' not in s:
            continue
        m = re.search(r'pocket-harness:(\S+)', s)
        device = m.group(1) if m else 'phone'
        ktype, blob = _extract_ssh_key(s)
        key_id = blob if blob else s
        if key_id in seen:
            continue
        seen.add(key_id)
        try:
            fp = ssh_key_fingerprint(f'{ktype} {blob}') if (ktype and blob) else '?'
        except Exception:
            fp = '?'
        phones.append({'device': device, 'fp': fp, 'line': s})
    return phones


def build_pair_uri(name, host, port, user, fp, code, inbox):
    params = [
        ('host', host),
        ('port', str(port)),
        ('user', user),
        ('name', name),
        ('fp', fp),
        ('code', code),
        ('inbox', inbox),
    ]
    return 'ph://pair?' + '&'.join(f'{k}={urllib.parse.quote(v, safe="")}' for k, v in params)


def _format_authorized_line(key_line, device):
    clean_dev = re.sub(r'[^A-Za-z0-9._-]', '-', str(device or 'phone')).strip('.-')[:40] or 'phone'
    parts = key_line.strip().split()
    if len(parts) < 2 or parts[0] not in _SSH_KEY_TYPES:
        raise RuntimeError('Unsupported phone public key type')
    # Validate base64 key blob strictly before writing to authorized_keys
    ssh_key_fingerprint(f'{parts[0]} {parts[1]}')
    return (
        'no-agent-forwarding,no-X11-forwarding,permitopen="127.0.0.1:18080" '
        f'{parts[0]} {parts[1]} pocket-harness:{clean_dev}'
    )


def _write_authorized_keys(auth_path, lines):
    auth_path = Path(auth_path)
    auth_path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    content = '\n'.join(lines) + ('\n' if lines else '')
    tmp = auth_path.with_name(f'.{auth_path.name}.tmp.{os.getpid()}')
    fd = os.open(str(tmp), os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    try:
        with os.fdopen(fd, 'w', encoding='utf-8') as f:
            f.write(content)
            f.flush()
            os.fsync(f.fileno())
        os.chmod(tmp, 0o600)
        os.replace(tmp, auth_path)
    finally:
        if tmp.exists():
            try:
                tmp.unlink()
            except OSError:
                pass


def _upsert_paired_phone(auth_path, auth_line):
    auth_path = Path(auth_path)
    _, new_blob = _extract_ssh_key(auth_line)
    existing = auth_path.read_text(encoding='utf-8', errors='replace').splitlines() if auth_path.is_file() else []
    kept = []
    replaced = False
    for line in existing:
        s = line.strip()
        if s and not s.startswith('#') and 'pocket-harness:' in s:
            _, blob = _extract_ssh_key(s)
            if new_blob and blob == new_blob:
                if not replaced:
                    kept.append(auth_line)
                    replaced = True
                continue
        kept.append(line)
    if not replaced:
        kept.append(auth_line)
    _write_authorized_keys(auth_path, kept)


def _line_matches_device(line, device):
    s = line.strip()
    if not s or s.startswith('#'):
        return False
    return bool(re.search(r'(?:^|\s)pocket-harness:' + re.escape(device) + r'(?:\s|$)', s))


def cmd_pair(args):
    listen_ip = None
    advertise_ip = None
    ssh_host = None
    ssh_port = 22
    machine_name = socket.gethostname().split('.')[0]
    user = os.environ.get('USER') or getpass.getuser()
    host_key_path = Path('/etc/ssh/ssh_host_ed25519_key.pub')
    auth_path = authorized_keys_path()
    timeout_s = 120
    auto_approve = False
    list_only = False
    uri_only = False
    revoke_device = None

    i = 0
    while i < len(args):
        a = args[i]
        if a in ('-h', '--help'):
            print("""Usage: loom pair [OPTIONS]

Pair Pocket Harness on your phone with this workstation in one QR scan.
Opens a 2-minute ephemeral pairing window on the tailnet and renders a
scannable QR code carrying a `ph://pair?...` deep link.

Options:
  --auto-approve          Approve the first phone with the valid 6-digit code
  --listen IP             IP for the pairing window (default: tailnet IPv4)
  --advertise HOST        Host advertised in the QR inbox (default: --listen)
  --ssh-host HOST         SSH host in the QR (default: --listen)
  --ssh-port PORT         SSH port in the QR (default: 22)
  --name NAME             Machine display name (default: hostname)
  --host-key FILE         SSH host public key (default: /etc/ssh/ssh_host_ed25519_key.pub)
  --authorized-keys FILE  authorized_keys file (default: ~/.ssh/authorized_keys)
  --timeout SECS          Window lifetime in seconds (default: 120)
  --list                  List paired Pocket Harness phones
  --revoke DEVICE         Revoke a paired phone by device name
  --uri-only              Print the ph://pair URI (no QR banner)
""")
            return 0
        elif a == '--auto-approve':
            auto_approve = True; i += 1
        elif a == '--list':
            list_only = True; i += 1
        elif a == '--uri-only':
            uri_only = True; i += 1
        elif a == '--listen':
            listen_ip = args[i + 1]; i += 2
        elif a == '--advertise':
            advertise_ip = args[i + 1]; i += 2
        elif a == '--ssh-host':
            ssh_host = args[i + 1]; i += 2
        elif a == '--ssh-port':
            ssh_port = int(args[i + 1]); i += 2
        elif a == '--name':
            machine_name = args[i + 1]; i += 2
        elif a == '--host-key':
            host_key_path = Path(args[i + 1]); i += 2
        elif a == '--authorized-keys':
            auth_path = Path(args[i + 1]); i += 2
        elif a == '--timeout':
            timeout_s = max(10, int(args[i + 1])); i += 2
        elif a == '--revoke':
            revoke_device = args[i + 1]; i += 2
        else:
            raise RuntimeError(f'Unknown option for pair: {a}')

    if list_only:
        phones = list_paired_phones(auth_path)
        if not phones:
            print('No Pocket Harness phones paired yet. Run `loom pair` to connect one.')
        else:
            print(f'Paired Pocket Harness phones ({len(phones)}):')
            for ph in phones:
                print(f'  • {ph["device"]}  ({ph["fp"]})')
        return 0

    if revoke_device:
        if not auth_path.is_file():
            print(f'No authorized_keys at {auth_path}')
            return 1
        lines = auth_path.read_text(encoding='utf-8', errors='replace').splitlines()
        kept = [l for l in lines if not _line_matches_device(l, revoke_device)]
        if len(kept) == len(lines):
            print(f'No paired phone named "{revoke_device}" found.')
            return 1
        _write_authorized_keys(auth_path, kept)
        print(f'Revoked Pocket Harness key for "{revoke_device}".')
        return 0

    ip = listen_ip or detect_tailnet_ip()
    adv = advertise_ip or ip
    host = ssh_host or ip
    if not host_key_path.is_file():
        raise RuntimeError(f'SSH host key not found at {host_key_path}')
    fp = ssh_key_fingerprint(host_key_path.read_text(encoding='utf-8').strip())
    code = f'{secrets.randbelow(900000) + 100000}'

    srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    srv.bind((ip, 0))
    srv.listen(4)
    port = srv.getsockname()[1]
    uri = build_pair_uri(machine_name, host, ssh_port, user, fp, code, f'{adv}:{port}')

    if uri_only:
        print(uri, flush=True)
    else:
        existing = list_paired_phones(auth_path)
        ansi = sys.stdout.isatty()
        bold = '\x1b[1m' if ansi else ''
        dim = '\x1b[2m' if ansi else ''
        cyan = '\x1b[36m' if ansi else ''
        green = '\x1b[32m' if ansi else ''
        reset = '\x1b[0m' if ansi else ''
        print(f'\n{bold}Pocket Harness · Pair Phone with {machine_name}{reset}')
        print(f'{dim}SSH {user}@{host}:{ssh_port}  ·  {len(existing)} phone(s) paired{reset}')
        print(f'{dim}Host key {fp}{reset}\n')
        print(qr_render_utf8(uri, border=2, ansi=ansi))
        print(f'\n{cyan}{uri}{reset}')
        mode_note = 'auto-approve ON' if auto_approve else 'ask [y/N] on connect (press a to arm auto-approve, q to quit)'
        print(f'{dim}Point your phone camera at the QR to open Pocket Harness · {timeout_s}s window · {mode_note}{reset}\n', flush=True)

    deadline = time.monotonic() + timeout_s
    wrong = 0
    stdin_tty = sys.stdin.isatty() and not uri_only
    old_term = None
    if stdin_tty:
        try:
            old_term = termios.tcgetattr(sys.stdin.fileno())
            tty.setcbreak(sys.stdin.fileno())
        except Exception:
            stdin_tty = False
            old_term = None

    try:
        while True:
            left = deadline - time.monotonic()
            if left <= 0:
                print('Pairing window closed (timed out). Run `loom pair` again when ready.')
                return 1
            watch = [srv] + ([sys.stdin] if stdin_tty else [])
            ready, _, _ = select.select(watch, [], [], min(1.0, left))
            if stdin_tty and sys.stdin in ready:
                ch = sys.stdin.read(1).lower()
                if ch in ('q', '\x03', '\x1b'):
                    print('Pairing cancelled.')
                    return 0
                if ch == 'a':
                    auto_approve = not auto_approve
                    print(f'Auto-approve {"ON" if auto_approve else "OFF"} for valid 6-digit code.', flush=True)
            if srv not in ready:
                continue
            try:
                conn, peer = srv.accept()
            except OSError:
                continue
            with conn:
                conn.settimeout(10.0)
                buf = b''
                try:
                    while not buf.endswith(b'\n') and len(buf) < 8192:
                        chunk = conn.recv(4096)
                        if not chunk:
                            break
                        buf += chunk
                except OSError:
                    continue
                try:
                    req = json.loads(buf.decode('utf-8'))
                except Exception:
                    continue
                if not isinstance(req, dict) or 'code' not in req:
                    continue
                req_code = str(req.get('code', ''))
                req_key = str(req.get('key', ''))
                req_dev = str(req.get('device', 'phone'))
                if not secrets.compare_digest(req_code, code):
                    wrong += 1
                    try:
                        conn.sendall((json.dumps({'ok': False, 'why': 'wrong code'}) + '\n').encode('utf-8'))
                    except OSError:
                        pass
                    print(f'Refused request from {peer[0]}: wrong code ({wrong}/3)', flush=True)
                    if wrong >= 3:
                        print('Three wrong attempts — pairing window closed.')
                        return 1
                    continue
                try:
                    phone_fp = ssh_key_fingerprint(req_key)
                    auth_line = _format_authorized_line(req_key, req_dev)
                except Exception as exc:
                    try:
                        conn.sendall((json.dumps({'ok': False, 'why': str(exc)}) + '\n').encode('utf-8'))
                    except OSError:
                        pass
                    print(f'Refused request from {peer[0]}: {exc}', flush=True)
                    continue

                approved = auto_approve
                if not approved:
                    if old_term is not None:
                        termios.tcsetattr(sys.stdin.fileno(), termios.TCSADRAIN, old_term)
                    try:
                        ans = input(f'Pair "{req_dev}" ({phone_fp})? [y/N]: ').strip().lower()
                        approved = ans in ('y', 'yes')
                    except EOFError:
                        approved = False
                    finally:
                        if stdin_tty and old_term is not None:
                            tty.setcbreak(sys.stdin.fileno())

                if not approved:
                    try:
                        conn.sendall((json.dumps({'ok': False, 'why': 'declined at the terminal'}) + '\n').encode('utf-8'))
                    except OSError:
                        pass
                    print(f'Declined "{req_dev}".')
                    return 1

                _upsert_paired_phone(auth_path, auth_line)
                try:
                    conn.sendall((json.dumps({'ok': True}) + '\n').encode('utf-8'))
                except OSError:
                    pass
                phones = list_paired_phones(auth_path)
                print(f'✓ Paired "{req_dev}" ({phone_fp}). {len(phones)} phone(s) authorized.', flush=True)
                return 0
    finally:
        if old_term is not None:
            try:
                termios.tcsetattr(sys.stdin.fileno(), termios.TCSADRAIN, old_term)
            except Exception:
                pass
        srv.close()

def usage():
    print("""loom — Enchant Native workspace

Usage:
  loom [pick|switch]                Open the workspace buffer picker
  loom ls [--json]                  List sessions
  loom <agy|claude|codex|opencode|gemini|shell> [DIR] [ARGS...]
  loom attach <PANE_ID|TAB_ID>      Focus a session
  loom detach                       Detach the client, leaving sessions running
  loom stop <PANE_ID|TAB_ID>        Close a session
  loom work                         Open Work
  loom layout [list|save NAME|load NAME]
  loom theme [dark|light]
  loom rail                         Toggle the Work rail
  loom attention                    Open Attention
  loom upgrade                      Reload the Enchant Native daemon
  loom pair [--auto-approve|--list] Pair Pocket Harness

Workspace shortcuts
  Alt+b buffers · Alt+a attention · Alt+x commands
""")


def main(argv=None):
    args = list(sys.argv[1:] if argv is None else argv)
    try:
        if not args or args[0] in ('pick', 'switch'):
            return cmd_switch()
        cmd = args[0]
        if cmd in ('-h', '--help', 'help'):
            usage()
            return 0
        if cmd in HARNESSES:
            return cmd_start(cmd, args[1:])
        if cmd in ('ls', 'list'):
            return cmd_ls(as_json=('--json' in args[1:]))
        if cmd == 'attach':
            if len(args) < 2:
                raise RuntimeError('Usage: loom attach <pane-id>')
            return cmd_attach(args[1])
        if cmd == 'detach':
            return cmd_detach()
        if cmd == 'stop':
            if len(args) < 2:
                raise RuntimeError('Usage: loom stop <pane-id>')
            return cmd_stop(args[1])
        if cmd == 'work':
            return cmd_work()
        if cmd == 'layout':
            return cmd_layout(args[1:])
        if cmd == 'theme':
            return cmd_theme(args[1:])
        if cmd in ('rail', 'attention', 'next-attention'):
            require_mux_reply('toggle-work-rail' if cmd == 'rail' else 'open-attention')
            return 0
        if cmd in ('upgrade', 'rollover'):
            if args[1:]:
                raise RuntimeError('Usage: loom upgrade')
            return subprocess.run(['systemctl', '--user', 'reload', 'loom-mux.service']).returncode
        if cmd in ('pair', 'phone', 'phones'):
            return cmd_pair(args[1:] if cmd == 'pair' else (['--list'] if cmd == 'phones' else args[1:]))
        raise RuntimeError(f'Unknown command: {cmd} (try `loom --help`)')
    except (OSError, RuntimeError, subprocess.SubprocessError) as err:
        print(f'loom: {err}', file=sys.stderr)
        return 1


if __name__ == '__main__':
    sys.exit(main())
