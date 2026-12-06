-- Alt Mailing: Blizzard's arrow dropdown next to the mail To: box lists your alts. A character joins the list
-- when it opens a mailbox, and the starred one fills To: whenever the Send Mail tab shows it empty. Typing in To:
-- suggests the names on the list first, then Blizzard's own matches, and fills in the best one.

local addonName = ...

local TITLE = C_AddOns.GetAddOnMetadata(addonName, "Title")
local STAR, STAR_OFF = "auctionhouse-icon-favorite", "auctionhouse-icon-favorite-off"
-- Room at a row's right end for the star and the remove button, as Blizzard widens a row for icons there
-- (Blizzard_Menu/MenuTemplates.lua:531).
local ROW_RESERVE = 45

-- The suggestion list under To:, as the whisper box's autocomplete (Blizzard_AutoComplete/AutoComplete.xml): eight
-- 16 px rows from 8 below the border, text 16 in from each side, and Press Tab 4 under the rows in a 12 px line.
local SUGGESTION = { ROWS = 8, ROW = 16, TOP = 8, INSET = 16, TIGHT = 4, HINT = 12 }
-- The To: box's art starts 8 left of the box (Blizzard_MailFrame/MailFrame.xml:608), and Blizzard's list overlaps
-- the box by 3 so its border meets the art (AUTOCOMPLETE_DEFAULT_Y_OFFSET, Blizzard_AutoComplete/AutoComplete.lua:130).
local ART_LEFT, OVERLAP = 8, 3
-- Forever names are a first name and a surname (Blizzard_FrameXMLUtil/Camelot/NameUtil.lua:17).
local SEPARATOR = Constants.CharacterNameSeparatorConsts.CHARACTERNAME_SURNAME_SEPARATOR

local db, me, dropdown, suggestions

local function Print(message)
  print(NORMAL_FONT_COLOR:WrapTextInColorCode("[" .. TITLE .. "]") .. ": " .. message)
end

local function PrintWelcome()
  Print("Adds an arrow next to the mail To: box that lists your alts. Open a mailbox once on each alt to add it. "
    .. "Type /am help for the commands.")
end

-- The list: full Forever names ("Main Secondary") as keys, the class file for recorded alts, true for names
-- added by hand.
local function Label(name)
  local class = db.alts[name]
  local color = class ~= true and C_ClassColor.GetClassColor(class)
  return color and color:WrapTextInColorCode(name) or name
end

local function ToText()
  return strtrim(SendMailNameEditBox:GetText())
end

local function IsInTo(name)
  return ToText() == name
end

local function Fill(name)
  SendMailNameEditBox:SetText(name)
end

-- An empty To: box gets the favorite, on the Send Mail tab and again after each send. Selected, so typing
-- replaces it. A reply keeps its sender, which Blizzard writes after the tab shows.
local function Prefill()
  local box = SendMailNameEditBox
  if db.favorite and db.favorite ~= me and box:GetText() == "" then
    box:SetText(db.favorite)
    box:HighlightText()
  end
end

-- Suggestions while typing in To:. Blizzard's own list is switched off on this box only, because its AutoCompleteBox
-- also serves the chat edit boxes and addon results in it would taint them. This list takes its place: the names on
-- the list first, then what Blizzard would have suggested.

-- Blizzard's matches can be secret in restricted content, where an addon may hold them but not compare them.
local function CanAccess(value)
  if type(value) == "nil" then return true end
  local ok, accessible = pcall(canaccessvalue, value)
  return ok and accessible == true
end

