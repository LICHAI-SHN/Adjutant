-- Explicit, read-only access to omp's idle summaries. Never read messages or tool output.
local db
local function journal()
    local agent = tern.getenv('PI_CODING_AGENT_DIR')
    if agent and agent ~= '' then return agent .. '/history.db' end
    local home = tern.getenv('USERPROFILE') or tern.getenv('HOME')
    if not home then return nil end
    return home .. '/' .. (tern.getenv('PI_CONFIG_DIR') or '.omp') .. '/agent/history.db'
end

local function query(cx, cwd, done)
    -- WindowCx.db has no bind parameters. Match only the exact cwd, never a prefix.
    local path = cwd:gsub("'", "''")
    local where = "cwd = '" .. path .. "'"
    if cwd:match('^%a:/') then
        where ..= " OR cwd = '" .. path:gsub('/', '\\') .. "'"
    end
    local sql = [[WITH latest AS (
        SELECT id, row_number() OVER (PARTITION BY session_id ORDER BY created_at DESC, id DESC) AS pos
        FROM session_recaps WHERE (]] .. where .. [[) AND trim(recap) <> ''
    ) SELECT r.created_at, substr(t.title,1,80), substr(r.recap,1,800)
      FROM latest JOIN session_recaps r ON r.id = latest.id
      LEFT JOIN session_titles t ON t.session_id = r.session_id
      WHERE latest.pos = 1 ORDER BY r.created_at DESC, r.id DESC LIMIT 3]]
    cx.db:query(db, sql):next(function(result, err, fresh)
        if err then done(fresh, {}, '无法读取此版本的 omp 摘要。'); return end
        local rows = {}
        for _, row in ipairs(result.rows) do
            local stamp = tonumber(row[1])
            table.insert(rows, {
                date = stamp and os.date('%Y-%m-%d  %H:%M', stamp) or '',
                title = type(row[2]) == 'string' and row[2] or '未命名会话',
                text = row[3],
            })
        end
        done(fresh, rows, #rows == 0 and '这个目录没有可用的 omp 摘要。' or nil)
    end)
end

return function(cx, cwd, done)
    if db then query(cx, cwd, done); return end
    local path = journal()
    if not path or not tern.fs.exists(path) then done(cx, {}, '未找到本机 omp 摘要库。'); return end
    cx.db:open(path, { read_only = true }):next(function(connection, err, fresh)
        if err then done(fresh, {}, '无法只读打开本机 omp 摘要库。'); return end
        db = connection
        query(fresh, cwd, done)
    end)
end
