#!/usr/bin/env python3
"""Local, unprivileged integration controller. Its next step never needs Internet.

Uses the installed app's existing authenticated helper. Requires one active
personal tunnel and the disposable localhost:18080 Docker probe. Run explicitly
with --allow-network-interruption. The finally path restores the connection.
"""
import argparse,json,os,pathlib,re,signal,socket,subprocess,threading,time
p=argparse.ArgumentParser();p.add_argument('--tunnel',required=True);p.add_argument('--endpoint-ip',required=True)
p.add_argument('--manual-only',action='store_true');p.add_argument('--directory',type=pathlib.Path,required=True);p.add_argument('--allow-network-interruption',action='store_true',required=True);a=p.parse_args()
if not re.fullmatch(r'[A-Za-z0-9_-]+',a.tunnel):raise SystemExit('Unsupported test profile name')
socket.inet_pton(socket.AF_INET,a.endpoint_ip)
app=pathlib.Path('/Applications/TunnelRescue.app');directory=a.directory.resolve();directory.mkdir(parents=True,exist_ok=True,mode=0o700)
report={'started':time.time(),'events':[],'tcp_attempts':0,'physical_tcp_connections':0,'physical_dns_responses':0}
stop=threading.Event();guard=threading.Lock();client=None

def run(args,timeout=10):
 try:
  r=subprocess.run([str(x) for x in args],capture_output=True,text=True,timeout=timeout)
  return {'exit':r.returncode,'out':r.stdout,'err':r.stderr[-300:]}
 except subprocess.TimeoutExpired:return {'exit':124,'out':'','err':'timeout'}
def save():
 with guard:data=json.dumps(report,indent=2)
 temporary=directory/'controller-result.tmp';temporary.write_text(data);temporary.replace(directory/'controller-result.json')
def phase():
 try:return json.loads((directory/'app-result.json').read_text())['phase']
 except (FileNotFoundError,json.JSONDecodeError):return ''
def launch(mode):
 global client
 (directory/'app-result.json').unlink(missing_ok=True)
 log=(directory/('client-'+mode+'.log')).open('w')
 client=subprocess.Popen([str(app/'Contents/MacOS/TunnelRescue'),'--local-firewall-test',mode,a.tunnel,str(directory)],stdout=log,stderr=subprocess.STDOUT,start_new_session=True);log.close()
def end_client():
 global client
 if client is not None and client.poll() is None:
  try:os.killpg(client.pid,signal.SIGKILL)
  except ProcessLookupError:pass
  try:client.wait(timeout=5)
  except subprocess.TimeoutExpired:pass
 client=None

def offline_checks():
 args=['-q','--noproxy','*','--ipv4','--resolve','one.one.one.one:443:1.1.1.1','--connect-timeout','1','--max-time','2','--silent','--fail','--output','/dev/null','https://one.one.one.one/cdn-cgi/trace']
 route=run(['/sbin/route','-n','get','1.1.1.1'])
 if 'interface: en0' not in route['out']:raise RuntimeError('Expected physical fallback route while disconnected')
 host=run(['/usr/bin/curl']+args);docker=run(['/usr/local/bin/docker','exec','tunnelrescue-firewall-probe','curl']+args)
 local=run(['/usr/bin/curl','-q','--noproxy','*','--max-time','2','-s','-o','/dev/null','-w','%{http_code}','http://127.0.0.1:18080/'])
 if host['exit']!=28 or docker['exit']!=28 or local['exit']!=0 or local['out']!='200':raise RuntimeError('Offline check failed: '+json.dumps({'host':host,'docker':docker,'local':local}))
 report['events'].append({'phase':'quit_offline_checks_passed','host_exit':host['exit'],'docker_exit':docker['exit'],'local_http':local['out'],'physical_fallback_route':True})

