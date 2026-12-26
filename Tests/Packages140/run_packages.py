"""Host runner for the disposable standalone135/140 lab. Always disconnected, no host share or control socket."""
from __future__ import annotations
import argparse, base64, ctypes, hashlib, json, os, queue, shutil, subprocess, tempfile, threading, time
from ctypes import wintypes
from contextlib import contextmanager
from pathlib import Path
from PIL import Image

ROOT=Path(__file__).absolute().parents[2]
TMP=ROOT/'tmp'/'Packages140'
SOURCE=ROOT/'tmp'/'InstallCheck'/'standalone135'
REPORT=ROOT/'output'/'日常自用版验收'/'软件'
TOOLS=ROOT/'tmp'/'QemuLab'/'portable'
QEMU=TOOLS/'qemu-system-x86_64.exe'
CODE=TOOLS/'share'/'edk2-x86_64-code.fd'
DISK=SOURCE/'system.qcow2'
VARS=SOURCE/'nvram.fd'
MANIFEST=ROOT/'output'/'VM-Media'/'Desktop-Packages-135.json'

def require(ok,msg):
    if not ok: raise RuntimeError(msg)

@contextmanager
def readonly_source(path):
    # FILE_SHARE_READ denies writes and replacement for this batch, while allowing QEMU's read-only backing.
    api=ctypes.WinDLL('kernel32',use_last_error=True)
    op=api.CreateFileW
    op.argtypes=[wintypes.LPCWSTR,wintypes.DWORD,wintypes.DWORD,ctypes.c_void_p,wintypes.DWORD,wintypes.DWORD,wintypes.HANDLE]
    op.restype=wintypes.HANDLE
    h=op(str(checked(path)),0x80000000,1,None,3,0x80,None)
    if h==ctypes.c_void_p(-1).value:raise ctypes.WinError(ctypes.get_last_error())
    try:yield
    finally:
        api.CloseHandle.argtypes=[wintypes.HANDLE]
        require(api.CloseHandle(h),'source lock closure failed')

def checked(path,sha=None):
    require(path.is_file() and path.resolve()==path and path.stat().st_nlink==1, str(path))
    if sha:
        with path.open('rb') as f: actual=hashlib.file_digest(f,'sha256').hexdigest()
        require(actual.upper()==sha, 'Unexpected digest of '+str(path))
    return path

