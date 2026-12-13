#!/usr/bin/env python3
"""First-party stdio MCP server for Loomux (local + peer REPLs & shared sessions).

Talks directly to the calling user's persistent Loomux Unix socket
(/run/user/<uid>/loom-mux/loom.sock) in sub-millisecond time.
"""
import argparse
import json
import os
import socket
import sys

PROTOCOL_VERSION = '2024-11-05'


def default_socket_path(session='loom'):
    env_sock = os.environ.get('LOOM_MUX_SOCKET')
    if env_sock:
        return env_sock
    runtime_dir = os.environ.get('XDG_RUNTIME_DIR') or f'/run/user/{os.getuid()}'
    return os.path.join(runtime_dir, 'loom-mux', f'{session}.sock')


def rpc_call(payload, sock_path=None, timeout=15):
    sp = sock_path or default_socket_path()
    try:
        with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as conn:
            conn.settimeout(timeout)
            conn.connect(sp)
            conn.sendall((json.dumps(payload, separators=(',', ':')) + '\n').encode('utf-8'))
            chunks = []
            while True:
                chunk = conn.recv(65536)
                if not chunk:
                    break
                chunks.append(chunk)
                if b'\n' in chunk:
                    break
    except OSError as exc:
        return {'ok': False, 'error': f'Loomux socket {sp} unavailable: {exc}'}
    raw = b''.join(chunks).split(b'\n', 1)[0]
    if not raw:
        return {'ok': False, 'error': 'Empty response from Loomux daemon'}
    try:
        return json.loads(raw.decode('utf-8'))
    except ValueError as exc:
        return {'ok': False, 'error': f'Invalid JSON from Loomux daemon: {exc}'}


TOOLS = [
    {
        'name': 'loom_mux_status',
        'description': 'Inspect running Loomux tabs, panes, harnesses, projects, and connected peers.',
        'inputSchema': {'type': 'object', 'properties': {}, 'additionalProperties': False},
    },
    {
        'name': 'loom_mux_peers',
        'description': 'List connected peer Loomux REPLs, active outgoing grants, discovered teammates, and pending Station Inbox share invites.',
        'inputSchema': {'type': 'object', 'properties': {}, 'additionalProperties': False},
    },
    {
        'name': 'loom_mux_read_pane',
        'description': 'Read a local or shared peer pane via libghostty-vt (plain, vt, or html). Pass peer (e.g. "ahmed") to read a shared peer pane.',
        'inputSchema': {
            'type': 'object',
            'properties': {
                'target': {'type': 'string'},
                'peer': {'type': 'string'},
                'format': {'type': 'string', 'enum': ['plain', 'vt', 'html']},
                'unwrap': {'type': 'boolean'},
            },
            'additionalProperties': False,
        },
    },
    {
        'name': 'loom_mux_grep_panes',
        'description': 'Search across open local (and optionally all connected peer) Loomux terminal buffers.',
        'inputSchema': {
            'type': 'object',
            'required': ['pattern'],
            'properties': {
                'pattern': {'type': 'string'},
                'mesh': {'type': 'boolean'},
            },
            'additionalProperties': False,
        },
    },
    {
        'name': 'loom_mux_send_keys',
        'description': 'Send input text to a local or shared peer pane PTY.',
        'inputSchema': {
            'type': 'object',
            'required': ['target', 'text'],
            'properties': {
                'target': {'type': 'string'},
                'peer': {'type': 'string'},
                'text': {'type': 'string'},
                'enter': {'type': 'boolean'},
            },
            'additionalProperties': False,
        },
    },
    {
        'name': 'loom_mux_eval',
        'description': 'Evaluate an Enchant expression inside the live Loomux REPL (local or on a connected peer REPL via optional peer param).',
        'inputSchema': {
            'type': 'object',
            'required': ['code'],
            'properties': {
                'code': {'type': 'string'},
                'peer': {'type': 'string'},
            },
            'additionalProperties': False,
        },
    },
    {
        'name': 'loom_mux_mesh_map',
        'description': 'Fan out an Enchant expression across local + all connected peer Loomux REPLs simultaneously.',
        'inputSchema': {
            'type': 'object',
            'required': ['code'],
            'properties': {'code': {'type': 'string'}},
            'additionalProperties': False,
        },
    },
]


