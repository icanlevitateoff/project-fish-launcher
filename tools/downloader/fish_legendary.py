#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Downloads a build from an Epic manifest with Legendary's download manager, without an Epic account."""

import argparse
import json
import logging
import multiprocessing
import os
import re
import select
import shutil
import signal
import subprocess
import sys
import threading
import time
from concurrent.futures import ThreadPoolExecutor
from logging.handlers import QueueHandler
from pathlib import PurePosixPath, PureWindowsPath
from queue import Empty

import requests
from legendary.downloader.mp.manager import DLManager
from legendary.downloader.mp.workers import DLWorker, FileWorker
from legendary.models.chunk import Chunk
from legendary.models.downloading import DownloaderTaskResult, TerminateWorkerTask
from legendary.models.json_manifest import JSONManifest
from legendary.models.manifest import Manifest

MIB = 1024 * 1024
RESUME_FILE = '.fish-legendary.resume'
PREFLIGHT_SAMPLES = 64
# High quality textures ("optional") and DirectX 12 shaders. The game runs without them.
HQ_FILE = re.compile(r'(optional|sm6)[^/]*\.\w+$', re.IGNORECASE)
# A worker reports a chunk as failed after 7 attempts (about a minute), and Legendary then hands it out again, forever
MAX_CHUNK_FAILURES = 3


class DownloadError(Exception):
    pass


def emit(**message):
    print(json.dumps(message), flush=True)


def get_chunk(worker, job, logger):
    """The size of the chunk on the server, and its contents"""
    for attempt in range(1, worker.max_retries + 1):
        try:
            response = worker.session.get(job.url, timeout=worker.dl_timeout)
            response.raise_for_status()
            data = Chunk.read_buffer(response.content, worker.secrets).data
            if len(data) > job.shm.size:
                raise ValueError('The chunk is too big')
            return len(response.content), data
        except Exception as error:
            if attempt == worker.max_retries:
                raise
            logger.warning(f'Attempt {attempt} for {job.chunk_guid} failed: {error!r}')
            # Once more immediately, then after 2, 4, 8, 16 and 32 seconds
            if attempt > 1:
                time.sleep(2 ** (attempt - 1))


def run_worker(worker):
    """Replaces DLWorker.run, which never counts its attempts: without a connection it retries forever, without
    a pause. It also reports a failed chunk twice, so that chunk could later overwrite another one's memory."""
    root = logging.getLogger()
    root.handlers = [QueueHandler(worker.logging_queue)]
    logger = logging.getLogger(worker.name)
    logger.setLevel(worker.log_level)

    try:
        while not isinstance(job := worker.q.get(), TerminateWorkerTask):
            # A chunk that failed before comes back as its result
            task = {key: job.__dict__[key] for key in ('url', 'chunk_guid', 'shm')}
            try:
                downloaded, data = get_chunk(worker, job, logger)
                worker.shm.buf[job.shm.offset:job.shm.offset + len(data)] = data
                result = DownloaderTaskResult(success=True, size_downloaded=downloaded, size_decompressed=len(data),
                                              **task)
            except Exception as error:
                logger.error(f'{job.chunk_guid} failed: {error!r}')
                result = DownloaderTaskResult(success=False, **task)
            worker.o_q.put(result)
    except KeyboardInterrupt:
        pass
    worker.shm.close()


def ends_with_parent(run):
    """Legendary's processes otherwise carry on when the one that started them is killed"""
    def watch():
        multiprocessing.parent_process().join()
        os._exit(1)

    def wrapper(process):
        threading.Thread(target=watch, daemon=True).start()
        run(process)
    return wrapper


# At the top level, because on Windows every process loads this file again
DLManager.run = ends_with_parent(DLManager.run)
DLWorker.run = ends_with_parent(run_worker)
FileWorker.run = ends_with_parent(FileWorker.run)


