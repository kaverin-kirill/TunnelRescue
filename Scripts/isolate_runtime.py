#!/usr/bin/env python3
"""Namespace pinned runtime sources and generated quick scripts for TunnelRescue."""
from pathlib import Path
import sys

root = Path(sys.argv[1])
paths = [root] if root.is_file() else [p for p in root.rglob('*') if '.git' not in p.parts and p.suffix in {'.go', '.c', '.h'}]
for path in paths:
    text = path.read_text()
    updated = text.replace('/var/run/wireguard', '/var/run/tunnelrescue-wg')
    updated = updated.replace('/var/run/amneziawg', '/var/run/tunnelrescue-awg')
    updated = updated.replace('RUNSTATEDIR "/wireguard/"', 'RUNSTATEDIR "/tunnelrescue-wg/"')
    updated = updated.replace('RUNSTATEDIR "/amneziawg/"', 'RUNSTATEDIR "/tunnelrescue-awg/"')
    updated = updated.replace('com.apple/wiretunnels', 'com.apple/tunnelrescue')
    if updated != text:
        path.write_text(updated)