class Guest:
    def __init__(self,index,media,sha):
        self.index=index
        self.directory=Path(tempfile.mkdtemp(prefix=f'test{index:02d}-',dir=TMP))
        self.log=(self.directory/'events.log').open('w',encoding='utf8',buffering=1)
        self.timer=time.monotonic()
        self.event('start '+str(index))
        self.event('baseline '+SOURCE.name+' write-denied via FILE_SHARE_READ')
        self.reset=False
        self.serial=self.directory/'data.txt'
        self.q=queue.Queue()
        self.number=0
        self.keys={' ':'spc',':':'shift+semicolon','\\':'backslash','.':'dot','/':'slash'}
        nvram=self.directory/'nvram.fd'
        shutil.copyfile(VARS,nvram)
        self.base=(DISK.stat().st_size, DISK.stat().st_mtime_ns, VARS.stat().st_mtime_ns)
        args=[str(QEMU),'-S','-nodefaults','-no-user-config','-name','FahaOS AppLab 140',
              '-machine','q35','-accel','whpx','-cpu','host','-smp','2,sockets=1,cores=2,threads=1','-m','4096',
              '-L',str(TOOLS/'share'),'-device','VGA','-device','qemu-xhci,id=usb','-device','usb-tablet,bus=usb.0',
              '-display','none','-nic','none','-serial','file:'+str(self.serial),'-parallel','none',
              '-monitor','none','-qmp','stdio','-boot','order=c',
              '-drive','if=pflash,format=raw,unit=0,readonly=on,file='+str(CODE),
              '-drive','if=pflash,format=raw,unit=1,file='+str(nvram),
              '-drive','id=system,if=none,format=qcow2,snapshot=on,file='+str(DISK),
              '-device','ide-hd,drive=system,bus=ide.0,serial=APPLAB140TEST',
              '-drive','if=none,id=installer,media=cdrom,readonly=on','-device','ide-cd,id=windows,drive=installer,bus=ide.1',
              '-drive','if=none,id=tools,media=cdrom,readonly=on,format=raw,file='+str(checked(media,sha)),
              '-device','ide-cd,id=checks,drive=tools,bus=ide.2']
        env=dict(os.environ,TMP=str(self.directory),TEMP=str(self.directory),TMPDIR=str(self.directory))
        self.vm=subprocess.Popen(args,cwd=self.directory,stdin=subprocess.PIPE,stdout=subprocess.PIPE,
            stderr=(self.directory/'qemu.log').open('wb'),creationflags=subprocess.CREATE_NO_WINDOW,env=env)
        def reader():
            for line in self.vm.stdout:
                try: self.q.put(json.loads(line))
                except ValueError: self.event('non-QMP output')
            self.q.put(None)
        threading.Thread(target=reader,daemon=True).start()
        try:
            require(self.q.get(timeout=20).get('QMP'),'QMP greeting')
            self.execute('qmp_capabilities')
            blk={i['device']:i['inserted'] for i in self.execute('query-block') if 'inserted' in i}
            require(set(blk)=={'pflash0','pflash1','system','tools'},'Unexpected storage')
            for name,path,ro in [('pflash0',CODE,True),('pflash1',nvram,False),('tools',media,True)]:
                require(Path(blk[name]['file'])==path and blk[name]['ro']==ro, name)
            sysdisk=blk['system']
            require(Path(sysdisk['image']['backing-image']['filename'])==DISK and Path(sysdisk['file'])!=DISK,
                    'Expected temporary overlay')
            self.event('verified storage '+str(sysdisk['file'])+' NIC=none')
            self.execute('cont')
        except Exception:
            self.finish()
            raise
    def event(self,msg):
        line=f'{self.index:02d} +{time.monotonic()-self.timer:.1f}s {msg}'
        print(line,flush=True)
        self.log.write(line+'\n')
    def execute(self,operation,**params):
        self.number+=1
        payload=json.dumps({'execute':operation,'arguments':params,'id':self.number}).encode('ascii')+b'\r\n'
        self.vm.stdin.write(payload)
        self.vm.stdin.flush()
        while True:
            msg=self.q.get(timeout=15)
            require(msg is not None,'QEMU stopped')
            if 'event' in msg:
                self.event(msg['event'])
                if msg['event']=='RESET': self.reset=True
            if msg.get('id')==self.number:
                require('error' not in msg,str(msg.get('error')))
                return msg['return']
    def finish(self):
        if self.vm.poll() is None:
            try: self.execute('quit')
            except (OSError,RuntimeError,queue.Empty) as ex: self.event('shutdown: '+str(ex))
            try:self.vm.wait(timeout=20)
            except subprocess.TimeoutExpired:
                self.vm.kill()
                self.vm.wait(timeout=10)
        require(self.base==(DISK.stat().st_size,DISK.stat().st_mtime_ns,VARS.stat().st_mtime_ns),'Baseline changed')
        self.event('finished, baseline size/time unchanged')
        self.log.close()
    def screen(self,name='latest'):
        self.execute('screendump',filename='latest.ppm')
        with Image.open(self.directory/'latest.ppm') as p:
            p.load()
            p.save(self.directory/(name+'.png'),compress_level=1)
            return p.copy()
    def key(self,code):
        self.execute('send-key',keys=[{'type':'qcode','data':s} for s in code.split('+')],**{'hold-time':45})
        time.sleep(.1)
    def run(self,command,admin=True):
        if admin:require(command in (r'e:\a 0',r'e:\a '+str(self.index)),'Unexpected command for consent')
        else:require(command=='shutdown /r /t 0 /f','Unexpected command')
        self.key('meta_l+r')
        time.sleep(1.5)
        self.key('ctrl+a')
        for c in command:self.key(self.keys.get(c,c))
        self.key('ctrl+shift+ret' if admin else 'ret')
        if admin:
            start=time.monotonic()
            while time.monotonic()-start<20:
                time.sleep(.7)
                image=self.screen()
                # Only the verified Windows command interpreter on this pinned zh-CN lab image.
                digest=hashlib.sha256(image.crop((420,265,850,490)).tobytes()).hexdigest()
                if digest=='e1d4f1c52084538b8a34d177fb55755d36745e6ec56a0d73f5e4b1220e6d022b':
                    self.screen('consent-'+str(self.number))
                    self.key('alt+y')
                    return
            raise RuntimeError('lab consent dialog not recognized')
    def click(self,x,y):
        self.execute('input-send-event',events=[{'type':'abs','data':{'axis':'x','value':round(x*32767/1280)}},
                                                 {'type':'abs','data':{'axis':'y','value':round(y*32767/800)}}])
        time.sleep(.15)
        for down in [True,False]:
            self.execute('input-send-event',events=[{'type':'btn','data':{'button':'left','down':down}}])
            time.sleep(.1)
    def desktop(self):
        start=time.monotonic()
        while time.monotonic()-start<80:
            time.sleep(1.5)
            img=self.screen()
            if img.size==(1280,800):
                pixels=[img.getpixel((x,y)) for x,y in [(25,770),(39,770),(25,782),(39,782)]]
                if all(b>180 and g>75 and b-r>95 for r,g,b in pixels):
                    self.event('desktop')
                    time.sleep(2.1)
                    return
        raise RuntimeError('desktop timeout')
    def events(self):
        if not self.serial.exists():return []
        data=self.serial.read_bytes().split(b'\n')[:-1]
        return [json.loads(base64.b64decode(line[5:])) for line in data if line.startswith(b'L140 ')]
    def monitor(self):
        # Operator input can only address this isolated instance.
        ctrl=self.directory/'job.json'
        if ctrl.exists():
            act=json.loads(ctrl.read_text(encoding='utf-8-sig'))
            ctrl.unlink()
            for a in act:
                if isinstance(a,float) or isinstance(a,int):time.sleep(a)
                elif isinstance(a,str):self.key(a)
                elif 'click' in a:self.click(*a['click'])
                elif 'run' in a:self.run(a['run'],a.get('admin',False))
                elif 'save' in a and a['save'].isalnum():self.screen(a['save'])
                elif 'stop' in a:raise RuntimeError('test aborted')
                else:raise RuntimeError('unrecognized input')
    def wait_for(self,phase,limit):
        start=time.monotonic()
        previous=-1
        while time.monotonic()-start<limit:
            self.monitor()
            data=self.events()
            if previous!=len(data):
                if data:self.event('phase '+data[-1]['Phase'])
                previous=len(data)
            self.screen()
            if any(d['Phase']==phase for d in data):return
            if data and data[-1]['Phase']=='Failure':self.event('probe failure');raise RuntimeError('probe error')
            time.sleep(1.2)
        raise RuntimeError('timeout '+phase)
    def test(self):
        self.desktop()
        self.screen('boot')
        self.run(r'e:\a '+str(self.index))
        self.wait_for('After',250)
        self.screen('installed')
        self.reset=False
        self.run('shutdown /r /t 0 /f',False)
        start=time.monotonic()
        while not self.reset and time.monotonic()-start<90:
            time.sleep(1.5)
            self.monitor()
            self.screen()
        require(self.reset,'no reboot')
        self.desktop()
        self.screen('reboot')
        self.run(r'e:\a 0')
        self.wait_for('Rebooted',90)
        self.screen('final')
        fields={d['Phase']:d['Info'] for d in self.events()}
        require(fields['Before']['Boot']!=fields['Rebooted']['Boot'],'reboot missing')
        rows={}
        for phase in ['After','Rebooted']:
            rows[phase]={k:sorted(set(v)-set(fields['Before'][k])) if isinstance(v,list) else v for k,v in fields[phase].items()}
        info={'Checked':fields['Checked'],'BeforeBoot':fields['Before']['Boot'],'ExitCode':fields.get('Ended'),
              'StillRunning':'StillRunning' in fields,'CLI':fields.get('CLI',[]),'Changes':rows}
        (self.directory/'result.json').write_text(json.dumps(info,ensure_ascii=False,indent=2),encoding='utf-8')
        self.event('reboot checked '+str(rows['Rebooted']['Apps']))
        self.execute('system_powerdown')
        try:self.vm.wait(timeout=20)
        except subprocess.TimeoutExpired:self.event('ACPI timeout, discarding temporary overlay')

