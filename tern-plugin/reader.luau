-- The board stays mounted underneath the reader, including its filters and scroll positions.
return function(ui, api, model, kind, item, needle, compose, closed)
    local el, shorten = api.el, api.shorten
    local actions, trail = {}, {}
    local reply, draft, sending = nil, '', false
    local replies = api.replies
    local function button(u, key, parent, label, class, action, glyph)
        actions[key] = action
        return api.button(u, key, parent, label, class, nil, glyph)
    end
    local function guard(u)
        if not draft:find('%S') then return false end
        u.text('replyHint', '请先加入批注或取消回复。')
        u.focus('editor')
        return true
    end
    local function close(u)
        if guard(u) then return end
        u.remove('reader')
        closed(u)
    end
    local function cancel(u)
        reply, draft = nil, ''
        u.remove('reply')
        u.classes('paperFoot', 'adj-row adj-paper-foot')
        u.focus('replyCard')
    end
    local function submit(u, key)
        local texts = {}
        local function append(citation, text, field)
            if not citation.optional and not text:find('%S') then
                u.text('replyHint', '请填写空白回复。')
                u.focus(field)
                return false
            end
            table.insert(texts, citation.text .. (text:find('%S') and '\n\n' .. text or ''))
            return true
        end
        for i, entry in ipairs(replies) do
            if not append(entry, entry.draft, kind == 'batch' and 'edit' .. i or 'editor') then return end
        end
        if reply and not append(reply, draft, 'editor') then return end
        if key == 'insert' then
            sending = true
            u.attr('insert', 'disabled', '')
            if reply then u.attr('editor', 'readonly', '')
            else for i in ipairs(replies) do u.attr('edit' .. i, 'readonly', '') end end
        end
        u.send(key, 'click', table.concat(texts, '\n\n'))
    end
    local function submitButtons(u, bar, count)
        button(u, 'copy', bar, count > 1 and '复制全部' or '复制回复', 'adj-button adj-copy', function(v) submit(v, 'copy') end)
        local label = count > 1 and ('全部放入草稿 · ' .. count) or '放入对话草稿'
        button(u, 'insert', bar, label, 'adj-button adj-primary', function(v) submit(v, 'insert') end)
    end
    local function respond(u, chapter)
        if guard(u) then return end
        if reply then u.remove('reply') end
        if item.bundle then
            reply = { ref = '附言（可选）', quote = '', text = item.body, optional = true }
        else
            reply = api.citation(kind, item, chapter)
        end
        u.classes('paperFoot', 'adj-hidden')
        local pane = el(u, 'reply', 'paper', 'adj-reply')
        local head = el(u, 'replyHead', pane, 'adj-row adj-reply-head')
        el(u, 'ref', head, 'adj-ref adj-grow', reply.ref)
        button(u, 'cancel', head, '取消', 'adj-button adj-cancel', cancel)
        if reply.quote ~= '' then el(u, 'quote', pane, 'adj-quote', reply.quote) end
        el(u, 'editor', pane, 'adj-editor', nil, 'textarea')
        u.attr('editor', 'placeholder', '写下你的意见、问题或决定…')
        u.field('editor', '')
        u.bind('editor', 'input')
        local bar = el(u, 'replyActions', pane, 'adj-row adj-controls')
        el(u, 'replyHint', bar, 'adj-hint adj-grow', #replies > 0 and ('已有 ' .. #replies .. ' 条批注') or '不自动发送。')
        button(u, 'enqueue', bar, '加入并继续', 'adj-button adj-enqueue', function(v)
            if not reply.optional and not draft:find('%S') then
                v.text('replyHint', '请先写回复。')
                v.focus('editor')
                return
            end
            reply.draft = draft
            table.insert(replies, reply)
            api.countReplies(v)
            if chapter or not compose then
                cancel(v)
                v.text('replyCardLabel', '继续批注 · ' .. #replies)
            else
                draft = ''
                close(v)
            end
        end, 'plus')
        submitButtons(u, bar, #replies + 1)
        u.focus('editor')
    end

    local render
    local function move(u, nextKind, nextItem, back)
        if guard(u) then return end
        if back then
            local previous = table.remove(trail)
            kind, item = previous.kind, previous.item
        else
            table.insert(trail, { kind = kind, item = item })
            kind, item = nextKind, nextItem
        end
        reply, draft, actions = nil, '', {}
        u.remove('spread')
        render(u)
        u.focus('readerClose')
    end

    local function wing(u, key, links, title)
        local side = el(u, key, 'spread', 'adj-wing adj-' .. key)
        if #links == 0 then return end
        el(u, key .. 'Title', side, 'adj-wing-heading', title .. '  ' .. #links)
        local index = 1
        local function more(v)
            if index > 1 then v.remove(key .. 'more') end
            local last = math.min(index + 7, #links)
            for i = index, last do
                local link = links[i]
                local peer = model[link.kind][link.index]
                local k = key .. i
                local jump = button(v, k, side, nil, 'adj-peer adj-peer-' .. link.kind, function(w)
                    move(w, link.kind, peer)
                end)
                local meta = el(v, k .. 'meta', jump, 'adj-row adj-peer-meta')
                api.icon(v, meta, api.groups[link.kind].icon)
                el(v, k .. 'kind', meta, 'adj-grow', api.groups[link.kind].label .. '  ' .. api.code(link.kind, peer))
                if peer.date then el(v, k .. 'date', meta, 'adj-date', peer.date) end
                el(v, k .. 'title', jump, 'adj-peer-title', shorten(peer.title, 46))
                local text = peer.status or peer.preview or peer.next or peer.body
                if text and text ~= '' then el(v, k .. 'snippet', jump, 'adj-snippet', shorten(text, 68)) end
            end
            index = last + 1
            if index <= #links then button(v, key .. 'more', side, '更多关联', 'adj-button adj-load', more) end
        end
        more(u)
    end

    local function batch(u)
        local body = el(u, 'paperBody', 'paper', 'adj-paper-body')
        for i, entry in ipairs(replies) do
            local k = 'edit' .. i
            local head = el(u, k .. 'head', body, 'adj-row adj-reply-head')
            el(u, k .. 'ref', head, 'adj-ref adj-grow', i .. ' · ' .. entry.ref)
            button(u, k .. 'remove', head, '移除', 'adj-button adj-remove', function(v)
                table.remove(replies, i)
                api.countReplies(v)
                if #replies == 0 then close(v); return end
                v.remove('paperBody')
                v.remove('paperFoot')
                batch(v)
            end)
            el(u, k .. 'quote', body, 'adj-quote', entry.optional and entry.text or entry.quote)
            el(u, k, body, 'adj-editor', nil, 'textarea')
            u.field(k, entry.draft)
            u.bind(k, 'input')
        end
        local foot = el(u, 'paperFoot', 'paper', 'adj-row adj-paper-foot')
        el(u, 'replyHint', foot, 'adj-hint adj-grow', '共 ' .. #replies .. ' 条，不自动发送。')
        button(u, 'done', foot, '继续添加', 'adj-button adj-done', close)
        submitButtons(u, foot, #replies)
    end

    local function contents(u)
        local body = el(u, 'paperBody', 'paper', 'adj-paper-body')
        if item.details then
            local function fact(key, label, value)
                if not value then return end
                el(u, key .. 'Label', body, 'adj-fact-name', label)
                el(u, key, body, 'adj-text', value)
            end
            fact('now', '当前状态', item.status)
            fact('next', '下一步', item.next)
            fact('block', '阻塞', item.blocked)
            fact('verified', '已验证', item.verified)
            fact('verify', '待验证', item.verify)
            if #item.details > 0 then fact('notes', '工作记录', table.concat(item.details, '\n\n')) end
        elseif item.body and item.body ~= '' then
            el(u, 'full', body, 'adj-text', item.body)
        end
        if item.chapters then
            for i, chapter in ipairs(item.chapters) do
                local k = 'chapter' .. i
                local box = el(u, k, body, 'adj-chapter')
                local head = el(u, k .. 'head', box, 'adj-row')
                local opened = false
                local function toggle(v)
                    opened = not opened
                    v.icon(k .. 'toggleIcon', opened and 'chev' or 'chev-r')
                    v.classes(k, opened and 'adj-chapter adj-expanded' or 'adj-chapter')
                    if opened then
                        el(v, k .. 'body', box, 'adj-text', chapter.body)
                    else
                        v.remove(k .. 'body')
                    end
                end
                button(u, k .. 'toggle', head, chapter.title, 'adj-button adj-chapter-title', toggle, 'chev-r')
                button(u, k .. 'reply', head, '回复', 'adj-button adj-answer', function(v) respond(v, chapter) end)
                if needle ~= '' and api.matches(chapter, needle) then toggle(u) end
            end
        end
        if item.source then el(u, 'source', body, 'adj-source', item.source) end
    end

    render = function(u)
        local left, right = {}, {}
        if item.related then
            for _, link in ipairs(item.related) do
                local work = link.kind == 'lines' or link.kind == 'tasks' or link.kind == 'questions'
                table.insert(work and left or right, link)
            end
        end
        el(u, 'spread', 'reader', 'adj-spread')
        wing(u, 'left', left, '相关工作')
        local paper = el(u, 'paper', 'spread', 'adj-paper')
        local top = el(u, 'paperTop', paper, 'adj-row adj-paper-top')
        if #trail > 0 then
            button(u, 'back', top, '返回', 'adj-button adj-back', function(v) move(v, nil, nil, true) end, 'arrow-left')
        end
        api.icon(u, top, api.groups[kind].icon)
        el(u, 'paperKind', top, 'adj-paper-kind', api.groups[kind].label .. '  ' .. api.code(kind, item))
        el(u, 'paperSpace', top, 'adj-grow')
        if item.date then el(u, 'paperDate', top, 'adj-date', item.date) end
        button(u, 'readerClose', top, nil, 'adj-button adj-reader-close', close, 'x')
        u.attr('readerClose', 'aria-label', '关闭卡片')
        el(u, 'paperTitle', paper, 'adj-paper-title', item.title)
        if kind == 'batch' then batch(u); return end
        contents(u)
        local foot = el(u, 'paperFoot', paper, 'adj-row adj-paper-foot')
        button(u, 'replyCard', foot, '引用回复', 'adj-button adj-primary adj-reply-card', function(v) respond(v) end, 'message')
        if model.files and not item.bundle and kind ~= 'recap' then
            button(u, 'mapCard', foot, kind == 'knowledge' and '带入画布' or '在画布展开', 'adj-button adj-map-card', function(v)
                local key = api.key(kind, item)
                close(v)
                api.explore(v, key)
            end, 'compass')
        end
        el(u, 'footSpace', foot, 'adj-grow')
        if api.editable(kind, item) then
            local function manage(v, action)
                if guard(v) then return end
                api.manage(v, kind, item, action)
                close(v)
            end
            button(u, 'archiveCard', foot, '归档', 'adj-button adj-archive', function(v) manage(v, 'cardArchive') end, 'box')
            button(u, 'deleteCard', foot, '删除', 'adj-button adj-delete', function(v) manage(v, 'cardDelete') end)
        end
        button(u, 'done', foot, '关闭', 'adj-button adj-done', close)
        wing(u, 'right', right, '相关需求与历史')
    end

    el(ui, 'reader', '', 'adj-reader')
    ui.attr('reader', 'role', 'dialog')
    ui.attr('reader', 'aria-label', '阅读卡片')
    ui.bind('reader', 'dismiss')
    -- A card switch removes the clicked node. Keep backdrop clicks out of its event path.
    el(ui, 'scrim', 'reader', 'adj-scrim')
    ui.bind('scrim', 'click')
    ui.shortcut('reader', 'escape', 'dismiss')
    render(ui)
    ui.layer('reader', 'modal', { trap = 'modal', focus = 'readerClose' })
    if model.sidebar then ui.anchor('reader', 'frame', { sizing = 'centered', margin = 0, dismiss = false }) end
    if compose then respond(ui) end
    return function(u, ev)
        if ev.ev == 'replyResult' then
            sending = false
            if ev.value == 'ok' then
                table.clear(replies)
                api.countReplies(u)
                draft = ''
                close(u)
            else
                u.unset('insert', 'disabled')
                if reply then u.unset('editor', 'readonly')
                else for i in ipairs(replies) do u.unset('edit' .. i, 'readonly') end end
                u.text('replyHint', '请核对草稿，或复制回复。')
            end
        elseif sending then return
        elseif ev.ev == 'dismiss' or (ev.ev == 'shortcut' and ev.value == 'dismiss') then
            close(u)
        elseif ev.ev == 'input' and ev.key == 'editor' then
            draft = ev.value
        elseif ev.ev == 'input' and kind == 'batch' then
            local entry = replies[tonumber(ev.key:match('^edit(%d+)$'))]
            if entry then entry.draft = ev.value end
        elseif ev.ev == 'click' then
            if ev.key == 'scrim' then close(u)
            elseif actions[ev.key] then actions[ev.key](u) end
        end
    end
end
