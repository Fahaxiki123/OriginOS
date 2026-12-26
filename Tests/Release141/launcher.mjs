import fs from 'node:fs';
import path from 'node:path';
import {createHash} from 'node:crypto';
import {spawn,execFileSync} from 'node:child_process';
import {createInterface} from 'node:readline';

import {createInterface as prompt} from 'node:readline/promises';
import {check, local, planVm, verifyDisk} from './vm-disks.mjs';

const root = path.resolve(import.meta.dirname, '..', '..');
const lab = path.join(root, 'tmp', 'InstallCheck');
const qemu = path.join(root, 'tmp', 'QemuLab', 'portable');
const helperHash = '240C32963C28E0988D1A703B74E094AD46D52CF0483BFB86368F9574DB4958FE';
const isoHash = 'EBFC683C9FE2222356B24852309AEE9CA6B6BCA3C0323C02B6BC3872DA13583A';

async function sha256(p) {
  local(p);
  const h = createHash('sha256');
  for await (const chunk of fs.createReadStream(p)) h.update(chunk);
  return h.digest('hex').toUpperCase();
}

async function trusted(p, hash) {
  check(await sha256(p) === hash, '文件校验失败 ' + p);
  return p;
}

async function fingerprint(disk, firmware) {
  const result = {};
  for (const file of [disk, firmware]) {
    const {size, mtimeNs} = fs.statSync(local(file), {bigint:true});
    result[path.basename(file)] = {size:String(size), mtimeNs:String(mtimeNs), sha256:await sha256(file)};
  }
  return JSON.stringify(result);
}

async function choose(mode, testing) {
  let input;
  try {
    return await planVm(lab, mode, testing, async text => {
      check(process.stdin.isTTY && process.stdout.isTTY, '请在本机窗口中操作，不能通过重定向代替确认。');
      input ??= prompt({input:process.stdin, output:process.stdout});
      return (await input.question(text)).trim();
    });
  } finally {
    input?.close();
  }
}

