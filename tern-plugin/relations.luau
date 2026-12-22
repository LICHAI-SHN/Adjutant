-- Resolve only identifiers and paths in the current snapshot. No file reads or title matching.
local function capture(item, raw, task)
    local function add(key)
        if not item.targets then item.targets = {} end
        item.targets[key] = true
    end
    local function range(prefix, first, last)
        if not item.ranges then item.ranges = {} end
        table.insert(item.ranges, { prefix, tonumber(first), tonumber(last) })
    end
    local function link(target)
        local path, anchor = target:match('^([^#]*)#?(.*)$')
        path = path:gsub('^%./', ''):gsub('%%20', ' ')
        local file = path:match('([^/]+)$') or ''
        file = file:gsub('%.md$', '')
        if file == 'state' or file == 'frontline' or file == 'workstreams' then
            if anchor ~= '' then add('state:' .. anchor) end
        elseif file == 'history' or file == 'timeline' or file == 'provenance' then
            local n = anchor:match('^(%d+)%f[^%w]')
            if n then add('#' .. n) end
        elseif path ~= '' and not path:find('[/\\:]') then
            add('note:' .. file)
        end
        local requirement = anchor:match('^%^?[Rr](%d+)%f[^%w_]')
        if requirement and (file == '' or file == 'orders' or file == 'order' or file == 'direction' or file == 'requirements') then
            add('R' .. requirement)
        end
        if task and not path:find('/', 1, true) and path:lower():match('%.md$') then path = 'tasks/' .. path end
        if path:match('^tasks/[^/]+$') or path:match('^docs/事项/[^/]+$') then
            if not path:lower():match('%.md$') then path ..= '.md' end
            add(path)
        elseif not path:find('[/\\:]') or (task and path:match('^%.%./[^/]+$')) then
            local id = anchor:match('^%^?([RrWwTt]%-?%d+)%f[^%w_]')
            if id then add(id:upper()) end
        end
    end
    for target in raw:gmatch('%]%(([^)]+)%)') do link(target) end
    for target in raw:gmatch('%[%[([^%]|]+)') do link((target:gsub('\\$', ''))) end
    local text = raw:gsub('%]%([^)]+%)', ']'):gsub('`[^`]*`', ''):gsub('–', '-'):gsub('—', '-')
    for id in text:gmatch('%f[%w_]([RrWwTt]%-?%d+)%f[^%w_]') do add(id:upper()) end
    for p, first, q, last in text:gmatch('%f[%w_]([RrWwTt])(%d+)%s*%-%s*([RrWwTt]?)(%d+)%f[^%w_]') do
        if q == '' or p:upper() == q:upper() then range(p:upper(), first, last) end
    end
    for id in text:gmatch('#(%d+)%f[^%w_]') do add('#' .. id) end
    if not text:find('第', 1, true) then return end
    text = text:gsub('%[历史%]', '历史'):gsub('决策记录', '历史'):gsub('战史', '历史'):gsub('要求第', '需求第')
    local function references(label, prefix)
        for seq in text:gmatch(label .. '%s*第%s*(%d.-)条') do
            local list = seq:gsub('、', ','):gsub('，', ','):gsub('%s+', '')
            if list:match('^[%d,%-]+$') then
                for part in list:gmatch('[^,]+') do
                    local first, last = part:match('^(%d+)%-(%d+)$')
                    if first then range(prefix, first, last) else add(prefix .. part) end
                end
            end
        end
    end
    references('历史', '#')
    references('需求', 'R')
end

local function build(model)
    local ids, nodes, edges = {}, {}, {}
    for rank, kind in ipairs({ 'lines', 'tasks', 'history', 'needs', 'questions' }) do
        for index, item in ipairs(model[kind]) do
            local key = item.id
            if kind == 'tasks' then key = item.path end
            if not key then item.layoutId = tern.sha256(item.title) end
            if key and kind == 'history' and key:match('^%d+$') then key = '#' .. key end
            local node = { kind = kind, index = index, rank = rank }
            nodes[item] = node
            local function register(id)
                -- A repeated identifier cannot reliably identify a destination.
                if ids[id] == nil then ids[id] = node elseif ids[id] ~= node then ids[id] = false end
            end
            if key then register(key) end
            if kind == 'tasks' then
                register('note:' .. item.path:match('([^/]+)%.[^.]+$'))
            elseif kind == 'lines' then
                register('state:' .. item.title)
                if item.anchors then
                    for _, anchor in ipairs(item.anchors) do register('state:' .. anchor) end
                    item.anchors = nil
                end
            end
            if index % 64 == 0 then coroutine.yield() end
        end
    end
    local function connect(a, b)
        if not b or a == b then return end
        if not edges[a] then edges[a] = {} end
        if not edges[b] then edges[b] = {} end
        edges[a][b], edges[b][a] = true, true
    end
    for item, node in pairs(nodes) do
        if node.index % 32 == 0 then coroutine.yield() end
        if item.targets then
            for id in pairs(item.targets) do connect(node, ids[id]) end
            item.targets = nil
        end
        if item.ranges then
            -- Intersect with existing records instead of expanding an untrusted numeric range.
            for _, span in ipairs(item.ranges) do
                for id, target in pairs(ids) do
                    if id:sub(1, 1) == span[1] then
                        local n = tonumber(id:sub(2))
                        if n and n >= span[2] and n <= span[3] then connect(node, target) end
                    end
                end
            end
            item.ranges = nil
        end
    end
    local function order(a, b)
        if a.rank == b.rank then return a.index < b.index end
        return a.rank < b.rank
    end
    for node, neighbors in pairs(edges) do
        local links = {}
        for peer in pairs(neighbors) do table.insert(links, peer) end
        table.sort(links, order)
        model[node.kind][node.index].related = links
    end
end

return { capture = capture, build = build }
