local recaps = require('./recaps')
local mountId = 'resume'
local current

local function target(cx)
    local id = cx.session:focused()
    if not id then return nil, nil, '没有活动窗格。' end
    if cx.hosts:current().kind ~= 'local' then return id, nil, '暂不读取远程项目。' end
    local pane = cx.session:pane(id)
    local cwd = pane and pane.cwd
    if not cwd or not (cwd:match('^%a:[/\\]') or cwd:match('^/[^/]')) then
        return id, nil, '当前窗格没有可用的本地工作目录。'
    end
    if cwd:match('^%a:') then cwd = cwd:gsub('\\', '/') end
    cwd = cwd:gsub('/+$', '')
    if cwd:match('^%a:$') then return id, nil, '请先进入项目目录。' end
    return id, cwd
end

local function clip(s, limit)
    if type(s) ~= 'string' then return nil end
    local text = s:gsub('%s+', ' '):gsub('^ ', ''):gsub(' $', '')
    if text == '' then return nil end
    local cut = utf8.offset(text, limit + 1)
    return cut and text:sub(1, cut - 1) .. '…' or text
end

local function excerpt(cx, pane)
    local sel = cx.session:selection(pane, { max_chars = 1200 })
    if sel and sel.source and sel.source.chat then
        for _, range in ipairs(sel.source.ranges) do
            if range.thought then return nil end
        end
        return { label = '当前选文', text = clip(sel.text, 260) }
    end
    for _, agent in ipairs(cx.agents:list()) do
        if agent.pane == pane then
            local msg = clip(agent.last_message, 220)
            if msg then return { label = '当前会话摘录', text = msg } end
            break
        end
    end
    return nil
end

local function snapshot(cx, sidebar)
    local pane, cwd, reason = target(cx)
    local m = { cwd = cwd, pane = pane, sidebar = sidebar, notice = reason, loading = cwd ~= nil }
    m.canDock = cx.settings:get('tabs') == 'Vertical'
    if cwd then
        m.project = cwd:match('([^/]+)$') or cwd
    end
    return m
end

local function close()
    current = nil
    tern.ui.unmount(mountId)
end

local function matches(cx, model)
    if current ~= model then return false end
    local pane, cwd = target(cx)
    return pane == model.pane and cwd == model.cwd
end

-- Only manual offsets, scoped to the actual record directory rather than the tab name.
local function positionKey(model)
    return 'canvas:' .. tern.sha256(model.files.dir)
end

