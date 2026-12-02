#!/usr/bin/env python3
"""A completed down must include the old route monitor's cleanup."""
from pathlib import Path
import subprocess,tempfile,os
root=Path(__file__).resolve().parent.parent
for tool in ['wg-quick','awg-quick']:
 s=(root/'build.noindex/wireguard-cache'/tool).read_text()
 a=s.index('cmd_down()');b=s.index('\ncmd_save()',a);down=s[a:b]
 waiter=''
 if 'wait_for_monitor()' in s:
  a=s.index('wait_for_monitor()');b=s.index('\nmonitor_daemon()',a);waiter=s[a:b]
 with tempfile.TemporaryDirectory() as d:
  d=Path(d);events=d/'events';config=d/'Test.conf';script=d/'test.sh'
  script.write_text('''#!/bin/bash
set -e
INTERFACE=Test
REAL_INTERFACE=utun99
SAVE_CONFIG=0
DNS=()
PRE_DOWN=()
POST_DOWN=()
get_real_interface() { :; }
wg() { echo utun99; }
execute_hooks() { :; }
del_if() { :; }
del_dns() { :; }
die() { echo "$*" >&2; exit 1; }
'''+waiter+'\n'+down+'''
(sleep .3; echo old-cleanup >> "$EVENTS"; rm -f "$CONFIG_FILE.monitor") &
printf '%s\\n' "$!" > "$CONFIG_FILE.monitor"
cmd_down
echo down-returned >> "$EVENTS"
wait
''')
  env=os.environ.copy();env.update(CONFIG_FILE=str(config),EVENTS=str(events))
  subprocess.run(['/bin/bash',str(script)],env=env,check=True,timeout=4)
  assert events.read_text().splitlines()==['old-cleanup','down-returned'], tool+': down returned before the old monitor finished; its cleanup can delete new endpoint routes'
  # An unresponsive monitor must abort shutdown instead of allowing an unsafe restart.
  timeout_script=script.read_text().split('(sleep .3;')[0]+'''
kill() { return 0; }
sleep() { :; }
printf '%s\\n' 999999 > "$CONFIG_FILE.monitor"
cmd_down
echo unsafe-return >> "$EVENTS"
'''
  script.write_text(timeout_script);events.write_text('')
  result=subprocess.run(['/bin/bash',str(script)],env=env,capture_output=True,timeout=4)
  assert result.returncode != 0 and not events.read_text(), tool+': stalled cleanup allowed shutdown to report success'
print('PASS: both down commands wait for cleanup and abort if the monitor cannot finish')