def main():
    global TMP,SOURCE,DISK,VARS
    arg=argparse.ArgumentParser()
    arg.add_argument('--baseline',choices=['135','140'],default='135')
    arg.add_argument('job')
    arg.add_argument('sha')
    arg.add_argument('indexes',nargs='+',type=int)
    a=arg.parse_args()
    require(len(a.job)==32 and a.job.isalnum() and len(a.sha)==64 and all(1<=i<=15 for i in a.indexes),'invalid test choice')
    media=TMP/a.job/'apps.iso'
    if a.baseline=='140':
        SOURCE=ROOT/'tmp'/'InstallCheck'/'standalone140'
        DISK=SOURCE/'system.qcow2'
        VARS=SOURCE/'nvram.fd'
        TMP=TMP/'standalone140'
        TMP.mkdir(exist_ok=True)
    require(TMP.resolve()==TMP and SOURCE.resolve()==SOURCE,'unexpected layout')
    with readonly_source(DISK),readonly_source(VARS):
        state=json.loads(checked(SOURCE/'active.json').read_text(encoding='utf-8-sig'))
        require(state.get('bye') is True and state.get('name')==SOURCE.name,'reference machine is not stopped')
        run_batch(a,media)

def run_batch(a,media):
    checked(MANIFEST,'FECE835896D8FE2CE6E89DA050308D7C21798DAA84D76C0B11CE0B1DFCEE835E')
    checked(QEMU,'C685BE563D0E139596A8AA9DDB6BE7236E205AB104B89A69A7798D1B319D11BC')
    checked(CODE,'3C50FF1F61152D1D859C091714B2EB491FCABA53AEFDB6449714DE12CC31DFAE')
    checked(VARS,'A239639BCD87E27123FCF4E6DC9F9ADC970A28B5AC3E12A15834E58874CE594B' if a.baseline=='140' else
                 '9EC57AEEB5B6C0822FF62A230E0C8CBA6119EB52570B48785A85FCBF30D090A9')
    with checked(DISK).open('rb') as f: h=f.read(104)
    require(h[:4]==b'QFI\xfb' and h[8:20]==bytes(12) and int.from_bytes(h[24:32],'big')==96<<30 and h[72:80]==bytes(8),'invalid disk')
    failed=[]
    for i in a.indexes:
        free_mb=int(subprocess.check_output(['powershell.exe','-NoProfile','-Command','[int]((Get-CimInstance Win32_OperatingSystem).FreePhysicalMemory/1024)'],
                        creationflags=subprocess.CREATE_NO_WINDOW,text=True).strip())
        print('Free MB before start',free_mb,flush=True)
        require(free_mb>10000,'Insufficient free memory')
        vm=Guest(i,media,a.sha)
        try:vm.test()
        except RuntimeError as e:
            vm.event('incomplete '+str(e))
            failed.append(i)
        finally:vm.finish()
    require(not failed,'Incomplete '+str(failed))

if __name__=='__main__':
    main()