local function storePosition(cx, model, key, value)
    if not model.files or model.positionError then
        cx:toast('warning', '无法读取本地布局，未覆盖已保存的位置。')
        return
    end
    local positions = model.positions
    if key == 'mapReset' then
        for id in pairs(positions) do
            if id:sub(1, #value) == value then positions[id] = nil end
        end
    else
        local x, y, id = value:match('^(%-?%d+) (%-?%d+) (.+)$')
        positions[id] = { tonumber(x), tonumber(y) }
    end
    local ok = pcall(tern.kv.set, positionKey(model), positions)
    if not ok then cx:toast('warning', '本次移动仅在当前窗口生效，未能保存布局。') end
end

local function load(cx, shared)
    local model = current
    if not model.cwd then return end
    local op = shared and 'knowledge' or 'project'
    cx.hosts:send('local', { op = op, cwd = model.cwd }):next(function(data, err, fresh)
        if not matches(fresh, model) then return end
        if data and data.cancelled then return end
        local failure = err or (data and data.error)
        if shared == 'canvas' then
            if model.page then return end
            local patch = failure and { knowledge = {}, knowledgeError = '读取失败：' .. tostring(failure) } or data
            patch.canvasKnowledge = true
            model.knowledge = patch.knowledge
            tern.ui.update(mountId, patch)
            return
        end
        if shared and model.page ~= 'knowledge' then return end
        model.loading = false
        if failure then
            if shared then
                model.knowledge, model.knowledgeError = {}, '读取失败：' .. tostring(failure)
            else
                model.notice = '读取失败：' .. tostring(failure)
            end
        else
            for k, v in pairs(data) do model[k] = v end
            if not shared and model.files then
                local ok, saved = pcall(tern.kv.get, positionKey(model))
                model.positions = ok and saved or {}
                model.positionError = not ok
            end
        end
        tern.ui.update(mountId, model)
    end)
end

local function refresh(cx)
    current = snapshot(cx, current.sidebar)
    tern.ui.update(mountId, current)
    load(cx)
end

local function loadKnowledge(cx)
    current.page, current.loading = 'knowledge', true
    current.knowledge, current.knowledgeError = nil, nil
    tern.ui.update(mountId, current)
    load(cx, true)
end

-- Only this boundary knows paths. The UI supplies choices, never a directory or command.
local function review(cx, scope, action, value, card)
    local model = current
    local user = scope == 'user'
    local home = tern.getenv('USERPROFILE') or tern.getenv('HOME')
    if user and not home then cx:toast('warning', '找不到用户目录。'); return end
    if not user and not model.files then return end
    local root = user and home .. '/.adjutant' or model.files.dir
    local request = { root = root, scope = scope, op = action }
    if not user then request.projectRoot = model.projectRoot end
    if action == 'cardPreview' then
        request.card = card
    elseif action ~= 'preview' then
        if model.page ~= 'review' or not model.review or not model.review.token or model.reviewScope ~= scope then return end
        request.token, request.confirmed = model.review.token, true
        if action == 'cardApply' then
            if not model.reviewCard or not model.review.item or model.review.item.blocked then return end
            request.card = model.reviewCard
        elseif action == 'archive' then request.ids = value:split(',') else request.volume = value end
    end
    model.reviewCard = request.card
    model.reviewScope, model.page, model.review = scope, 'review', nil
    model.loading = true
    tern.ui.update(mountId, model)
    local function finish(data, fresh)
        if action == 'cardApply' and data.message then
            fresh:toast('success', data.message)
            if user then loadKnowledge(fresh) else refresh(fresh) end
            return
        end
        model.loading, model.review = false, data
        tern.ui.update(mountId, model)
    end
    if user and not tern.fs.exists(root) then
        finish({ candidates = {}, volumes = {}, message = '还没有建立用户知识库。' })
        return
    end
    model.reviewSerial = (model.reviewSerial or 0) + 1
    local serial = model.reviewSerial
    local ok = pcall(tern.process.run, { 'node', tern.plugin.dir .. '/archive.mjs' },
        { stdin = tern.json.encode(request), cwd = tern.plugin.dir }, function(result, fresh)
            if not matches(fresh, model) or model.page ~= 'review' or model.reviewSerial ~= serial then return end
            local valid, data = pcall(tern.json.decode, result.stdout)
            if not valid or type(data) ~= 'table' then
                finish({ error = '归档工具未返回结果。' .. (result.stderr or ''):sub(1, 250) })
            else
                finish(data, fresh)
            end
        end)
    if not ok then finish({ error = '归档审阅需要本机安装 Node.js 18 或更高版本。' }) end
end

local function cardReview(cx, key, value)
    local kind, source = value:match('^(%a+):(.+)$')
    local user = kind == 'knowledge'
    local role = ({ lines = 'state', needs = 'direction', questions = 'direction', history = 'history' })[kind]
    if not role and not user and kind ~= 'tasks' then return end
    for _, item in ipairs(current[kind] or {}) do
        if item.source == source and not item.issue then
            local card = {
                kind = kind, source = item.path or source,
                digest = item.digest or current.digests[role],
                action = key == 'cardDelete' and 'delete' or 'archive',
            }
            review(cx, user and 'user' or 'project', 'cardPreview', nil, card)
            return
        end
    end
    cx:toast('warning', '卡片已变化，请刷新后重试。')
end

local function loadRecaps(cx)
    local model = current
    model.page, model.hint = 'recap', '正在读取此目录的本机摘要…'
    model.excerpt = excerpt(cx, model.pane)
    tern.ui.update(mountId, model)
    recaps(cx, model.cwd, function(fresh, rows, hint)
        -- A query may finish after a switch, a refresh, or even a close/reopen.
        if not matches(fresh, model) or model.page ~= 'recap' then return end
        model.recaps, model.hint = rows, hint
        tern.ui.update(mountId, model)
    end)
end

-- Only edit a live chat composer, never type record text into a terminal.
local function composer(cx, pane)
    local found = false
    for _, agent in ipairs(cx.agents:list()) do
        if agent.pane == pane then
            found = agent.state ~= 'exited' and agent.state ~= 'waiting_input'
            break
        end
    end
    if not found then return nil end
    -- A root-scoped read returns the requested subtree as `main`, not `dock`.
    local surface = cx.session:surface(pane, { root = 'dock', max_chars = 64000 })
    local function visit(node, composing)
        local p = node.p or {}
        if p.ask or p.readonly or p.mode then return nil end
        local inside = composing or p.composerPart == 'composer' or p.role == 'omp.editor'
        if node.k == 'editor' and inside and p.sendable then
            return node.id, p.text or ''
        end
        if node.c then
            for _, child in ipairs(node.c) do
                local id, text = visit(child, inside)
                if id then return id, text end
            end
        end
    end
    if surface and surface.main and surface.main.id == 'dock' then
        local id, text = visit(surface.main, false)
        return id, text, surface.surface.id
    end
end

local function utf16Length(text)
    local length = 0
    for _, code in utf8.codes(text) do length += code > 65535 and 2 or 1 end
    return length
end

local pending
local function insertReply(cx, message)
    if pending then tern.ui.update(mountId, { replyResult = 'busy' }); return end
    local model = current
    local id, before, surface = composer(cx, model.pane)
    if not id then
        cx:toast('info', '当前没有可编辑的对话草稿，请使用「复制回复」。')
        tern.ui.update(mountId, { replyResult = 'unavailable' })
        return
    end
    local added = before == '' and message or '\n\n' .. message
    local length = utf16Length(before)
    cx.session:event(model.pane, {
        ev = 'edit', sf = surface, id = id, from = length, to = length, len = length,
        cursor = length + utf16Length(added), text = added,
    })
    pending = tern.timer(350, function(fresh)
        pending = nil
        if not matches(fresh, model) then return end
        local now, text, currentSurface = composer(fresh, model.pane)
        if currentSurface == surface and now == id and text == before .. added then
            tern.ui.update(mountId, { replyResult = 'ok' })
            fresh:toast('success', '已追加到对话草稿，尚未发送。')
        else
            tern.ui.update(mountId, { replyResult = 'unverified' })
            fresh:toast('warning', '未确认写入，请先核对草稿。回复仍在面板里。')
        end
    end)
end

local function open(cx, sidebar, existing)
    current = existing or snapshot(cx, sidebar)
    if sidebar and not current.canDock then
        cx:toast('info', '侧栏需要垂直标签页，已改用浮窗。')
        sidebar, current.sidebar = false, false
    end
    tern.ui.mount(mountId, {
        slot = sidebar and 'sidebar.panel' or 'overlay.modal',
        model = current,
        closed = function(_, err)
            current = nil
            if err then tern.log.error(err) end
        end,
        event = function(ev, fresh)
            if not current or ev.ev ~= 'click' then return end
            if ev.key == 'close' then close(); return end
            if not matches(fresh, current) then refresh(fresh); return end
            if ev.key == 'mapMove' or ev.key == 'mapReset' then
                storePosition(fresh, current, ev.key, ev.value)
            elseif ev.key == 'mapKnowledge' and current.files then
                load(fresh, 'canvas')
            elseif ev.key == 'showCanvas' and current.files then
                local model = current
                model.page, model.canvasStart = nil, ev.value
                if model.sidebar then
                    close()
                    model.sidebar = false
                    open(fresh, false, model)
                else
                    tern.ui.update(mountId, model)
                end
                model.canvasStart = nil
            elseif ev.key == 'insert' then
                insertReply(fresh, ev.value)
            elseif ev.key == 'copy' then
                fresh:copy(ev.value)
                fresh:toast('success', '已复制引用和回复，尚未发送。')
            elseif ev.key == 'refresh' or ev.key == 'overview' then
                if ev.key == 'refresh' and current.page == 'recap' then
                    loadRecaps(fresh)
                elseif ev.key == 'refresh' and current.page == 'knowledge' then
                    loadKnowledge(fresh)
                elseif ev.key == 'refresh' and current.page == 'review' then
                    review(fresh, current.reviewScope, 'preview')
                else
                    refresh(fresh)
                end
            elseif (ev.key == 'cardArchive' or ev.key == 'cardDelete') and not current.loading then
                cardReview(fresh, ev.key, ev.value)
            elseif ev.key == 'cardApply' and current.page == 'review' then
                review(fresh, current.reviewScope, 'cardApply')
            elseif ev.key == 'review' and current.cwd then
                review(fresh, ev.value == 'user' and 'user' or 'project', 'preview')
            elseif (ev.key == 'archive' or ev.key == 'restore') and current.page == 'review' then
                review(fresh, current.reviewScope, ev.key, ev.value)
            elseif ev.key == 'knowledge' and current.cwd then
                loadKnowledge(fresh)
            elseif ev.key == 'recap' and current.files then
                loadRecaps(fresh)
            elseif ev.key == 'dock' then
                local dock = not current.sidebar
                close()
                open(fresh, dock)
            end
        end,
    })
    if not existing then load(cx) end
end

tern.command({
    id = 'toggle', title = 'Adjutant · 我们在哪', icon = 'compass', keys = { 'ctrl+alt+r' },
    run = function(cx)
        if current then close() else open(cx, false) end
    end,
})

tern.command({
    id = 'sidebar', title = 'Adjutant · 项目侧栏', icon = 'sidebar',
    run = function(cx)
        local wasDocked = current and current.sidebar
        if current then close() end
        if not wasDocked then open(cx, true) end
    end,
})

local function follow(_, cx)
    if current and not matches(cx, current) then refresh(cx) end
end
tern.on('focus', follow)
tern.on('cwd', follow)
tern.on('agent_finished', function(ev, cx)
    if current and not pending and ev.pane == current.pane and not current.page then refresh(cx) end
end)
tern.on('pane_closed', function(ev)
    if current and current.pane == ev.pane then close() end
end)
