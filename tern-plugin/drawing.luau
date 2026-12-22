-- World coordinates are card centers. The plane stays centered in the clipped viewport.
local W, H, CX, CY = 268, 150, 800, 550
local ink = { lines = '--accent-ink', tasks = '--live-ink', needs = '--ok-ink', history = '--t2', questions = '--warn-ink', knowledge = '--accent-ink' }
-- Paths use hundredths of a CSS pixel in Tern, unlike rects and text. Short strips
-- also stay below the native limit for a single path.
local background = {}
for top = 10, CY * 2, 96 do
    local strip = {}
    for y = top, math.min(top + 72, CY * 2), 24 do
        for x = 8, CX * 2, 24 do table.insert(strip, 'M' .. x * 100 .. ' ' .. y * 100 .. 'h150') end
    end
    table.insert(background, { 'path', table.concat(strip), stroke = '--l2', width = 1.5 })
end

local function advance(cp)
    if cp == 32 then return .32 end
    if cp >= 0x2e80 then return 1 end
    if cp >= 128 then return .85 end
    local c = string.char(cp)
    if string.find('ijltI.,:;!|', c, 1, true) then return .32 end
    if string.find('mwWM@%', c, 1, true) then return .92 end
    return cp >= 65 and cp <= 90 and .7 or .59
end

local function wrap(value, size)
    if not value then return {} end
    -- Only two lines are visible, even when the source is an entire note.
    if #value > 512 then value = value:sub(1, utf8.offset(value, 0, 513) - 1) end
    local text = value:gsub('%s+', ' ')
    local lines, start, width = {}, 1, 0
    for offset, cp in utf8.codes(text) do
        local distance = size * advance(cp)
        if width + distance > W - 42 then
            local row = text:sub(start, offset - 1)
            if #lines == 1 then table.insert(lines, row .. '…'); return lines end
            if cp == 0x3001 or cp == 0x3002 or cp == 0xff0c or cp == 0xff1b then
                table.insert(lines, row .. utf8.char(cp))
                start, width = offset + 3, 0
                continue
            end
            table.insert(lines, row)
            start, width = offset, 0
        end
        width += distance
    end
    table.insert(lines, text:sub(start))
    return lines
end

