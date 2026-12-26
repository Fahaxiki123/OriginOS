// Private release lab only. Offline desktop and input validation, QMP via stdio, no host shares or passthrough.

import fs from 'node:fs';
import {spawn,execFileSync} from 'node:child_process';
import {createInterface} from 'node:readline';
import {createHash} from 'node:crypto';
import {join,resolve} from 'node:path';
import {deflateSync,crc32} from 'node:zlib';

const base=resolve(import.meta.dirname,'../../tmp/InstallCheck'), exe=resolve(import.meta.dirname,'../../tmp/QemuLab/portable'), share=join(exe,'share');
const iso=resolve(import.meta.dirname,'../../tmp/standalone141/Build/FahaOS-1.4.1-Pro-Personal-Standalone.iso');
const probe=resolve(base,'daily141-review.iso'), helper=resolve(base,'winpe141.iso');
const [name,mode,boot,fw,expected,size]=process.argv.slice(2);
check(name==='standalone141'&&mode==='whpx'&&fw==='secwhpx'&&['cd','empty'].includes(boot),'isolated test profile required');
check(/^[A-F0-9]{64}$/.test(expected) && /^\d+$/.test(size) && Number(size)>8600000000 && Number(size)<16000000000,'expected desktop media digest and size');
function check(v,msg='precondition failed'){if(!v)throw Error(msg)}
const dir=join(base,name),media=join(base,'media'),run=Date.now();
for(const path of [base,dir,media]){if(!fs.existsSync(path))fs.mkdirSync(path,{recursive:true});check(fs.realpathSync(path).toLowerCase()===resolve(path).toLowerCase())}
function file(p){
 const st=fs.lstatSync(p);
 check(st.isFile()&&st.nlink===1&&fs.realpathSync.native(p).toLowerCase()===resolve(p).toLowerCase(),p);
 return p;
}
function sha256File(p){
 const h=createHash('sha256');
 const fd=fs.openSync(file(p),'r');
 const buf=Buffer.allocUnsafe(1024*1024);
 try{
  let n;
  while((n=fs.readSync(fd,buf,0,buf.length,null))>0)h.update(buf.subarray(0,n));
 }finally{fs.closeSync(fd)}
 return h.digest('hex').toUpperCase();
}


for(const [bin,digest] of [
 [join(exe,'qemu-system-x86_64.exe'),'C685BE563D0E139596A8AA9DDB6BE7236E205AB104B89A69A7798D1B319D11BC'],
 [join(exe,'qemu-img.exe'),'D248C5850385C93E74EEB6D33B86052733D03F4C73C89513757998DE0CA00F9A'],
 [join(share,'edk2-x86_64-code.fd'),'3C50FF1F61152D1D859C091714B2EB491FCABA53AEFDB6449714DE12CC31DFAE'],
 [join(base,'ms-vars.fd'),'42CA3D90CBABB32C797F0253C26BEAD4BEE9790F18CCCF43993A88FA033FFA29']])check(sha256File(bin)===digest,'invalid QEMU or firmware');
const log=join(dir,run+'.log'),info=s=>fs.appendFileSync(log,new Date().toISOString()+' '+s+'\r\n');
const disk=join(dir,'system.qcow2'),vars=join(dir,'nvram.fd');
const code=join(share,'edk2-x86_64-code.fd');
const varsSrc=join(base,'ms-vars.fd');

function checkProbe(){
 check(sha256File(probe)===fs.readFileSync(file(probe+'.sha256'),'utf8').trim(),'check disc hash');
}
if(boot!=='cd')checkProbe();
check(sha256File(helper)==='240C32963C28E0988D1A703B74E094AD46D52CF0483BFB86368F9574DB4958FE','WinPE CD');
if(boot==='cd'){
 check(!fs.existsSync(disk)&&!fs.existsSync(vars),'will not replace an existing VM disk');
 check(fs.statSync(file(iso)).size===Number(size)&&sha256File(iso)===expected,'build ISO mismatch');
 info('verified '+iso+' bytes '+size+' SHA256 '+expected);
}else{
 check(fs.existsSync(disk)&&fs.existsSync(vars),'existing lab disk only');
}


