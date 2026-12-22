return function(ui, api, model)
    local el, button = api.el, api.button
    local data, scope = model.review, model.reviewScope
    local bar = el(ui, 'reviewBar', 'main', 'adj-row adj-tools adj-review-bar')
    local modes = el(ui, 'reviewModes', bar, 'adj-row adj-modes')
    local function choose(id, label)
        button(ui, 'scope' .. id, modes, label, 'adj-button adj-mode adj-scope-' .. id .. (scope == id and ' adj-active' or ''), function(u)
            if id ~= scope then u.send('review', 'click', id) end
        end)
    end
    if model.files then choose('project', '当前项目') end
    choose('user', '共享知识')
    local box = el(ui, 'reviewResults', 'main', 'adj-results adj-table adj-review-results')
    if model.reviewCard then
        local user = scope == 'user'
        local deleting = model.reviewCard.action == 'delete'
        local action = deleting and '删除' or '归档'
        local target = user and '用户共享知识（所有项目）' or model.project
        local item = data.item
        local function cancel(u) u.send(user and 'knowledge' or 'overview', 'click', '') end
        button(ui, 'cancelCard', bar, '返回', 'adj-button adj-back', cancel, 'arrow-left')
        if data.error then el(ui, 'failure', box, 'adj-note', data.error); return end
        el(ui, 'reviewTitle', box, 'adj-review-title', action .. ' · ' .. item.title)
        el(ui, 'source', box, 'adj-source', target .. ' · ' .. item.source)
        el(ui, 'excerpt', box, 'adj-quote', item.excerpt)
        el(ui, 'impact', box, 'adj-impact', item.impact)
        if item.blocked then el(ui, 'blocked', box, 'adj-note', item.blocked); return end
        local consequence = deleting and '删除原文，不留跳转链接。可从归档卷恢复副本。' or
            '请确认此项已结束或不再适用。保存原文并留下归档索引。'
        el(ui, 'cardRisk', box, 'adj-note', consequence .. '未检查外部引用和附件，请暂停并行编辑。')
        local function check(u)
            u.confirm('applyCard', { title = '确认' .. action .. '这张卡片？',
                message = target .. ' · ' .. item.source .. '\n' .. item.title .. '\n' .. consequence,
                confirm = '确认' .. action, cancel = '取消', default = 'cancel' })
        end
        button(ui, 'applyCard', box, '确认' .. action .. '…', 'adj-button adj-primary adj-apply-card', check)
        el(ui, 'original', box, 'adj-text', item.original)
        return function(u, ev)
            if ev.key == 'applyCard' and ev.value == 'confirm' then u.send('cardApply', 'click', '') end
        end
    end
    if data.error then el(ui, 'failure', box, 'adj-note', data.error); return end
    if data.message then el(ui, 'message', box, 'adj-review-message', data.message) end
    local items, volumes = data.candidates, data.volumes
    local selected, count, pending = {}, 0, nil
    local function confirm(u, key, op, value, title, text)
        pending = { key = key, op = op, value = value }
        u.confirm(key, { title = title, message = text, confirm = op == 'archive' and '确认归档' or '恢复副本',
            cancel = '取消', default = 'cancel' })
    end
    el(ui, 'reviewTitle', box, 'adj-review-title', '归档候选 · ' .. #items)
    el(ui, 'reviewHint', box, 'adj-hint', #items == 0 and '没有识别到明确退出当前记录的内容。' or
        '仅按明确的状态和取代依据列出。确认前请核对影响并暂停并行编辑；有未解决的引用时保留原文。')
    local function apply(u)
        if count == 0 then return end
        local ids = {}
        for i, item in ipairs(items) do if selected[i] then table.insert(ids, item.id) end end
        local target = scope == 'user' and '用户共享知识（所有项目）' or model.project
        confirm(u, 'apply', 'archive', table.concat(ids, ','), '归档选中的 ' .. count .. ' 项？',
            target .. '：先保存并校验原文，再从活动记录中收起所选内容，留下索引。恢复会写到新目录。')
    end
    local function update(u)
        u.text('applyLabel', '归档所选 · ' .. count)
        if count == 0 then u.attr('apply', 'disabled', '') else u.unset('apply', 'disabled') end
    end
    if #items > 0 then
        el(ui, 'reviewSpace', bar, 'adj-grow')
        button(ui, 'apply', bar, '归档所选', 'adj-button adj-primary adj-apply', apply)
        update(ui)
    end
    local function entry(u, i, item)
        local key = 'choice' .. i
        local card = el(u, key, box, 'adj-review-item')
        local row = el(u, key .. 'row', card, 'adj-row')
        local label = api.groups[item.kind].label .. '  ·  ' .. item.title
        if item.blocked then
            el(u, key .. 'label', row, 'adj-blocked-title', label)
        else
            local function toggle(v)
                selected[i] = not selected[i]
                count += selected[i] and 1 or -1
                v.icon(key .. 'pickIcon', selected[i] and 'check' or 'plus')
                v.attr(key .. 'pick', 'aria-checked', tostring(selected[i]))
                v.classes(key, selected[i] and 'adj-review-item adj-picked' or 'adj-review-item')
                update(v)
            end
            button(u, key .. 'pick', row, label, 'adj-button adj-pick', toggle, 'plus')
            u.attr(key .. 'pick', 'role', 'checkbox')
            u.attr(key .. 'pick', 'aria-checked', 'false')
        end
        el(u, key .. 'excerpt', card, 'adj-snippet', item.excerpt)
        el(u, key .. 'reason', card, 'adj-reason', '依据　' .. item.reason)
        el(u, key .. 'impact', card, 'adj-impact', '影响　' .. item.impact)
        if item.blocked then el(u, key .. 'block', card, 'adj-note', '保留　' .. item.blocked) end
        el(u, key .. 'source', card, 'adj-source', item.source)
    end
    local index = 1
    local function more(u)
        if index > 1 then u.remove('moreCandidates') end
        local last = math.min(index + 15, #items)
        for i = index, last do entry(u, i, items[i]) end
        index = last + 1
        if index <= #items then button(u, 'moreCandidates', box, '更多候选', 'adj-button adj-load', more) end
    end
    more(ui)
    el(ui, 'volumeTitle', box, 'adj-review-title', '归档卷 · ' .. #volumes)
    for i, volume in ipairs(volumes) do
        local key = 'volume' .. i
        local card = el(ui, key, box, 'adj-review-item')
        el(ui, key .. 'title', card, 'adj-blocked-title', volume.title)
        el(ui, key .. 'summary', card, 'adj-impact', volume.summary)
        button(ui, key .. 'restore', card, '恢复到新目录', 'adj-button adj-restore', function(u)
            confirm(u, key .. 'restore', 'restore', volume.id, '恢复这一卷的副本？', volume.title .. '：校验原文后恢复到新目录，不覆盖当前记录。')
        end, 'revert')
    end
    return function(u, ev)
        if pending and ev.key == pending.key then
            if ev.value == 'confirm' then u.send(pending.op, 'click', pending.value) end
            pending = nil
        end
    end
end