local function card(n, graph, api, selected, hover)
    local item, kind = n.item, n.kind
    local focus = graph.root == n
    local color = ink[kind]
    local hit = tostring(graph.visible[n])
    local parts = {}
    local function rect(x, y, w, h, fill, radius, stroke, width)
        table.insert(parts, { 'rect', x, y, w, h, fill = fill, stroke = stroke, radius = radius, width = width, hit = hit })
    end
    -- A single mixed-script canvas run doubles the advance at font fallback boundaries.
    local function text(x, y, value, size, tint, weight)
        local start, previous, width = 1, nil, 0
        local function run(stop)
            if stop <= start then return end
            table.insert(parts, { 'text', x, y, value:sub(start, stop - 1), size = size, ink = tint, weight = weight or 400, hit = hit })
            x += width
            start, width = stop, 0
        end
        for i, cp in utf8.codes(value) do
            local script = cp >= 0x2e80 and 'wide' or cp < 128 and 'latin' or 'symbol'
            if script ~= previous then run(i) end
            previous = script
            width += size * advance(cp)
        end
        run(#value + 1)
    end
    local accent = selected or focus or hover
    rect(0, 0, W, H, focus and '--bg-6' or '--bg-5', 11, accent and '--accent' or '--l3', (selected or focus) and 2 or 1)
    if selected then rect(1, 1, W - 2, H - 2, '--accent-tint', 10) end
    rect(15, 15, 7, 7, color, 4)
    text(29, 23, api.groups[kind].label .. '  ' .. n.code, 12, color, 600)
    if focus then text(165, 23, '当前焦点', 12, '--accent-ink', 550)
    elseif item.date then text(151, 23, item.date, 12, '--t3') end
    rect(W - 30, 11, 15, 15, selected and '--accent' or '--bg-4', 4, selected and '--accent' or '--l3', 1)
    if selected then table.insert(parts, { 'path', 'M24300 1800l400 400 500-700', stroke = '--bg-4', width = 2 }) end
    if not n.title then
        n.title = wrap(item.title, 15)
        local snippet = item.status or item.preview or item.body or (item.details and item.details[1])
        if kind == 'lines' and item.next then snippet = '下一步 · ' .. item.next end
        n.preview = wrap(snippet, 13)
    end
    local y = 48
    for _, line in ipairs(n.title) do text(15, y, line, 15, '--t1', 650); y += 19 end
    y += 4
    for _, line in ipairs(n.preview) do text(15, y, line, 13, '--t2'); y += 17 end
    rect(14, H - 34, W - 28, 1, '--l2', 0)
    if kind == 'knowledge' then
        text(15, H - 12, '用户共享 · 仅作对照', 12, '--t3')
        text(W - 43, H - 12, '移出', 12, '--accent-ink', 550)
    else
        if n.hidden > 0 and graph.mode ~= 'history' then
            text(15, H - 12, '＋ 展开 ' .. n.hidden, 12, '--accent-ink', 550)
        else
            text(15, H - 12, #n.links .. ' 个关联', 12, '--t3')
        end
        if n.open then text(115, H - 12, '收起', 12, '--accent-ink', 550) end
        text(W - 43, H - 12, focus and graph.mode == 'focus' and '演进' or '聚焦', 12, '--accent-ink', 550)
    end
    return parts
end

local function connector(a, b)
    local dx, dy = b.x - a.x, b.y - a.y
    local x1, y1, x2, y2 = a.x * 100, a.y * 100, b.x * 100, b.y * 100
    if math.abs(dx) >= W then
        local d = dx > 0 and W * 50 or -W * 50
        x1, x2 = x1 + d, x2 - d
        if dx > W * 2 and b.via == a then
            local turn = x1 + 2400
            return string.format('M%.1f %.1fC%.1f %.1f %.1f %.1f %.1f %.1fL%.1f %.1f',
                x1, y1, turn, y1, turn, y2, turn + 2400, y2, x2, y2)
        end
        local mid = (x1 + x2) / 2
        return string.format('M%.1f %.1fC%.1f %.1f %.1f %.1f %.1f %.1f', x1, y1, mid, y1, mid, y2, x2, y2)
    end
    local d = dy > 0 and H * 50 or -H * 50
    y1, y2 = y1 + d, y2 - d
    local mid = (y1 + y2) / 2
    return string.format('M%.1f %.1fC%.1f %.1f %.1f %.1f %.1f %.1f', x1, y1, x1, mid, x2, mid, x2, y2)
end

local function paint(ui, g, api, view, selection, hover, box)
    local scale, world = view.scale, {}
    for _, pair in ipairs(g.edges) do
        local a, b = pair[1], pair[2]
        local strong = hover == a or hover == b
        local trunk = g.mode == 'overview' and (g.first.kind ~= 'lines' or (a.kind == 'lines') ~= (b.kind == 'lines'))
        if strong or trunk or a == g.root or b == g.root or a.via == b or b.via == a then
            table.insert(world, { 'path', connector(a, b), stroke = strong and '--accent' or '--t3', width = strong and 2 or 1.4 })
        end
    end
    for _, n in ipairs(g.nodes) do
        local x, y = n.x - W / 2, n.y - H / 2
        if (x + W) * scale + view.x >= -CX and x * scale + view.x < CX and (y + H) * scale + view.y >= -CY and y * scale + view.y < CY then
            if not n.art or n.selected ~= selection[n] or n.hover ~= (hover == n) then
                n.selected, n.hover = selection[n], hover == n
                n.art = card(n, g, api, n.selected, n.hover)
            end
            table.insert(world, { 'transform', { 1, 0, 0, 1, x, y }, n.art })
        end
    end
    if box then
        table.insert(world, { 'rect', box.x, box.y, box.w, box.h, fill = '--accent-tint', stroke = '--accent', width = 1 / scale, radius = 3 })
    end
    ui.canvas('mapPlane', { { 'clip', 0, 0, CX * 2, CY * 2, background },
        { 'transform', { scale, 0, 0, scale, CX + view.x, CY + view.y }, world } })
end

return { paint = paint, w = W, h = H, cx = CX, cy = CY }