def load_manifest(source):
    if source.startswith(('http://', 'https://')):
        response = requests.get(source, timeout=30)
        response.raise_for_status()
        data = response.content
    else:
        with open(source, 'rb') as file:
            data = file.read()

    manifest = (JSONManifest if data[:1] == b'{' else Manifest).read_all(data)
    for file in manifest.file_manifest_list.elements:
        for name in filter(None, (file.filename, file.symlink_target)):
            windows = PureWindowsPath(name)
            if windows.drive or windows.root or '..' in windows.parts or PurePosixPath(name).is_absolute():
                raise DownloadError(f'The manifest has an unsafe path: {name}')
    return manifest


def leave_hq_out(manifest):
    files, chunks = manifest.file_manifest_list, manifest.chunk_data_list
    files.elements = [file for file in files.elements if not HQ_FILE.search(file.filename)]
    needed = {part.guid_num for file in files.elements for part in file.chunk_parts}
    chunks.elements = [chunk for chunk in chunks.elements if chunk.guid_num in needed]


def missing_chunks(base_url, chunks):
    """How many of the chunks the server says it doesn't have. Raises if the server can't be reached."""
    session = requests.Session()
    session.mount('https://', requests.adapters.HTTPAdapter(pool_maxsize=16, max_retries=3))

    def is_missing(chunk):
        response = session.head(f'{base_url}/{chunk.path}', timeout=15, allow_redirects=True)
        if response.status_code in (403, 404, 410):
            return True
        response.raise_for_status()
        return False

    with ThreadPoolExecutor(16) as pool:
        return sum(pool.map(is_missing, chunks))


