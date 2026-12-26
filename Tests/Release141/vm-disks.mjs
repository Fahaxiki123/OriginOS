import fs from 'node:fs';
import path from 'node:path';

export function check(condition, message) {
  if (!condition) throw new Error(message);
}

export function local(file, directory = false) {
  const info = fs.lstatSync(file);
  check((directory ? info.isDirectory() : info.isFile() && info.nlink === 1) &&
    fs.realpathSync.native(file).toLowerCase() === file.toLowerCase(), '路径不是独立的本地文件或目录 ' + file);
  return file;
}

function personalFolders(lab) {
  // Never follow an existing folder during installation. Even incomplete
  // directories, links and matching file names reserve their slots.
  return fs.readdirSync(lab)
    .filter(name => /^self(?:135|14[01](?:-\d+)?)$/i.test(name))
    .sort((a,b) => a.localeCompare(b, 'en', {numeric:true}));
}

function nextName(names) {
  const taken = new Set(names.map(name => name.toLowerCase()));
  let candidate = 'self141';
  for (let count = 2; taken.has(candidate); count++) candidate = 'self141-' + count;
  return candidate;
}

async function selectBoot(lab, ask, report) {
  const installed = [];
  for (const name of personalFolders(lab)) {
    const folder = local(path.join(lab, name), true);
    if (fs.existsSync(path.join(folder, 'system.qcow2')) && fs.existsSync(path.join(folder, 'nvram.fd'))) {
      installed.push(name);
    } else {
      report(name + ' 的系统盘或固件缺失，已跳过。');
    }
  }
  check(installed.length, '未找到可启动的个人盘。可先体验全新系统，或从「高级选项」新装。');
  if (installed.length === 1) return path.join(lab, installed[0]);
  report('找到了多块独立的个人盘，请选择本次启动的系统。');
  installed.forEach((name,index) => {
    const label = /^self135$/i.test(name) ? '1.3.5 原有系统' :
      /^self140(?:-|$)/i.test(name) ? '1.4.0 原有系统' : '1.4.1 新装盘';
    report((index+1) + '　' + name + '　' + label);
  });
  const number = await ask('输入序号后回车，直接回车取消　');
  const selected = installed.find((name,index) => String(index+1) === number);
  return selected ? path.join(lab, selected) : null;
}

// Return a reservation plan. The caller checks all media before committing
// it. Tests and previews never enumerate or access the user's own disks.
export async function planVm(lab, mode, testing, ask, report = console.log) {
  local(lab, true);
  check(['boot','setup','view'].includes(mode), '未知启动方式。');
  if (testing || mode === 'view') {
    const preview = mode === 'view' ? local(path.join(lab, 'standalone141'), true) : null;
    const prefix = path.join(lab, (testing ? 'test-' : '') + mode + '141-');
    return {
      preview, blank:!preview,
      reserve:() => local(fs.mkdtempSync(prefix), true)
    };
  }
  if (mode === 'boot') {
    const selected = await selectBoot(lab, ask, report);
    return selected && {blank:false, preview:null, reserve:() => local(selected, true)};
  }

  const names = personalFolders(lab);
  const destination = nextName(names);
  if (names.length) report('已有个人盘目录　' + names.join('、') + '。安装时全部断开。');
  report('只在新的 96 GB 虚拟盘 ' + destination + ' 中安装。原系统和文件会保留。');
  if ((await ask('确认新建一块独立虚拟盘？输入 Y 后回车，其他输入取消　')).toUpperCase() !== 'Y') return null;
  if (names.length && await ask('再次确认。请输入新盘名称 ' + destination + ' 后回车　') !== destination) return null;
  return {
    blank:true, preview:null,
    reserve() {
      local(lab, true);
      check(JSON.stringify(names) === JSON.stringify(personalFolders(lab)), '个人盘目录已有变化，请重新确认。');
      const vm = path.join(lab, destination);
      // mkdir without recursive fails on any preexisting file or directory.
      fs.mkdirSync(vm);
      return local(vm, true);
    }
  };
}

export function verifyDisk(disk) {
  const head = Buffer.alloc(104);
  const fd = fs.openSync(local(disk), 'r');
  try {
    check(fs.readSync(fd, head) === head.length, '虚拟盘头部不完整。');
  } finally {
    fs.closeSync(fd);
  }
  check(head.readUInt32BE(0) === 0x514649fb && head.readUInt32BE(4) === 3 &&
    head.readBigUInt64BE(8) === 0n && head.readUInt32BE(16) === 0 &&
    head.readBigUInt64BE(24) === (96n << 30n) && head.readBigUInt64BE(72) === 0n,
    '虚拟盘格式、状态或容量不符，请确认已在来宾内正常关机。');
}
