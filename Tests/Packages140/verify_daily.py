"""Check completed 1.4.0 overlay runs against their raw event records and the source disk."""
import hashlib,json
from datetime import datetime, timezone
from pathlib import Path
from snapshot_matrix import daily, manifest, root, publish
from run_packages import checked,require,readonly_source

base=root/'tmp'/'InstallCheck'/'standalone140'
lab=root/'tmp'/'Packages140'/'standalone140'
def digest(file):
    with checked(file).open('rb') as f:return hashlib.file_digest(f,'sha256').hexdigest().upper()

def main():
    disk=base/'system.qcow2'
    variables=base/'nvram.fd'
    with readonly_source(disk),readonly_source(variables):
        active=json.loads(checked(base/'active.json').read_text(encoding='utf-8-sig'))
        require(active['name']=='standalone140' and active['bye'] is True,'Preview baseline is in use')
        log=checked(base/(str(int(active['run']))+'.log')).read_text(encoding='utf8')
        require('guest-shutdown' in log and log.strip().endswith('exit 0 null'),'Guest shutdown not recorded')
        require(disk.stat().st_size==20733231104 and int(disk.stat().st_mtime)==int(datetime(2026,12,26,8,26,0,tzinfo=timezone.utc).timestamp()),
                'Preview disk metadata differs from the preflight values')
        uefi=digest(variables)
        require(uefi=='A239639BCD87E27123FCF4E6DC9F9ADC970A28B5AC3E12A15834E58874CE594B','Unexpected UEFI variables')
        data={'Reference':'standalone140','GuestShutdownRecorded':True,'SizeBytes':disk.stat().st_size,
              'LastWriteUTC':datetime.fromtimestamp(disk.stat().st_mtime,timezone.utc).isoformat(),
              'NvramSHA256':uefi,'SourceGuard':'FILE_SHARE_READ for both files during all rounds',
              'DiskCheck':'Size and modification time checked throughout; no full disk hash calculated',
              'Sessions':[]}
        ids=set()
        for report in sorted((daily/'试装记录').glob('*.json')):
            result=json.loads(report.read_text(encoding='utf8'))
            d=lab/result['Session']
            require(d.resolve().parent==lab and d.resolve()==d,'unexpected run directory')
            logfile=checked(d/'events.log')
            events=logfile.read_text(encoding='utf8')
            required=['baseline standalone140 write-denied via FILE_SHARE_READ','verified storage','NIC=none',
                      'standalone140\\\\system.qcow2', ' RESET', 'finished, baseline size/time unchanged']
            require(all(text in events for text in required),'Missing evidence '+d.name)
            require(result['LogSHA256']==digest(d/'data.txt') and result['RebootVerified'] and not result['ReadError'],
                    'Report mismatch '+d.name)
            index=int(d.name[4:6])
            require(result['SHA256']==manifest['Files'][index-1]['SHA256'],'Unknown installer')
            require(not list(d.glob('vl.*')),'Overlay was not reclaimed')
            data['Sessions'].append({'Id':index,'Run':d.name,'EventsSHA256':digest(logfile),
                 'InstallerAndLogMatched':True,'IndependentRebootVerified':True,'TemporaryOverlayReclaimed':True})
            ids.add(index)
        require(ids==set(range(1,16)),'Waiting for '+str(sorted(set(range(1,16))-ids)))
        target=daily/'预览盘核验.json'
        text=json.dumps(data,indent=2,ensure_ascii=False)+'\n'
        if target.exists():require(target.read_text(encoding='utf8')==text,'Existing evidence differs')
        else:target.write_text(text,encoding='utf8')
        print('Verified',len(data['Sessions']),'isolated sessions for',len(ids),'distinct packages')
    publish()
if __name__=='__main__':main()

