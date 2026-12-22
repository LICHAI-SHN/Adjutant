local readCard = require('reader')
local review = require('review')
local mapView = require('canvas')
local groups = {
    overview = { label = '项目看板', icon = 'kanban' },
    questions = { label = '待你回应', icon = 'inbox', error = 'directionError' },
    recap = { label = '会话回顾', icon = 'message' },
    lines = { label = '现状', icon = 'activity', error = 'stateError' },
    tasks = { label = '任务', icon = 'clipboard', error = 'tasksError', empty = '还没有任务卡' },
    needs = { label = '需求', icon = 'list-checks', error = 'directionError' },
    history = { label = '历史', icon = 'history', error = 'historyError' },
    review = { label = '归档审阅', icon = 'box' },
    bundle = { label = '画布选区', icon = 'clipboard' },
    batch = { label = '待发批注', icon = 'message' },
    knowledge = { label = '知识', icon = 'lightbulb', error = 'knowledgeError', empty = '把可跨项目复用的 Markdown 放入上方目录即可。不会自动导入项目资料。' },
}
local navigation = { 'overview', 'questions', 'recap', 'lines', 'tasks', 'needs', 'history', 'review', 'knowledge' }
local modes = { { 'board', '看板', 'kanban' }, { 'list', '列表', 'list' }, { 'canvas', '画布', 'compass' } }
local canvas, startCard
local model, dialog, queued, confirmation
local scope, layout, query = 'overview', 'board', ''
local controls, rows = {}, {}
local replies = {}
local draw, navigate, body

local function el(ui, key, parent, class, text, tag)
    ui.el(key, parent, tag or 'div')
    ui.classes(key, class)
    if text then ui.text(key, text) end
    return key
end

local function icon(ui, parent, name)
    ui.icon(el(ui, parent .. 'Icon', parent, 'adj-icon', nil, 'span'), name)
end

local function button(ui, key, parent, label, class, action, glyph)
    el(ui, key, parent, class or 'adj-button', nil, 'button')
    if glyph then icon(ui, key, glyph) end
    if label then el(ui, key .. 'Label', key, 'adj-caption', label, 'span') end
    ui.bind(key, 'click')
    if action then controls[key] = action end
    return key
end

local function shorten(text, limit)
    local cut = utf8.offset(text, limit + 1)
    return cut and text:sub(1, cut - 1) .. '…' or text
end

local function code(kind, item)
    if kind == 'history' and item.id and item.id:match('^%d+$') then return '#' .. item.id end
    return item.id or ''
end

local function title(kind, item)
    return (item.id and code(kind, item) .. ' ' or '') .. item.title
end

local searchFields = { 'id', 'title', 'date', 'body', 'status', 'next', 'blocked', 'verified', 'verify', 'source' }
local function matches(item, needle)
    if item.id and needle == '#' .. item.id then return true end
    for _, name in ipairs(searchFields) do
        if item[name] and item[name]:lower():find(needle, 1, true) then return true end
    end
    if item.details then
        for _, text in ipairs(item.details) do if text:lower():find(needle, 1, true) then return true end end
    end
    if item.chapters then
        for _, chapter in ipairs(item.chapters) do if matches(chapter, needle) then return true end end
    end
    return false
end

local api = { el = el, button = button, icon = icon, shorten = shorten, title = title, code = code, groups = groups, matches = matches }
local function dismissed(ui)
    dialog = nil
    if queued then
        ui.remove('frame')
        draw(ui, queued)
        queued = nil
    end
end

