#!/usr/bin/env python3
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parent.parent
source = (root / 'WireTunnels/Services/TunnelManager.swift').read_text()
start = source.index('    private func recoverStalledConnection(')
end = source.index('    /// Lowercases and strips', start)
method = source[start:end]
fixture = (root / 'Tests/RecoveryLifecycleTests.swift').read_text().replace('    // INSERT_REAL_RECOVERY_METHOD', method)
# Swift assertion autoclosures are synchronous; evaluate async outcomes first.
import re
counter = [0]
def asynchronous_assert(match):
    counter[0] += 1
    expression = match.group(1)
    return f'let outcome{counter[0]} = {expression}; precondition(outcome{counter[0]})'
fixture = re.sub(r'precondition\((!?\(?await \w+\.run\(\)\)?)\)', asynchronous_assert, fixture)
with tempfile.TemporaryDirectory(prefix='tunnelrescue-lifecycle-') as temporary:
    file = Path(temporary) / 'Fixture.swift'; file.write_text(fixture)
    executable = Path(temporary) / 'lifecycle-tests'
    subprocess.run(['swiftc', '-module-cache-path', str(Path(temporary) / 'cache'),
                    str(root / 'Shared/KillSwitchEntry.swift'), str(file), '-o', str(executable)], check=True)
    subprocess.run([str(executable)], check=True)
