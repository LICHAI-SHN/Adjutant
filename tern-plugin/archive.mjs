// One request per process. Neither the caller nor the volume supplies live edit ranges.
import { createHash, randomUUID } from 'node:crypto';
import fs from 'node:fs';
import { dirname, isAbsolute, join, relative, resolve, sep } from 'node:path';
import { findCandidates, findCard } from './candidates.mjs';

const roles = {
  needs: ['direction.md', 'orders.md', 'order.md', 'requirements.md'],
  lines: ['state.md', 'frontline.md', 'workstreams.md'],
  history: ['history.md', 'timeline.md', 'provenance.md'],
};
const sharedIndex = 'archive-index.md';
const monthName = /^\d{4}-(0[1-9]|1[0-2])$/;
const volumeName = /^review-[a-f0-9]{32}$/;
const decoder = new TextDecoder('utf-8', { fatal: true, ignoreBOM: true });
const hash = text => createHash('sha256').update(text).digest('hex');
const stat = path => fs.lstatSync(path, { throwIfNoEntry: false });

function rootPath(input) {
  if (typeof input !== 'string' || !isAbsolute(input) || /^[\\/]{2}/.test(input) ||
      input.split(/[\\/]/).some(s => /^(?:\.\.|archives?|归档|备份|历史|backups?|恢复-[a-f0-9-]{36})$/i.test(s))) {
    throw Error('请指定当前记录的绝对路径，不能使用归档、备份或恢复目录。');
  }
  const root = resolve(input);
  if (!stat(root)?.isDirectory() || relative(root, fs.realpathSync.native(root))) {
    throw Error(`记录目录不存在或经过符号链接：${root}`);
  }
  return root;
}

// Descend one real directory at a time, including when a month already exists.
function subdir(parent, name, create = false) {
  const path = join(parent, name);
  const info = stat(path);
  if (!info) {
    if (!create) return;
    fs.mkdirSync(path, { mode: 0o700 });
  } else if (!info.isDirectory()) throw Error(`不能使用链接或非目录：${path}`);
  return path;
}

