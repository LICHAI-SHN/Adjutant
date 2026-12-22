import { basename } from 'node:path/posix';

// Keep positions in the original string. A marker ends a range even if the next
// live record has no heading; it must never become part of a subsequent volume.
const marker = /^\s*<!--\s*adjutant:archived\b/i;
const archive = /^(?:归档(?:卷|索引|目录)?|已归档|归档卷索引|不采纳|示例|样例|archive(?: index)?)($|[（(：:\s])/i;
const pending = /待(?:用户|复核|核实|验证|测试|验收|确认|裁决|决定|办|讨论|澄清|定|处理|评审)|未(?:验收|验证|实测|测试|确认|完成|解决|结束|关闭|收尾|取消|失效|过期|发布|核实)|尚未|还没|暂停|暂缓|搁置|阻塞|受阻|进行中|讨论中|等(?:待|裁决|用户)|仍(?:在|需|适用|有效|支持|依赖)|继续(?:支持|维护|使用)|恢复条件|下一步|下次从哪|接续点|\[!todo\]|\[ \]|\b(?:pending|paused|blocked|untested|todo|next|in progress)\b/i;
const partial = /部分|局部|仅限|仅取消|只取消|其余|其他.*仍|不影响|保留|尚在|拟取消|有待|[?？]/;
const closed = /^(?:已(?:验收(?:通过|完成)?|完成(?:验收)?|收尾|结束|关闭|结项|办结|解决|取消|终止|作废|明确不做)|验收(?:通过|完成)|明确不做|决定不做|完成|取消|不做|done|closed|completed|cancelled|canceled)(?=$|[\s。；，,、：:（(】)）｜|·—-])/i;
const defunct = /^(?:已(?:取消|失效|过期|过时|到期|作废|废止|废弃|弃用|停用|淘汰|撤销|撤回|终止|不再?适用|被取代|被替代|被替换)|不再(?:有效|适用|使用|要求)|废弃|作废|失效|过期|过时|取消|obsolete|deprecated|superseded|cancelled|canceled)(?=$|[。；，,、：:（(】)）｜|·—-]|\s+(?![Rr]-?\d)\d{4}-)/i;
const phase = /(?:阶段|版本|里程碑|\bv?\d+\.\d+).{0,24}(?:已结束|已收尾|已关闭|已完成|已发布|已结项)|(?:已结束|已收尾|已关闭|已发布|已完成)的?(?:阶段|版本|里程碑)|^已发布(?:$|[（(：:])/i;
const status = /^(?:(?:当前|任务|事项|知识|需求|阶段)?状态\s*[：:]|【状态】|status\s*:|适用性\s*[：:])\s*(.+)/i;
const clean = s => s.replace(/\*\*|__/g, '').replace(/^[-+*]\s+/, '').trim();
const shorten = (s, n) => s.length <= n ? s : s.slice(0, n - 1).replace(/[\uD800-\uDBFF]$/, '') + '…';

function scan(file) {
  const { text } = file;
  const rows = [];
  let n = 0, fence, front = false, comment = false, skip = 0;
  for (const match of text.matchAll(/[^\r\n]*(?:\r\n?|\n|$)/g)) {
    const start = match.index + (!n && text.startsWith('\uFEFF') ? 1 : 0);
    const end = match.index + match[0].length;
    const raw = text.slice(start, end).trimEnd();
    n++;
    if (!raw) continue;
    if (n === 1 && raw === '---') { front = true; continue; }
    if (front) {
      if (/^(?:---|\.\.\.)$/.test(raw)) front = false;
      else rows.push({ n, start, end, raw, meta: true }); // properties may contain backlinks
      continue;
    }
    if (fence) {
      if (fence.test(raw)) fence = null;
      continue;
    }
    if (comment) { comment = !raw.includes('-->'); continue; }
    const open = /^\s*(`{3,}|~{3,})/.exec(raw);
    if (open) { fence = new RegExp(`^\\s*${open[1][0]}{${open[1].length},}$`); continue; }
    if (marker.test(raw)) { rows.push({ boundary: true, start }); continue; }
    if (/^\s*<!--/.test(raw)) { comment = !raw.includes('-->'); continue; }
    const heading = /^ {0,3}(#{1,6})\s+(.+)/.exec(raw);
    const level = heading?.[1].length || 0;
    if (skip && level && level <= skip) skip = 0;
    if (skip) continue;
    const links = raw.replace(/(`+).*?\1/g, '').replace(/<!--.*?-->/g, '');
    const s = clean(heading ? links.replace(/^ *#+\s+|\s+#+$/g, '') : links);
    if (level && archive.test(s)) { skip = level; rows.push({ boundary: true, start }); continue; }
    const nested = /^(?:\s|>)/.test(raw);
    rows.push({ n, start, end, raw: links, s, level, nested, list: /^(?:[-+*]|\d+[.)])\s+/.test(raw) });
  }
  if (front) rows.push({ boundary: true });
  return rows;
}

function make(file, rows, title, reason, whole = false) {
  const { name, kind, text } = file;
  const start = whole ? 0 : rows[0].start;
  const end = whole ? text.length : rows.at(-1).end;
  return {
    id: `${kind}:${start}:${Buffer.from(name).toString('base64url')}`, kind, name, start, end,
    title: shorten(title, 86), source: `${name}:${whole ? 1 : rows[0].n}`, reason,
    impact: '在本次检查的记录中未发现其他引用。',
    excerpt: shorten(text.slice(start, Math.min(end, start + 350)).replace(/\s+/g, ' ').trim(), 200),
  };
}

// Evidence must describe this item, not a new rule that replaces an older one.
function retired(value, knowledge) {
  const s = value.replace(/^(?:本(?:条|项)?(?:要求|需求|方法|做法)|此(?:要求|需求)|该(?:要求|需求))\s*/, '');
  if (defunct.test(s)) return true;
  if (knowledge) return /^(?:已被|已由|被|由).{1,60}(?:取代|替代|替换)(?:$|[。；，,\s）)】])/.test(s);
  return /^(?:[\p{Script=Han}]{1,12}(?:要求|需求))?(?:已?[由被]|已改由)\s*R-?\d+\s*(?:取代|替代|替换|取消|废止|撤销)(?:$|[。；，,\s）)】])/iu.test(s);
}