class Server:
    def __init__(self, harness=None, sock_path=None):
        self.harness = harness or 'mcp'
        self.sock_path = sock_path
        self.initialized = False

    def _dispatch(self, name, args):
        peer = args.get('peer')
        has_peer = isinstance(peer, str) and bool(peer.strip()) and peer != 'local'
        if name == 'loom_mux_status':
            return rpc_call({'op': 'mesh-status'}, sock_path=self.sock_path)
        if name == 'loom_mux_peers':
            return rpc_call({'op': 'grant-list'}, sock_path=self.sock_path)
        if name == 'loom_mux_read_pane':
            if has_peer:
                return rpc_call({
                    'op': 'mesh-read-pane',
                    'peer': peer,
                    'target': args.get('target'),
                    'format': args.get('format', 'plain'),
                    'unwrap': bool(args.get('unwrap', False)),
                }, sock_path=self.sock_path)
            return rpc_call({
                'op': 'read-pane',
                'target': args.get('target'),
                'format': args.get('format', 'plain'),
                'unwrap': bool(args.get('unwrap', False)),
            }, sock_path=self.sock_path)
        if name == 'loom_mux_grep_panes':
            op = 'mesh-grep' if args.get('mesh') else 'grep-panes'
            return rpc_call({'op': op, 'pattern': str(args.get('pattern', ''))}, sock_path=self.sock_path)
        if name == 'loom_mux_send_keys':
            enter = True if args.get('enter') is None else bool(args.get('enter'))
            if has_peer:
                return rpc_call({
                    'op': 'mesh-send-keys',
                    'peer': peer,
                    'target': args.get('target'),
                    'text': str(args.get('text', '')),
                    'enter': enter,
                }, sock_path=self.sock_path)
            return rpc_call({
                'op': 'send-keys',
                'target': args.get('target'),
                'text': str(args.get('text', '')),
                'enter': enter,
            }, sock_path=self.sock_path)
        if name == 'loom_mux_eval':
            if has_peer:
                return rpc_call({'op': 'mesh-eval', 'peer': peer, 'code': str(args.get('code', ''))}, sock_path=self.sock_path)
            return rpc_call({'op': 'eval', 'code': str(args.get('code', ''))}, sock_path=self.sock_path)
        if name == 'loom_mux_mesh_map':
            return rpc_call({'op': 'mesh-map', 'code': str(args.get('code', ''))}, sock_path=self.sock_path)
        return None

    def handle(self, request):
        if not isinstance(request, dict):
            return {'jsonrpc': '2.0', 'id': None, 'error': {'code': -32600, 'message': 'Invalid Request'}}
        req_id = request.get('id')
        method = request.get('method')
        params = request.get('params') if isinstance(request.get('params'), dict) else {}
        if method == 'notifications/initialized':
            self.initialized = True
            return None
        if method == 'initialize':
            self.initialized = True
            return {
                'jsonrpc': '2.0',
                'id': req_id,
                'result': {
                    'protocolVersion': PROTOCOL_VERSION,
                    'capabilities': {'tools': {}},
                    'serverInfo': {'name': 'loom_mux', 'version': '1.0.0'},
                },
            }
        if method == 'ping':
            return {'jsonrpc': '2.0', 'id': req_id, 'result': {}}
        if method == 'tools/list':
            return {'jsonrpc': '2.0', 'id': req_id, 'result': {'tools': TOOLS}}
        if method == 'tools/call':
            name = params.get('name')
            arguments = params.get('arguments') if isinstance(params.get('arguments'), dict) else {}
            res = self._dispatch(name, arguments)
            if res is None:
                return {'jsonrpc': '2.0', 'id': req_id, 'error': {'code': -32602, 'message': f'Unknown tool: {name}'}}
            is_err = isinstance(res, dict) and res.get('ok') is False
            return {
                'jsonrpc': '2.0',
                'id': req_id,
                'result': {
                    'content': [{'type': 'text', 'text': json.dumps(res, separators=(',', ':'))}],
                    'isError': is_err,
                },
            }
        if req_id is None:
            return None
        return {'jsonrpc': '2.0', 'id': req_id, 'error': {'code': -32601, 'message': f'Method not found: {method}'}}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--harness', default=None)
    parser.add_argument('--socket', default=None)
    args = parser.parse_args(argv)
    server = Server(args.harness, sock_path=args.socket)
    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        try:
            req = json.loads(line)
        except ValueError:
            resp = {'jsonrpc': '2.0', 'id': None, 'error': {'code': -32700, 'message': 'Parse error'}}
        else:
            resp = server.handle(req)
        if resp is not None:
            sys.stdout.write(json.dumps(resp, separators=(',', ':')) + '\n')
            sys.stdout.flush()
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
