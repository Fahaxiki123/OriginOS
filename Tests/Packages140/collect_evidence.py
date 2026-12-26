"""Recheck the offline guest logs and export only package and startup deltas."""
from pathlib import Path
import argparse, json, base64, re, hashlib

root=Path(__file__).resolve().parents[2]
tmp=root/'tmp'/'Packages140'
out=root/'output'/'日常自用版验收'/'软件'
manifest=root/'output'/'VM-Media'/'Desktop-Packages-135.json'
assert hashlib.sha256(manifest.read_bytes()).hexdigest().upper()=='FECE835896D8FE2CE6E89DA050308D7C21798DAA84D76C0B11CE0B1DFCEE835E'
files=json.loads(manifest.read_text(encoding='utf-8-sig'))['Files']
def clean(item):
    name=re.sub(r'(?i)fahatest','TestUser',item)
    name=re.sub(r'(?i)^(WpsUpdate(?:Logon)?Task_)\S+',r'\1TestUser',name)
    return re.sub(r'_[0-9a-fA-F]{4,10}(?= |$)','_perUser',name)

def delta(a,b):
    changes={}
    for k in ('Apps','Files','Startup','Tasks','Services','RunningServices','Processes'):
        if k not in a or k not in b:continue
        v=set(map(clean,b[k]))-set(map(clean,a[k]))
        if k=='Processes':
            # This is a short sample and can contain unrelated Windows activity.
            v={n for n in v if n.lower() not in {'securityhealthservice','securityhealthsystray','sihost','svchost','searchhost','runtimebroker','shellexperiencehost','dllhost','msiexec'}}
        if k=='RunningServices':
            # Only report matching newly registered services.
            v={n for n in v if any(s.startswith(n+' ') for s in changes.get('Services',[]))}
        changes[k]=sorted(v)
    return changes

def read_round(d,folder,baseline):
    log=(d/'events.log').read_text(encoding='utf-8')
    if not log.strip().endswith('finished, baseline size/time unchanged'):return
    if 'verified storage' not in log or 'NIC=none' not in log:raise ValueError('Missing isolation record')
    if baseline=='140' and 'baseline standalone140 write-denied via FILE_SHARE_READ' not in log:raise ValueError('Missing read lock')
    stream=(d/'data.txt').read_bytes()
    events=[json.loads(base64.b64decode(l[5:])) for l in stream.split(b'\n')[:-1] if l.startswith(b'L140 ')]
    phases={e['Phase']:e['Info'] for e in events}
    if not all(key in phases for key in ('Checked','Before','Running')):return
    index=int(d.name[4:6])
    app=files[index-1]
    if app['Name']!=phases['Checked']['File'] or app['SHA256']!=phases['Checked']['SHA256']:raise ValueError('wrong package')
    checks=[e for e in events if e['Phase'] in ('NetworkProbe','OnlineProbe')]
    if not checks or any(e['Info']!='IPEnabled=0;Linked=0;QEMU=1' for e in checks): raise ValueError('Unexpected environment')
    pre=phases['Before']
    rechecked='Rebooted' in phases
    if rechecked and (pre['Boot']==phases['Rebooted']['Boot'] or len(checks)<2 or ' RESET' not in log):
        raise ValueError('Expected independent reboot verification')
    detail={
        'File':app['Name'],'SHA256':app['SHA256'],'InstallerVersion':app['Version'],
        'Lab':f'QEMU/WHPX standalone{baseline} disposable overlay; no NIC',
        'Session':d.name,'SourceDiskBytesAndModificationTimeUnchanged':True,
        'LogSHA256':hashlib.sha256(stream).hexdigest().upper(),'LinkedAdapters':0,'IPEnabledAdapters':0,
        'InitialBootGuestClock':pre['Boot'],'InstallerExitCode':phases.get('Ended'),
        'StillRunningAtTimeout':'StillRunning' in phases,
        'RebootVerified':rechecked,'CommandLineChecks':phases.get('CLI',[]),
        'AdditionalPrerequisite':phases.get('Prerequisite'),
        'ReadError':'Failure' in phases
    }
    for phase in ('After','Rebooted'):
        if phase in phases:
            detail[phase]=delta(pre,phases[phase])
            if phase=='Rebooted':detail['NextBootGuestClock']=phases[phase]['Boot']
    suffix='-含运行库' if 'Prerequisite' in phases else ''
    if not rechecked:suffix+='-未核重启'
    target=folder/(f'{index:02d}-'+app['Id']+suffix+'.json')
    text=json.dumps(detail,indent=2,ensure_ascii=False)+'\n'
    if not target.exists():
        with target.open('x',encoding='utf8') as f:f.write(text)
        print('Saved',target.name,detail.get('Rebooted',detail.get('After',{})).get('Apps'))
    elif target.read_text(encoding='utf8')!=text:
        # Preserve every independent run.
        alt=target.with_stem(target.stem+'-'+d.name.rsplit('-',1)[-1])
        if not alt.exists():
            with alt.open('x',encoding='utf8') as f:f.write(text)
            print('Saved',alt.name)

if __name__=='__main__':
    arg=argparse.ArgumentParser()
    arg.add_argument('--baseline',choices=['135','140'],default='135')
    baseline=arg.parse_args().baseline
    if baseline=='140':
        out=out/'1.4.0复测'
        tmp=tmp/'standalone140'
    folder=out/'试装记录'
    folder.mkdir(parents=True,exist_ok=True)
    for d in sorted(tmp.glob('test??-*')):
        if d.is_dir() and d.resolve()==d and (d/'events.log').is_file():read_round(d,folder,baseline)
    if baseline=='140':
        from snapshot_matrix import publish
        publish()

