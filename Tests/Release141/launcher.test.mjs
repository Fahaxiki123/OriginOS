import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import test from 'node:test';
import {spawnSync} from 'node:child_process';
import {local, planVm, verifyDisk} from './vm-disks.mjs';

// All names in these tests live below a new, disposable fixture. No access
// to tmp/InstallCheck, running guests, actual images, or host storage APIs.
function fixture(t) {
  const target = path.resolve(import.meta.dirname, '../../tmp');
  if (!fs.existsSync(target)) fs.mkdirSync(target);
  const tmp = local(target, true);
  const folder = local(fs.mkdtempSync(path.join(tmp, 'vm141-fixture-')), true);
  t.after(() => {
    assert.equal(path.dirname(local(folder, true)), tmp);
    assert.match(path.basename(folder), /^vm141-fixture-[a-zA-Z0-9]+$/);
    fs.rmSync(folder, {recursive:true});
  });
  return folder;
}

function sample(folder, name) {
  const dir = path.join(folder, name);
  fs.mkdirSync(dir);
  fs.writeFileSync(path.join(dir, 'system.qcow2'), 'original disk');
  fs.writeFileSync(path.join(dir, 'nvram.fd'), 'original vars');
  return dir;
}

function options(lab, mode, answers, testing = false) {
  return planVm(lab, mode, testing, async () => {
    assert.ok(answers.length, 'Unexpected prompt');
    return answers.shift();
  }, () => {});
}

test('daily use picks the sole original, does not initialize missing files', async t => {
  const lab = fixture(t);
  await assert.rejects(options(lab, 'boot', []), /未找到/);
  const original = sample(lab, 'self135');
  fs.mkdirSync(path.join(lab, 'self141'));
  const chosen = await options(lab, 'boot', []);
  assert.equal(chosen.reserve(), original);
  assert.equal(chosen.blank, false);
  assert.equal(chosen.preview, null);
  assert.deepEqual(fs.readdirSync(path.join(lab, 'self141')), []);
});

test('booting among multiple disks requires a valid choice, old disk remains available', async t => {
  const lab = fixture(t);
  const disks = ['self135', 'self140', 'self140-2', 'self140-10', 'self141', 'self141-2', 'self141-10'].map(x => sample(lab, x));
  for (const [idx, disk] of disks.entries()) {
    assert.equal((await options(lab, 'boot', [String(idx+1)])).reserve(), disk);
  }
  for (const wrong of ['', '8', '0', 'self135', '..', '-1', '2.0']) {
    assert.equal(await options(lab, 'boot', [wrong]), null);
  }
});

test('a prior 1.4.0 disk always survives a new 1.4.1 installation', async t => {
  const lab = fixture(t);
  const old = sample(lab, 'self140-3');
  assert.equal((await options(lab, 'boot', [])).reserve(), old);
  for (const second of ['', 'self140-3', 'self141-2']) {
    assert.equal(await options(lab, 'setup', ['Y',second]), null);
  }
  assert.deepEqual(fs.readdirSync(lab), ['self140-3']);
  const plan = await options(lab, 'setup', ['Y','self141']);
  assert.equal(plan.reserve(), path.join(lab,'self141'));
  assert.equal(fs.readFileSync(path.join(old, 'system.qcow2'), 'utf8'), 'original disk');
  assert.equal(fs.readFileSync(path.join(old, 'nvram.fd'), 'utf8'), 'original vars');
});

test('old disk labels match versions and no older preview is used as a fallback', async t => {
  const lab = fixture(t);
  sample(lab, 'standalone140');
  sample(lab, 'self135');
  sample(lab, 'self140-4');
  sample(lab, 'self141-2');
  const labels = [];
  const plan = await planVm(lab, 'boot', false, async () => '2', line => labels.push(line));
  assert.equal(plan.reserve(), path.join(lab, 'self140-4'));
  assert.ok(labels.some(line => line.includes('self135　1.3.5')));
  assert.ok(labels.some(line => line.includes('self140-4　1.4.0')));
  assert.ok(labels.some(line => line.includes('self141-2　1.4.1')));
  await assert.rejects(options(lab, 'view', []), /standalone141/);
});

test('new installation without previous disks still needs confirmation', async t => {
  const lab = fixture(t);
  assert.equal(await options(lab, 'setup', ['']), null);
  assert.deepEqual(fs.readdirSync(lab), []);
  const plan = await options(lab, 'setup', ['y']);
  assert.deepEqual(fs.readdirSync(lab), []);
  assert.equal(plan.reserve(), path.join(lab, 'self141'));
});