if(!fs.existsSync(disk)){
 check(boot==='cd');
 execFileSync(file(join(exe,'qemu-img.exe')),['create','-f','qcow2','-o','cluster_size=65536,lazy_refcounts=off',disk,'96G'],{cwd:dir,windowsHide:true});
}
const buf=Buffer.alloc(104),fd=fs.openSync(file(disk),'r');fs.readSync(fd,buf);fs.closeSync(fd);
check(buf.readUInt32BE(0)===0x514649fb&&buf.readBigUInt64BE(8)===0n&&buf.readUInt32BE(16)===0&&buf.readBigUInt64BE(24)===(96n<<30n)&&buf.readBigUInt64BE(72)===0n,'unexpected backing or image format');
if(!fs.existsSync(vars))fs.copyFileSync(file(varsSrc),vars,fs.constants.COPYFILE_EXCL);
file(vars);file(code);

const argv=['-S','-name','FahaOS Standalone desktop test (isolated)','-nodefaults','-no-user-config','-machine','q35','-accel','whpx',
 '-cpu','host','-smp','4,sockets=1,cores=4,threads=1','-m','8192',
 '-L',share,'-device','VGA','-device','qemu-xhci,id=usb','-device','usb-tablet,bus=usb.0','-display','none','-nic','none','-rtc','base=localtime,clock=host',
 '-serial','file:events-'+run+'.log','-parallel','none','-monitor','none','-qmp','stdio','-boot',boot==='cd'?'order=c,once=d':'order=c',
 '-drive','if=pflash,format=raw,unit=0,readonly=on,file='+code,'-drive','if=pflash,format=raw,unit=1,file='+vars,
 '-drive','id=system,if=none,format=qcow2,cache=writeback,file='+disk,'-device','ide-hd,drive=system,bus=ide.0,serial=FAHAOS96TEST',
 '-drive','if=none,id=installer,media=cdrom,readonly=on'+(boot!=='cd'?'':',format=raw,file='+iso),'-device','ide-cd,id=windows,drive=installer,bus=ide.1',
 '-drive','if=none,id=tools,media=cdrom,readonly=on,format=raw,file='+(boot==='cd'?helper:probe),'-device','ide-cd,id=checks,drive=tools,bus=ide.2'];