def pick_base_url(manifest, base_urls, check_all):
    """The first server that has the build, so a removed one fails now and not halfway through."""
    chunks = manifest.chunk_data_list.elements
    if not check_all:
        chunks = chunks[::max(1, len(chunks) // PREFLIGHT_SAMPLES)]

    removed = False
    for base_url in base_urls:
        try:
            missing = missing_chunks(base_url, chunks)
        except requests.RequestException as error:
            print(f'{base_url} failed: {error}', file=sys.stderr)
            continue
        if not missing:
            return base_url
        removed = True
        print(f'{base_url} is missing {missing} of {len(chunks)} checked chunks', file=sys.stderr)

    if removed:
        raise DownloadError("Epic's servers no longer have this build")
    raise DownloadError("Cannot reach Epic's servers")


def prepare(manifest, base_url, output, status_queue):
    """A download manager that is ready to start, with as much shared memory as the build needs."""
    resume_file = os.path.join(output, RESUME_FILE)
    memory = 1024 * MIB
    if os.path.isdir('/dev/shm'):
        memory = min(memory, shutil.disk_usage('/dev/shm').free // 2)

    # Reordering files lowers the memory a build needs, but takes long to work out, so only do it when necessary
    for reorder in (False, True):
        manager = DLManager(output, base_url, {}, status_q=status_queue, resume_file=resume_file,
                            max_shared_memory=memory)
        try:
            return manager, manager.run_analysis(manifest, resume=True, processing_optimization=reorder)
        except MemoryError as error:
            print(error, file=sys.stderr)
    raise DownloadError('Not enough shared memory for this build')


def stop(manager):
    """Ends the download manager and the workers it started. Its shared memory is released with them."""
    if manager.pid is None or not manager.is_alive():
        return
    if sys.platform == 'win32':
        subprocess.run(['taskkill', '/PID', str(manager.pid), '/T', '/F'], stdout=subprocess.DEVNULL,
                       stderr=subprocess.DEVNULL, check=False)
        manager.join(10)
        return

    # The workers are in our process group
    signal.signal(signal.SIGINT, signal.SIG_IGN)
    os.killpg(os.getpgrp(), signal.SIGINT)
    manager.join(20)
    if manager.is_alive():
        manager.kill()


def finished_share(manifest, analysis):
    """How much of the build an earlier, stopped download already finished (0 to 1)"""
    files = manifest.file_manifest_list.elements
    left = sum(file.file_size for file in files if file.filename in analysis.manifest_comparison.added)
    return 1 - left / sum(file.file_size for file in files)


def download(manager, finished, status_queue, logging_queue):
    logging.getLogger().setLevel(logging.INFO)
    manager.logging_queue = logging_queue
    manager.start()

    started = time.monotonic()
    failures = 0

    def read_logs():
        nonlocal failures
        while True:
            try:
                record = logging_queue.get_nowait()
            except Empty:
                return
            if record.levelno >= logging.WARNING:
                print(f'[{record.name}] {record.getMessage()}', file=sys.stderr, flush=True)
            # Legendary carries on after both of these: the first would leave a broken file behind
            if record.levelno >= logging.CRITICAL:
                raise DownloadError(f'{record.getMessage()} Is the disk full?')
            if record.levelno == logging.ERROR and record.getMessage().startswith('Download for '):
                failures += 1
                if failures >= MAX_CHUNK_FAILURES:
                    raise DownloadError('Some files could not be downloaded. Try again to continue where it stopped')

    while manager.is_alive():
        if stdin_closed():
            return False
        read_logs()
        try:
            status = status_queue.get(timeout=0.5)
        except Empty:
            continue
        elapsed = time.monotonic() - started
        eta = elapsed * (100 - status.progress) / status.progress if status.progress else None
        # Legendary only counts what it still had to download when it started
        progress = 100 * finished + status.progress * (1 - finished)
        emit(type='progress', progress=round(progress, 2), speed=int(status.download_speed),
             eta=None if eta is None else int(eta))

    read_logs()
    if manager.exitcode != 0:
        raise DownloadError(f'The download stopped unexpectedly (exit code {manager.exitcode})')
    return True


def check_files(manifest, output):
    for file in manifest.file_manifest_list.elements:
        if file.symlink_target:
            continue
        path = os.path.join(output, file.filename)
        if not os.path.isfile(path) or os.path.getsize(path) != file.file_size:
            raise DownloadError(f'{file.filename} is incomplete')


def stdin_closed():
    """Whether the launcher closed our stdin. Never blocks: a process can't start while its stdin is being read."""
    if sys.platform == 'win32':
        import _winapi
        import msvcrt
        try:
            _winapi.PeekNamedPipe(msvcrt.get_osfhandle(0), 0)
        except BrokenPipeError:
            return True
        except OSError:
            pass  # Not a pipe, so it was started by hand
        return False
    return bool(select.select([0], [], [], 0)[0]) and not os.read(0, 1024)


def run(args):
    manifest = load_manifest(args.manifest)
    if args.without_hq:
        leave_hq_out(manifest)
    base_url = pick_base_url(manifest, [url.rstrip('/') for url in args.base_url], args.check)
    if args.check:
        return True

    output = os.path.abspath(args.output)
    os.makedirs(output, exist_ok=True)
    status_queue, logging_queue = multiprocessing.Queue(), multiprocessing.Queue()
    manager, analysis = prepare(manifest, base_url, output, status_queue)
    if analysis.dl_size:
        free = shutil.disk_usage(output).free
        if free < analysis.disk_space_delta:
            raise DownloadError(f'Not enough disk space: {analysis.disk_space_delta / 1024 ** 3:.1f} GB needed, '
                                f'{free / 1024 ** 3:.1f} GB free')

        try:
            if not download(manager, finished_share(manifest, analysis), status_queue, logging_queue):
                return False
        finally:
            stop(manager)
    check_files(manifest, output)
    return True


def main():
    parser = argparse.ArgumentParser(prog='fish-legendary', description=__doc__)
    parser.add_argument('--manifest', required=True, help='manifest file or URL')
    parser.add_argument('--base-url', required=True, action='append', help='where the chunks are; repeat for mirrors')
    parser.add_argument('--output', help='folder to install to')
    parser.add_argument('--check', action='store_true', help='only check that every chunk still exists')
    parser.add_argument('--without-hq', action='store_true',
                        help='leave out the high quality textures and DirectX 12 shaders')
    args = parser.parse_args()
    if not args.check and not args.output:
        parser.error('--output is required')
    if hasattr(os, 'setpgrp') and not args.check:
        os.setpgrp()

    try:
        if run(args):
            emit(type='done')
        code = 0
    except (DownloadError, OSError, ValueError) as error:
        emit(type='error', message=str(error))
        code = 1
    sys.stdout.flush()
    # The queues' feeder threads can hold a normal exit up after a stopped download
    os._exit(code)


if __name__ == '__main__':
    multiprocessing.freeze_support()
    main()