def wait_for(expected,timeout):
 deadline=time.monotonic()+timeout
 while time.monotonic()<deadline:
  current=phase();save()
  if current==expected:return
  if current=='recovery_check' and 'automatic_restart_routes' not in report:
   data=json.loads((directory/'app-result.json').read_text())
   if any(e.get('phase')=='recovery_check' and e.get('message','').startswith('Restarted;') for e in data.get('events',[])):
    report['automatic_restart_routes']={'endpoint':run(['/sbin/route','-n','get',a.endpoint_ip]),'public':run(['/sbin/route','-n','get','1.1.1.1'])}
  if current=='manual_interface_restarted' and 'restart_routes' not in report:
   report['restart_routes']={'endpoint':run(['/sbin/route','-n','get',a.endpoint_ip]),'public':run(['/sbin/route','-n','get','1.1.1.1'])}
  if current=='failed':raise RuntimeError('Signed app reported failure: '+(directory/'app-result.json').read_text())
  if client.poll() is not None:raise RuntimeError('Diagnostic app exited early: '+str(client.returncode))
  time.sleep(.25)
 raise RuntimeError('Local diagnostic exceeded its deadline: '+expected)

def physical_probes():
 while not stop.is_set():
  s=socket.socket();s.setsockopt(socket.IPPROTO_IP,25,socket.if_nametoindex('en0'));s.settimeout(.2)
  with guard:report['tcp_attempts']+=1
  try:
   s.connect((a.endpoint_ip,22))
   with guard:report['physical_tcp_connections']+=1
  except OSError:pass
  finally:s.close()
  u=socket.socket(socket.AF_INET,socket.SOCK_DGRAM);u.setsockopt(socket.IPPROTO_IP,25,socket.if_nametoindex('en0'));u.settimeout(.1)
  try:
   u.sendto(bytes.fromhex('545201000001000000000000076578616d706c6503636f6d0000010001'),('9.9.9.9',53));u.recv(2048)
   with guard:report['physical_dns_responses']+=1
  except OSError:pass
  finally:u.close()
  stop.wait(.025)
thread=threading.Thread(target=physical_probes);thread.start()
try:
 r=run(['/usr/bin/codesign','--verify','--deep','--strict',str(app)])
 if r['exit']:raise RuntimeError('Installed app signature failed verification')
 run(['/usr/bin/pkill','-KILL','-f','^/Applications/TunnelRescue.app/Contents/MacOS/TunnelRescue$'])
 if a.manual_only:
  launch('manual');wait_for('manual_reconnect_passed',90)
  report['disconnect_app']=json.loads((directory/'app-result.json').read_text())
 else:
  launch('disconnect');wait_for('quit_protected',180);client.wait(timeout=10)
  report['disconnect_app']=json.loads((directory/'app-result.json').read_text());end_client();offline_checks()
  launch('reconnect');wait_for('complete',75)
  report['reconnect_app']=json.loads((directory/'app-result.json').read_text())
 if report['physical_tcp_connections'] or report['physical_dns_responses']:raise RuntimeError('Physical-network leak detected')
 report['status']='passed'
except Exception as error:
 report['status']='failed';report['error']=str(error)
 report['failure_routes']={'endpoint':run(['/sbin/route','-n','get',a.endpoint_ip]),'public':run(['/sbin/route','-n','get','1.1.1.1'])}
finally:
 # Restore only a connection that this test first verified as its own baseline.
 # A failed preflight must not start a profile the user had left disconnected.
 end_client()
 baseline=report.get('disconnect_app')
 if baseline is None:
  try:baseline=json.loads((directory/'app-result.json').read_text())
  except (FileNotFoundError,json.JSONDecodeError):baseline={}
 verified=any(e.get('phase')=='baseline_verified' for e in baseline.get('events',[]))
 if verified:
  try:
   launch('restore');wait_for('restored',75);client.wait(timeout=10)
   report['restoration']='passed'
  except Exception as error:report['restoration']='failed';report['restoration_error']=str(error)
 else:report['restoration']='not-needed-preflight-failed'
 end_client();run(['/usr/bin/open','-n',str(app)])
 stop.set();thread.join(timeout=3);report['finished']=time.time();save()
print(json.dumps({k:v for k,v in report.items() if k not in ['disconnect_app','reconnect_app']}),flush=True)
raise SystemExit(0 if report.get('status')=='passed' and report.get('restoration')=='passed' else 1)
