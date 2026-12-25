#!/usr/bin/env python3
"""Build and execute the C policy matrix with and without UBSan."""
import os
import subprocess
import tempfile
from pathlib import Path

root = Path(__file__).resolve().parents[1]
cc = os.environ.get('CC', 'clang')
source = root / 'test.c'
with tempfile.TemporaryDirectory(prefix='lockclear-policy-') as td:
    out = Path(td)
    builds = [
        ('plain', ['-O2']),
        ('ubsan', ['-O1', '-fsanitize=undefined', '-fsanitize-trap=undefined']),
    ]
    for name, extra in builds:
        exe = out / name
        subprocess.run([cc, '-Wall', '-Wextra', '-Werror', *extra, str(source), '-o', str(exe)], check=True)
        result = subprocess.run([str(exe)], check=True, capture_output=True, text=True)
        if '2303 tests passed' not in result.stdout:
            raise SystemExit(f'{name}: unexpected test output: {result.stdout!r}')
        print(result.stdout.strip() + (' [UBSan]' if name == 'ubsan' else ''))
print('PASS: ordinary and undefined-behavior-sanitized policy tests')