test('existing disks require two separate confirmations, old disk is never reused', async t => {
  const lab = fixture(t);
  const old = sample(lab, 'self135');
  const newer = sample(lab, 'self141');
  for (const answers of [[''], ['N'], ['Y',''], ['Y','self135'], ['Y','self141'], ['Y','../self141-2']]) {
    assert.equal(await options(lab, 'setup', answers), null);
    assert.equal(answers.length, 0);
    assert.deepEqual(fs.readdirSync(lab).sort(), ['self135','self141']);
  }
  const plan = await options(lab, 'setup', ['Y','self141-2']);
  assert.equal(plan.blank, true);
  assert.equal(plan.preview, null);
  assert.equal(plan.reserve(), path.join(lab, 'self141-2'));
  assert.throws(() => plan.reserve(), /目录已有变化/);
  for (const dir of [old,newer]) {
    assert.equal(fs.readFileSync(path.join(dir, 'system.qcow2'), 'utf8'), 'original disk');
    assert.equal(fs.readFileSync(path.join(dir, 'nvram.fd'), 'utf8'), 'original vars');
  }
});

test('racing creation during media verification aborts without overwrite', async t => {
  const lab = fixture(t);
  sample(lab, 'self135');
  const plan = await options(lab, 'setup', ['Y','self141']);
  const other = sample(lab, 'self141');
  assert.throws(() => plan.reserve(), /目录已有变化/);
  assert.equal(fs.readFileSync(path.join(other, 'system.qcow2'), 'utf8'), 'original disk');
});

test('test and preview modes use independent work areas even if original is invalid', async t => {
  const lab = fixture(t);
  fs.writeFileSync(path.join(lab, 'self135'), 'must not be opened');
  const preview = sample(lab, 'standalone141');
  const sessions = new Set();
  for (const [mode, testing] of [['boot',true], ['setup',true], ['view',true], ['view',false], ['view',false]]) {
    const plan = await options(lab, mode, [], testing);
    assert.equal(plan.preview, mode === 'view' ? preview : null);
    assert.equal(plan.blank, mode !== 'view');
    const dir = plan.reserve();
    assert.match(path.basename(dir), /^(test-)?(boot|setup|view)141-[a-zA-Z0-9]+$/);
    assert.equal(path.dirname(dir), lab);
    assert.deepEqual(fs.readdirSync(dir), []);
    sessions.add(dir);
  }
  assert.equal(sessions.size, 5);
  assert.equal(fs.readFileSync(path.join(preview, 'nvram.fd'), 'utf8'), 'original vars');
});

test('missing preview fails closed and arbitrary system paths are rejected', async t => {
  const lab = fixture(t);
  sample(lab, 'self135');
  await assert.rejects(options(lab, 'view', []), /standalone141/);
  await assert.rejects(options(lab, '../self135', []), /未知启动/);
});

test('layout capture cannot be used on personal disks, setup or interactive modes', t => {
  const tmp = fixture(t);
  const copy = path.join(tmp, 'Tests', 'Release141');
  fs.mkdirSync(copy, {recursive:true});
  for (const name of ['launcher.mjs','vm-disks.mjs']) {
    fs.copyFileSync(path.join(import.meta.dirname, name), path.join(copy, name), fs.constants.COPYFILE_EXCL);
  }
  for (const args of [['boot','--test-layout'],['setup','--test-layout'],['view','--test-layout','--test-window']]) {
    const run = spawnSync(process.execPath, [path.join(copy, 'launcher.mjs'), ...args],
      {cwd:tmp, windowsHide:true, encoding:'utf8'});
    assert.equal(run.status, 1);
    assert.match(run.stderr, /快照自测只支持预览|请使用对应的启动文件/);
    assert.deepEqual(fs.readdirSync(tmp), ['Tests']);
  }
});

test('disk checks reject truncation, incompatible features, backing files and hardlinks', t => {
  const lab = fixture(t);
  const image = path.join(lab, 'system.qcow2');
  const bytes = Buffer.alloc(104);
  bytes.writeUInt32BE(0x514649fb,0);
  bytes.writeUInt32BE(3,4);
  bytes.writeBigUInt64BE(96n << 30n,24);
  fs.writeFileSync(image, bytes.subarray(0,60));
  assert.throws(() => verifyDisk(image), /不完整/);
  for (const index of [0,4,8,16,24,72]) {
    const wrong = Buffer.from(bytes);
    wrong[index] ^= 1;
    fs.writeFileSync(image, wrong);
    assert.throws(() => verifyDisk(image), /格式/);
  }
  fs.writeFileSync(image, bytes);
  assert.doesNotThrow(() => verifyDisk(image));
  fs.linkSync(image, path.join(lab, 'alias.qcow2'));
  assert.throws(() => verifyDisk(image), /独立/);
});