function tagged(s, test) {
  if (test(s)) return true;
  for (const part of s.split(/[（(【\[｜|·：:。；]/).slice(1)) {
    if (test(part.trim())) return true;
  }
  return false;
}

function document(file, rows) {
  if (rows.some(r => r.boundary)) return;
  const task = file.kind === 'tasks';
  const test = task ? s => closed.test(s) : s => retired(s, true);
  let title, evidence;
  for (const row of rows) {
    if (row.level) {
      if (title || row.level !== 1) break;
      title = row.s;
      if (pending.test(title) || partial.test(title)) return;
      if (tagged(title, s => /^(?:已|验收|明确|决定|不再)/.test(s) && test(s))) evidence = title;
    } else if (!row.nested) {
      const value = status.exec(row.meta ? row.raw : row.s)?.[1].replace(/^["']|["']$/g, '').trim();
      if (value) {
        if (pending.test(value) || partial.test(value) || !test(value)) return;
        evidence = value;
      }
    }
  }
  if (!evidence || rows.some(r => !r.meta && pending.test(r.s))) return;
  return make(file, rows, title || basename(file.name, '.md'),
    shorten(`${task ? '事项卡已结束' : '知识页已明确失效或被替代'}：${evidence}`, 100), true);
}

function numbered(kind, row, confirmed) {
  const { s, raw, list, level } = row;
  if (!level && !list) return;
  const pattern = kind === 'needs' ? /^R-?(\d+)/i : kind === 'lines' ? /^W-?(\d+)/i : /^(T-?)?(\d+)/i;
  const m = pattern.exec(s);
  if (m && /^(?:$|[\s｜|·、.：:（(【)])/u.test(s.slice(m[0].length))) {
    const id = kind === 'history' && !m[1] ? '#' + m[2] : m[0].toUpperCase();
    return { id, rest: s.slice(m[0].length).replace(/^[\s｜|·、.：:)]+/, '') };
  }
  if (kind !== 'needs' || !list) return;
  const old = /^(?:[-+*]\s+\*\*需求\s*(\d+)\*\*|(?:(\d+)[.)]\s+\*\*))/.exec(raw);
  const anchor = /\^r(\d+)\s*$/i.exec(raw);
  if (old && (confirmed || anchor)) {
    return { id: 'R' + (anchor?.[1] || old[1] || old[2]), rest: clean(raw.slice(old[0].length)).replace(/\s*\^r\d+$/i, '') };
  }
}

function listEnd(rows, i) {
  while (i + 1 < rows.length && /^\s/.test(rows[i + 1].raw)) i++;
  return i;
}

function entry(file, rows, record, context) {
  const { kind } = file;
  if (rows[0].level && context.hasChildren || rows.some(r => pending.test(r.s) || /[?？]/.test(r.s))) return;
  const { id, rest } = record;
  if (kind === 'needs') {
    if (rows.some(r => partial.test(r.s))) return;
    const evidence = tagged(rest, retired) || rows.some(r => {
      if (r.nested) return false;
      const value = status.exec(r.s)?.[1] || r.s;
      return retired(value) || (value.toUpperCase().startsWith(id) && retired(value.slice(id.length).trim()));
    });
    if (!evidence) return;
  } else if (!context.closed && !phase.test(rest) && !rows.some(r => /^(?:本|该)?阶段(?:状态)?[：:]?\s*已(?:结束|收尾|完成|发布|关闭)/.test(r.s))) return;
  return make(file, rows, `${id}｜${rest}`, kind === 'needs' ? '要求明确取消、失效或被取代。' : '此决定所在阶段已结束或版本已发布。');
}

function entries(file, rows, context, out) {
  let start, record;
  function finish(end) {
    if (!record) return;
    const item = entry(file, rows.slice(start, end), record, context);
    if (item) out.push(item);
    record = null;
  }
  for (let i = 0; i < rows.length; i++) {
    const row = rows[i];
    const next = numbered(file.kind, row, context.confirmed);
    if (!next) continue;
    finish(i);
    record = next;
    start = i;
    if (!row.list) continue;
    const wrapper = i === 1 && rows[0].level && /^\d{4}-\d\d-\d\d\s*·\s*第\s*(\d+)\s*条/.exec(rows[0].s);
    i = listEnd(rows, i);
    if (wrapper && next.id === `R${wrapper[1]}` && i === rows.length - 1) start = 0;
    finish(i + 1);
  }
  finish(rows.length);
}

const dated = /^(?:(?:现状|当前状态|状态|进展|status)\s*[（(]?\s*(\d{4}-\d\d-\d\d)[^）)]*[）)]\s*[：:]?|(\d{4}-\d\d-\d\d)\s*(?:现状|当前状态|状态|进展|status)(?:$|[\s：:]))/i;
function state(file, rows, context, out) {
  const head = rows[0];
  const name = head.level ? head.s : '当前工作';
  const line = numbered('lines', head);
  const complete = s => closed.test(s);
  const closedLine = head.level && (line || context.child || context.closed) &&
    (context.closed || tagged(line?.rest || name, complete) || rows.some(r => !r.nested && closed.test(status.exec(r.s)?.[1] || '')));
  if (closedLine && !context.hasChildren) {
    const incomplete = rows.find(r => pending.test(r.s));
    if (!incomplete || context.closed && rows.some(r => /^\d{4}-\d\d-\d\d\s+(?:做完|已完成|已收尾)$/.test(r.s))) {
      const item = make(file, rows, name, '工作线已完成、取消或收尾。');
      if (incomplete) {
        item.impact = `${file.name}:${incomplete.n} 尚有未完成或需核对的描述。`;
        item.blocked = '请先区分已经交付的结果和仍需接手的工作。';
      }
      out.push(item);
      return;
    }
  }
  const logs = [];
  let latest = '';
  for (let i = 0; i < rows.length; i++) {
    const row = rows[i];
    if (row.nested || row.level) continue;
    const work = numbered('lines', row);
    if (row.list && (context.listClosed || work && tagged(work.rest, complete))) {
      const group = rows.slice(i, listEnd(rows, i) + 1);
      if (!group.some(r => pending.test(r.s))) out.push(make(file, group, row.s, '该工作项已收尾。'));
      i += group.length - 1;
      continue;
    }
    const m = dated.exec(row.s);
    if (!m) continue;
    const date = m[1] || m[2];
    if (!Number.isFinite(Date.parse(date)) || new Date(date).toISOString().slice(0, 10) !== date) continue;
    const start = i;
    if (row.list) i = listEnd(rows, i);
    else {
      // A standalone date caption can be separated from its paragraph by a blank line.
      const caption = !row.s.slice(m[0].length).trim();
      while (i + 1 < rows.length) {
        const next = rows[i + 1];
        const gap = next.n - rows[i].n;
        if (gap > (i === start && caption ? 2 : 1) || dated.test(next.s) ||
            /^(?:[-+*]\s+)?\*\*[^*]+\*\*[：:]/.test(next.raw)) break;
        i++;
      }
      // Do not strip a heading from later paragraphs whose ownership is ambiguous.
      if (caption && (i === start || rows[i + 1] && !dated.test(rows[i + 1].s))) continue;
    }
    logs.push({ start, end: i + 1, date });
    if (date > latest) latest = date;
  }
  for (const log of logs) {
    if (log.date === latest) continue;
    const group = rows.slice(log.start, log.end);
    if (group.some(r => pending.test(r.s))) continue;
    out.push(make(file, group, `${name}｜${log.date} 进展`, `同一工作线已有 ${latest} 的较新状态，保留最新记录。`));
  }
}

function sections(file, rows, out) {
  const stack = [];
  let group = [], context = {};
  function finish() {
    if (group.length && !context.skip) {
      if (file.kind === 'lines') state(file, group, context, out);
      else entries(file, group, context, out);
    }
    group = [];
  }
  for (const row of rows) {
    if (row.meta) continue;
    if (row.level > context.level && !numbered(file.kind, row, context.confirmed)) context.hasChildren = true;
    if (row.boundary || row.level || file.kind === 'lines' && row.list && numbered('lines', row)) finish();
    if (row.boundary) continue;
    if (row.level) {
      while (stack.length && stack.at(-1).level >= row.level) stack.pop();
      const parent = stack.at(-1) || {};
      context = {
        level: row.level,
        skip: parent.skip || /^(?:待澄清|待定|还没定|待决|未完成事项|待讨论|等你拍板)/.test(row.s),
        confirmed: parent.confirmed || /^已确认/.test(row.s),
        active: /^(?:在走的|进行中|工作线|工作项|当前状态|进度日志)/.test(row.s),
        child: parent.active,
        listClosed: /^已(?:完成|收尾|结束|关闭|结项|办结|取消)(?:的|工作线|工作项|事项|任务|$)/.test(row.s),
        closed: file.kind === 'lines' ? parent.listClosed : parent.closed || phase.test(row.s) && !/[?？]/.test(row.s),
      };
      stack.push(context);
    }
    group.push(row);
  }
  finish();
}

function block(item, source) {
  if (item.blocked) return;
  item.impact = shorten(`${source} 仍引用此项。`, 160);
  item.blocked = '请先核对并处理引用或锚点，避免归档后无法接手。';
}

const slug = s => s.normalize('NFC').toLowerCase().replace(/[^\p{L}\p{N}]/gu, '');
const key = id => id[0].toUpperCase().replace('#', 'T') + Number(id.slice(1).replace('-', ''));
function references(docs) {
  const targets = new Map(), paths = new Map();
  for (const doc of docs) {
    if (!doc.items.length) continue;
    const name = basename(doc.file.name).toLowerCase().replace(/\.md$/, '');
    if (!paths.has(name)) paths.set(name, []);
    paths.get(name).push(doc);
    doc.anchors = new Map();
    const anchor = (s, item) => {
      const label = slug(s);
      if (!doc.anchors.has(label)) doc.anchors.set(label, []);
      doc.anchors.get(label).push(item);
    };
    for (const item of doc.items) {
      if (item.kind === 'tasks' || item.kind === 'knowledge') { doc.whole = item; continue; }
      const id = /^(?:[RWT]-?|#)\d+/i.exec(item.title)?.[0];
      if (!id || item.kind === 'lines' && item.title.endsWith(' 进展')) continue;
      const code = key(id);
      if (!targets.has(code)) targets.set(code, []);
      targets.get(code).push(item);
      anchor(id, item);
    }
    let i = 0;
    for (const r of doc.rows) {
      if (r.boundary) continue;
      while (i < doc.items.length && r.start >= doc.items[i].end) i++;
      const item = doc.items[i];
      if (!item || r.start < item.start) continue;
      if (r.level) {
        anchor(r.s, item);
        anchor(r.s.replace(/\[([^\]]+)\]\([^)]+\)/g, '$1'), item);
      }
      for (const m of r.raw.matchAll(/\^([\w-]+)\s*$|\{#([^}]+)\}|\b(?:id|name)=["']([^"']+)["']/gi)) anchor(m[1] || m[2] || m[3], item);
      if (/^\s*\[[^\]]+\]:/.test(r.raw)) block(item, `${item.name}:${r.n} 的链接定义`);
    }
  }
  for (const { file, rows } of docs) {
    for (const r of rows) {
      if (r.boundary) continue;
      function hit(items) {
        if (!items) return;
        for (const item of items) {
          if (item.name !== file.name || r.start < item.start || r.start >= item.end) block(item, `${file.name}:${r.n}`);
        }
      }
      function link(target) {
        try { target = decodeURIComponent(target.trim()); } catch { return; }
        if (/^\^?[RTW]-?\d+$/i.test(target)) hit(targets.get(key(target.replace(/^\^/, ''))));
        const [path, fragment] = target.split('#');
        const name = basename((path || file.name).replaceAll('\\', '/').split('?')[0]).toLowerCase().replace(/\.md$/, '');
        for (const doc of paths.get(name) || []) {
          if (doc.whole) hit(doc.items);
          else if (fragment) {
            hit(doc.anchors.get(slug(fragment)));
            if (/-\d+$/.test(fragment)) hit(doc.anchors.get(slug(fragment.replace(/-\d+$/, ''))));
            const id = /^\^?([RTW]-?\d+|#?\d+)(?!\d)/i.exec(fragment)?.[1];
            if (id) {
              hit(doc.anchors.get(slug(id)));
              if (/^[RTW]/i.test(id)) hit(targets.get(key(id)));
            }
          }
        }
      }
      const text = r.raw.replace(/\[\[([^|\]]+)(?:\|[^\]]*)?\]\]|\]\(\s*<?([^)>]+)>?\)|^\s*\[[^\]]+\]:\s*<?([^>]+)>?|\bhref=["']([^"']+)["']/gi, (_, wiki, md, ref, html) => {
        link(wiki || html || (md || ref).replace(/\s+["'].*["']$/, ''));
        return ' ';
      });
      function numbers(prefix, first, last) {
        if (!last) { hit(targets.get(prefix + Number(first))); return; }
        // Match existing candidates only; never expand an arbitrary reference range.
        for (const [id, items] of targets) {
          const n = Number(id.slice(1));
          if (id[0] === prefix && n >= Math.min(first, last) && n <= Math.max(first, last)) hit(items);
        }
      }
      for (const m of text.matchAll(/(?<![\w])([RTW#])-?(\d+)(?:\s*[-–—~至]\s*\1?-?(\d+))?(?![\w])/gi)) numbers(m[1] === '#' ? 'T' : m[1].toUpperCase(), m[2], m[3]);
      for (const m of text.matchAll(/(需求|要求|历史|战史|决定|决策记录|工作线)\s*第?\s*([\d、,，\s–—~至-]+)|第\s*([\d、,，\s–—~至-]+)\s*条/g)) {
        const prefix = /需求|要求/.test(m[1]) ? 'R' : m[1] === '工作线' ? 'W' : 'T';
        for (const part of (m[2] || m[3]).matchAll(/(\d+)(?:\s*[-–—~至]\s*(\d+))?/g)) numbers(prefix, part[1], part[2]);
      }
    }
  }
}

// Manual selection is not evidence for automatic retirement. Derive a single
// card from the same scanned records, never from client-provided byte ranges.
export function findCard(files, file, kind, line) {
  const docs = files.map(f => ({ file: f, rows: scan(f), items: [] }));
  const doc = docs.find(d => d.file === file);
  const { rows } = doc;
  const whole = kind === 'tasks' || kind === 'knowledge';
  if (marker.test(file.text)) throw Error('这张卡片已归档。');
  let item;
  if (whole) {
    const title = rows.find(r => r.level === 1)?.s || basename(file.name);
    item = make(file, rows, title, '手动选择整张卡片。', true);
  } else {
    const i = rows.findIndex(r => r.n === line && !r.meta);
    const head = rows[i];
    const ambiguous = () => { throw Error('无法安全区分这张卡片与相邻原文，请检查 Markdown 分段。'); };
    if (!head || head.nested || (!head.level && !head.list)) ambiguous();
    let parent = i - 1;
    while (parent >= 0 && !rows[parent].level && !rows[parent].boundary) parent--;
    const section = rows[parent];
    const question = kind === 'questions';
    const record = numbered(file.kind, head, /^已确认/.test(section?.s));
    if (question) {
      if (!head.list || !/待澄清|还没定|待定|待决|等你拍板|^open questions$/i.test(section?.s)) ambiguous();
    } else if (!record && !(kind === 'lines' && head.level && /在走|进行中|工作项|当前状态|下次从哪里接|^active|^in progress/i.test(section?.s))) ambiguous();
    let j = i + 1;
    for (; j < rows.length; j++) {
      const row = rows[j];
      if (row.boundary || (row.level && (!head.level || row.level <= head.level))) break;
      if (head.list && !row.nested) {
        if (row.list) break;
        ambiguous();
      }
      if (head.level && numbered(file.kind, row, false)) {
        if (row.level) ambiguous();
        break;
      }
    }
    const title = record && !question ? `${record.id}｜${record.rest}` : head.s;
    item = make(file, rows.slice(i, j), title, '手动选择当前条目。');
    // Fenced examples are omitted by scan. Never leave a partial example or
    // silently remove a trailing comment attached to the following entry.
    const limit = rows[j]?.start ?? file.text.length;
    const tail = file.text.slice(item.end, limit);
    if (tail.trim()) ambiguous();
  }
  doc.items.push(item);
  references(docs);
  return item;
}

export function findCandidates(files) {
  const docs = [];
  for (const file of files) {
    const whole = file.kind === 'tasks' || file.kind === 'knowledge';
    if (whole && marker.test(file.text)) continue;
    const rows = scan(file), items = [];
    if (whole) {
      const item = document(file, rows);
      if (item) items.push(item);
    } else {
      sections(file, rows, items);
      if (file.kind === 'lines') items.sort((a, b) => a.start - b.start);
    }
    docs.push({ file, rows, items });
  }
  const result = docs.flatMap(d => d.items);
  if (result.length) {
    const project = docs.filter(d => d.file.kind !== 'knowledge');
    const knowledge = docs.filter(d => d.file.kind === 'knowledge');
    if (project.length) references(project);
    if (knowledge.length) references(knowledge);
  }
  return result;
}