function api.countReplies(ui)
    ui.classes('batch', #replies == 0 and 'adj-hidden' or 'adj-button adj-primary')
    ui.text('batchLabel', '批注 · ' .. #replies)
end

function api.manage(u, kind, item, action)
    u.send(action, 'click', kind .. ':' .. item.source)
end

function api.editable(kind, item)
    return item.path or (kind ~= 'recap' and item.source and item.source:match(':%d+$'))
end

function api.key(kind, item)
    return kind .. ':' .. (item.id or item.path or item.layoutId or item.source)
end
function api.citation(kind, item, chapter)
    local name = title(kind, item)
    local text = item.body or ''
    if item.details then
        local parts = {}
        local count = (item.next and 1 or 0) + (item.verify and 1 or 0)
            + (item.blocked and 1 or 0) + (item.verified and 1 or 0)
        local limit = math.floor(180 / math.max(count, 1)) - 6
        local function add(label, value)
            if value then table.insert(parts, label .. shorten(value, limit)) end
        end
        add('下一步：', item.next)
        add('待验证：', item.verify)
        add('阻塞：', item.blocked)
        add('已验证：', item.verified)
        if item.status then table.insert(parts, item.status) end
        text = table.concat(parts, ' ')
    elseif chapter then
        name ..= ' › ' .. chapter.title
        text = chapter.body
    end
    local ref = groups[kind].label .. ' · ' .. shorten(name, 160) .. '  (' .. (chapter or item).source .. ')'
    local quote = shorten(text:gsub('%s+', ' '), 180)
    return { ref = ref, quote = quote, text = '> ' .. ref .. (quote ~= '' and ('\n> ' .. quote) or '') }
end
function api.read(ui, n)
    dialog = readCard(ui, api, model, n.kind, n.item, '', false, dismissed)
end
function api.bundle(ui, nodes)
    local texts = {}
    for _, node in ipairs(nodes) do table.insert(texts, api.citation(node.kind, node.item).text) end
    local selected = { title = '引用 ' .. #nodes .. ' 张卡片', body = table.concat(texts, '\n\n'), bundle = true }
    dialog = readCard(ui, api, model, 'bundle', selected, '', true, dismissed)
end
function api.explore(ui, key)
    if canvas then canvas.go(ui, key); return end
    if model.sidebar or model.page then ui.send('showCanvas', 'click', key or ''); return end
    layout, startCard, query = 'canvas', key, ''
    if scope ~= 'overview' then navigate(ui, 'overview')
    else ui.remove('main'); body(ui) end
end

local function card(ui, parent, key, item, kind, needle)
    local box = el(ui, key, parent, 'adj-card adj-' .. kind)
    if item.issue then el(ui, key .. 'issue', box, 'adj-note', item.source .. '：' .. item.issue); return end
    local open = button(ui, key .. 'open', box, nil, 'adj-open')
    rows[open] = function(u) dialog = readCard(u, api, model, kind, item, needle, false, dismissed) end
    ui.attr(open, 'aria-label', title(kind, item))
    local head = el(ui, key .. 'head', open, 'adj-row adj-meta')
    if item.id then el(ui, key .. 'id', head, 'adj-id', code(kind, item)) end
    if item.chapters then
        icon(ui, head, groups[kind].icon)
        el(ui, key .. 'chapters', head, 'adj-date', #item.chapters > 0 and (#item.chapters .. ' 个章节') or groups[kind].label)
    end
    if item.date then el(ui, key .. 'date', head, 'adj-date', item.date) end
    if item.related then
        local n = el(ui, key .. 'links', head, 'adj-row adj-rel-count')
        icon(ui, n, 'link')
        el(ui, key .. 'count', n, 'adj-number', tostring(#item.related))
        ui.attr(n, 'title', '点开查看 ' .. #item.related .. ' 张关联卡片')
    end
    local small = model.sidebar
    el(ui, key .. 'name', open, 'adj-name', shorten(item.title, small and 38 or 82))
    local function snippet(field, class, label, value, length)
        if value and value ~= '' then
            el(ui, key .. field, open, class, label .. shorten(value, small and 40 or length):gsub('%s+', ' '))
        end
    end
    if item.details then
        snippet('now', 'adj-now', '', item.status or item.details[1], 105)
        snippet('block', 'adj-note', '阻塞　', item.blocked, 62)
        snippet('next', 'adj-next', '下一步　', item.next or '未写明', 96)
        snippet('verified', 'adj-now', '已验证　', item.verified, 76)
        snippet('verify', 'adj-verify', '待验证　', item.verify, 76)
    elseif item.chapters then
        snippet('status', 'adj-status', '', item.status, 88)
        snippet('preview', 'adj-preview', '', item.preview, 110)
    else
        snippet('preview', 'adj-preview', '', item.body, 118)
    end
    local actions = el(ui, key .. 'actions', box, 'adj-row adj-card-actions')
    if api.editable(kind, item) then
        local archive = button(ui, key .. 'archive', actions, '归档', 'adj-button adj-answer adj-archive')
        rows[archive] = function(u) api.manage(u, kind, item, 'cardArchive') end
        local delete = button(ui, key .. 'delete', actions, '删除', 'adj-button adj-answer adj-delete')
        rows[delete] = function(u) api.manage(u, kind, item, 'cardDelete') end
    end
    local answer = button(ui, key .. 'reply', actions, '回复', 'adj-button adj-answer adj-respond')
    rows[answer] = function(u) dialog = readCard(u, api, model, kind, item, needle, true, dismissed) end
end

local function section(ui, parent, kind, needle)
    local group, items = groups[kind], model[kind]
    local visible = items
    if needle ~= '' then
        visible = {}
        for _, item in ipairs(items) do if matches(item, needle) then table.insert(visible, item) end end
    end
    local k = 'group' .. kind
    local class = 'adj-group adj-group-' .. kind
    local box = el(ui, k, parent, class)
    local head = button(ui, k .. 'toggle', box, nil, 'adj-heading')
    el(ui, k .. 'dot', head, 'adj-dot', nil, 'span')
    el(ui, k .. 'name', head, 'adj-group-name', group.label, 'span')
    el(ui, k .. 'count', head, 'adj-count', needle == '' and tostring(#items) or #visible .. '/' .. #items, 'span')
    el(ui, k .. 'space', head, 'adj-grow', nil, 'span')
    icon(ui, head, 'chev')
    local list = el(ui, k .. 'list', box, 'adj-list')
    local folded = false
    rows[head] = function(u)
        folded = not folded
        u.icon(head .. 'Icon', folded and 'chev-r' or 'chev')
        u.classes(list, folded and 'adj-hidden' or 'adj-list')
        u.classes(k, class .. (folded and ' adj-folded' or ''))
    end
    if #visible == 0 then
        local none = needle ~= '' and '无匹配条目' or group.empty or '暂无记录'
        el(ui, k .. 'none', list, 'adj-hint', model[group.error] or none)
        return
    end
    local index = 1
    local function batch(u)
        if index > 1 then u.remove(k .. 'more') end
        local last = math.min(#visible, index + 15)
        for i = index, last do card(u, list, kind .. i, visible[i], kind, needle) end
        index = last + 1
        if index <= #visible then
            button(u, k .. 'more', list, '再看 ' .. math.min(16, #visible - last) .. ' 条', 'adj-button adj-load')
            rows[k .. 'more'] = batch
        end
    end
    batch(ui)
end

local function results(ui)
    rows = {}
    local board = scope == 'overview' and layout == 'board' and not model.sidebar
    local body = el(ui, 'results', 'main', board and 'adj-results adj-board' or 'adj-results adj-table')
    local needle = query:lower():gsub('^%s+', ''):gsub('%s+$', '')
    if scope == 'recap' then
        if model.excerpt and model.excerpt.text then
            el(ui, 'excerptSource', body, 'adj-hint', model.excerpt.label .. ' · 非项目结论')
            el(ui, 'fragment', body, 'adj-quote', model.excerpt.text)
        end
        el(ui, 'recapScope', body, 'adj-hint', '本机 omp · 当前目录最近 3 个有摘要的会话，可能包含当前会话。迁入前的对话不一定可见。')
        if model.hint then el(ui, 'hint', body, 'adj-note', model.hint) end
        for i, row in ipairs(model.recaps or {}) do
            card(ui, body, 'recap' .. i, { title = row.title, date = row.date, body = row.text, source = 'omp · ' .. row.date }, 'recap', '')
        end
    elseif scope == 'overview' then
        section(ui, body, 'lines', needle)
        section(ui, body, 'tasks', needle)
        section(ui, body, 'needs', needle)
    else
        section(ui, body, scope, needle)
    end
end

local function synopsis(ui, parent)
    local stamp, blocked = '', 0
    for _, work in ipairs(model.lines) do
        if work.date and work.date > stamp then stamp = work.date end
        if work.blocked then blocked += 1 end
    end
    local info = el(ui, 'synopsis', parent, 'adj-synopsis')
    if model.goal then el(ui, 'goal', info, 'adj-goal', shorten(model.goal, model.sidebar and 42 or 150)) end
    local facts = el(ui, 'facts', info, 'adj-row adj-facts')
    local text = #model.lines .. ' 条工作线　' .. #model.tasks .. ' 张任务卡　' .. #model.needs .. ' 条需求'
    if stamp ~= '' and not model.sidebar then text ..= '　·　最近进展 ' .. stamp end
    el(ui, 'stats', facts, 'adj-stats', text)
    if blocked > 0 then el(ui, 'blocks', facts, 'adj-blocks', blocked .. ' 条受阻') end
    if #model.questions > 0 then
        button(ui, 'pending', facts, #model.questions .. ' 项待回应', 'adj-button adj-pending', function(u) navigate(u, 'questions') end, 'inbox')
    end
end

body = function(ui)
    canvas, rows = nil, {}
    local content = el(ui, 'main', 'workspace', 'adj-main')
    if model.loading then
        local label = scope == 'review' and '正在核对原文和引用…' or scope == 'knowledge' and '正在读取共享知识…' or '正在读取项目概况和关联记录…'
        el(ui, 'loading', content, 'adj-loading', label)
        return
    end
    if scope == 'review' then confirmation = review(ui, api, model); return end
    if model.notice and scope ~= 'knowledge' then el(ui, 'notice', content, 'adj-note', model.notice); return end
    if scope == 'knowledge' and model.knowledgeError then el(ui, 'notice', content, 'adj-note', model.knowledgeError); return end
    if scope == 'overview' and (model.sidebar or layout ~= 'canvas') then synopsis(ui, content) end
    if scope ~= 'recap' then
        local bar = el(ui, 'tools', content, 'adj-row adj-tools')
        if scope == 'overview' and not model.sidebar then
            local switch = el(ui, 'modes', bar, 'adj-row adj-modes')
            for _, entry in ipairs(modes) do
                local mode = entry[1]
                local class = 'adj-button adj-mode adj-mode-' .. mode .. (layout == mode and ' adj-active' or '')
                button(ui, mode, switch, entry[2], class, function(u)
                    if mode == layout then return end
                    layout = mode
                    u.remove('main')
                    body(u)
                end, entry[3])
            end
            if layout == 'canvas' then
                canvas = mapView(ui, api, model, startCard)
                startCard = nil
                return
            end
        elseif scope == 'overview' then
            button(ui, 'mapLaunch', bar, '画布', 'adj-button adj-map-launch', function(u) api.explore(u) end, 'compass')
        elseif scope == 'knowledge' then
            button(ui, 'knowledgeReview', bar, '归档审阅', 'adj-button adj-knowledge-review', function(u) u.send('review', 'click', 'user') end, 'box')
        end
        local search = el(ui, 'search', bar, 'adj-row adj-search')
        icon(ui, search, 'search')
        el(ui, 'filter', search, 'adj-filter', nil, 'input')
        ui.attr('filter', 'placeholder', model.sidebar and '搜索记录' or scope == 'overview' and '搜索现状、任务和需求' or '搜索编号、标题或正文')
        ui.field('filter', query)
        ui.bind('filter', 'input')
        ui.debounce('filter', 110)
        button(ui, 'clear', search, nil, query == '' and 'adj-hidden' or 'adj-button adj-clear', function(u)
            query = ''
            u.remove('main')
            body(u)
            u.focus('filter')
        end, 'x')
        ui.attr('clear', 'aria-label', '清除搜索')
    end
    results(ui)
end

local function navClass(kind)
    return 'adj-nav-item adj-nav-' .. kind .. (scope == kind and ' adj-active' or '')
end

navigate = function(ui, kind)
    if scope == kind or model.loading then return end
    local previous = scope
    scope, query = kind, ''
    if kind == 'review' then ui.send('review', 'click', model.files and 'project' or 'user'); return end
    if kind == 'recap' or kind == 'knowledge' then ui.send(kind, 'click', ''); return end
    if model.page then ui.send('overview', 'click', ''); return end
    ui.classes(previous, navClass(previous))
    ui.classes(kind, navClass(kind))
    ui.remove('main')
    body(ui)
end

draw = function(ui, m)
    controls, rows, confirmation = {}, {}, nil
    if not model or model.pane ~= m.pane or model.cwd ~= m.cwd then
        scope, query, layout, startCard = 'overview', '', 'board', nil
        replies = {}
        api.replies = replies
    end
    if m.canvasStart then scope, query, layout, startCard = 'overview', '', 'canvas', m.canvasStart end
    model = m
    if m.page then scope = m.page
    elseif scope == 'review' or scope == 'knowledge' or scope == 'recap' or not (m.loading or m.files) then scope = 'overview' end
    local frame = el(ui, 'frame', '', m.sidebar and 'adj-rail' or 'adj-overlay')
    local panel = el(ui, 'panel', frame, m.sidebar and 'adj adj-side' or 'adj adj-pop')
    local nav = el(ui, 'nav', panel, 'adj-nav')
    local brand = el(ui, 'brand', nav, 'adj-row adj-brand')
    icon(ui, brand, 'compass')
    el(ui, 'brandName', brand, 'adj-brand-name', 'Adjutant')
    for _, kind in ipairs(navigation) do
        if m.files or kind == 'overview' or (kind == 'knowledge' and m.cwd) then
            if kind == 'lines' then el(ui, 'browse', nav, 'adj-browse', '项目记录') end
            if kind == 'knowledge' then el(ui, 'user', nav, 'adj-browse', '用户共享') end
            local group = groups[kind]
            button(ui, kind, nav, group.label, navClass(kind), function(u) navigate(u, kind) end, group.icon)
            ui.attr(kind, 'aria-label', group.label)
            ui.attr(kind, 'title', group.label)
            if m[kind] and group.error then el(ui, kind .. 'Total', kind, 'adj-total', tostring(#m[kind]), 'span') end
        end
    end
    local workspace = el(ui, 'workspace', panel, 'adj-workspace')
    local top = el(ui, 'top', workspace, 'adj-row adj-top')
    local shared = scope == 'knowledge' or (scope == 'review' and m.reviewScope == 'user')
    local location = shared and (m.knowledgeDir or '~/.adjutant/knowledge') or m.cwd
    el(ui, 'project', top, 'adj-project', shared and '用户共享知识' or m.project or '项目看板')
    if location and not m.sidebar then el(ui, 'cwd', top, 'adj-path', location) end
    el(ui, 'space', top, 'adj-grow')
    button(ui, 'batch', top, '批注 · ' .. #replies, #replies == 0 and 'adj-hidden' or 'adj-button adj-primary', function(u)
        dialog = readCard(u, api, model, 'batch', { title = '核对引用和回复' }, '', false, dismissed)
    end, 'message')
    button(ui, 'refresh', top, '刷新', 'adj-button adj-refresh', nil, 'repeat')
    if m.canDock or m.sidebar then button(ui, 'dock', top, m.sidebar and '展开' or '侧栏', 'adj-button adj-dock', nil, 'sidebar') end
    button(ui, 'close', top, nil, 'adj-button adj-close', nil, 'x')
    ui.attr('close', 'aria-label', '关闭看板')
    if m.sidebar and location then el(ui, 'cwd', workspace, 'adj-path', location) end
    body(ui)
end

return {
    mount = draw,
    update = function(ui, m)
        if m.replyResult then
            if dialog then dialog(ui, { ev = 'replyResult', value = m.replyResult }) end
            return
        end
        if m.canvasKnowledge then
            if canvas and not dialog then
                model.knowledge, model.knowledgeDir, model.knowledgeError = m.knowledge, m.knowledgeDir, m.knowledgeError
                canvas.shared(ui)
            end
            return
        end
        if dialog then
            if m.pane == model.pane and m.cwd == model.cwd then queued = m; return end
            ui.remove('reader')
            dialog, queued = nil, nil
        end
        ui.remove('frame')
        draw(ui, m)
    end,
    event = function(ui, ev)
        if dialog then dialog(ui, ev); return end
        if canvas and canvas.event(ui, ev) then return end
        if ev.ev == 'confirm' and confirmation then confirmation(ui, ev); return end
        if ev.ev == 'input' and ev.key == 'filter' and not model.loading then
            query = ev.value
            ui.classes('clear', query == '' and 'adj-hidden' or 'adj-button adj-clear')
            ui.remove('results')
            results(ui)
            return
        end
        if ev.ev ~= 'click' then return end
        local action = rows[ev.key] or controls[ev.key]
        if action then action(ui)
        elseif (ev.key == 'close' or ev.key == 'dock') and #replies > 0 then
            controls.batch(ui)
        elseif ev.key == 'close' or (not model.loading and (ev.key == 'refresh' or ev.key == 'dock')) then ui.send(ev.key, 'click', '') end
    end,
}