function safePage(name) {
  return /\.md$/i.test(name) && !/^\.|[<>:"/\\|?*\x00-\x1f]/.test(name) &&
    !/^(con|prn|aux|nul|com\d|lpt\d) *\./i.test(name);
}

function read(path) {
  const info = fs.lstatSync(path);
  if (!info.isFile() || info.nlink !== 1) throw Error(`只接受未链接的普通文件：${path}`);
  const bytes = fs.readFileSync(path);
  let text;
  try { text = decoder.decode(bytes); }
  catch { throw Error(`文件不是有效的 UTF-8：${path}`); }
  return { path, text, mode: info.mode & 0o777, sha256: hash(bytes) };
}

function taskFolder({ root, projectRoot }, direction) {
  const tasks = subdir(root, 'tasks');
  if (tasks) return [tasks, 'tasks'];
  if (!direction.includes('docs/事项/')) return [];
  const base = projectRoot ?? root;
  if (typeof base !== 'string' || !isAbsolute(base) ||
      !['', '协作记录', join('docs', '协作记录')].includes(relative(base, root))) {
    throw Error('项目根目录与协作记录目录不符。');
  }
  const docs = subdir(rootPath(base), 'docs');
  return [docs && subdir(docs, '事项'), 'docs/事项'];
}

function records(request) {
  const { root, scope } = request;
  const files = [];
  let folder, prefix, index;
  if (scope === 'project') {
    const names = fs.readdirSync(root);
    for (const [kind, aliases] of Object.entries(roles)) {
      const matches = names.filter(name => aliases.includes(name.toLowerCase()));
      if (matches.length !== 1) throw Error(`${aliases[0]} 及其别名需要且只接受一份：${matches.join('、') || '未找到'}`);
      const [name] = matches;
      files.push({ name, kind, ...read(join(root, name)) });
    }
    index = files.find(f => f.kind === 'history');
    [folder, prefix] = taskFolder(request, files[0].text);
  } else {
    prefix = 'knowledge';
    folder = subdir(root, prefix);
    const path = join(root, sharedIndex);
    index = { name: sharedIndex, path, ...(stat(path) && read(path)) };
    if (index.text !== undefined) files.push(index);
  }
  if (folder) {
    const seen = new Set();
    for (const page of fs.readdirSync(folder).sort()) {
      if (page.startsWith('.') || !/\.md$/i.test(page)) continue;
      const key = page.normalize().toLowerCase();
      if (!safePage(page) || seen.has(key)) throw Error(`文件名不安全或重名：${page}`);
      seen.add(key);
      files.push({ name: `${prefix}/${page}`, kind: scope === 'user' ? 'knowledge' : 'tasks', ...read(join(folder, page)) });
    }
  }
  const version = hash(JSON.stringify([root, scope, files.map(f => [f.path, f.name, f.sha256])]));
  return { files, index, version };
}

function snapshot(request) {
  const state = records(request);
  const candidates = findCandidates(state.files.filter(f => f.kind));
  const token = hash(JSON.stringify([state.version, candidates]));
  return { ...state, candidates, token };
}

function choose({ confirmed, ids, token }, state) {
  if (confirmed !== true || !Array.isArray(ids) || !ids.length || new Set(ids).size !== ids.length) {
    throw Error('请明确勾选不重复的条目并确认整批归档。');
  }
  if (token !== state.token) throw Error('记录或审阅范围已变化，请刷新后重新确认。');
  const chosen = new Set(ids);
  const items = state.candidates.filter(item => chosen.has(item.id));
  if (items.length !== ids.length) throw Error('选择中有未知条目，请刷新。');
  const unsafe = items.find(item => item.blocked);
  if (unsafe) throw Error(`${unsafe.source}：${unsafe.blocked}`);
  return items;
}

// Only restore the same flat layouts that can be saved. Never resolve arbitrary manifest paths.
function validName(name, scope) {
  if (typeof name !== 'string') return false;
  if (scope === 'user' && name === sharedIndex) return true;
  if (scope === 'project' && Object.values(roles).some(aliases => aliases.includes(name.toLowerCase()))) return true;
  const directories = scope === 'user' ? ['knowledge/'] : ['tasks/', 'docs/事项/'];
  return directories.some(prefix => name.startsWith(prefix) && safePage(name.slice(prefix.length)));
}

function filePath(root, name, create) {
  const parts = name.split('/');
  const file = parts.pop();
  for (const part of parts) {
    root = subdir(root, part, create);
    if (!root) throw Error(`归档中缺少目录：${part}`);
  }
  return join(root, file);
}

function stage(path, text, mode = 0o600) {
  const fd = fs.openSync(path, 'wx', mode);
  try {
    try { fs.writeFileSync(fd, text); }
    finally { fs.closeSync(fd); }
    if (read(path).text !== text) throw Error(`写入后校验失败：${path}`);
  } catch (error) {
    fs.unlinkSync(path);
    throw error;
  }
}

function copy(files, target) {
  fs.mkdirSync(target, { mode: 0o700 });
  for (const file of files) fs.writeFileSync(filePath(target, file.name, true), file.text, { flag: 'wx', mode: 0o600 });
}

// A content-bound directory name protects the manifest too. Only a completed review has review.json.
function manifest(dir, name, pending = false) {
  const { text, sha256 } = read(join(dir, pending ? 'pending.json' : 'review.json'));
  if (name !== `review-${sha256.slice(0, 32)}`) throw Error('归档清单校验不符。');
  const saved = JSON.parse(text);
  if (saved.version !== 1 || !Array.isArray(saved.files) || !saved.files.length ||
      !saved.files.every(f => validName(f.name, saved.scope)) || !Array.isArray(saved.items) || !saved.items.length) {
    throw Error('不支持该归档格式或文件路径。');
  }
  return saved;
}

function verify(dir, saved) {
  return saved.files.map(({ name, sha256 }) => {
    const file = read(filePath(dir, name, false));
    if (file.sha256 !== sha256) throw Error(`归档与清单校验不符：${name}`);
    return { name, ...file };
  });
}

function volumes({ root, scope }) {
  const archive = subdir(root, 'archive');
  const result = [];
  if (!archive) return result;
  for (const month of fs.readdirSync(archive).filter(m => monthName.test(m))) {
    const parent = subdir(archive, month);
    for (const name of fs.readdirSync(parent).filter(n => volumeName.test(n))) {
      const dir = subdir(parent, name);
      if (!stat(join(dir, 'review.json'))) continue;
      const saved = manifest(dir, name);
      if (saved.scope !== scope) continue;
      const { items, created } = saved;
      const label = saved.action === 'delete' ? '删除备份 · ' : '';
      const title = `${created.slice(0, 10)}｜${label}${items[0].title}${items.length > 1 ? ` 等 ${items.length} 项` : ''}`;
      const summary = items.slice(0, 4).map(item => item.source).join('、') + (items.length > 4 ? '…' : '');
      result.push({ id: `${month}/${name}`, title, summary, created });
    }
  }
  return result.sort((a, b) => b.created.localeCompare(a.created)).map(({ created, ...volume }) => volume);
}

function restore({ root, scope, volume, confirmed }) {
  if (confirmed !== true || typeof volume !== 'string') throw Error('请选择归档卷并确认恢复副本。');
  const [month, name, ...rest] = volume.split('/');
  if (rest.length || !monthName.test(month) || !volumeName.test(name)) throw Error('归档卷编号无效。');
  const archive = subdir(root, 'archive');
  const parent = archive && subdir(archive, month);
  const dir = parent && subdir(parent, name);
  if (!dir) throw Error('未找到归档卷。');
  const saved = manifest(dir, name);
  if (saved.scope !== scope) throw Error('归档卷不属于当前范围。');
  const files = verify(dir, saved);
  const target = join(root, `恢复-${randomUUID()}`);
  copy(files, target);
  verify(target, saved);
  return `已校验并恢复副本，当前记录未改：${target}`;
}

function link(from, target) {
  return relative(dirname(from), target).split(sep).map(s => encodeURIComponent(s)
    .replace(/[()]/g, c => c === '(' ? '%28' : '%29')).join('/');
}

function replace(file, items, dir) {
  const { text, path, name, kind } = file;
  const href = link(path, join(dir, name));
  const marker = `<!-- adjutant:archived ${href.replaceAll('--', '%2D%2D')} -->`;
  const bom = text.startsWith('\uFEFF') ? '\uFEFF' : '';
  if (kind === 'tasks' || kind === 'knowledge') {
    const eol = text.match(/\r?\n/)?.[0] || '\n';
    return `${bom}${marker}${eol}[查看归档原文](${href})${eol}`;
  }
  let output = '', cursor = 0;
  for (const { start, end } of items.sort((a, b) => a.start - b.start)) {
    if (start < cursor || end <= start || end > text.length ||
        (start !== bom.length && text[start - 1] !== '\n') || (end !== text.length && text[end - 1] !== '\n')) {
      throw Error(`归档范围不是完整且独立的行：${name}`);
    }
    const eol = text[end - 1] === '\n' ? (text[end - 2] === '\r' ? '\r\n' : '\n') : '';
    output += text.slice(cursor, start) + marker + eol;
    cursor = end;
  }
  return output + text.slice(cursor);
}

// A heading in an example, property block or comment is not the live index.
function indexPosition(text) {
  let close;
  for (const match of text.matchAll(/[^\n]+(?:\n|$)/g)) {
    const line = match[0].replace(/^\uFEFF/, '').trimEnd();
    if (close) {
      if (close.test(line)) close = undefined;
      continue;
    }
    const fence = /^\s*(`{3,}|~{3,})/.exec(line);
    if (fence) close = new RegExp(`^\\s*${fence[1][0]}{${fence[1].length},}$`);
    else if (!match.index && line === '---') close = /^(---|\.\.\.)$/;
    else if (/^\s*<!--/.test(line) && !line.includes('-->')) close = /-->/;
    else if (/^#{1,2}\s+归档索引(?:\s+#+)?$/.test(line)) return match.index + match[0].length;
  }
  if (close) throw Error('索引文件末尾有未闭合的代码块、属性或注释，无法安全添加归档索引。');
}

function appendIndex(file, text, items, date, dir) {
  const eol = text.match(/\r?\n/)?.[0] || '\n';
  const label = s => s.replace(/[\r\n]/g, ' ').replace(/[\\`*_[\]<>~|]/g, '\\$&');
  const links = items.map(({ title, name, source }, i) => {
    const caption = i ? `${title}（${source}）` : source;
    return `[${label(caption)}](${link(file.path, join(dir, name))})`;
  });
  const entry = `- **${date}｜${label(items[0].title)}**：${links.join(' · ')}` + eol;
  const offset = indexPosition(text);
  if (offset !== undefined) {
    const before = text.slice(0, offset);
    return before + (before.endsWith('\n') ? '' : eol) + eol + entry + text.slice(offset);
  }
  if (text && !text.endsWith('\n')) text += eol;
  return text + (text ? eol : '') + '## 归档索引' + eol + eol + entry;
}

function plan(originals, index, edits, items, dir, date) {
  const changes = [];
  let indexText = index.text || '';
  for (const file of originals) {
    const selected = edits.get(file.name);
    if (!selected) continue;
    const next = replace(file, selected, dir);
    if (file === index) indexText = next;
    else changes.push({ file, next });
  }
  changes.push({ file: index, next: appendIndex(index, indexText, items, date, dir) });
  return changes;
}

function publish(request, state, changes, dir) {
  const staged = [], applied = [];
  try {
    for (const { file, next } of changes) {
      const temp = join(dirname(file.path), `.adjutant-${randomUUID()}.tmp`);
      if (next !== null) stage(temp, next, file.mode);
      staged.push({ file, temp, next });
    }
    // Include unselected records and backlinks in the last freshness check, not just edited files.
    if (records(request).version !== state.version) throw Error('归档期间记录已变化，请重新审阅。');
    for (const edit of staged) {
      const { file, temp } = edit;
      if (file.text === undefined) fs.linkSync(temp, file.path); // New shared index: never replace an existing file.
      else {
        if (read(file.path).sha256 !== file.sha256) throw Error(`归档期间文件已变化：${file.name}`);
        if (edit.next === null) fs.renameSync(file.path, temp);
        else fs.renameSync(temp, file.path);
      }
      applied.push(edit);
    }
    fs.renameSync(join(dir, 'pending.json'), join(dir, 'review.json'));
  } catch (error) {
    const failed = [];
    for (const { file, next, temp } of applied.reverse()) {
      try {
        if (next === null) {
          fs.linkSync(temp, file.path);
        } else if (file.text === undefined) {
          if (fs.lstatSync(file.path).ino !== fs.lstatSync(temp).ino) throw Error('索引被替换');
          fs.unlinkSync(file.path);
        } else {
          if (read(file.path).text !== next) throw Error('文件再次被修改');
          stage(temp, file.text, file.mode);
          fs.renameSync(temp, file.path);
        }
      } catch { failed.push(file.name); }
    }
    if (failed.length) throw Error(`回滚未完成：${failed.join('、')}。原文已保存于 ${dir}。${error.message}`);
    throw error;
  } finally {
    for (const { temp } of staged) if (stat(temp)) fs.unlinkSync(temp);
  }
}

function archive(request, state, deleting = false) {
  const items = choose(request, state);
  const { root, scope } = request;
  const now = new Date();
  const created = new Date(now.getTime() - now.getTimezoneOffset() * 60_000).toISOString().slice(0, -1);
  const month = created.slice(0, 7);
  const lock = join(root, '.adjutant-archive.lock');
  fs.mkdirSync(lock);
  try {
    const parent = subdir(subdir(root, 'archive', true), month, true);
    const edits = new Map();
    for (const item of items) {
      if (!edits.has(item.name)) edits.set(item.name, []);
      edits.get(item.name).push(item);
    }
    const originals = state.files.filter(f => !['tasks', 'knowledge'].includes(f.kind) || edits.has(f.name));
    const files = originals.map(({ name, sha256 }) => ({ name, sha256 }));
    const json = JSON.stringify({ version: 1, scope, created, nonce: randomUUID(), files,
      action: deleting ? 'delete' : 'archive',
      items: items.map(({ name, source, title }) => ({ name, source, title })) }, null, 2) + '\n';
    const name = `review-${hash(json).slice(0, 32)}`;
    const dir = join(parent, name);
    let changes;
    if (deleting) {
      const [item] = items;
      const file = originals.find(f => f.name === item.name);
      const next = ['tasks', 'knowledge'].includes(file.kind) ? null :
        file.text.slice(0, item.start) + file.text.slice(item.end);
      changes = [{ file, next }];
    } else changes = plan(originals, state.index, edits, items, dir, created.slice(0, 10));
    copy(originals, dir);
    fs.writeFileSync(join(dir, 'pending.json'), json, { flag: 'wx', mode: 0o600 });
    verify(dir, manifest(dir, name, true));
    publish(request, state, changes, dir);
    return deleting ? '已删除卡片，可从归档审阅恢复副本。' : `已归档 ${items.length} 项，原文已校验：${dir}`;
  } finally { fs.rmdirSync(lock); }
}

function cardAction(request) {
  const { kind, source, digest, action } = request.card ?? {};
  if (!['archive', 'delete'].includes(action) || typeof source !== 'string' ||
      !['tasks', 'knowledge', 'lines', 'needs', 'history', 'questions'].includes(kind)) throw Error('卡片或操作无效。');
  const state = records(request);
  const whole = kind === 'tasks' || kind === 'knowledge';
  const name = whole ? source.replace(/^~\/\.adjutant\//, '') : source.replace(/:\d+$/, '');
  const file = state.files.find(f => f.kind === (kind === 'questions' ? 'needs' : kind) && f.name === name);
  if (!file || hash(file.text.replace(/^\uFEFF/, '')) !== digest) throw Error('卡片原文已变化，请刷新后重新选择。');
  const item = findCard(state.files.filter(f => f.kind), file, kind, Number(source.slice(name.length + 1)));
  state.candidates = [item];
  state.token = hash(JSON.stringify([state.version, action, kind, item]));
  if (request.op === 'cardPreview') {
    const { start, end, ...summary } = item;
    return { token: state.token, item: { ...summary, original: file.text.slice(start, end) } };
  }
  const message = archive({ ...request, ids: [item.id] }, state, action === 'delete');
  return { message };
}

function run(input) {
  if (!['preview', 'archive', 'restore', 'cardPreview', 'cardApply'].includes(input?.op) || !['project', 'user'].includes(input.scope)) {
    throw Error('请指定审阅操作和范围。');
  }
  const request = { ...input, root: rootPath(input.root) };
  if (input.op === 'cardPreview' || input.op === 'cardApply') return cardAction(request);
  let message;
  if (input.op === 'restore') message = restore(request);
  else if (input.op === 'archive') message = archive(request, snapshot(request));
  const result = { token: '', candidates: [], volumes: [], message };
  try {
    result.volumes = volumes(request);
    const state = snapshot(request);
    result.token = state.token;
    result.candidates = state.candidates.map(({ start, end, ...summary }) => summary);
  } catch (error) {
    if (!message) throw error;
    result.message += `。当前清单无法刷新：${error.message}`;
  }
  return result;
}

try { console.log(JSON.stringify(run(JSON.parse(fs.readFileSync(0, 'utf8'))))); }
catch (error) { console.log(JSON.stringify({ error: `归档审阅失败：${error.message}` })); }
