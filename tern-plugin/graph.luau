-- Nodes are views over the current snapshot. An edge always comes from records.related.
local DX, DY, PAGE = 318, 176, 3
local kinds = { 'lines', 'tasks', 'needs', 'history', 'questions' }

return function(model, api)
    local graph = { mode = 'overview', page = 1, pins = {}, nodes = {} }
    local cache, branches = {}, {}
    local function node(kind, item)
        if not item or item.issue then return end
        if not cache[item] then
            cache[item] = { item = item, kind = kind, key = api.key(kind, item), code = api.code(kind, item) }
        end
        return cache[item]
    end
    local function neighbors(n)
        if not n.links then
            n.links = {}
            for _, ref in ipairs(n.item.related or {}) do
                local peer = node(ref.kind, model[ref.kind][ref.index])
                if peer then table.insert(n.links, peer) end
            end
        end
        return n.links
    end
    local function first()
        for _, kind in ipairs(kinds) do
            for _, item in ipairs(model[kind]) do
                if not item.issue then return node(kind, item) end
            end
        end
    end
    graph.first = first()

    function graph.search(text, shared)
        local exact, titles, matches = {}, {}, {}
        local q = text:lower():gsub('^%s+', ''):gsub('%s+$', '')
        for _, kind in ipairs(shared and { 'knowledge' } or kinds) do
            for _, item in ipairs(model[kind] or {}) do
                if item.issue then continue end
                local into
                if q ~= '' and item.id and (q == item.id:lower() or q == '#' .. item.id) then into = exact
                elseif q == '' or item.title:lower():find(q, 1, true) then into = titles
                elseif api.matches(item, q) then into = matches end
                if into then table.insert(into, node(kind, item)) end
            end
        end
        for _, n in ipairs(titles) do table.insert(exact, n) end
        for _, n in ipairs(matches) do table.insert(exact, n) end
        return exact
    end

    function graph.find(key)
        if not key then return end
        local kind = key:match('^([^:]+):')
        for _, item in ipairs(model[kind] or {}) do
            if api.key(kind, item) == key then return node(kind, item) end
        end
    end

    -- Work lines get equal space. Take one related card per line before filling a column.
    local function linked(roots, kind)
        local result, used = {}, {}
        for _ = 1, PAGE do
            local before = #result
            for _, n in ipairs(roots) do
                for _, peer in ipairs(neighbors(n)) do
                    if peer.kind == kind and not used[peer] then
                        table.insert(result, peer)
                        used[peer] = true
                        if #result == PAGE then return result end
                        break
                    end
                end
            end
            if #result == before then break end
        end
        if #result == 0 then
            for _, item in ipairs(model[kind]) do
                if not item.issue then table.insert(result, node(kind, item)) end
                if #result == PAGE then break end
            end
        end
        return result
    end

    local function decisions(root)
        local found, records = {}, {}
        local function add(h, via)
            if h == root or found[h] then return end
            found[h] = true
            table.insert(records, { card = h, via = via })
        end
        for _, peer in ipairs(neighbors(root)) do
            if peer.kind == 'history' then add(peer) end
        end
        -- Never interpret shared dates, matching words or the order of IDs as causation.
        for _, peer in ipairs(neighbors(root)) do
            if peer.kind == 'needs' then
                for _, related in ipairs(neighbors(peer)) do
                    if related.kind == 'history' then add(related, peer) end
                end
            end
        end
        table.sort(records, function(a, b)
            local x, y = a.card.item, b.card.item
            if x.date ~= y.date then return (x.date or '9999') < (y.date or '9999') end
            return (tonumber((x.id or ''):match('%d+')) or 0) < (tonumber((y.id or ''):match('%d+')) or 0)
        end)
        return records
    end

    local function slice(list)
        graph.pages = math.max(1, math.ceil(#list / PAGE))
        local part = {}
        for i = (graph.page - 1) * PAGE + 1, math.min(graph.page * PAGE, #list) do table.insert(part, list[i]) end
        return part
    end

    function graph.arrange()
        local nodes, visible, edges = {}, {}, {}
        graph.nodes, graph.edges, graph.visible = nodes, edges, visible
        graph.pages, graph.note = 1, nil
        local root = graph.root
        graph.prefix = graph.mode .. '/' .. (root and root.key or '') .. '/' .. graph.page .. '|'
        local function put(n, x, y, via)
            if visible[n] then return end
            local saved = model.positions[graph.prefix .. n.key]
            if saved then x, y = saved[1], saved[2] end
            n.x, n.y, n.via, n.open, n.art = x, y, via, false, nil
            table.insert(nodes, n)
            visible[n] = #nodes
        end
        local function column(list, col)
            for i, n in ipairs(list) do put(n, col * DX, (i - (#list + 1) / 2) * DY) end
        end
        if not graph.first then
            graph.note = '暂无可展示的项目记录'
        elseif graph.mode == 'overview' then
            local main = {}
            for _, item in ipairs(model[graph.first.kind]) do
                if not item.issue then table.insert(main, node(graph.first.kind, item)) end
            end
            local roots = slice(main)
            column(roots, 0)
            if graph.first.kind ~= 'tasks' then column(linked(roots, 'tasks'), -1) end
            if graph.first.kind ~= 'needs' then column(linked(roots, 'needs'), 1) end
            local label = graph.first.kind == 'lines' and ' 条工作线' or ' 张' .. api.groups[graph.first.kind].label .. '卡'
            graph.note = #main .. label .. ' · 悬停查看关联，连线仅表示有引用'
        elseif graph.mode == 'history' then
            local records = decisions(root)
            local events = slice(records)
            local offset = #events > 0 and .55 or 0
            for _, event in ipairs(events) do
                if event.via then offset = 1; break end
            end
            put(root, -offset * DX, 0)
            -- Reserve the entire row for a direct reference so it never appears
            -- to pass through an unrelated requirement in the middle column.
            for i, event in ipairs(events) do
                local y = (i - (#events + 1) / 2) * DY
                if event.via then put(event.via, 0, y, root) end
                put(event.card, offset * DX, y, event.via or root)
            end
            graph.note = #records == 0 and '此卡没有直接或经需求关联的历史' or
                #records .. ' 条关联历史 · 右列从早到晚，未注明日期的排在最后'
        else
            put(root, 0, 0)
            local left, right = {}, {}
            if not graph.collapsed then
                for _, peer in ipairs(neighbors(root)) do
                    local evidence = peer.kind == 'needs' or peer.kind == 'history'
                    local side = evidence and left or right
                    if #side < PAGE then table.insert(side, peer) end
                end
            end
            column(left, -1)
            column(right, 1)
            if #neighbors(root) == 0 then graph.note = '没有找到明确指向其他卡片的引用' end
        end
        -- Replay only branches that still have a visible origin. Cycles and shared peers
        -- use a single card, and collapsing a branch leaves other paths intact.
        local retained = {}
        for _, branch in ipairs(branches) do
            local from = branch.from
            if not visible[from] then continue end
            table.insert(retained, branch)
            from.open = true
            local count = 0
            for _, peer in ipairs(neighbors(from)) do
                if visible[peer] then continue end
                local x = from.x + (from.x < 0 and -DX or DX)
                local y = from.y
                local offset = 0
                while true do
                    local occupied = false
                    for _, other in ipairs(nodes) do
                        if math.abs(other.x - x) < DX - 18 and math.abs(other.y - y) < DY - 10 then occupied = true; break end
                    end
                    if not occupied then break end
                    offset += 1
                    y = from.y + math.ceil(offset / 2) * (offset % 2 == 1 and DY or -DY)
                end
                put(peer, x, y, from)
                count += 1
                if count == branch.limit then break end
            end
        end
        branches = retained
        local bottom = -DY
        for _, n in ipairs(nodes) do bottom = math.max(bottom, n.y) end
        for i, pin in ipairs(graph.pins) do
            put(pin, ((i - 1) % PAGE - math.min(#graph.pins - 1, 2) / 2) * DX, bottom + math.ceil(i / PAGE) * DY)
        end
        for i, n in ipairs(nodes) do
            n.hidden = 0
            for _, peer in ipairs(neighbors(n)) do
                local j = visible[peer]
                if not j then n.hidden += 1
                elseif i < j then table.insert(edges, { n, peer }) end
            end
            if n == root and graph.mode == 'focus' and not graph.collapsed and #n.links > 0 then n.open = true end
        end
    end

    function graph.show(mode, root, page)
        graph.mode, graph.root, graph.page = mode, root, page or 1
        graph.collapsed, branches = false, {}
        graph.arrange()
    end
    function graph.expand(n)
        if n == graph.root and graph.collapsed then graph.collapsed = false
        else
            local found
            for _, branch in ipairs(branches) do if branch.from == n then found = branch; break end end
            if found then found.limit += PAGE else table.insert(branches, { from = n, limit = PAGE }) end
        end
        graph.arrange()
    end
    function graph.collapse(n)
        if n == graph.root and graph.mode == 'focus' then graph.collapsed = true end
        for i, branch in ipairs(branches) do
            if branch.from == n then table.remove(branches, i); break end
        end
        graph.arrange()
    end
    function graph.pin(n)
        local i = table.find(graph.pins, n)
        if i then table.remove(graph.pins, i) else table.insert(graph.pins, n) end
        graph.arrange()
    end
    return graph
end
