#!/usr/bin/env python3
"""Run actual quick-script monitors against a reused interface/socket fixture."""
from pathlib import Path
import subprocess,tempfile,sys
root=Path(__file__).resolve().parent.parent
for tool in ['wg-quick','awg-quick']:
 source=(root/'build.noindex/wireguard-cache'/tool).read_text()
 if 'monitor_socket_is_current()' in source:
  expected='/var/run/tunnelrescue-'+('wg' if tool=='wg-quick' else 'awg')+'/$REAL_INTERFACE.sock'
  assert 'local monitor_socket=\"'+expected+'\"' in source, 'Monitor must bind to its own engine socket directory'
 start=source.index('monitor_socket_is_current()') if 'monitor_socket_is_current()' in source else source.index('monitor_daemon()')
 end=source.index('\nadd_route()',start);functions=source[start:end]
 for mode in ['reused','gone']:
  with tempfile.TemporaryDirectory() as d:
   d=Path(d);effects=d/'effects';counter=d/'counter';script=d/'test.sh'
   fixture='''#!/bin/bash
set -e
REAL_INTERFACE=utun4
AUTO_ROUTE4=1
AUTO_ROUTE6=0
MTU=1420
DNS=()
LAUNCHED_BY_LAUNCHD=1
stat() {
 local n=0
 [[ ! -f "$COUNTER" ]] || read -r n < "$COUNTER"
 n=$((n+1)); echo "$n" > "$COUNTER"
 if [[ $n -eq 1 ]]; then echo old-socket
 elif [[ $MODE == reused ]]; then echo replacement-socket
 else return 1
 fi
}
route() { echo RTM_CHANGE; }
ifconfig() { [[ $MODE == reused ]]; }
set_endpoint_direct_route() { echo alter-route >> "$EFFECTS"; }
set_mtu() { :; }
set_dns() { echo set-dns >> "$EFFECTS"; }
del_routes() { echo delete-routes >> "$EFFECTS"; }
del_dns() { echo release-dns >> "$EFFECTS"; }
'''+functions+'''
monitor_daemon
wait || true
'''
   script.write_text(fixture)
   route=d/'route';route.write_text('#!/bin/bash\necho RTM_CHANGE\n');route.chmod(0o755)
   import os
   env=os.environ.copy();env.update({'CONFIG_FILE':str(d/'Test.conf'),'MODE':mode,'COUNTER':str(counter),'EFFECTS':str(effects),'PATH':str(d)+':/usr/bin:/bin:/sbin'})
   subprocess.run(['/bin/bash',str(script)],env=env,capture_output=True,timeout=4,check=True)
   actual=effects.read_text().splitlines() if effects.exists() else []
   if mode=='reused' and actual:
    print('FAIL:',tool,'old route monitor changed a replacement tunnel:',actual);sys.exit(1)
   if mode=='gone' and actual!=['delete-routes','release-dns']:
    print('FAIL:',tool,'normal shutdown cleanup was lost:',actual);sys.exit(1)
print('PASS: both actual route monitors ignore reused tunnel names and preserve normal shutdown cleanup')
