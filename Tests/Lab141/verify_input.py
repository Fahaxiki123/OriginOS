import json,sys,hashlib
from pathlib import Path
lab=Path('tmp/InstallCheck/standalone141')
out=Path('output/日常自用版验收-1.4.1/新装')
raw=[]
for p in sorted(lab.glob('events-*.log')):
    for line in p.read_bytes().splitlines():
        i=line.find(b'{')
        if i<0 or not line.rstrip().endswith(b'}'): continue
        row=json.loads(line[i:].decode('utf-8-sig'))
        if row.get('Event') in ('Settings','Foreground','Done','Error'):
            raw.append(row)
            if row['Event']=='Settings':
                print(row['Boot'],row['Display'],row['SystemUsesLightTheme'],row['AppsUseLightTheme'],row['Toggle'],row['Languages'],row.get('History'))
            elif row['Event']=='Foreground':print('LCID',row['LCID'])
            else:print(row)
if '--final' in sys.argv:
    def require(cond,reason):
        if not cond:raise ValueError(reason)
    sessions=[]
    for r in raw:
        if r['Event']=='Settings':
            require(r['SystemUsesLightTheme']==r['AppsUseLightTheme']==1,'light settings')
            require(r['Display'].lower()=='zh-cn','wrong Windows UI')
            require(r['Toggle']==['2','2','3'],'wrong language hotkey')
            require(r['Packages']==15 and not r['Center'],'desktop packages')
            ll=r['Languages']
            require(len(ll)==2 and ll[0]['Tag'] in ['zh-CN','zh-Hans-CN'] and ll[1]['Tag']=='en-US','language order')
            require(ll[0]['Tips'].upper()=='0804:{81D4E9C9-1D3B-41BC-9E6C-4B40BF79E35E}{FA550B04-5AD7-411F-A5AC-CA038EC515D7}' and ll[1]['Tips']=='0409:00000409','IME profile')
            sessions.append({'Settings':r,'Changes':[]})
        if r['Event']=='Foreground':sessions[-1]['Changes'].append(r['LCID'])
        if r['Event']=='Error':raise ValueError('probe error')
    require(len({s['Settings']['Boot'] for s in sessions})>=2,'two separate boots required')
    for s in sessions:
        a=s['Changes']
        require(any(a[i:i+3] in (['0804','0409','0804'],['0409','0804','0409']) for i in range(len(a)-2)),'switch and return in same session')
    steps=[]
    for f in sorted(lab.glob('in-*.json')):
        j=json.loads(f.read_text(encoding='utf-8-sig'))
        for step in j['steps']:
            if step=='ctrl+shift':steps.append(j['id'])
    require(len(steps)>=4,'missing keyboard input evidence')
    report={'ISO':json.loads(Path('tmp/standalone141/ready.json').read_text(encoding='utf-8-sig'))['SHA256'],'CtrlShiftJobs':steps,'Sessions':sessions}
    (out/'输入切换实测.json').write_text(json.dumps(report,ensure_ascii=False,indent=2),encoding='utf-8')
    print('PASS before and after reboot')
