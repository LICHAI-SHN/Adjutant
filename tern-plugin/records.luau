local relations = require('./relations')
local roles = {
    direction = { 'direction.md', 'orders.md', 'order.md', 'requirements.md' },
    state = { 'state.md', 'frontline.md', 'workstreams.md' },
    history = { 'history.md', 'timeline.md', 'provenance.md' },
}
local folders = { 'docs/协作记录/', '协作记录/', 'docs/', '' }
local maxBytes = 512 * 1024

local function locate(cwd)
    local selected
    for _, folder in ipairs(folders) do
        local dir = cwd .. '/' .. folder
        local files, count = {}, 0
        for role, names in pairs(roles) do
            for _, name in ipairs(names) do
                if tern.fs.exists(dir .. name) then
                    if files[role] then
                        files.conflict = files[role] .. ' 和 ' .. name .. ' 用途相同，请先确认当前版本。'
                    end
                    files[role] = name
                    count += 1
                end
            end
        end
        if count >= 2 then
            if selected then return nil, '发现多套记录。请在要查看的协作记录目录中打开。' end
            if files.conflict then return nil, files.conflict end
            files.dir = dir
            selected = files
        end
    end
    return selected, '未找到配套记录。请从项目根目录或协作记录目录打开。'
end

local function read(dir, name)
    if not name then return '' end
    local ok, text = pcall(tern.fs.read, dir .. name, maxBytes)
    if not ok or not utf8.len(text) then return nil end
    return (text:gsub('^\239\187\191', ''))
end

local function plain(text)
    if text:find('[[', 1, true) then
        text = text:gsub('%[%[(.-)%]%]', function(target)
            return target:match('|(.+)$') or target:match('#(.+)$') or target
        end)
    end
    return (text:gsub('%[([^%]]+)%]%([^%)]+%)', '%1'):gsub('%*%*', ''):gsub('`', ''):gsub('^%s+', ''):gsub('%s+$', ''))
end

