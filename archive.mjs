// Optional, local only. Never edit an active record or overwrite an existing directory.
import { createHash } from 'node:crypto';
import { lstatSync, mkdirSync, readFileSync, readdirSync, realpathSync, writeFileSync } from 'node:fs';
import { basename, dirname, join, resolve } from 'node:path';

const roles = {
  direction: ['direction.md', 'orders.md', 'order.md', 'requirements.md'],
  state: ['state.md', 'frontline.md', 'workstreams.md'],
  history: ['history.md', 'timeline.md', 'provenance.md'],
};
const manifest = 'snapshot.json';
const digest = bytes => createHash('sha256').update(bytes).digest('hex');

function read(root, name) {
  const path = join(root, name);
  if (!lstatSync(path).isFile()) throw Error(`只接受普通文件：${path}`);
  return readFileSync(path);
}

function records(root) {
  const names = readdirSync(root);
  return Object.entries(roles).map(([role, aliases]) => {
    const matches = names.filter(name => aliases.includes(name.toLowerCase()));
    if (matches.length !== 1) throw Error(`${role} 需要且只接受一份：${matches.join('、') || '未找到'}`);
    const [name] = matches;
    const bytes = read(root, name);
    return { role, name, bytes, sha256: digest(bytes) };
  });
}

function verify(root) {
  const files = records(root);
  const saved = JSON.parse(read(root, manifest));
  if (saved.version !== 1 || !Array.isArray(saved.files) || saved.files.length !== files.length ||
      !files.every(f => saved.files.some(s => s.role === f.role && s.name === f.name && s.sha256 === f.sha256))) {
    throw Error('归档与清单不符，停止恢复。');
  }
  return files;
}

function copyToNew(files, target) {
  mkdirSync(target); // Exclusive: do not merge into another snapshot or a live project.
  for (const { name, bytes, sha256 } of files) {
    writeFileSync(join(target, name), bytes, { flag: 'wx' });
    if (digest(read(target, name)) !== sha256) throw Error(`写入后校验失败：${name}`);
  }
}

function subdir(root, name) {
  const path = join(root, name);
  try { mkdirSync(path); } catch (e) { if (e.code !== 'EEXIST') throw e; }
  if (!lstatSync(path).isDirectory() || dirname(realpathSync(path)) !== root) throw Error(`归档目录不可用：${path}`);
  return realpathSync(path);
}

function main([action, input, arg, ...rest]) {
  const needsArg = action === 'save' || action === 'restore';
  if (!['preview', 'save', 'verify', 'restore'].includes(action) || !input || needsArg !== Boolean(arg) || rest.length) {
    throw Error('用法：node archive.mjs preview <记录目录> | save <记录目录> <主题> | verify <归档卷> | restore <归档卷> <新目录>');
  }
  const root = realpathSync(input);
  if (!needsArg && arg !== undefined) throw Error('多余的参数');
  if (action === 'verify' || action === 'restore') {
    const files = verify(root);
    if (action === 'restore') copyToNew(files, resolve(arg));
    console.log(action === 'restore' ? `已恢复并校验：${resolve(arg)}` : `归档校验通过：${root}`);
    return;
  }
  if (root.split(/[\\/]/).some(part => /^(archives?|归档|备份|历史|backups?)$/i.test(part))) throw Error('不能把归档或备份当作当前记录。');
  const files = records(root);
  for (const f of files) console.log(`${f.role}: ${f.name} (${f.bytes.length} bytes)`);
  if (action === 'preview') {
    console.log('仅预览。以下是按字面找到的复核线索，不代表整条失效：');
    const [direction, state] = files;
    direction.bytes.toString().split(/\r?\n/).forEach((line, i) => {
      if (/取代|替代|废止|作废|取消|仅限本次|仅本阶段/.test(line)) console.log(`${direction.name}:${i + 1} ${line.trim()}`);
    });
    const updates = state.bytes.toString().split(/\r?\n/).filter(l => /^\s*[-*+]\s+\*\*当前状态/.test(l));
    console.log(`${state.name} 中以「当前状态」标记的条目：${updates.length}。保存只复制原文，不会清理当前文件。`);
    return;
  }
  if (arg !== basename(arg) || !/^[\p{L}\p{N}_-]+$/u.test(arg)) throw Error('主题只能使用文字、数字、下划线和短横线。');
  const now = new Date();
  const month = `${now.getFullYear()}-${String(now.getMonth() + 1).padStart(2, '0')}`;
  const target = join(subdir(subdir(root, 'archive'), month), arg);
  copyToNew(files, target);
  const index = { version: 1, created: now.toISOString(), files: files.map(({role, name, sha256}) => ({role, name, sha256})) };
  writeFileSync(join(target, manifest), JSON.stringify(index, null, 2) + '\n', { flag: 'wx' });
  verify(target);
  console.log(`已保存并校验：${target}`);
  console.log('当前记录未改。精简前请确认范围，并在历史中留下相对链接。');
}

try { main(process.argv.slice(2)); }
catch (e) { console.error(e.message); process.exitCode = 1; }
