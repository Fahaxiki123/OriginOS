"""Generate a Markdown comparison from the two independent collections."""
from pathlib import Path
import json,re

root=Path(__file__).resolve().parents[2]
base=root/'output'/'日常自用版验收'/'软件'
daily=base/'1.4.0复测'
manifest=json.loads((root/'output'/'VM-Media'/'Desktop-Packages-135.json').read_text(encoding='utf-8-sig'))
def gettest(folder,record,baseline):
    idx=int(record['Name'][:2])
    preferred='-含运行库' if idx==8 else ''
    path=folder/'试装记录'/(f'{idx:02d}-'+record['Id']+preferred+'.json')
    if not path.is_file():return None
    d=json.loads(path.read_text(encoding='utf-8'))
    if d['SHA256']!=record['SHA256'] or d['File']!=record['Name'] or 'standalone'+baseline not in d['Lab']:
        raise ValueError('Unrelated evidence: '+path.name)
    if d['ReadError'] or not d['RebootVerified'] or not d['SourceDiskBytesAndModificationTimeUnchanged']:
        raise ValueError('Not a complete round: '+path.name)
    if idx==8 and not d['AdditionalPrerequisite']:raise ValueError('Unverified prerequisite')
    return d,path.name
def registration(d,idx):
    if idx==8:
        return any('TortoiseGit ' in s for s in d['Rebooted']['Apps'])
    return bool(d['Rebooted']['Apps'])
def keyitems(d):
    post=d['Rebooted']
    run=[s.rsplit('/',1)[-1] for s in post.get('Startup',[])]
    tasks=[s.split('_')[0] for s in post.get('Tasks',[]) if 'Wps' in s]
    svc=[s for s in post.get('Services',[]) if re.search(r'GameViewerService|WXWorkUpgrader|Steam Client Service|wpscloudsvr|Hips',s,re.I)]
    return tuple(sorted(set(run+tasks+svc)))
def render():
    rows=[]
    n=0
    for e in manifest['Files']:
        idx=int(e['Name'][:2])
        old=gettest(base,e,'135')
        new=gettest(daily,e,'140')
        if not new:continue
        d,name=new
        n+=1
        prev=old[0]
        link='[{}](试装记录/{})'.format(e['Name'].rsplit('.',1)[0],name)
        registered=registration(d,idx)
        state='有登记' if registered else '未见安装登记'
        if idx==8 and registered:state='先装 VC++ 后有登记'
        if idx==12 and registered:state='仅引导程序有登记'
        if idx==13 and not registered:state='下载未完成'
        if idx==15 and not registered:state='未安装'
        if d['StillRunningAtTimeout']:state+='，未取到退出码'
        elif idx not in (13,15) and d['InstallerExitCode'] is not None:state+='，退出码 '+str(d['InstallerExitCode'])
        startup='、'.join(keyitems(d)) or '未见对应新增项'
        startup=startup.replace(' Auto','（自动）').replace(' Manual','（手动）')
        running=d['Rebooted'].get('Processes',[])
        if idx==10 and 'copilot-runtime' in d['After']['Processes'] and 'copilot-runtime' not in running:
            startup+='。安装后短时出现 copilot-runtime，重启未见'
        if idx==11 and 'cloudmusic' in running:startup+='。重启后观察到播放器进程'
        if idx==12 and 'Steam' not in running:startup+='。重启采样未见 Steam 进程'
        if idx==12 and 'Steam' in running:
            startup+='。重启采样见 Steam 进程'
            if 'Steam' not in prev['Rebooted'].get('Processes',[]):startup+='，1.3.5 采样未见'
        if idx==14 and 'GameViewerService' in d['Rebooted'].get('RunningServices',[]):startup+='。重启后该服务正在运行'
        if idx==3 and 'Weixin.exe 4.2.1.57' in d['Rebooted'].get('Files',[]):state+='。客户端 4.2.1.57'
        if idx==5 and 'QQ.exe 9.9.37.54395' in d['Rebooted'].get('Files',[]):state+='。客户端 9.9.37.54395'
        if d.get('CommandLineChecks'):startup+='。'+str(d['CommandLineChecks'][0].split('.exe ',1)[-1])
        same=prev['Rebooted']['Apps']==d['Rebooted']['Apps'] and keyitems(prev)==keyitems(d)
        rows.append(f'| {link} | {state} | {startup} | [{"登记相同" if same else "有差异"}](../试装记录/{old[1]}) |')
    lines=['# 1.4.0 断网试装对照','',
           f'已完成 **{n} / 15** 项重启核对。每项均从 1.4.0 新装测试盘独立启动，先核对桌面安装程序的 SHA-256。表格最后一列对照 1.3.5 同一文件重启后的安装登记、Run 和启动目录、WPS 更新任务及下表涉及的软件服务。点击软件名查看 1.4.0 记录，点击对照结果查看 1.3.5 记录。','',
           '| 软件 | 1.4.0 重启后 | 启动项、服务及版本回读 | 对照 1.3.5 |','|---|---|---|---|',*rows,'',
           '## 复测方式','',
           '- 1.4.0 来源为 standalone140 的关机状态。测试进程以仅共享读取的方式打开底盘和 UEFI 变量文件，使用 QEMU 临时覆盖层及独立的变量文件副本。每台来宾配 2 个虚拟处理器、4 GiB 内存，无网卡。重启由来宾启动时间变化和 QEMU 的 RESET 事件确认。原始记录存放在本机测试目录。','- 表格中的安装登记是 Windows 卸载项，不代表登录、联网更新、编辑文档、安全防护、游戏或其他业务功能已可用。服务或任务存在也不等于进程已运行。启动项与服务采样范围见[初次报告](../说明.md)。','- 此处保留试装环境与正常手动安装的差异。LeafTab 使用不接管默认入口、安装后不启动的选项。TortoiseGit 先装[微软 VC++ v14 x64](../依赖/VC_redist.x64.exe)，与实际 Git 仓库联用未测试。部分安装器使用静默参数，实际表单选项可能改变自启行为。','']
    extra=[]
    direct=daily/'试装记录'/'08-tortoisegit.json'
    if direct.is_file():
        result=json.loads(direct.read_text(encoding='utf8'))
        if result.get('RebootVerified') and result['InstallerExitCode']==1603 and not result['Rebooted']['Apps']:
            extra.append('- 同一 1.4.0 基线下，[未补运行库的 TortoiseGit 试装](试装记录/08-tortoisegit.json)返回 1603，重启后未见安装登记。表中使用补齐运行库的复测结果。')
    if (daily/'WPS断网首次启动.png').is_file():extra.append('- WPS 断网首次启动会出现[登录窗口](WPS断网首次启动.png)，未登录或编辑文档。')
    if (daily/'火绒安装确认.png').is_file():extra.append('- 火绒图形安装已到[许可和隐私确认页](火绒安装确认.png)，随后退出。未安装防护组件或验证与 Defender 的联动。')
    if (daily/'预览盘核验.json').is_file():extra.append('- [预览盘保护核验](预览盘核验.json)包含来源、每项临时存储记录和收尾核对。')
    return '\n'.join(lines[:-1]+extra+[''])
def publish():
    path=daily/'说明.md'
    new=render()
    if path.exists() and not path.read_text(encoding='utf8').startswith('# 1.4.0 断网试装对照\n'):raise ValueError('Existing document')
    if not path.exists() or path.read_text(encoding='utf8')!=new:path.write_text(new,encoding='utf8')
if __name__=='__main__':publish()