local function lines(text, visit, keepCode)
    local fence, number = nil, 0
    local metadata = text:match('^%-%-%-\r?\n') and text:find('\n%-%-%-\r?\n', 4)
    for raw in text:gmatch('([^\n]*)\n?') do
        number += 1
        if number % 32 == 0 then coroutine.yield() end
        if metadata then
            if number > 1 and raw:match('^%-%-%-\r?$') then metadata = nil
            elseif keepCode then visit(0, plain(raw), number, raw, false, true) end
            continue
        end
        if raw:match('^%s*<!%-%- adjutant:archived') then continue end
        local marker = raw:match('^%s*(```+)') or raw:match('^%s*(~~~+)')
        if marker then
            if not fence then fence = marker
            elseif marker:sub(1, #fence) == fence then fence = nil end
        elseif fence then
            if keepCode then visit(0, raw:gsub('\r$', ''), number, raw, true) end
        else
            local marks, title = raw:match('^(#+)%s+(.+)')
            if marks then visit(#marks, plain(title), number, raw)
            elseif raw:find('%S') then visit(0, plain(raw), number, raw) end
        end
    end
end

-- One file is one card. Its sections can be read and cited independently.
local function document(path, text, task)
    local page = { title = path:match('([^/]+)%.[^.]+$'), path = path, source = path, chapters = {} }
    if not text then
        page.issue = '读取失败。请检查权限、UTF-8 编码和大小（最多 512 KiB）。'
        return page
    end
    page.digest = tern.sha256(text)
    local part, parts, heading = page, {}, nil
    local function finish()
        part.body = table.concat(parts, '\n')
        table.clear(parts)
    end
    lines(text, function(level, s, number, raw, code, metadata)
        if task and not code then relations.capture(page, raw, true) end
        if metadata then
            page.status = page.status or s:match('^状态:%s*(.+)') or s:match('^status:%s*(.+)')
            page.date = page.date or s:match('^日期:%s*(%d%d%d%d%-%d%d%-%d%d)')
            return
        end
        if level == 1 and part == page and page.source == path then
            page.title, page.source = s, path .. ':' .. number
        elseif level > 0 and level <= (heading or 6) then
            heading = level
            finish()
            part = { title = s, source = path .. ':' .. number }
            table.insert(page.chapters, part)
        else
            if part == page and not code then
                local line = s:gsub('^>%s*', ''):gsub('^[-*+]%s+', '')
                local status = task and (line:match('^状态：%s*(.+)') or line:match('^状态:%s*(.+)')
                    or line:match('^【状态】%s*(.+)') or line:match('^[Ss]tatus:%s*(.+)'))
                if status then
                    page.status = status
                elseif not page.preview and line ~= '' and not line:match('^关联：') and not line:match('^依据：') and not line:match('^落地位置：') then
                    page.preview = line
                end
            end
            table.insert(parts, s)
        end
    end, true)
    finish()
    return page
end

local function documents(model, kind, dir, prefix)
    if not tern.fs.exists(dir) then return end
    local ok, names = pcall(tern.fs.list, dir)
    if not ok then
        model[kind .. 'Error'] = '无法读取 ' .. kind .. '/，请检查目录和权限。'
        return
    end
    -- Only direct children; never follow links in Markdown.
    for _, name in ipairs(names) do
        if name:sub(1, 1) ~= '.' and name:lower():match('%.md$') then
            coroutine.yield()
            local text = read(dir .. '/', name)
            if not text or not text:match('^<!%-%- adjutant:archived') then
                table.insert(model[kind], document(prefix .. name, text, kind == 'tasks'))
            end
        end
    end
    table.sort(model[kind], function(a, b)
        if a.date ~= b.date then return (a.date or '') > (b.date or '') end
        return a.title < b.title
    end)
end

local function knowledge(model)
    model.knowledge = {}
    local home = tern.getenv('USERPROFILE') or tern.getenv('HOME')
    if not home or home == '' then
        model.knowledgeError = '无法确定当前用户的主目录。'
        return
    end
    model.knowledgeDir = home:gsub('\\', '/') .. '/.adjutant/knowledge'
    documents(model, 'knowledge', model.knowledgeDir, '~/.adjutant/knowledge/')
end

local function numbered(s, history)
    local id, rest = s:match('^([Rr]%d+)%s*(.*)')
    if history then
        id, rest = s:match('^([Tt]%-?%d+)%s*(.*)')
        if not id then id, rest = s:match('^(%d+)%s*(.*)') end
    end
    if not id then return end
    for _, sep in ipairs({ '｜', '|', '·', '、', '.', '：', ':' }) do
        if rest:sub(1, #sep) == sep then
            local title = rest:sub(#sep + 1):gsub('^%s+', '')
            local date, after = title:match('^(%d%d%d%d%-%d%d%-%d%d)%s*(.*)')
            if date then title = after:gsub('^｜', ''):gsub('^|', ''):gsub('^·', ''):gsub('^%s+', '') end
            return id:upper(), title, date
        end
    end
end

-- Only a top-level list item can start a record. A numbered step inside it is evidence.
local function listEntry(raw, history, confirmed)
    if raw:match('^%s') then return end
    local label, rest = raw:match('^[-*+]%s+%*%*(.-)%*%*%s*(.*)')
    if label then
        local id, title, date = numbered(label, history)
        if id then return id, title, date, plain(rest:gsub('^：', ''):gsub('^:', '')) end
        local n = confirmed and label:match('^需求%s*(%d+)$')
        if n then
            local body = plain(rest:gsub('^（.-）', ''):gsub('^：', ''):gsub('^:', ''))
            local subject = body:match('^(.-)。') or body
            return 'R' .. n, subject ~= '' and subject or label, rest:match('(%d%d%d%d%-%d%d%-%d%d)'), body
        end
    elseif confirmed or history then
        local n, title, body = raw:match('^(%d+)[.)]%s+%*%*(.-)%*%*(.*)')
        if n then
            local id = history and n or 'R' .. (raw:match('%^[Rr](%d+)') or n)
            return id, plain(title), nil, plain(body:gsub('%^[Rr]%d+', ''):gsub('^。', ''))
        end
    end
    local bullet = raw:match('^[-*+]%s+(.+)')
    if bullet then
        local heading, body = bullet:match('^(.-)：(.*)')
        local id, title, date = numbered(plain(heading or bullet), history)
        if id then return id, title, date, body and plain(body) end
    end
end

local function entries(text, model, history)
    local out = history and model.history or model.needs
    local file = history and model.files.history or model.files.direction
    local pending, confirmed, skipped, item, groupDate
    local introduction = not history
    local function finish()
        if item then
            item.body = table.concat(item.parts, '\n')
            item.parts, item = nil, nil
        end
    end
    lines(text, function(level, s, number, raw)
        local id, title, date, body
        if not history and not model.goal then
            if level > 1 then
                introduction = s == '目标' or s == '当前目标' or s == '项目目标' or s == '项目概况' or s:lower() == 'goal'
            elseif level == 0 and introduction and not s:match('^>') and not s:match('^%d+[.)]') and not s:match('^%-%-%-') then
                local line = s:gsub('^[-*+]%s+', ''):gsub('^项目目标：%s*', ''):gsub('^目标：%s*', '')
                if line ~= '' and not numbered(line, false) and not line:match('^只写') and not line:match('^先看') then model.goal = line end
            end
        end
        if level > 0 then
            if skipped and level <= skipped then skipped = nil end
            if skipped then return end
            id, title, date = numbered(s, history)
            if not id then
                if item and item.level and level > item.level then
                    table.insert(item.parts, s)
                    relations.capture(item, raw)
                    return
                end
                finish()
                if s == '归档' or s == '归档索引' or s == '已归档' or s == '不采纳' then skipped = level end
                pending = not history and (s:find('待澄清') or s:find('还没定') or s:find('待定') or s:find('待决') or s:find('等你拍板') or s:lower() == 'open questions')
                if confirmed and level <= confirmed then confirmed, groupDate = nil, nil end
                if not history and s:match('^已确认') then confirmed = level end
                if confirmed and level > confirmed then groupDate = s:match('^(%d%d%d%d%-%d%d%-%d%d)') end
                return
            end
            pending, confirmed = false, false
        elseif skipped then
            return
        elseif pending then
            local question = s:match('^[-*+]%s+(.+)') or s:match('^%d+[.)]%s+(.+)')
            if question and not raw:match('^%s') then
                finish()
                item = { title = question, source = file .. ':' .. number, parts = {} }
                table.insert(model.questions, item)
            elseif item then table.insert(item.parts, s) end
            if item then relations.capture(item, raw) end
            return
        else
            id, title, date, body = listEntry(raw, history, confirmed)
        end
        if id then
            finish()
            item = { id = id, title = title, date = date or groupDate, source = file .. ':' .. number,
                level = level > 0 and level or nil, parts = {} }
            table.insert(out, item)
            if body and body ~= '' then table.insert(item.parts, body) end
        elseif item then
            table.insert(item.parts, s)
        end
        if item then relations.capture(item, raw) end
    end)
    finish()
    if history then
        table.sort(out, function(a, b)
            if a.date ~= b.date then return (a.date or '') > (b.date or '') end
            return tonumber(a.id:match('%d+')) > tonumber(b.id:match('%d+'))
        end)
    end
end

local function state(text, model)
    local activeLevel, line, callout, original
    local overview, summary = false, {}
    local function start(title, number)
        local id, name = title:match('^([Ww]%-?%d+)%s*(.*)$')
        if id and name ~= '' then
            name = name:gsub('^｜', ''):gsub('^|', ''):gsub('^·', ''):gsub('^：', ''):gsub('^%s+', '')
        end
        line = { id = id and id:upper(), title = name and name ~= '' and name or title,
            source = model.files.state .. ':' .. number, details = {} }
        table.insert(model.lines, line)
    end
    lines(text, function(level, s, number, raw)
        if level > 0 then
            overview = s == '总览'
            if not activeLevel or level <= activeLevel then
                line, callout, activeLevel = nil, false, nil
                if s:find('在走') or s:find('进行中') or s:match('^工作项') or s:match('^当前状态') or s:match('^下次从哪里接') or s:lower():match('^active') or s:lower() == 'in progress' then
                    activeLevel = level
                end
            elseif level == activeLevel + 1 then
                start(s, number)
                relations.capture(line, raw)
                callout = false
            elseif line then
                line.anchors = line.anchors or {}
                table.insert(line.anchors, s)
                table.insert(line.details, s)
            end
            return
        end
        if overview then
            local title, text = s:match('^|%s*(.-)%s*|[^|]*|%s*(.-)%s*|$')
            if title and text ~= '' then summary[title] = text end
        end
        if not activeLevel then return end
        local stamp = s:match('^(%d%d%d%d%-%d%d%-%d%d)%s+状态')
        if stamp and line and not line.date then line.date = stamp; return end
        local quoted = s:match('^>%s*(.*)')
        local body = (quoted or s):gsub('^[-*+]%s+', '')
        if body:lower():match('^%[!todo%]') then callout = true; return end
        local key, value = body:match('^(.-)：%s*(.+)')
        if not key then key, value = body:match('^(.-):%s*(.+)') end
        if callout and quoted and body ~= '' then key, value = '下一步', body end
        callout = false
        local name = key and key:gsub('（.-）$', ''):gsub('%(.-%)$', ''):gsub('%s+$', ''):lower()
        local nextStep = name == '下一步' or name == '接续点' or name == '下次从哪接' or name == '下次从哪里接' or name == 'next'
        local status = name == '现状' or name == '当前状态' or name == '进展' or name == 'status'
        local blocked = name == '阻塞' or name == '阻塞项' or name == '受阻' or name == 'blocked'
        if not line and (nextStep or status or blocked) then start('当前工作', number) end
        if not line or body == '' then return end
        relations.capture(line, raw)
        if nextStep and not line.next then
            line.next = value
        elseif status then
            local date = key:match('%d%d%d%d%-%d%d%-%d%d')
            if line.status and (date or '') <= (line.date or '') then
                table.insert(line.details, body)
            else
                if line.status then table.insert(line.details, original) end
                line.status, line.date, original = value, date or line.date, body
            end
        elseif blocked then
            line.blocked = line.blocked and (line.blocked .. '；' .. value) or value
        elseif name == '已验证' or name == '待验证' then
            local field = name == '已验证' and 'verified' or 'verify'
            line[field] = line[field] and (line[field] .. '；' .. value) or value
        else
            table.insert(line.details, body)
        end
    end)
    for _, work in ipairs(model.lines) do
        work.status = work.status or summary[work.title]
    end
end

local function project(cwd)
    local files, reason = locate(cwd)
    local model = { cwd = cwd, lines = {}, questions = {}, needs = {}, history = {}, tasks = {} }
    if not files then model.notice = reason; return model end
    model.files = files
    model.digests = {}
    local legacyTasks = false
    local function load(role, list, parse)
        coroutine.yield()
        local text = read(files.dir, files[role])
        if not text then
            model[role .. 'Error'] = files[role] .. ' 读取失败。请检查权限、UTF-8 编码和大小（最多 512 KiB）。'
        elseif text:find('%S') then
            model.digests[role] = tern.sha256(text)
            if role == 'direction' then legacyTasks = text:find('docs/事项/', 1, true) end
            parse(text, model, role == 'history')
            if #list == 0 and not (role == 'direction' and #model.questions > 0) and not text:find('<!-- adjutant:archived', 1, true) then
                table.insert(list, { title = '未识别到分条记录，查看全文', source = files[role], body = text })
            end
        end
    end
    load('state', model.lines, state)
    load('direction', model.needs, entries)
    load('history', model.history, entries)
    local root = files.dir:match('^(.-)/docs/协作记录/$') or files.dir:match('^(.-)/协作记录/$') or cwd
    model.projectRoot = root
    if legacyTasks and not tern.fs.exists(files.dir .. 'tasks') then
        documents(model, 'tasks', root .. '/docs/事项', 'docs/事项/')
    else
        documents(model, 'tasks', files.dir .. 'tasks', 'tasks/')
    end
    relations.build(model)
    return model
end

return { project = project, knowledge = knowledge }
