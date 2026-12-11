import json
import pathlib
import sys
from http.server import BaseHTTPRequestHandler, HTTPServer

# A tiny BoardHydra API for tests/setup.sh: one account with one board and two lists.
folder = pathlib.Path(sys.argv[1])


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def reply(self, code, data):
        payload = json.dumps(data).encode()
        self.send_response(code)
        self.send_header('Content-Type', 'application/json')
        self.send_header('Content-Length', str(len(payload)))
        self.end_headers()
        self.wfile.write(payload)

    def do_GET(self):
        if self.headers.get('Authorization') != 'Bearer bh_live_testkey12345678':
            self.reply(401, dict(error='bad key'))
        elif self.path == '/api/v1/boards':
            self.reply(200, [dict(id='board1', name='Test board', cardCount=2)])
        elif self.path == '/api/v1/boards/board1':
            self.reply(200, dict(lists=[dict(id='l1', name='To do', pos=1, closed=False), dict(id='l2', name='Done', pos=2, closed=False)]))
        else:
            self.reply(404, dict(error='Unknown test route'))


server = HTTPServer(('127.0.0.1', 0), Handler)
(folder / 'port').write_text(str(server.server_port))
server.serve_forever()
