#!/usr/bin/env python3
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parent.parent
with tempfile.TemporaryDirectory(prefix='tunnelrescue-recovery-') as temporary:
    executable = Path(temporary) / 'recovery-tests'
    subprocess.run(['swiftc', '-module-cache-path', str(Path(temporary) / 'cache'),
                    str(root / 'Shared/InventoryRouting.swift'),
                    str(root / 'WireTunnels/Services/PingService.swift'),
                    str(root / 'WireTunnels/Services/AutomaticRecovery.swift'),
                    str(root / 'Tests/AutomaticRecoveryTests.swift'), '-o', str(executable)], check=True)
    subprocess.run([str(executable)], check=True)
