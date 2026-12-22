local records = require('./records')
local jobs = {}

-- Keep the worker available for other windows and retire superseded scans between batches.
tern.on('message', function(ev)
    local request = ev.data
    local key = ev.window or ''
    local job = coroutine.create(function()
        if request.op == 'knowledge' then
            local data = {}
            records.knowledge(data)
            return data
        end
        return records.project(request.cwd)
    end)
    jobs[key] = job
    local function step()
        if jobs[key] ~= job then ev:reply({ cancelled = true }); return end
        local deadline = tern.now() + 8
        repeat
            local ok, result = coroutine.resume(job)
            if not ok or coroutine.status(job) == 'dead' then
                jobs[key] = nil
                if not ok then ev:reply({ error = tostring(result) }) else ev:reply(result) end
                return
            end
        until tern.now() >= deadline
        tern.timer(0, step)
    end
    step()
end)
