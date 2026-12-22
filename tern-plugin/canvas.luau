local graph = require('graph')
local drawing = require('drawing')
local W, H = drawing.w, drawing.h

return function(ui, api, model, start)
    local g = graph(model, api)
    local el = api.el
    local view = { x = 0, y = 0, scale = 1, width = 980, height = 530 }
    local actions, selection = {}, {}
    local drag, hover, box, tap, picking, choosing, results, waiting
    local function button(u, key, parent, label, class, action, glyph)
        actions[key] = action
        return api.button(u, key, parent, label, 'adj-button ' .. class, nil, glyph)
    end
    local function paint(u)
        drawing.paint(u, g, api, view, selection, hover, box)
    end
    local function cancelTap(u)
        if tap then u.cancel(tap.timer); tap = nil end
    end
    local function selected()
        local list = {}
        for _, n in ipairs(g.nodes) do if selection[n] then table.insert(list, n) end end
        return list
    end
    local function status(u)
        local count = #selected()
        local note = g.note or ('已展开 ' .. (#g.nodes - #g.pins) .. ' 张 · 按明确引用连接')
        if #g.pins > 0 then note ..= ' · ' .. #g.pins .. ' 张共享知识仅作对照' end
        u.text('mapSummary', count > 0 and '已选 ' .. count .. ' 张' or note)
        u.text('mapZoomLabel', math.round(view.scale * 100) .. '%')
        u.text('mapPage', g.page .. ' / ' .. g.pages)
        u.classes('mapPaging', g.pages > 1 and 'adj-row adj-map-paging' or 'adj-hidden')
        u.classes('mapClear', count > 0 and 'adj-button adj-map-clear' or 'adj-hidden')
        u.classes('mapQuote', count > 0 and 'adj-button adj-primary adj-map-quote' or 'adj-hidden')
        u.classes('mapHelp', count == 0 and 'adj-map-help' or 'adj-hidden')
        for _, mode in ipairs({ 'overview', 'focus', 'history' }) do
            u.classes('map' .. mode, 'adj-button adj-map-switch adj-map-' .. mode .. (mode == g.mode and ' adj-active' or ''))
        end
        local note = g.root and api.title(g.root.kind, g.root.item) or '项目全景'
        u.text('mapOriginLabel', api.shorten(note, 25))
        u.attr('mapOrigin', 'title', '定位：' .. note)
    end
    local function fit(u)
        local left, top, right, bottom = math.huge, math.huge, -math.huge, -math.huge
        for _, n in ipairs(g.nodes) do
            left, right = math.min(left, n.x), math.max(right, n.x)
            top, bottom = math.min(top, n.y), math.max(bottom, n.y)
        end
        if #g.nodes > 0 then
            view.scale = math.min(1.08, (view.width - 40) / (right - left + W), (view.height - 28) / (bottom - top + H))
            view.x, view.y = -(left + right) / 2 * view.scale, -(top + bottom) / 2 * view.scale
        end
        hover, drag, box = nil, nil, nil
        status(u)
        paint(u)
    end
    local function zoom(u, factor, x, y)
        local scale = math.clamp(view.scale * factor, .12, 2.4)
        local ratio = scale / view.scale
        view.x, view.y = x + (view.x - x) * ratio, y + (view.y - y) * ratio
        view.scale = scale
        u.text('mapZoomLabel', math.round(scale * 100) .. '%')
        paint(u)
    end
    local function dismiss(u)
        if not results then return end
        u.remove('mapMatches')
        results = nil
    end
    local function show(u, mode, n, page)
        cancelTap(u)
        dismiss(u)
        selection = {}
        if mode ~= 'overview' then n = n or g.root or g.first end
        if not n then mode = 'overview' end
        g.show(mode, n, page)
        fit(u)
    end
    local function branchChanged(u)
        for n in pairs(selection) do if not g.visible[n] then selection[n] = nil end end
        fit(u)
    end
    local function go(u, n)
        if n and n.kind == 'knowledge' then
            if not g.visible[n] then g.pin(n) end
            branchChanged(u)
        else
            show(u, n and 'focus' or 'overview', n)
        end
    end
    local function closeFinder(u)
        dismiss(u)
        choosing = false
        u.field('mapQuery', '')
        u.attr('mapQuery', 'placeholder', '搜索卡片或编号')
    end
    local function choose(u, n)
        if choosing then g.pin(n); branchChanged(u) else go(u, n) end
        closeFinder(u)
    end
    local function find(u, text)
        dismiss(u)
        if text == '' and not choosing then return end
        local list = g.search(text, choosing)
        results = list
        local holder = el(u, 'mapMatches', 'mapFinder', 'adj-map-matches')
        if #list == 0 then
            el(u, 'mapNone', holder, 'adj-hint', choosing and (model.knowledgeError or '没有匹配的共享知识。目录：' .. (model.knowledgeDir or '~/.adjutant/knowledge')) or '没有匹配的项目卡片')
            return
        end
        local index = 1
        local function batch(v)
            if index > 1 then v.remove('mapMore') end
            local last = math.min(index + 11, #list)
            for i = index, last do
                local n = list[i]
                local label = api.groups[n.kind].label .. ' · ' .. api.shorten(api.title(n.kind, n.item), 42)
                if choosing then label = (g.visible[n] and '移出 ' or '带入 ') .. label end
                api.button(v, 'match' .. i, holder, label, 'adj-button adj-map-match')
            end
            index = last + 1
            if index <= #list then button(v, 'mapMore', holder, '更多结果', 'adj-load', batch) end
        end
        batch(u)
    end
    local function shared(u)
        waiting = false
        u.text('mapKnowledgeLabel', '共享知识')
        choosing = true
        u.field('mapQuery', '')
        u.attr('mapQuery', 'placeholder', '筛选知识，点选带入或移出')
        find(u, '')
        u.focus('mapQuery')
    end

    local finder = el(ui, 'mapFinder', 'tools', 'adj-row adj-search adj-map-finder')
    api.icon(ui, finder, 'search')
    el(ui, 'mapQuery', finder, 'adj-filter adj-map-query', nil, 'input')
    ui.attr('mapQuery', 'placeholder', '搜索卡片或编号')
    ui.bind('mapQuery', 'input')
    ui.bind('mapQuery', 'submit')
    ui.debounce('mapQuery', 80)
    ui.shortcut('mapQuery', 'escape', 'exitFind')
    button(ui, 'mapDismiss', finder, nil, 'adj-clear adj-map-dismiss', closeFinder, 'x')
    ui.attr('mapDismiss', 'aria-label', '清除搜索')
    button(ui, 'mapKnowledge', 'tools', '共享知识', 'adj-map-knowledge', function(u)
        if choosing then closeFinder(u); return end
        if waiting then return end
        if model.knowledge then shared(u); return end
        waiting = true
        u.text('mapKnowledgeLabel', '读取中…')
        u.send('mapKnowledge', 'click', '')
    end, 'plus')

    local stage = el(ui, 'mapStage', 'main', 'adj-map-stage')
    local frame = el(ui, 'mapFrame', stage, 'adj-map-frame')
    el(ui, 'mapPlane', frame, 'adj-map-plane')
    ui.bind(frame, 'pointerdown')
    ui.bind(frame, 'wheel')
    for _, event in ipairs({ 'pointerdown', 'pointerup', 'pointermove', 'pointercancel', 'wheel' }) do ui.bind('mapPlane', event) end
    local top = el(ui, 'mapTop', stage, 'adj-row adj-map-top')
    local modes = el(ui, 'mapModes', top, 'adj-row adj-map-modes')
    for i, mode in ipairs({ 'overview', 'focus', 'history' }) do
        local labels = { '项目全景', '关联探索', '决策演进' }
        button(ui, 'map' .. mode, modes, labels[i], 'adj-map-switch', function(u)
            local n = selected()[1]
            if n and n.kind == 'knowledge' then n = nil end
            if mode ~= 'overview' then n = n or g.root end
            show(u, mode, mode ~= 'overview' and n or nil)
        end)
    end
    local page = el(ui, 'mapPaging', top, 'adj-row adj-map-paging')
    button(ui, 'mapPrev', page, '‹', 'adj-map-prev', function(u) show(u, g.mode, g.root, g.page == 1 and g.pages or g.page - 1) end)
    el(ui, 'mapPage', page, 'adj-map-page')
    button(ui, 'mapNext', page, '›', 'adj-map-next', function(u) show(u, g.mode, g.root, g.page % g.pages + 1) end)
    el(ui, 'mapTopSpace', top, 'adj-grow')
    button(ui, 'mapPick', top, '框选', 'adj-map-pick', function(u)
        picking = not picking
        u.classes('mapPick', 'adj-button adj-map-pick' .. (picking and ' adj-active' or ''))
        u.classes('mapPlane', picking and 'adj-map-plane adj-map-selecting' or 'adj-map-plane')
        u.text('mapHelp', picking and '拖出选框或逐张点选 · 再点框选退出' or '单击阅读 · 双击聚焦 · Shift 框选')
    end)
    button(ui, 'mapReset', top, '自动布局', 'adj-map-reset', function(u)
        for key in pairs(model.positions) do if key:sub(1, #g.prefix) == g.prefix then model.positions[key] = nil end end
        u.send('mapReset', 'click', g.prefix)
        g.arrange()
        fit(u)
    end, 'repeat')
    local bottom = el(ui, 'mapBottom', stage, 'adj-row adj-map-bottom')
    local controls = el(ui, 'mapControls', bottom, 'adj-row adj-map-controls')
    button(ui, 'mapMinus', controls, '−', 'adj-map-minus', function(u) zoom(u, 1 / 1.2, 0, 0) end)
    button(ui, 'mapZoom', controls, '100%', 'adj-map-zoom', function(u) zoom(u, 1 / view.scale, 0, 0) end)
    button(ui, 'mapPlus', controls, '＋', 'adj-map-plus', function(u) zoom(u, 1.2, 0, 0) end)
    button(ui, 'mapFit', controls, '适应画布', 'adj-map-fit', fit)
    button(ui, 'mapOrigin', bottom, '定位', 'adj-map-origin', function(u)
        if not g.root then fit(u); return end
        view.x, view.y, view.scale = -g.root.x, -g.root.y, 1
        status(u)
        paint(u)
    end, 'compass')
    local bar = el(ui, 'mapBar', 'main', 'adj-row adj-map-bar')
    el(ui, 'mapSummary', bar, 'adj-map-summary adj-grow')
    el(ui, 'mapHelp', bar, 'adj-map-help', '单击阅读 · 双击聚焦 · Shift 框选')
    button(ui, 'mapClear', bar, '取消选择', 'adj-map-clear', function(u) selection = {}; status(u); paint(u) end)
    button(ui, 'mapQuote', bar, '引用所选', 'adj-primary adj-map-quote', function(u) api.bundle(u, selected()) end, 'message')

    local function place(u, n)
        local key = g.prefix .. n.key
        local x, y = math.round(n.x), math.round(n.y)
        model.positions[key] = { x, y }
        u.send('mapMove', 'click', x .. ' ' .. y .. ' ' .. key)
    end
    local function press(u, n, x, y, multi)
        if not n then return end
        if multi or picking or (x > W - 41 and y < 36) then
            selection[n] = not selection[n] or nil
            status(u)
            paint(u)
        elseif y >= H - 34 and x > W - 70 then
            if n.kind == 'knowledge' then g.pin(n); branchChanged(u)
            else show(u, g.root == n and g.mode == 'focus' and 'history' or 'focus', n) end
        elseif y >= H - 34 and x < 100 and n.hidden > 0 and g.mode ~= 'history' then
            g.expand(n)
            branchChanged(u)
        elseif y >= H - 34 and x >= 100 and x <= 180 and n.open then
            g.collapse(n)
            branchChanged(u)
        elseif tap and tap.node == n then
            cancelTap(u)
            if n.kind == 'knowledge' then api.read(u, n) else go(u, n) end
        else
            cancelTap(u)
            tap = { node = n, timer = u.after(260, function(v)
                tap = nil
                api.read(v, n)
            end, 'mapPlane') }
        end
    end
    -- Tern transforms hits but reports offsets in screen pixels. The same press
    -- bubbles from the scaled plane to its unscaled frame. Their centers coincide.
    local contact, ratio = nil, 1
    local function pointer(u, ev)
        if ev.ev == 'pointerdown' or ev.ev == 'wheel' then
            if ev.key == 'mapPlane' then contact = ev; return end
            if ev.target ~= 'mapPlane' then return end
            ratio = 1 + (contact.x - ev.x) / drawing.cx
            ev, contact = contact, nil
        end
        local px, py = ev.x / ratio - drawing.cx, ev.y / ratio - drawing.cy
        local x, y = (px - view.x) / view.scale, (py - view.y) / view.scale
        if ev.ev == 'wheel' then
            if not drag and ev.dy ~= 0 then zoom(u, ev.dy > 0 and 1 / 1.12 or 1.12, px, py) end
            return
        end
        if ev.ev == 'pointercancel' then
            if drag and drag.n then drag.n.x, drag.n.y = drag.ox, drag.oy end
            drag, box = nil, nil
            paint(u)
            return
        end
        local n = g.nodes[tonumber(ev.value)]
        if ev.ev == 'pointerdown' then
            if ev.button == 'secondary' then return end
            if results then closeFinder(u); return end
            if tap and tap.node ~= n then cancelTap(u) end
            drag = { n = n, x = px, y = py, wx = x, wy = y, multi = ev.shift or ev.primary,
                ox = n and n.x or view.x, oy = n and n.y or view.y }
            return
        end
        if not drag then
            if ev.ev == 'pointermove' and hover ~= n then hover = n; paint(u) end
            return
        end
        local d = drag
        local dx, dy = px - d.x, py - d.y
        if not d.moved and dx * dx + dy * dy >= 16 then d.moved = true; cancelTap(u) end
        if d.moved then
            if d.n then
                d.n.x, d.n.y = d.ox + dx / view.scale, d.oy + dy / view.scale
            elseif d.multi or picking then
                box = { x = math.min(d.wx, x), y = math.min(d.wy, y), w = math.abs(d.wx - x), h = math.abs(d.wy - y) }
            else
                view.x, view.y = d.ox + dx, d.oy + dy
            end
        end
        if ev.ev == 'pointerup' then
            drag = nil
            if not d.moved then
                if d.n then press(u, d.n, x - d.n.x + W / 2, y - d.n.y + H / 2, d.multi) end
                return
            end
            if box then
                if not d.multi then selection = {} end
                for _, card in ipairs(g.nodes) do
                    if card.x + W / 2 >= box.x and card.x - W / 2 <= box.x + box.w and card.y + H / 2 >= box.y and card.y - H / 2 <= box.y + box.h then
                        selection[card] = true
                    end
                end
                box = nil
                status(u)
            elseif d.n then place(u, d.n) end
        end
        if d.moved then paint(u) end
    end

    local target = g.find(start)
    if target and target.kind == 'knowledge' then table.insert(g.pins, target); target = nil end
    show(ui, target and 'focus' or 'overview', target)
    return {
        go = function(u, key) go(u, g.find(key)) end,
        shared = shared,
        event = function(u, ev)
            if ev.key == 'mapPlane' or ev.key == 'mapFrame' then pointer(u, ev); return true end
            if ev.key == 'mapQuery' then
                if ev.ev == 'input' then
                    -- Keep the field's model current so a subsequent clear reaches the native editor.
                    u.field('mapQuery', ev.value)
                    find(u, ev.value)
                elseif ev.ev == 'shortcut' then closeFinder(u)
                elseif ev.ev == 'submit' then
                    local match = g.search(ev.value, choosing)[1]
                    if match then choose(u, match) end
                end
                return true
            end
            if ev.ev ~= 'click' then return false end
            cancelTap(u)
            local i = tonumber(ev.key:match('^match(%d+)$'))
            if results and i and results[i] then choose(u, results[i]); return true end
            if actions[ev.key] then
                if ev.key ~= 'mapMore' and ev.key ~= 'mapKnowledge' then closeFinder(u) end
                actions[ev.key](u)
                return true
            end
            return false
        end,
    }
end
