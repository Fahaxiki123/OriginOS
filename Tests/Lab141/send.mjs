import fs from 'node:fs';
import {join} from 'node:path';

const [name,stepsArg,settleArg]=process.argv.slice(2);
if(name!=='standalone141')throw Error('lab only');
const dir=join(import.meta.dirname,'../../tmp/InstallCheck',name);
if(fs.existsSync(join(dir,'job.json')))throw Error('busy');
const active=JSON.parse(fs.readFileSync(join(dir,'active.json'),'utf8'));
if(active.bye)throw new Error('VM already exited');
const id=String(Date.now());
const raw=!stepsArg?'[]':stepsArg.startsWith('b64:')?Buffer.from(stepsArg.slice(4),'base64').toString('utf8'):stepsArg;
const steps=JSON.parse(raw);
const job={id,run:active.run,steps,settle:settleArg!==undefined?Number(settleArg):900};
const tmp=join(dir,'job.json.tmp');
fs.writeFileSync(tmp,JSON.stringify(job));
fs.renameSync(tmp,join(dir,'job.json'));
const replyFile=join(dir,id+'.reply');
const deadline=Date.now()+180000;
while(Date.now()<deadline){
 if(fs.existsSync(replyFile)){
  const rep=JSON.parse(fs.readFileSync(replyFile,'utf8'));
  console.log(JSON.stringify({id,...rep,shot:rep.latest?join(dir,rep.latest):null}));
  if(rep.error)process.exitCode=1;
  process.exit();
 }
 Atomics.wait(new Int32Array(new SharedArrayBuffer(4)),0,0,150);
}
throw new Error('Timed out waiting for VM reply '+id);