info(JSON.stringify(argv));
const vm=spawn(file(join(exe,'qemu-system-x86_64.exe')),argv,{cwd:dir,windowsHide:true,stdio:['pipe','pipe','pipe']});
let bye=false,id=0,waiting=new Map(),latest='',lastShot=0,hash='',greet;
const ready=new Promise(r=>greet=r),delay=ms=>new Promise(r=>setTimeout(r,ms));
createInterface({input:vm.stdout}).on('line',line=>{
 let m;try{m=JSON.parse(line)}catch{return}
 if(m.QMP){greet(m.QMP);return}
 if(m.event){info(m.event+' '+JSON.stringify(m.data||{}));return}
 if(!waiting.has(m.id))return;
 const [res,rej,t]=waiting.get(m.id);clearTimeout(t);waiting.delete(m.id);
 if(m.error)rej(Error(m.error.desc));else res(m.return);
});
vm.stdin.on('error',err=>{info('QMP stream: '+err.code);for(const [res,rej,t] of waiting.values()){clearTimeout(t);rej(err)}waiting.clear()});
vm.stderr.on('data',data=>{if(fs.statSync(log).size<200000)info(data.toString().trim())});
vm.on('exit',(rc,s)=>{bye=true;info('exit '+rc+' '+s);greet(null);for(const [res,rej,t] of waiting.values()){clearTimeout(t);rej(Error('VM exited'))}});
async function q(execute,params={}){
 if(bye)throw Error('guest stopped');
 const key=++id;
 return new Promise((r,j)=>{const t=setTimeout(()=>{waiting.delete(key);j(Error('timeout '+execute))},90000);
 waiting.set(key,[r,j,t]);vm.stdin.write(JSON.stringify({execute,arguments:params,id:key})+'\r\n')});
}
function u32(n){const b=Buffer.alloc(4);b.writeUInt32BE(n);return b}
function chunk(tag,data){const c=Buffer.concat([Buffer.from(tag),data]);return Buffer.concat([u32(data.length),c,u32(crc32(c))])}
function png(b){
 const h=/^P6\s+(\d+)\s+(\d+)\s+255\r?\n/.exec(b.subarray(0,48).toString('latin1'));
 check(h,'frame header');const w=+h[1],height=+h[2],width=w*3;
 check(width*height+h[0].length===b.length,'frame length');
 const dest=Buffer.alloc((width+1)*height);
 for(let i=0;i<height;i++) b.copy(dest,i*(width+1)+1,h[0].length+i*width,h[0].length+(i+1)*width);
 return Buffer.concat([Buffer.from('89504e470d0a1a0a','hex'),chunk('IHDR',Buffer.concat([u32(w),u32(height),Buffer.from([8,2,0,0,0])])),chunk('IDAT',deflateSync(dest,{level:2})),chunk('IEND',Buffer.alloc(0))]);
}
let latestWidth=1024,latestHeight=768;
async function frame(save=false){
 await q('screendump',{filename:'current.ppm'});
 const pixels=fs.readFileSync(join(dir,'current.ppm')),digest=createHash('sha256').update(pixels).digest('hex');
 const h=/^P6\s+(\d+)\s+(\d+)\s+255\r?\n/.exec(pixels.subarray(0,48).toString('latin1'));
 if(h){latestWidth=+h[1];latestHeight=+h[2]}
 if(hash!==digest||save){hash=digest;latest=Date.now()+'.png';fs.writeFileSync(join(dir,latest),png(pixels))}
 lastShot=Date.now();return latest;
}
async function verify(){
 const blocks=(await q('query-block')).filter(b=>b.inserted).map(b=>[b.device,b.inserted.file,b.inserted.ro,b.inserted.drv]);
 info('storage '+JSON.stringify(blocks));
 for(const [d,f,ro] of blocks){
  const p=resolve(f);
  check(ro?(((p===probe || p===helper) && d==='tools') || (p===iso && d==='installer') || (p===resolve(code) && d==='pflash0')):((p===resolve(disk)&&d==='system')||(p===resolve(vars)&&d==='pflash1')),'unexpected medium '+p);
 }
 check(blocks.some(b=>b[0]==='system'&&b[3]==='qcow2'),'no work disk');
}

