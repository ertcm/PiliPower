# Copyright (c) 2026 ertcm
# SPDX-License-Identifier: LicenseRef-MITNC-1.0 (see ../LICENSE-MITNC)
"""Summarize local PiliPower VOD sessions without reprinting untrusted input."""
import argparse
from pathlib import Path
import re


# Nothing outside this vocabulary (including unknown fields and file names)
# can appear in the output. Numeric fields have explicit size limits.
_FIELDS = {
    'codec': 'avc av1 hevc other none',
    'policy': 'auto_safe mc_auto_safe mediacodec mediacodec_copy auto auto_copy software custom',
    'track': 'audio video',
    'server': 'ip akamai mcdn mirror upos bilivideo other mountaintoys szbdyd',
    'result': 'range whole redirect http invalidRange empty timeout tls socket skipped unavailable',
    'reason': 'decoder dns http invalid open other socket timeout tls rejected expiry manual '
              'stall transport refresh frame codecFallback',
    'video': 'avc av1 hevc none other',
    'audio': 'aac flac eac3 mp3 none other',
    'hw': 'software hardware mediacodec mediacodec_copy unknown',
}
_EVENTS = {
    'open': 'attempt codec qn audioId policy',
    'rangeProbe': 'track index server port redirectStatus redirects status result rangeEnd headersMs firstByteMs',
    'candidate': 'track index server port redirectStatus redirects status result rangeEnd headersMs firstByteMs',
    'error': 'track reason status',
    'mpvLog': 'track reason status',
    'endFile': 'endReason mpvError',
    'commandFailed': '',
    'retry': 'reason attempt',
    'exhausted': '',
    'restart': 'video audio hw width height',
    'textureAdvanced': 'posMs bufferMs',
    'progress': '',
}
_INTEGER = re.compile(r'-?[0-9]{1,9}')
_PREFIX = re.compile(r'^[0-9]{1,15} vod (.*)$')


def summarize(lines, candidates=False):
    for line in lines:
        if len(line) > 2048:
            continue
        match = _PREFIX.match(line.rstrip())
        if not match:
            continue
        event = {}
        for field in match[1].split():
            key, sep, value = field.partition('=')
            if sep:
                event[key] = value
        kind = event.get('event')
        if kind not in _EVENTS or (kind == 'candidate' and not candidates):
            continue
        ids = [event.get(k, '') for k in ('run', 'step', 'ms')]
        if not all(re.fullmatch('[0-9]{1,9}', x) for x in ids):
            continue
        parts = [f'run={ids[0]}', f'step={ids[1]}', f'ms={ids[2]}', kind]
        for k in _EVENTS[kind].split():
            v = event.get(k, '')
            if k in _FIELDS:
                if v not in _FIELDS[k].split():
                    continue
            elif not _INTEGER.fullmatch(v):
                continue
            parts.append(f'{k}={v}')
        yield ' '.join(parts)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('log', type=Path)
    parser.add_argument('--candidates', action='store_true', help='show alternate URL probe results')
    args = parser.parse_args()
    count = 0
    try:
        with args.log.open(encoding='utf-8-sig', errors='replace') as stream:
            for row in summarize(stream, args.candidates):
                print(row)
                count += 1
    except OSError:
        parser.error('cannot read the log')
    if count == 0:
        print('No supported VOD events.')


if __name__ == '__main__':
    main()
