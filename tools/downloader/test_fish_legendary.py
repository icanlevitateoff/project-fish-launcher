#!/usr/bin/env python3
"""Downloads a small made-up build from a local server: test_fish_legendary.py <command that runs fish-legendary>"""

import faulthandler
import hashlib
import json
import os
import random
import subprocess
import sys
import tempfile
import threading
import time
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer

from legendary.models.chunk import Chunk
from legendary.models.manifest import CDL, FML, ChunkInfo, ChunkPart, CustomFields, FileManifest, Manifest, ManifestMeta

SIZE = 1024 * 1024
CHUNKS = 60


class Handler(SimpleHTTPRequestHandler):
    delay = 0

    def do_GET(self):
        time.sleep(self.delay)
        try:
            super().do_GET()
        except ConnectionError:
            pass  # The download was stopped

    def log_message(self, *args):
        pass


def make_build(root):
    rng = random.Random(1)
    manifest = Manifest()
    manifest.meta, manifest.chunk_data_list = ManifestMeta(), CDL()
    manifest.file_manifest_list, manifest.custom_fields = FML(), CustomFields()
    manifest.meta.app_name, manifest.meta.build_version = 'FortniteTest', 'Test'
    manifest.meta.feature_level = 18

    blobs = []
    for index in range(CHUNKS):
        data = rng.randbytes(SIZE)
        chunk = Chunk()
        chunk.guid, chunk.hash = (1, 2, 3, index), index + 1
        chunk.data = data
        chunk.sha_hash = hashlib.sha1(data).digest()
        raw = chunk.write()
        info = ChunkInfo(18)
        info.guid, info.hash, info.sha_hash = chunk.guid, chunk.hash, chunk.sha_hash
        info.group_num, info.window_size, info.file_size = index % 100, SIZE, len(raw)
        manifest.chunk_data_list.elements.append(info)
        path = os.path.join(root, *info.path.split('/'))
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, 'wb') as file:
            file.write(raw)
        blobs.append(data)

    expected = {}
    layout = {f'Game/Content/pak{number}.pak': range(number * 6, number * 6 + 6) for number in range(CHUNKS // 6)}
    layout['Game/shared.bin'] = [0, 59]
    layout['empty.txt'] = []
    for name, indexes in layout.items():
        file = FileManifest()
        file.filename, data = name, b''.join(blobs[index] for index in indexes)
        file.hash, file.file_size, file.symlink_target = hashlib.sha1(data).digest(), len(data), ''
        for number, index in enumerate(indexes):
            file.chunk_parts.append(ChunkPart((1, 2, 3, index), 0, SIZE, number * SIZE))
        manifest.file_manifest_list.elements.append(file)
        expected[name] = data
    with open(os.path.join(root, 'test.manifest'), 'wb') as file:
        file.write(manifest.write())
    return expected


def messages(output):
    return [json.loads(line) for line in output.splitlines()]


def main():
    faulthandler.dump_traceback_later(180, exit=True)  # A hang is the likeliest failure
    command = sys.argv[1:]
    with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as temp:
        root, output = os.path.join(temp, 'server'), os.path.join(temp, 'my game')
        os.makedirs(root)
        expected = make_build(root)
        server = ThreadingHTTPServer(('127.0.0.1', 0), partial(Handler, directory=root))
        threading.Thread(target=server.serve_forever, daemon=True).start()
        url = f'http://127.0.0.1:{server.server_port}'
        args = [*command, '--manifest', f'{url}/test.manifest', '--base-url', f'{url}/gone', '--base-url', url,
                '--output', output]

        # Stop halfway, by closing stdin like the launcher does
        Handler.delay = 1
        process = subprocess.Popen(args, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
        for line in process.stdout:
            if json.loads(line).get('progress', 0) > 20:
                break
        process.stdin.close()
        rest = process.stdout.read()
        assert process.wait(60) == 0, 'stopping failed'
        assert '"done"' not in rest, 'a stopped download must not count as done'
        assert os.path.exists(os.path.join(output, '.fish-legendary.resume')), 'nothing to resume from'
        print('stop: ok')

        # Resume it
        Handler.delay = 0
        result = subprocess.Popen(args, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
        lines = messages(result.stdout.read())
        assert result.wait(60) == 0 and lines[-1] == {'type': 'done'}, lines
        assert lines[0]['progress'] >= 9, f'progress started over: {lines[0]}'
        for name, data in expected.items():
            with open(os.path.join(output, *name.split('/')), 'rb') as file:
                assert file.read() == data, f'{name} is wrong'
        print('resume: ok')

        # A build that was removed from the server fails right away
        missing = next(path for path, _, files in os.walk(os.path.join(root, 'ChunksV4')) if files)
        os.remove(os.path.join(missing, os.listdir(missing)[0]))
        result = subprocess.run([*args[:-1], output + '2'], stdin=subprocess.DEVNULL, capture_output=True, text=True,
                                timeout=60, check=False)
        assert result.returncode == 1 and messages(result.stdout)[-1]['type'] == 'error', result
        print('missing chunk: ok')


if __name__ == '__main__':
    main()