-- 1 when the name starts with what was typed, 2 when its surname does.
local function Rank(name, typed)
  local lower = name:lower()
  if lower:sub(1, #typed) == typed then return 1 end
  if lower:find(SEPARATOR .. typed, 1, true) then return 2 end
end

-- Matches best first: names on the list by rank, the favorite and then A to Z within a rank, then Blizzard's own
-- results for the mail box (AUTOCOMPLETE_LIST.MAIL) in its order, each name once and never the character you are
-- on. Blizzard's rows say in grey where a name comes from, with the labels its colorblind mode uses
-- (AutoComplete.lua:275). A single match that is already typed in full shows no list (AutoComplete.lua:203).
local function Matches(box, text)
  local typed, matches, seen = text:lower(), {}, {}
  if typed == "" then return matches end
  if me then seen[me:lower()] = true end

  for name in pairs(db.alts) do
    local rank = name ~= me and Rank(name, typed)
    if rank then matches[#matches + 1] = { name = name, label = Label(name), rank = rank, prefix = rank == 1 } end
  end
  table.sort(matches, function(a, b)
    if a.rank ~= b.rank then return a.rank < b.rank end
    if (a.name == db.favorite) ~= (b.name == db.favorite) then return a.name == db.favorite end
    return a.name:lower() < b.name:lower()
  end)
  for _, entry in ipairs(matches) do seen[entry.name:lower()] = true end

  local list = AUTOCOMPLETE_LIST.MAIL
  local results = C_AutoComplete.GetAutoCompleteResults(text, SUGGESTION.ROWS + 1, box:GetUTF8CursorPosition(), true,
    list.include, list.exclude)
  for _, result in ipairs(results) do
    if CanAccess(result.name) then
      local name = Ambiguate(result.name, "mail")
      if not seen[name:lower()] then
        seen[name:lower()] = true
        local key = AUTOCOMPLETE_COLOR_KEYS[result.priority]
        local detail = key and key.text ~= "" and GRAY_FONT_COLOR:WrapTextInColorCode(key.text)
        matches[#matches + 1] = { name = name, label = detail and name .. " " .. detail or name,
          prefix = Rank(name, typed) == 1 }
      end
    end
  end

  if #matches == 1 and matches[1].name == text then matches[1] = nil end
  return matches
end

local function Listing()
  return suggestions:IsShown()
end

-- What the last autofill wrote, so its own text change keeps the list open.
local filled

local function HideSuggestions()
  filled = nil
  if Listing() then suggestions:Hide() end
end

-- The selected row keeps its highlight, as AutoComplete_SetSelectedIndex locks it.
local function Select(index)
  suggestions.selected = index
  for i, row in ipairs(suggestions.rows) do
    if i == index then row:LockHighlight() else row:UnlockHighlight() end
  end
end

-- Tab, Shift-Tab and the arrows walk the matches and wrap round, as AutoComplete_IncrementSelection does.
local function Walk(step)
  if not Listing() then return false end
  Select((suggestions.selected - 1 + step) % suggestions.count + 1)
  return true
end

-- A pick replaces the box's text and leaves the cursor at its end, as AutoCompleteButton_OnClick does.
local function Pick(entry)
  local box = SendMailNameEditBox
  HideSuggestions()
  box:SetText(entry.name)
  box:SetCursorPosition(#entry.name)
end

-- Shows the matches under the box, the first selected, and returns them. More than eight turn the last row into
-- CONTINUED. The list is at least as wide as the box's art and grows to fit its longest row, as Blizzard's list
-- grows for this narrow box (AutoComplete.lua:286). It opens above the box where the screen has no room below.
local function ShowSuggestions(box, text)
  local matches = Matches(box, text)
  if #matches == 0 then
    HideSuggestions()
    return matches
  end

  local shown = math.min(#matches, SUGGESTION.ROWS)
  local more = #matches > SUGGESTION.ROWS
  local widest = suggestions.hint:GetUnboundedStringWidth()
  for i, row in ipairs(suggestions.rows) do
    row.entry = matches[i]
    if more and i == shown then
      row.entry = nil
      row:SetText(CONTINUED)
      row:Disable()
    elseif row.entry then
      row:SetText(row.entry.label)
      row:Enable()
    end
    row:SetShown(i <= shown)
    if i <= shown then widest = math.max(widest, row:GetFontString():GetUnboundedStringWidth()) end
  end
  suggestions.count = more and shown - 1 or shown

  local width = math.ceil((widest + 2 * SUGGESTION.INSET) / 8) * 8
  local height = 2 * SUGGESTION.TOP + shown * SUGGESTION.ROW + SUGGESTION.TIGHT + SUGGESTION.HINT
  suggestions:SetSize(math.max(width, box:GetWidth() + ART_LEFT), height)
  suggestions:ClearAllPoints()
  local bottom = box:GetBottom()
  if bottom and bottom + OVERLAP < height then
    suggestions:SetPoint("BOTTOMLEFT", box, "TOPLEFT", -ART_LEFT, -OVERLAP)
  else
    suggestions:SetPoint("TOPLEFT", box, "BOTTOMLEFT", -ART_LEFT, OVERLAP)
  end

  -- Arrow keys reach the box while the list shows, as AutoComplete_Update sets them (AutoComplete.lua:174).
  if not Listing() then
    suggestions.arrows = box:GetAltArrowKeyMode()
    box:SetAltArrowKeyMode(false)
    suggestions:Show()
  end
  Select(1)
  return matches
end

-- A typed letter at the end of the box fills in the rest of the best match and highlights it, so the next letter
-- replaces it, as Blizzard does on this box (addHighlightedText, MailFrame.xml:631) through
-- AutoCompleteEditBox_AddHighlightedText (AutoComplete.lua:392-411). The list updates before the fill, which changes
-- the text without player input.
local function Autofill(box)
  local text = box:GetText()
  if box:GetUTF8CursorPosition() ~= strlenutf8(text) then return end
  local best = ShowSuggestions(box, text)[1]
  if not best or not best.prefix or best.name == text then return end
  filled = best.name
  box:SetText(best.name)
  box:HighlightText(#text, #best.name)
  box:SetCursorPosition(#text)
end

-- Runs a key's own handler only when the list doesn't take the key.
local function Intercept(box, script, handler)
  local original = box:GetScript(script)
  box:SetScript(script, function(self, ...)
    if not handler(self, ...) and original then original(self, ...) end
  end)
end

-- One popup built like Blizzard's AutoCompleteBox: a TooltipBackdropTemplate box, AutoCompleteButtonTemplate rows
-- whose text is cut at the right edge, and Press Tab in light grey. The rows replace the template's OnClick, which
-- writes to Blizzard's own box. Named, so each row's "$parentText" names its own text.
local function SetupSuggestions()
  local box = SendMailNameEditBox
  AutoCompleteEditBox_SetAutoCompleteSource(box, nil)

  suggestions = CreateFrame("Frame", "AltMailingSuggestions", box, "TooltipBackdropTemplate")
  suggestions:SetFrameStrata("TOOLTIP")
  suggestions:EnableMouse(true)
  suggestions:Hide()
  suggestions.rows = {}
  for i = 1, SUGGESTION.ROWS do
    local row = CreateFrame("Button", "AltMailingSuggestionsButton" .. i, suggestions, "AutoCompleteButtonTemplate")
    row:SetHeight(SUGGESTION.ROW)
    local top = -(SUGGESTION.TOP + (i - 1) * SUGGESTION.ROW)
    row:SetPoint("TOPLEFT", 0, top)
    row:SetPoint("TOPRIGHT", 0, top)
    local text = row:GetFontString()
    text:ClearAllPoints()
    text:SetPoint("LEFT", SUGGESTION.INSET, 0)
    text:SetPoint("RIGHT", -SUGGESTION.INSET, 0)
    text:SetJustifyH("LEFT")
    text:SetWordWrap(false)
    row:SetScript("OnClick", function(self) Pick(self.entry) end)
    suggestions.rows[i] = row
  end
  local hint = suggestions:CreateFontString(nil, "ARTWORK", "GameFontDisable")
  hint:SetPoint("BOTTOMLEFT", SUGGESTION.INSET, SUGGESTION.TOP)
  hint:SetText(LIGHTGRAY_FONT_COLOR:WrapTextInColorCode(PRESS_TAB))
  suggestions.hint = hint

  -- Hidden with the mail window, it stays closed when the window opens again. The box gets its arrow keys back.
  suggestions:SetScript("OnHide", function(self)
    self:Hide()
    filled = nil
    if self.arrows ~= nil then
      box:SetAltArrowKeyMode(self.arrows)
      self.arrows = nil
    end
  end)

  -- Typing lists the matches. Backspace closes the list, as Blizzard's does (AutoComplete.lua:382), and any other
  -- change of the text closes it, unless it is the autofill's own.
  box:HookScript("OnTextChanged", function(self, userInput)
    if filled and self:GetText() == filled then return end
    filled = nil
    if userInput and not self.disallowAutoComplete then
      ShowSuggestions(self, self:GetText())
    else
      HideSuggestions()
    end
  end)
  box:HookScript("OnChar", Autofill)
  box:HookScript("OnEditFocusLost", HideSuggestions)
  box:HookScript("OnArrowPressed", function(_, key)
    if key == "UP" then Walk(-1) elseif key == "DOWN" then Walk(1) end
  end)
  Intercept(box, "OnTabPressed", function() return Walk(IsShiftKeyDown() and -1 or 1) end)
  Intercept(box, "OnEnterPressed", function()
    local row = Listing() and suggestions.rows[suggestions.selected]
    if row and row.entry then
      Pick(row.entry)
      return true
    end
  end)
  Intercept(box, "OnEscapePressed", function()
    if Listing() then
      HideSuggestions()
      return true
    end
  end)
  -- A click on the list keeps the box's focus, as SearchBoxListMixin's HasStickyFocus does.
  function box:HasStickyFocus()
    return suggestions:IsVisible() and DoesAncestryIncludeAny(suggestions, GetMouseFoci())
  end
end

-- A row's star and remove button, as Edit Mode's layout dropdown puts its gear and delete buttons
-- (Blizzard_EditMode/Shared/EditModeManager.lua:1410-1423). The star always shows, filled on the favorite. The
-- remove button shows on hover, left of it.
local function AttachStar(button, name)
  local favorite = name == db.favorite
  local star = MenuTemplates.AttachBasicButton(button)
  star:SetNormalAtlas(favorite and STAR or STAR_OFF)
  star:SetHighlightAtlas(favorite and STAR or STAR_OFF, "ADD")
  MenuTemplates.SetUtilityButtonAnchor(star, MenuVariants.GearButtonAnchor, button)
  MenuUtil.HookTooltipScripts(star, function(tooltip)
    GameTooltip_SetTitle(tooltip, favorite and BATTLE_PET_UNFAVORITE or BATTLE_PET_FAVORITE)
    GameTooltip_AddNormalLine(tooltip, "The favorite fills in the To: box every time the Send Mail tab opens.")
  end)
  MenuTemplates.SetUtilityButtonClickHandler(star, function()
    db.favorite = not favorite and name or nil
    dropdown:GenerateMenu()
  end)
  return star
end

local function AttachRemove(button, name, star)
  local remove = MenuTemplates.AttachAutoHideCancelButton(button)
  MenuTemplates.SetUtilityButtonAnchor(remove, MenuVariants.CancelButtonAnchor, star)
  MenuUtil.HookTooltipScripts(remove, function(tooltip)
    GameTooltip_SetTitle(tooltip, REMOVE)
    GameTooltip_AddNormalLine(tooltip, "Takes this name off the list. An alt comes back when it opens a mailbox.")
  end)
  MenuTemplates.SetUtilityButtonClickHandler(remove, function()
    db.alts[name] = nil
    if db.favorite == name then db.favorite = nil end
    dropdown:GenerateMenu()
  end)
end

local function AddBlocker(typed)
  if typed == "" then return "Type a name in the To: box first." end
  if db.alts[typed] then return "This name is already on the list." end
end

-- The menu: every alt but the one you are on, A to Z, then Add for the name typed in To:.
local function Generate(_, root)
  local names = {}
  for name in pairs(db.alts) do
    if name ~= me then names[#names + 1] = name end
  end
  table.sort(names)

  if #names == 0 then
    root:CreateButton("No alts yet. Open a mailbox once on each alt."):SetEnabled(false)
  end
  for _, name in ipairs(names) do
    local radio = root:CreateRadio(Label(name), IsInTo, Fill, name)
    radio:SetTooltip(function(tooltip)
      GameTooltip_SetTitle(tooltip, name)
      GameTooltip_AddNormalLine(tooltip, "Fills in the To: box.")
    end)
    radio:AddInitializer(function(button)
      button.fontString:SetWidth(button.fontString:GetWidth() + ROW_RESERVE)
      AttachRemove(button, name, AttachStar(button, name))
    end)
  end

  root:CreateDivider()
  local typed = ToText()
  local blocker = AddBlocker(typed)
  local add = root:CreateButton(blocker and ADD or ADD .. " " .. typed, function()
    db.alts[typed] = true
    dropdown:GenerateMenu()
    return MenuResponse.Open
  end)
  add:SetEnabled(not blocker)
  add:SetTooltip(function(tooltip)
    GameTooltip_SetTitle(tooltip, ADD)
    if blocker then
      GameTooltip_AddErrorLine(tooltip, blocker)
    else
      GameTooltip_AddNormalLine(tooltip, "Adds the name in the To: box to the list.")
    end
  end)
end

-- Blizzard's yellow callout at the arrow, once per account (chat-and-onboarding: Help tip).
local function AttachTip(target, text, targetPoint)
  local tip
  local info = {
    text = text,
    buttonStyle = HelpTip.ButtonStyle.Close,
    targetPoint = targetPoint,
    onAcknowledgeCallback = function() db.tipSeen = true end,
  }
  local function ShowTip()
    if db.tipSeen or (tip and tip:IsShown()) then return end
    if not tip then
      tip = CreateFrame("Frame", nil, target, "HelpTipTemplate")
      tip.width = HelpTip.width
      tip:SetWidth(tip.width)
    end
    tip:Reset()
    tip:Init(target, info, target)
    tip:Show()
  end
  target:HookScript("OnShow", ShowTip)

  local function Retire()
    if tip and tip.info then tip:Acknowledge() else db.tipSeen = true end
  end
  return ShowTip, Retire
end

local ShowTip

local function Setup()
  MailFrame:HookScript("OnShow", function()
    me = NameUtil.GetUnmodifiedUnitFullName("player")
    db.alts[me] = select(2, UnitClass("player"))
  end)
  SendMailFrame:HookScript("OnShow", Prefill)
  hooksecurefunc("SendMailFrame_Reset", Prefill)
  SetupSuggestions()

  -- The arrow beside the box, where the talents frame puts its search options arrow
  -- (Blizzard_PlayerSpells/Camelot/ClassTalents/Blizzard_ClassTalentsFrame.lua:251).
  dropdown = CreateFrame("DropdownButton", nil, SendMailFrame, "WowStyle1ArrowDropdownTemplate")
  dropdown:SetPoint("LEFT", SendMailNameEditBox, "RIGHT", 3, -2)
  dropdown:SetupMenu(Generate)
  dropdown:HookScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip_SetTitle(GameTooltip, TITLE)
    GameTooltip_AddNormalLine(GameTooltip, "Pick an alt to mail. A starred alt fills in every time.")
    GameTooltip:Show()
  end)
  dropdown:HookScript("OnLeave", GameTooltip_Hide)

  local Retire
  ShowTip, Retire = AttachTip(dropdown, "Click this arrow to pick an alt, and star one to fill it in every time.",
    HelpTip.Point.RightEdgeCenter)
  dropdown:RegisterCallback(DropdownButtonMixin.Event.OnMenuOpen, function()
    if GameTooltip:IsOwned(dropdown) then GameTooltip:Hide() end
    Retire()
  end, dropdown)
end

EventUtil.ContinueOnAddOnLoaded(addonName, function()
  local firstRun = AltMailingDB == nil
  AltMailingDB = AltMailingDB or { alts = {} }
  db = AltMailingDB
  EventUtil.ContinueOnAddOnLoaded("Blizzard_MailFrame", Setup)
  if firstRun then EventUtil.ContinueOnPlayerLogin(PrintWelcome) end
end)

SLASH_ALTMAILING1, SLASH_ALTMAILING2 = "/altmailing", "/am"
SlashCmdList.ALTMAILING = function(message)
  local command = strtrim(message):lower()
  if command == "" or command == "help" or command == "?" then
    Print("Open the Send Mail tab and click the arrow next to To: to pick an alt. "
      .. "Type /am intro to see the welcome line and the tip again, or /am help for this list.")
  elseif command == "intro" then
    PrintWelcome()
    db.tipSeen = nil
    if ShowTip and dropdown:IsVisible() then ShowTip() end
  else
    Print("Unknown command. Type /am help for the list.")
  end
end