async function launch() {
  const args = process.argv.slice(2), mode = args[0];
  const preflight = args[1] === '--test', windowTest = args[1] === '--test-window';
  const licenseTest = windowTest || args[1] === '--test-license';
  const layoutTest = args[1] === '--test-layout';
  const snapshotTest = layoutTest || args[1] === '--test-snapshot';
  const testing = preflight || licenseTest || snapshotTest;
  const headless = testing && !windowTest;
  check(args.length === (testing ? 2 : 1), '请使用对应的启动文件。');
  check(!licenseTest || mode === 'setup', '许可页自测只支持安装。');
  check(!snapshotTest || mode === 'view', '快照自测只支持预览。');
  const cd = mode === 'setup', view = mode === 'view';
  const plan = await choose(mode, testing);
  if (!plan) {
    console.log('已取消，未启动虚拟机。');
    return;
  }

  const exe = await trusted(path.join(qemu, 'qemu-system-x86_64.exe'), 'C685BE563D0E139596A8AA9DDB6BE7236E205AB104B89A69A7798D1B319D11BC');
  const share = path.join(qemu, 'share');
  const uefi = await trusted(path.join(share, 'edk2-x86_64-code.fd'), '3C50FF1F61152D1D859C091714B2EB491FCABA53AEFDB6449714DE12CC31DFAE');
  let iso, source, img, template;
  if (plan.blank) {
    img = await trusted(path.join(qemu, 'qemu-img.exe'), 'D248C5850385C93E74EEB6D33B86052733D03F4C73C89513757998DE0CA00F9A');
    template = await trusted(path.join(lab, 'ms-vars.fd'), '42CA3D90CBABB32C797F0253C26BEAD4BEE9790F18CCCF43993A88FA033FFA29');
  }
  if (cd) {
    console.log('正在校验 1.4.1 日常自用版安装镜像。');
    source = await trusted(path.join(root, 'output', '虚拟机-1.4.1', '高级选项', 'VM-Setup-Standalone.iso'), helperHash);
    iso = await trusted(path.join(root, 'output', 'ISO', '1.4.1-日常自用版', 'FahaOS-1.4.1-Pro-Personal-Standalone.iso'), isoHash);
  }

  const vm = plan.reserve();
  const disk = path.join(plan.preview ?? vm, 'system.qcow2');
  const vars = path.join(vm, 'nvram.fd');
  if (view) template = local(path.join(plan.preview, 'nvram.fd'));
  if (windowTest) console.log('临时测试窗口，无需操作，将在许可页自动关闭。', vm);
  if (plan.blank) {
    const temp = path.join(vm, 'blank-' + process.pid + '.qcow2');
    check(!fs.existsSync(temp), '临时路径已使用。');
    execFileSync(img, ['create','-f','qcow2','-o','cluster_size=65536,lazy_refcounts=off',temp,'96G'], {windowsHide:true});
    fs.copyFileSync(local(temp), disk, fs.constants.COPYFILE_EXCL);
    fs.unlinkSync(temp);
  }
  verifyDisk(disk);
  const before = snapshotTest ? await fingerprint(disk, template) : null;
  if (template) fs.copyFileSync(template, vars, fs.constants.COPYFILE_EXCL);
  check(fs.statSync(local(vars)).size === 540672, 'UEFI 配置大小错误。');

  // Only setup receives the two read-only discs. QEMU on Windows can
  // inherit a Unicode cwd but needs ASCII file names in its drive arguments.
  let helper;
  if (cd) {
    helper = path.join(vm, 'pe-' + helperHash.slice(0,16) + '.iso');
    fs.copyFileSync(source, helper, fs.constants.COPYFILE_EXCL);
    await trusted(helper, helperHash);
  } else {
    console.log('要装软件，直接打开桌面的「常用软件安装包」。');
  }

  const cwd = cd ? local(path.dirname(iso), true) : vm;
  const title = view ? 'FahaOS 1.4.1 - preview' : windowTest ? 'FahaOS GUI test - auto-close' :
    (cd ? 'FahaOS 1.4.1 - setup - ' : 'FahaOS - ') + path.basename(vm);
  const opt=['-S','-nodefaults','-no-user-config','-name',title,'-machine','q35','-accel','whpx','-cpu','host',
 '-smp','4,sockets=1,cores=4,threads=1','-m','8192','-L',share,'-device','VGA','-device','qemu-xhci,id=usb',
 '-device','usb-tablet,bus=usb.0','-display',headless?'none':'gtk,gl=off,clipboard=off,grab-on-hover=off',
 '-nic','none','-serial','none','-parallel','none','-monitor','none','-qmp','stdio','-boot',cd?'order=c,once=d':'order=c',
 '-drive','if=pflash,format=raw,unit=0,readonly=on,file='+uefi,
 '-drive','if=pflash,format=raw,unit=1,file='+vars,
 '-drive','id=system,if=none,format=qcow2,'+(view?'snapshot=on,':'')+'file='+disk,
 '-device','ide-hd,drive=system,bus=ide.0,serial=FAHAOS96TEST',
 '-drive','if=none,id=installer,media=cdrom,readonly=on'+(cd?',format=raw,file='+path.basename(iso):''),
 '-device','ide-cd,id=windows,drive=installer,bus=ide.1',
 '-drive','if=none,id=tools,media=cdrom,readonly=on'+(helper?',format=raw,file='+helper:''),
 '-device','ide-cd,id=checks,drive=tools,bus=ide.2'];
// SDL's Windows title update can block a vCPU on the event thread during
// the WinPE graphics/input transition. Run GTK for all interactive sessions.
const env={...process.env,TMP:vm,TEMP:vm,TMPDIR:vm};
const child=spawn(exe,opt,{cwd,env,stdio:['pipe','pipe','pipe'],windowsHide:headless});
const stopped=new Promise(resolve=>child.once('close',resolve));
const waiting=new Map(), wait=ms=>new Promise(done=>setTimeout(done,ms));
let id=0,closed=false,hello,verified=false,hasRun=false,reset=false,ready=false,watchdog;
const started=Date.now(), welcome=new Promise(resolve=>hello=resolve);
const logFile=path.join(vm,'launcher-'+mode+'-'+started+'.log');
const log=msg=>{try{fs.appendFileSync(logFile,new Date().toISOString()+' '+msg+'\r\n')}catch(e){console.warn('日志写入失败', e.message)}};
log('gtk='+!headless+' mode='+mode+' test='+(args[1]||'no')+' pid='+child.pid+' nic=none');
if(cd)log('verified installer sha256='+isoHash+' helper sha256='+helperHash);
if(before)log('preview before '+before);
child.stderr.setEncoding('utf8');
child.stderr.on('data',s=>{log(s.trim().slice(0,1500));});
function abortRequests(message){
 hello(null);
 for(const entry of waiting.values()){clearTimeout(entry.timer);entry.reject(Error(message))}
 waiting.clear();
}
child.on('error',e=>{closed=true;abortRequests(e.message);console.error(e.message);process.exitCode=1});
child.stdin.on('error',e=>{log(e.message);abortRequests(e.message)});
child.on('exit',code=>{
 closed=true;clearInterval(watchdog);abortRequests('QEMU 已退出。');log('exit '+code);
 if(view){
  try{fs.unlinkSync(local(vars))}
  catch(e){console.warn('请检查本次预览的临时固件。',e.message);process.exitCode=1}
 }
 if(code!==0||!verified||(testing&&!preflight&&!ready)){process.exitCode=1;console.error('虚拟机已停止，请检查日志 '+logFile)}
});
createInterface({input:child.stdout}).on('line',line=>{
 let m;try{m=JSON.parse(line)}catch{return}
 if(m.QMP){hello(m.QMP);return}
 if(m.event){log(m.event);if(hasRun&&m.event==='RESET')reset=true;return}
 const job=waiting.get(m.id);if(!job)return;
 clearTimeout(job.timer);waiting.delete(m.id);
 if(m.error)job.reject(Error(m.error.desc));else job.resolve(m.return);
});
function q(execute,params={},timeout=12000){
 check(!closed,'QEMU 已关闭');
 const key=++id;
 return new Promise((resolve,reject)=>{
  const timer=setTimeout(()=>{waiting.delete(key);reject(Error('QMP '+execute+' 未及时应答'))},timeout);
  waiting.set(key,{timer,resolve,reject});
  child.stdin.write(JSON.stringify({execute,arguments:params,id:key})+'\r\n');
 });
}
async function storage(){
 const blocks=(await q('query-block')).filter(x=>x.inserted);
 const expected={pflash0:[uefi,true],pflash1:[vars,false],system:[disk,false]};
 if(cd)expected.installer=[iso,true];
 if(helper)expected.tools=[helper,true];
 check(blocks.length===Object.keys(expected).length,'虚拟存储数量错误');
 for(const b of blocks){
  const info=expected[b.device],i=b.inserted;
  check(info&&info[1]===i.ro,'虚拟存储权限错误');
  check(i.drv===(b.device==='system'?'qcow2':'raw'),'虚拟介质格式不符');
  if(view&&b.device==='system')check(i.image['backing-image']?.filename===disk&&i.file!==disk,'未启用临时快照');
  else check(path.resolve(cwd,i.file)===info[0],'虚拟存储位置错误');
  delete expected[b.device];
 }
 check(!Object.keys(expected).length,'虚拟存储缺失');
 log('verified storage '+blocks.map(b=>b.device+(b.inserted.ro?'(ro)':'(rw)')).join(' ')+' / '+disk+(view?' (snapshot)':''));
 return blocks.length;
}
async function press(code,ms=55){
 check(!reset && cd && hasRun,'系统状态改变，已停止发送按键。');
 await q('send-key',{keys:code.split('+').map(data=>({type:'qcode',data})),'hold-time':ms});
 await wait(ms+48);
}
// Only the explicitly requested headless, disposable preview test can send these
// keystrokes. Run may show a previous command. Do not type or execute it.
async function testLayouts() {
 check(layoutTest && headless && view && !plan.blank && plan.preview && !cd && hasRun && !reset,
   '键盘复测仅在隔离的预览快照中运行。');
 await storage();
 async function capture(label) {
  const filename=path.join(vm,'layout-'+label+'.png');
  check(!fs.existsSync(filename),'已有同名截图。');
  await q('screendump',{filename:filename.replaceAll('\\','/'),format:'png'});
  check(fs.statSync(local(filename)).size>24,'输入法截图不完整。');
  log('captured '+path.basename(filename));
 }
 async function chord(keys,delay) {
  check(!reset && !closed,'预览已重启或退出。');
  await q('send-key',{keys:keys.map(data=>({type:'qcode',data})),'hold-time':100});
  log('keys '+keys.join('+'));
  await wait(delay);
 }
 await chord(['meta_l','r'],1800);
 await capture('before');
 await chord(['ctrl','shift'],1000);
 await capture('once');
 await chord(['ctrl','shift'],1000);
 await capture('twice');
 // Hold Windows while saving the transient keyboard list, then release.
 check(!reset && !closed,'预览已重启或退出。');
 const win=down=>q('input-send-event',{events:[{type:'key',data:{down,key:{type:'qcode',data:'meta_l'}}}]});
 await win(true);
 try {
  await chord(['spc'],720);
  await capture('picker');
 }finally{await win(false)}
}
// Restrict input to known pages of the pinned Simplified Chinese setup image.
// Only the VM framebuffer is queried. Transient frames are removed, including on mismatch.
function identify(raw){
 const head=/^P6\s+1280\s+800\s+255\r?\n/.exec(raw.subarray(0,48).toString('latin1'));
 if(!head || raw.length!==head[0].length+1280*800*3)return '';
 const part=(x,y,x2,y2)=>{
  const hash=createHash('sha256');
  for(let row=y;row<y2;row++){
   const pos=head[0].length+row*1280*3;
   hash.update(raw.subarray(pos+x*3,pos+x2*3));
  }
  return hash.digest('hex').slice(0,32);
 };
 const title=part(324,180,800,225);
 if(title==='4f5e30c8fbd4c2aa45be02afe299811c' && part(328,236,860,348)==='2f24a785e1cbe9085d29ccc59823c5d7')return 'language';
 if(title==='cec18a96d0dbfa0c10e4a7ad688a736f' && part(328,236,860,348)==='7e122de49851d8f141133b09f3cf3843')return 'keyboard';
 if(title==='626f11f82bd1872fa61236034694d33f')return 'license';
 if(title==='c2138ff8629022dbffba16eb598416ef')return 'requirements';
 if(part(56,57,430,117)==='02ae07f7fbe8f4d9b4c660f7fe0927b6' && part(60,130,148,149)==='49f067027a93569b3caa949c33b2988a')return 'pe-prompt';
 return '';
}
async function frame(){
 const filename='boot-'+started+'-'+id+'.ppm',file=path.join(vm,filename);
 check(!fs.existsSync(file),'画面临时文件冲突');
 try{
  await q('screendump',{filename:file.replaceAll('\\','/'),format:'ppm'});
  return identify(fs.readFileSync(file));
 }finally{if(fs.existsSync(file))fs.unlinkSync(file)}
}
async function expectScreen(wanted,seconds){
 const limit=Date.now()+seconds*1000;
 let stable=0;
 while(Date.now()<limit&&!reset&&!closed){
  const screen=await frame();
  if(screen==='requirements')throw Error('安装程序已进入硬件检查页，请退回语言选择页。');
  if(screen===wanted){if(++stable===2){log('verified '+wanted);return}}
  else stable=0;
  await wait(450);
 }
 throw Error('没有确认预期页面 '+wanted+'，停止自动操作。');
}
async function setup(){
 console.log('正在从光盘启动，请等到许可页面再操作。仅在虚拟机 WinPE 中临时处理 TPM 和安全启动检查。');
 for(let n=0;n<12;n++){await wait(n?310:500);await press('spc',45)}
 await expectScreen('language',85);
 check(await frame()==='language','语言页面已变化');
 await press('shift+f10',85);
 await expectScreen('pe-prompt',12);
 const chars={' ':'spc','%':'shift+5','(':'shift+9',')':'shift+0',':':'shift+semicolon','\\':'backslash','.':'dot'};
 const launch='for %i in (d e f g h) do if exist %i:\\vm141.tag %i:\\fa141.cmd';
 for(const ch of launch)await press(chars[ch]||ch,32);
 await press('ret');
 // The helper exits the PE command shell only after checking its environment
 // and verifying both temporary values. On failure it leaves the shell open.
 await expectScreen('language',18);
 await press('alt+n',85);
 await expectScreen('keyboard',10);
 await press('alt+n',85);
 await expectScreen('license',50);
 console.log('已到许可页面。请自行阅读条款并选择虚拟磁盘。');
}
const init=setTimeout(()=>{if(!verified&&!closed){console.error('QEMU 未能完成设备预检');child.kill()}},30000);
try{
 check(await welcome,'未收到 QEMU 握手');await q('qmp_capabilities');
 check((await q('query-status')).running===false, '硬件校验前虚拟 CPU 已在运行。');
 const count=await storage();verified=true;clearTimeout(init);
 if(preflight){
  await q('quit');
  check(await stopped===0,'预检实例未正常退出。');
  console.log('PASS '+mode+' / isolated / '+count+' devices / CPUs paused / '+vm);
 }else{
  await q('cont');hasRun=true;
  check((await q('query-status')).running,'虚拟 CPU 未开始执行。');log('running');
  if(cd)await setup();
  else console.log(view?'临时预览，退出不保存修改。':'已启动个人盘 '+path.basename(vm)+'。请在虚拟机内正常关机。');
  if(licenseTest){
   await wait(3000);
   await expectScreen('license',5);
   await q('screendump',{filename:path.join(vm,'license.png').replaceAll('\\','/'),format:'png'});
   check((await q('query-status')).running,'许可页面复测未通过');
   ready=true;
   await q('quit');
   check(await stopped===0,'许可页实例未正常退出。');
   console.log('PASS '+(windowTest?'GTK':'headless')+' setup / license / '+vm);
  }else if(snapshotTest){
   // Capture an isolated, disposable boot for visual inspection. A running
   // CPU and a valid image alone do not establish successful sign-in.
   console.log('预览截图目录 '+vm);
   for(const seconds of [15,30,60,90]){
    await wait(Math.max(0, started+seconds*1000-Date.now()));
    check((await q('query-status')).running,'预览实例已停止。');
    const capture=path.join(vm,'preview-'+seconds+'.png');
    await q('screendump',{filename:capture.replaceAll('\\','/'),format:'png'});
    check(fs.statSync(local(capture)).size>24,'预览截图不完整。');
    log('captured '+path.basename(capture));
   }
   if(layoutTest)await testLayouts();
   await storage();
   ready=true;
   await q('quit');
   check(await stopped===0,'预览实例未正常退出。');
   const after=await fingerprint(disk,template);
   log('preview after '+after);
   check(before===after,'预览原盘或固件已变化。');
   console.log('PASS preview isolation / review screenshots / '+vm);
  }else{
   // A slow guest can never cause the launcher to terminate a running installation.
   const health=async()=>{
    if(closed||waiting.size)return;
    try{const response=await q('query-status');log('status '+response.status)}
    catch(e){if(!closed)console.warn(e.message+'，请检查窗口。安装进程和磁盘会保留。')}
   };
   watchdog=setInterval(health,30000);watchdog.unref();
  }
 }
}catch(e){
 clearTimeout(init);
 log('ERROR '+e.message);console.error(e.message);process.exitCode=1;
 if(!closed){
  if(testing||!verified){
   if(licenseTest&&verified)try{await q('screendump',{filename:path.join(vm,'failed.png').replaceAll('\\','/'),format:'png'},4000)}catch(err){log('截图失败 '+err.message)}
   process.exitCode=1;child.kill();
  }
  else {process.exitCode=1;console.error('已保留当前窗口。请查看「高级选项」里的说明。')}
 }
}
}

try {
  await launch();
} catch (error) {
  console.error('无法启动。' + error.message);
  process.exitCode = 1;
}
