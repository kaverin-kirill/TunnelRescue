#!/usr/bin/env python3
"""Install this developer's signed build; keep backups outside Spotlight."""
import argparse,os,pathlib,plistlib,shutil,subprocess,time
p=argparse.ArgumentParser();p.add_argument('bundle',type=pathlib.Path);p.add_argument('--no-launch',action='store_true');a=p.parse_args()
source=a.bundle.resolve();installed=pathlib.Path('/Applications/TunnelRescue.app')
info=plistlib.loads((source/'Contents/Info.plist').read_bytes())
if info.get('CFBundleIdentifier')!='com.kirill.TunnelRescue':raise SystemExit('Not a TunnelRescue build')
subprocess.run(['/usr/bin/codesign','--verify','--deep','--strict',str(source)],check=True)
if installed.exists() and installed.stat().st_uid!=os.getuid():raise SystemExit('The installed app belongs to another account; repair its ownership before updating')
backups=pathlib.Path('/Applications/.TunnelRescue-backups.noindex');backups.mkdir(exist_ok=True)
staged=backups/('Incoming-'+str(int(time.time()))+'.app')
def copy(src,dst):shutil.copyfile(src,dst);shutil.copymode(src,dst);return dst
shutil.copytree(source,staged,copy_function=copy,symlinks=True)
subprocess.run(['/usr/bin/codesign','--verify','--deep','--strict',str(staged)],check=True)
subprocess.run(['/usr/bin/pkill','-KILL','-f','^/Applications/TunnelRescue.app/Contents/MacOS/TunnelRescue$'])
register='/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister'
if installed.exists():
 backup=backups/('TunnelRescue-'+str(int(time.time()))+'.app');installed.rename(backup)
 subprocess.run([register,'-u',str(backup)],capture_output=True)
staged.rename(installed);subprocess.run([register,'-f',str(installed)],capture_output=True)
if not a.no_launch:subprocess.run(['/usr/bin/open',str(installed)],check=True)
print('Installed',info.get('CFBundleShortVersionString'),'in',installed)