async function key(c,hold=78){
 const codes=c.split('+');check(codes.every(s=>/^[a-z0-9_]+$/.test(s)),'key');
 await q('send-key',{keys:codes.map(data=>({type:'qcode',data})),'hold-time':hold});await delay(hold+(hold===30?35:92));
}
const chars={' ':'spc','-':'minus','_':'shift+minus','.':'dot',',':'comma','/':'slash','\\':'backslash',':':'shift+semicolon',';':'semicolon','=':'equal','+':'shift+equal','"':'shift+apostrophe',"'":'apostrophe','(':'shift+9',')':'shift+0','|':'shift+backslash','*':'shift+8','?':'shift+slash','&':'shift+7','>':'shift+dot','<':'shift+comma','%':'shift+5','@':'shift+2','!':'shift+1','$':'shift+4','{':'shift+bracket_left','}':'shift+bracket_right','[':'bracket_left',']':'bracket_right'};
async function act(a){
 if(typeof a==='number'){check(a<=120000&&a>=0);await delay(a);return}
 if(typeof a==='string'){await key(a);return}
 if(a.text!==undefined){for(const c of a.text)await key(chars[c]||(/[A-Z]/.test(c)?'shift+'+c.toLowerCase():c),30);return}
 if(a.click||a.rightClick||a.doubleClick||a.move){
  const arr=a.click||a.rightClick||a.doubleClick||a.move;
  const [x,y,w=latestWidth,h=latestHeight]=arr;
  check(x>=0&&x<w&&y>=0&&y<h,`coords out of range (${x},${y}) vs (${w},${h})`);
  await q('input-send-event',{events:[{type:'abs',data:{axis:'x',value:Math.round(x*32767/w)}},{type:'abs',data:{axis:'y',value:Math.round(y*32767/h)}}]});await delay(160);
  if(a.click||a.rightClick){
   for(const down of [true,false]){await q('input-send-event',{events:[{type:'btn',data:{down,button:a.rightClick?'right':'left'}}]});await delay(120)}
  }else if(a.doubleClick){
   for(let k=0;k<2;k++){
    for(const down of [true,false]){await q('input-send-event',{events:[{type:'btn',data:{down,button:'left'}}]});await delay(75)}
    await delay(80);
   }
  }
  return;
 }
 if(a.attach==='status'){
   checkProbe();
   await q('blockdev-change-medium',{id:'checks',filename:probe,format:'raw','read-only-mode':'read-only'});
   await verify();return
 }
 if(a.eject){check(a.eject==='windows'||a.eject==='checks');await q('eject',{id:a.eject,force:true});await verify();return}
 if(a.control==='power'){await q('system_powerdown');return}
 if(a.control==='status'){info(JSON.stringify(await q('query-status')));await verify();return}
 throw Error('unsupported');
}
function publish(f,o){
 const tmp=f+'.tmp';fs.writeFileSync(tmp,JSON.stringify(o));
 for(let n=0;n<60;n++){
  try{fs.renameSync(tmp,f);return true}
  catch(err){if(!['EPERM','EBUSY','EACCES'].includes(err.code))throw err;
   Atomics.wait(new Int32Array(new SharedArrayBuffer(4)),0,0,25);}
 }
 info('Unable to publish '+f);return false;
}
let lastState;
function state(){
 const unique=run+latest+bye+latestWidth+'x'+latestHeight;
 if(unique===lastState)return;
 try{if(publish(join(dir,'active.json'),{name,run,mode,boot,fw,pid:vm.pid,seconds:Math.floor((Date.now()-run)/1000),latest,width:latestWidth,height:latestHeight,bye}))lastState=unique}
 catch(e){info('state logging failed: '+e.message)}
}
try{
 const version=await ready;check(version,'no greeting');info(JSON.stringify(version));
 await q('qmp_capabilities');await verify();await q('cont');state();
 console.log('started '+vm.pid+' run='+run);const t=Date.now();let cycle=0;
 while(!bye){
  const s=(Date.now()-t)/1000,cmd=join(dir,'job.json');
  try{if(fs.existsSync(cmd)){
   const a=JSON.parse(fs.readFileSync(cmd,'utf8').replace(/^\uFEFF/,''));
   check(/^\d+$/.test(a.id));fs.renameSync(cmd,join(dir,'in-'+a.id+'.json'));
   if(a.run!==run)continue;
   try{for(const step of a.steps)await act(step);await delay(a.settle??750);if(!bye)await frame(true);
    publish(join(dir,a.id+'.reply'),{latest,width:latestWidth,height:latestHeight,ok:true});
   }catch(e){info(e.message);publish(join(dir,a.id+'.reply'),{latest,width:latestWidth,height:latestHeight,error:e.message})}
  }else if(boot==='cd' && s>0.8 && s<6 && Math.floor(s*2)>cycle){await key('spc',45);cycle=Math.floor(s*2);}
  if(!bye&&Date.now()-lastShot>(s<30?2300:8000))await frame();
  state();}catch(err){info('capture error: '+err.message);await delay(750);}
  await delay(200);
 }
}catch(e){info(e.stack);if(!bye){console.error(e.stack);process.exitCode=1;try{await q('quit')}catch{}}}
finally{state();console.log('controller finished');}
