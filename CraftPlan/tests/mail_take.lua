-- Run from CraftPlan with Lua 5.1: lua tests/mail_take.lua
local function equal(actual, expected, message)
    assert(actual == expected, ("%s: expected %s, got %s"):format(message, tostring(expected), tostring(actual)))
end

local function fixture(messages, options)
    options = options or {}
    local state = { now = 50, inbox = messages, bags = {}, commands = {}, log = {}, free = options.free or 10 }
    local ns = {}
    function ns:SelectedRecipeID() return 1 end
    function ns:CharState() return state end
    function ns:CountItem(id) return state.bags[id] or 0 end
    function ns:IncludeBank() return false end
    function ns:ItemName(id) return "item" .. id end
    function ns:Print(line) state.log[#state.log + 1] = line end
    function ns:RequestRefresh() end
    ns.Bill = { Build = function(_, _, crafts)
        local per = options.per or 1
        return { recipeID = 1, name = "recipe", numMade = 1, outputItemID = 40, entries = {
            { itemID = 10, itemIDs = { 10, 20 }, name = "material", quantity = per * crafts,
                have = ns:CountItem(10) + ns:CountItem(20), missing = per * crafts },
        } }
    end }
    InboxFrame = { IsShown = function() return true end }
    CreateFrame = function() return { RegisterEvent = function() end, SetScript = function() end } end
    GetTime = function() return state.now end
    time = GetTime
    C_Mail = nil
    HasInboxItem, GetInboxItemLink = nil, nil
    GetInboxInvoiceInfo = nil
    NUM_BAG_SLOTS = 0
    GetInboxNumItems = function() return #messages end
    GetInboxHeaderInfo = function() return nil, nil, nil, nil, nil, nil, nil, 1 end
    GetInboxItem = function(index, slot)
        local m = messages[index]
        if m and slot == (m.slot or 1) then return "material", m.id, 1, m.count end
    end
    TakeInboxItem = function(index, slot)
        state.commands[#state.commands + 1] = { index = index, slot = slot }
    end
    C_Container = {
        GetContainerNumFreeSlots = function() return state.free, 0 end,
        GetContainerNumSlots = function()
            local occupied = 0
            for _, n in pairs(state.bags) do if n > 0 then occupied = occupied + 1 end end
            return math.max(2, state.free + occupied)
        end,
        GetContainerItemInfo = function(_, slot)
            local id = slot * 10
            if (state.bags[id] or 0) > 0 then return { itemID = id, stackCount = state.bags[id] } end
        end,
    }
    GetItemInfo = function(id)
        return "item", nil, nil, nil, nil, nil, nil, id == 40 and (options.outputStack or 20) or 20
    end
    assert(loadfile("Mail.lua"))("CraftPlan", ns)
    function state:tick(seconds)
        self.now = self.now + (seconds or 1)
        ns.Mail:Tick()
    end
    return state, ns.Mail, ns
end

local cases = {}

function cases.forecast_and_take_use_the_same_alternative()
    local s, mail = fixture({ { id = 10, count = 20 }, { id = 20, count = 2 } })
    local plan = mail:BuildPlan(2)
    equal(plan.rows[1].taken, 2, "preview amount")
    assert(mail:Start(2))
    equal(s.commands[1].index, 2, "attachment actually requested")
end

function cases.only_confirmed_transfers_advance_the_job()
    local s, mail = fixture({ { id = 10, count = 1 }, { id = 10, count = 1 } })
    assert(mail:Start(2))
    s:tick()
    equal(#s.commands, 1, "commands before either update")
    s.bags[10] = 1
    s:tick()
    equal(#s.commands, 1, "commands before inbox updates")
    table.remove(s.inbox, 1)
    s:tick()
    equal(#s.commands, 2, "commands after confirmation")
    equal(s.commands[2].index, 1, "second mail shifted to first position")
    table.remove(s.inbox, 1)
    s:tick()
    equal(mail:IsBusy(), true, "waiting for final bag update")
    s.bags[10] = 2
    s:tick()
    equal(mail:IsBusy(), false, "batch complete")
    assert(s.log[#s.log]:find("2 stacks %(2 items%)"), "confirmed total missing")
end

function cases.cold_item_count_still_confirms_the_transfer_in_carried_slots()
    local s, mail, ns = fixture({ { id = 10, count = 20 } }, { free = 22 })
    ns.CountItem = function() return 0 end
    assert(mail:Start(20))
    s.bags[10] = 20
    table.remove(s.inbox, 1)
    s:tick()
    equal(mail:IsBusy(), false, "physical bag gain and confirmed mailbox removal complete the pull")
    equal(#s.commands, 1, "one physical transfer")
end

function cases.final_attachment_rechecks_space_before_recommending_the_batch()
    local s, mail, ns = fixture({ {id=10, count=3} }, {free=8, outputStack=1})
    local adjusted
    ns.MailUI = { SetCrafts = function(_, n) adjusted = n end }
    assert(mail:Start(3))
    s.bags[10], s.free = 3, 2
    table.remove(s.inbox, 1)
    s:tick()
    equal(adjusted, 1, "safe craft count after the confirmed last take")
    equal(#s.commands, 1, "no extra mail taken when reducing the batch")
end

function cases.max_pickup_in_reagent_bag_matches_confirmed_space()
    local s, mail, ns = fixture({{id=10,count=20}}, {free=21, per=2, outputStack=1})
    local previousEnum, previousItem = Enum, C_Item
    Enum = {BagIndex={Bag_4=4, ReagentBag=5}}
    C_Item = {GetItemMaxStackSizeByID=function(id) return id==40 and 1 or 20 end,
        GetItemInfo=function(id) return "item",nil,nil,nil,nil,nil,nil,20,nil,nil,nil,nil,nil,nil,nil,nil,id==10 end}
    local transferred = false
    C_Container.GetContainerNumSlots = function(bag)
        if bag == 0 then return 16 elseif bag == 1 then return 7 elseif bag == 5 then return 14 end
        return 0
    end
    C_Container.GetContainerNumFreeSlots = function(bag)
        if bag == 0 then return 14,0 elseif bag == 1 then return 7,0 elseif bag == 5 then return transferred and 13 or 14,0 end
        return 0,0
    end
    C_Container.GetContainerItemInfo = function(bag, slot)
        if bag == 0 and slot <= 2 then return {itemID=10, stackCount=(slot==1 or transferred) and 20 or 6} end
        if bag == 5 and slot == 1 and transferred then return {itemID=10, stackCount=6} end
    end
    s.bags[10] = 26
    local before = assert(mail:FitCrafts(999))
    equal(before.crafts, 21, "batch uses a 14-slot reagent bag and leaves one ordinary slot")
    assert(mail:Start(before.crafts, mail:BuildPlan(before.crafts)))
    equal(#s.commands, 1, "collect the one whole attachment")
    transferred, s.bags[10] = true, 46
    table.remove(s.inbox, 1)
    s:tick()
    equal(mail:IsBusy(), false, "transfer physically confirmed in the reagent bag")
    local after = assert(mail:FitCrafts(999))
    equal(after.free, before.freeAfter, "ordinary slots after pickup match the forecast")
    equal(after.crafts, before.crafts, "same batch fits after collection")
    equal(after.ordinaryAfterCraft, 1, "one ordinary slot free at the end")
    Enum, C_Item = previousEnum, previousItem
end

function cases.rejection_never_counts_as_success()
    local s, mail = fixture({ { id = 10, count = 1 } })
    assert(mail:Start(1))
    s:tick(30)
    equal(#s.commands, 1, "commands after timeout")
    equal(mail:IsBusy(), false, "timeout stops job")
    assert(not s.log[#s.log]:find("Took "), "unconfirmed take reported as successful")
end

function cases.reopening_the_panel_cannot_repeat_an_inflight_take()
    local s, mail = fixture({ { id = 10, count = 1 }, { id = 10, count = 1 } })
    assert(mail:Start(1))
    mail:Stop(nil, true)
    equal(mail:Start(1), false, "previous transfer still in flight")
    equal(#s.commands, 1, "reopening does not send another command")
    s.bags[10] = 1
    table.remove(s.inbox, 1)
    equal(mail:Start(1), false, "confirmed previous transfer covers batch")
    equal(#s.commands, 1, "confirmed batch takes nothing more")
end

function cases.manual_pull_respects_output_space()
    local s, mail = fixture({ { id = 10, count = 20 } }, { free = 3, outputStack = 1 })
    equal(mail:Start(8), false, "insufficient space for batch")
    equal(#s.commands, 0, "commands for oversized batch")
end

function cases.space_is_rechecked_after_a_take()
    local s, mail = fixture({ { id = 10, count = 1 }, { id = 10, count = 1 } }, { outputStack = 1 })
    assert(mail:Start(2))
    table.remove(s.inbox, 1)
    s.bags[10], s.free = 1, 0
    s:tick()
    equal(#s.commands, 1, "commands after bags fill")
    equal(mail:IsBusy(), false, "capacity change stops job")
end

function cases.unknown_attachment_quantity_is_not_assumed_to_be_one()
    local s, mail = fixture({ { id = 10 } })
    mail:Scan()
    equal(mail:Count(10), 0, "count with no stack quantity")
    equal(mail:Start(1), false, "unknown stack refused")
    equal(#s.commands, 0, "commands for unidentified stack")
end

function cases.sparse_attachment_slot_after_manual_take()
    local s, mail = fixture({ { id = 10, count = 1, slot = 12 } })
    assert(mail:Start(1), "remaining attachment should be available")
    equal(s.commands[1].slot, 12, "available attachment position")
end

function cases.crafted_or_looted_bag_items_leave_saved_mail_intact()
    local s, mail = fixture({ { id = 10, count = 6 } })
    mail:Scan()
    InboxFrame.IsShown = function() return false end
    s.bags[10] = 3
    equal(mail:Available(10), 6, "mail after an unrelated bag gain")
    mail:Restore()
    equal(mail:Available(10), 6, "saved mailbox after reload")
end

function cases.click_does_not_take_a_larger_stack_than_previewed()
    local s, mail = fixture({ { id = 10, count = 3 }, { id = 10, count = 20 } })
    local preview = mail:BuildPlan(3)
    table.remove(s.inbox, 1)
    equal(mail:Start(3, preview), false, "changed batch requires review")
    equal(#s.commands, 0, "commands beyond shown amount")
end

function cases.an_empty_inbox_still_supports_a_bag_only_fit()
    local s, mail = fixture({})
    s.bags[10] = 5
    mail:Scan()
    equal(mail:CanReadAttachments(), true, "empty inbox has known contents")
    equal(mail:FitCrafts(999).crafts, 5, "craftable bag-only batch")
end

function cases.unreadable_stack_never_starts_a_blind_take()
    local s, mail = fixture({ { id = 10 } })
    mail:Scan()
    equal(mail:CanReadAttachments(), false, "unreadable stack blocks automatic collection")
    equal(mail:StartBlind(1), false, "blind collection refused")
    equal(#s.commands, 0, "commands for hidden mail")
end

function cases.mail_buttons_apply_the_displayed_fit()
    local s, mail, ns = fixture({ { id = 10, count = 20 } }, { free = 3, outputStack = 1 })
    local buttons, editBox = {}, nil
    local function widget(kind)
        local w = { scripts = {}, visible = true, enabled = true }
        function w:SetScript(name, callback) self.scripts[name] = callback end
        function w:SetText(value) self.label = value end
        function w:GetText() return self.label end
        function w:Show() self.visible = true end
        function w:Hide() self.visible = false end
        function w:IsShown() return self.visible end
        function w:Enable() self.enabled = true end
        function w:Disable() self.enabled = false end
        function w:HasFocus() return self.focus end
        function w:ClearFocus() self.focus = false end
        w.CreateTexture, w.CreateFontString = widget, widget
        if kind == "Button" then buttons[#buttons + 1] = w end
        if kind == "EditBox" then editBox = w end
        return setmetatable(w, { __index = function(_, key)
            if key:match("^[A-Z]") and key ~= "TitleContainer" then return function() end end
        end })
    end
    function ns:DB() return {} end
    function ns:Quantity() return 8 end
    function ns:ItemIcon() return 1 end
    function ns:AddCloseButton() return widget("Button") end
    CreateFrame, UIParent = widget, widget()
    assert(loadfile("MailUI.lua"))("CraftPlan", ns)
    mail:Scan()
    ns.MailUI:TryShow()
    local oversized, fit
    for _, b in ipairs(buttons) do
        if b.label == "Batch too large" then oversized = b end
        if b.label == "Max that fits (1)" then fit = b end
    end
    assert(oversized and not oversized.enabled, "oversized manual pull is disabled")
    assert(fit and fit.enabled, "the computed fit is available")
    local shown = {}
    GameTooltip = {SetOwner=function() end, SetText=function() end, Show=function() end,
        AddLine=function() end, AddDoubleLine=function(_, label, value) shown[label]=value end}
    fit.scripts.OnEnter(fit)
    equal(shown["Ordinary slots free now"], "3", "tooltip starts with current ordinary space")
    equal(shown["Ordinary slots free after pickup"], "2", "tooltip explains space after mail collection")
    equal(shown["Ordinary slots free after crafting (estimate)"], "1", "tooltip shows the retained ordinary spare")
    local count = GetInboxNumItems
    GetInboxNumItems = function() return 1, 4 end
    mail:Scan()
    ns.MailUI:ComputeFit()
    equal(fit.label, "Max that fits (1+)", "partial inbox reports the verified minimum")
    GetInboxNumItems = count
    mail:Scan()
    ns.MailUI:ComputeFit()
    editBox.focus = true
    fit.scripts.OnClick()
    equal(editBox.label, "1", "quantity agrees with the max button")
    equal(#s.commands, 1, "the fitting batch starts")
end

function cases.header_only_mail_has_value_but_no_guessed_slot()
    local s, mail = fixture({{ id = 10, count = 3 }})
    GetInboxItem = nil
    GetInboxHeaderInfo = function() return { items = {{itemID=10, quantity=3}} } end
    mail:Scan()
    equal(mail:Available(10), 3, "known header quantity")
    local fit, facts = mail:FitCrafts(999)
    assert(not fit and facts.unaddressable, "mail with no attachment index explains the missing fit")
    equal(mail:Start(3), false, "absent attachment index")
    equal(#s.commands, 0, "unaddressable stack never taken")
end

function cases.partial_mail_is_identified_after_reload()
    local s, mail = fixture({{ id = 10, count = 3 }})
    GetInboxNumItems = function() return 1, 4 end
    mail:Scan()
    equal(mail:HasCompleteRead(), false, "only one visible message")
    mail:Restore()
    equal(mail:HasCompleteRead(), false, "partial scan retained")
    equal(mail:Available(10), 3, "visible goods are still counted")
end

function cases.one_based_slot_zero_alias_is_not_another_stack()
    local s, mail = fixture({{}})
    GetInboxHeaderInfo = function() return nil, nil, "AH", nil, 0, 0, 30, 2 end
    GetInboxItem = function(_, slot)
        if slot == 0 or slot == 1 then return "Dust", 10, 999, 2 end
        if slot == 12 then return "Shard", 20, 999, 1 end
    end
    mail:Scan()
    equal(mail:Count(10), 2, "aliased slot zero is not a second stack")
    assert(mail:Start(1))
    equal(s.commands[1].slot, 12, "one-based slot after a hole")
end

function cases.legacy_boolean_header_and_texture_tuple()
    local s, mail = fixture({{}})
    GetInboxHeaderInfo = function() return nil, nil, "AH", nil, 0, 0, 30, true end
    GetInboxItem = function(_, slot)
        if slot == 4 then return "Dust", "Interface/Icons/Dust", 4, 2, true end
        if slot == 12 then return "Shard", 134000, 1, 2, true end
    end
    GetInboxItemLink = function(_, slot)
        if slot == 4 then return "|Hitem:10:0|h[Dust]|h" end
        if slot == 12 then return "|Hitem:20:0|h[Shard]|h" end
    end
    mail:Scan()
    equal(mail:Count(10), 4, "legacy stack size is third, not quality")
    equal(mail:Count(20), 1, "numeric legacy texture is not an item ID")
    assert(mail:Start(1))
    equal(s.commands[1].slot, 12, "legacy take addresses confirmed stack")
end

function cases.table_slots_and_unindexed_header_items_are_merged_once()
    local s, mail = fixture({{}})
    GetInboxHeaderInfo, GetInboxItem = nil, nil
    C_Mail = {
        GetNumInboxItems = function() return {visible = 1, total = 1} end,
        GetInboxHeaderInfo = function() return {numAttachments = 3, attachments = {
            {itemID = 10, quantity = 4}, {itemID = 20, quantity = 1, attachmentIndex = 7},
            {itemID = 30, quantity = 5},
        }} end,
        GetInboxItem = function(_, slot)
            if slot == 0 then return {itemLink = "item:10", stackCount = 4} end
        end,
        TakeInboxItem = function(index, slot) s.commands[#s.commands + 1] = {index = index, slot = slot} end,
    }
    TakeInboxItem = function() error("wrong API family") end
    mail:Scan()
    equal(mail:Count(10), 4, "header and readable slot counted once")
    equal(mail:Count(20), 1, "explicit header slot can supply missing entry")
    equal(mail:Count(30), 5, "unindexed header record retained for valuation")
    equal(mail:StackCount(30), 0, "unindexed record cannot be taken")
    assert(mail:Start(1))
    equal(s.commands[1].slot, 7, "matching namespaced take function")
end

function cases.partial_namespaced_data_does_not_mask_complete_global_slot()
    local s, mail = fixture({{id = 10, count = 2}})
    C_Mail = {GetNumInboxItems = function() return 0, 0 end,
        GetInboxItem = function(_, slot) if slot == 1 then return {itemName = "Loading"} end end}
    assert(mail:Start(2))
    equal(s.commands[1].slot, 1, "fallback read and take")
end

function cases.fresh_install_fit_finds_twenty_crafts_with_either_api()
    for _, variant in ipairs({"legacy", "table", "zero"}) do
        local s, mail = fixture({{}}, {free = 22, outputStack = 1})
        local slot = variant == "zero" and 0 or 8
        if variant == "table" then
            GetInboxHeaderInfo, GetInboxItem, TakeInboxItem = nil, nil, nil
            C_Mail = {
                GetNumInboxItems = function() return {visible=1, total=1} end,
                GetInboxHeaderInfo = function() return {hasItem=true} end,
                GetInboxItem = function(_, n)
                    if n == slot then return {itemID=10, quantity=20} end
                end,
                TakeInboxItem = function(index, n) s.commands[#s.commands+1] = {index=index, slot=n} end,
            }
        else
            GetInboxHeaderInfo = function() return nil, nil, "AH", nil, 0, 0, 30, true end
            GetInboxItemLink = function(_, n) if n == slot then return "item:10" end end
            GetInboxItem = function(_, n)
                if n == slot then
                    if variant == "legacy" then return "material", "texturePath", 20, 1, false end
                    return "material", 10, 123, 20
                end
            end
        end
        local fit = assert(mail:FitCrafts(999), variant .. " fresh mailbox has a usable fit")
        equal(fit.crafts, 20, variant .. " maximum")
        assert(mail:Start(20, mail:BuildPlan(fit.crafts)), variant .. " transfer: " .. tostring(s.log[#s.log]))
        equal(s.commands[1].slot, slot, variant .. " take addresses same stack")
    end
end

function cases.unavailable_header_is_loading_instead_of_known_empty()
    local _, mail = fixture({{id=10, count=20}})
    GetInboxHeaderInfo = function() return nil end
    mail:Scan()
    equal(mail.attachmentsLoading, true, "inbox header loading")
    equal(mail:CanReadAttachments(), false, "unknown mail prevents an empty valuation")
    equal(mail:HasCompleteRead(), false, "unreadable header cannot complete a scan")
end

function cases.cod_attachments_do_not_authorize_payment()
    local s, mail = fixture({{id = 10, count = 5}})
    GetInboxHeaderInfo = function() return nil, nil, "Friend", nil, 0, 18000, 3, 1 end
    mail:Scan()
    equal(mail:Count(10), 0, "unpaid COD is not owned material")
    equal(mail:Start(1), false, "normal material pull cannot pay COD")
    equal(#s.commands, 0, "no COD command")
end

local failed = 0
for name, run in pairs(cases) do
    local ok, problem = pcall(run)
    print((ok and "PASS " or "FAIL ") .. name .. (ok and "" or ": " .. tostring(problem)))
    if not ok then failed = failed + 1 end
end
assert(failed == 0, failed .. " mail execution tests failed")
