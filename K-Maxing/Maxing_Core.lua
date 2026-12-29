--[[
BalenciagaMaxing: Core.lua

Watches the damage meter (the open Details! window when Details is loaded,
else Forever's built-in C_DamageMeter / DamageMeterSessionWindow1) for the
moment the player becomes the #1 damage dealer in combat. While #1: plays
music, pulses logo to track loudness, and updates a timer. On loss: smooth 2s audio 
and red timer fadeout. Still #1 when the fight ends: the same fadeout, in green.

Includes "Avada Balenciaga": whoever takes #1 from you is named on a banner,
straight from the meter (a SECRET name in combat, which the game still
draws). If the meter gives no name, a K-Maxing user's own claim, sent over
Addon Comm Channels, names them instead.
--]]

local addonName, ns = ...

-----------------------------------------------------------------------
-- Config & DB Init
-----------------------------------------------------------------------

local ANNOUNCE_ENABLED = false 
local ANNOUNCE_COOLDOWN = 300 
local POLL_INTERVAL = 0.5 
local BEAT_PERIOD = 60 / 126.05 
local COLOR_CYCLE_SECONDS = 0.6 
local COMBAT_GRACE_PERIOD = 5 
local FADE_OUT_DURATION = 2.0 
local STOLEN_FADE_OUT_DURATION = 0.5
local SNAP_THRESHOLD = 25 

local COMM_PREFIX = "BALENCIAGA_PING"

local LOGO_TEXCOORD_LEFT = 0.15771484
local LOGO_TEXCOORD_RIGHT = 0.84277344
local LOGO_TEXCOORD_TOP = 0.31152344
local LOGO_TEXCOORD_BOTTOM = 0.78710938
local LOGO_ASPECT = 1403 / 487 

local LOGO_WIDTH_MIN = 220
local LOGO_WIDTH_MAX = 420
local GLOW_SCALE_OF_LOGO = 1.6

local RADICAL_COLORS = {
	{ 1.00, 0.08, 0.58 }, -- hot pink
	{ 0.00, 1.00, 1.00 }, -- cyan
	{ 0.60, 1.00, 0.00 }, -- neon lime
	{ 1.00, 0.50, 0.00 }, -- neon orange
	{ 0.70, 0.00, 1.00 }, -- electric purple
}

if math.randomseed then
	math.randomseed(GetTime())
end

-----------------------------------------------------------------------
-- Addon Comm Network (K-Targeter Compatible Communication System)
-----------------------------------------------------------------------


if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then
	C_ChatInfo.RegisterAddonMessagePrefix(COMM_PREFIX)
elseif RegisterAddonMessagePrefix then
	RegisterAddonMessagePrefix(COMM_PREFIX)
end

-- Returns true only if the message went out. In a dungeon lockdown the
-- client refuses addon messages (with a result code, or an error), and that
-- must never break the caller.
-- /kmax debug: print each step of working out who took #1.
local debugOn = false
local function Debug(text)
	if debugOn then print("|cffff69b4[K-Maxing debug]|r " .. text) end
end

-- Logs a send, but only when its outcome changes, so a retry loop held back
-- by a lockdown prints one line, not two a second.
local lastSendLog = {}
local function DebugSend(message, channel, ok, result)
	if not debugOn then return end
	local outcome
	if not ok then
		outcome = "error " .. tostring(result)
	else
		outcome = tostring(result)
		local codes = Enum and Enum.SendAddonMessageResult
		if codes and type(result) == "number" then
			for name, code in pairs(codes) do
				if code == result then outcome = name .. " (" .. result .. ")" end
			end
		end
	end
	local kind = message:match("^[^:]+")
	if lastSendLog[kind] == outcome then return end
	lastSendLog[kind] = outcome
	Debug("send " .. message .. " to " .. channel .. ": " .. outcome)
end

-- With a target, whispers that player instead of the group.
local function SendComm(message, target)
	local sendFunc = (C_ChatInfo and C_ChatInfo.SendAddonMessage) or SendAddonMessage
	if not sendFunc then return false end

	local channel
	if target then
		channel = "WHISPER"
	elseif IsInRaid and IsInRaid() then
		channel = "RAID"
	elseif (IsInGroup and IsInGroup()) or (GetNumPartyMembers and GetNumPartyMembers() > 0) then
		channel = "PARTY"
	else
		return false
	end
	local ok, result = pcall(sendFunc, COMM_PREFIX, message, channel, target)
	DebugSend(message, channel, ok, result)
	if not ok then return false end
	if issecretvalue and issecretvalue(result) then return true end
	local codes = Enum and Enum.SendAddonMessageResult
	if type(result) == "number" and codes and codes.Success ~= nil then
		return result == codes.Success
	end
	return result ~= false
end

-----------------------------------------------------------------------
-- Player names and surnames
--
-- Every Forever character has a surname ("Sabine Felfingers"). The game
-- gives it to addons in the place where other WoW clients put the realm:
--   UnitName(unit)               "Sabine", "Felfingers" (other players)
--   UnitName("player")           "Kain" (your first name only)
--   GetUnitName("player", true)  "Kain Mercer"
--   addon message senders        "Sabine Felfingers-Unknown"
--   guild roster                 "Sabine-Felfingers"
-- The realm functions only give the server's internal name
-- ("CAMWOWAU1Realm2PvP") or nothing, so that, "Unknown" and anything with a
-- digit in it are never a surname. Names are shown as "Name Surname" (or
-- "Name" when the surname isn't known), and two names are the same player
-- when the first names match and, where both have one, the surnames too.
-----------------------------------------------------------------------

local function Readable(v)
	return type(v) == "string" and not (issecretvalue and issecretvalue(v)) and v ~= ""
end

-- The server's internal name, squashed and in lower case ("camwowau1realm2pvp").
local function ServerName()
	local realmFuncs = { GetNormalizedRealmName, GetRealmName }
	for i = 1, 2 do
		local ok, realm = pcall(realmFuncs[i])
		if ok and Readable(realm) then return (realm:gsub("[%s%-]", "")):lower() end
	end
end

-- Whether the second half of a name is not a real surname.
local function IsJunkSurname(word)
	if not Readable(word) then return true end
	local low = word:lower()
	if low == "unknown" or word:find("%d") then return true end
	return low == ServerName()
end

-- First letter up, the rest as written ("felfingers" -> "Felfingers").
local function Capitalise(word)
	local first = word:sub(1, 1)
	if first:byte() < 128 then return first:upper() .. word:sub(2) end
	return word
end

-- Any readable name, in any of the forms above, with UnitName's second
-- return if there is one -> first name, surname (nil when there's no real
-- surname). A SECRET name gives nil: it can't be read, only shown.
local function ParseName(name, surname)
	if not Readable(name) then return nil end
	local words = {}
	for word in name:gsub("%-", " "):gmatch("%S+") do words[#words + 1] = word end
	if Readable(surname) then table.insert(words, 2, surname) end
	if not words[1] then return nil end
	for i = 2, #words do
		if not IsJunkSurname(words[i]) then return words[1], Capitalise(words[i]) end
	end
	return words[1]
end

-- "Name Surname", or "Name" when there's no surname; nil when unreadable.
local function DisplayName(name, surname)
	local first, last = ParseName(name, surname)
	if not first then return nil end
	return last and (first .. " " .. last) or first
end

-- Your first name and, once the game has given it, your surname.
local mySurname
local function MyNames()
	local me, second = UnitName("player")
	if not Readable(me) then return nil end
	if not mySurname then
		local _, fromUnit = ParseName(me, second)
		mySurname = fromUnit
	end
	if not mySurname and GetUnitName then
		local ok, full = pcall(GetUnitName, "player", true)
		local first, last = ParseName(ok and full or nil)
		if first and first:lower() == me:lower() then mySurname = last end
	end
	return me, mySurname
end

-- Whether a readable name is our own character, in any of those forms. Our
-- own party messages come back to us, and must never count as someone else.
local function IsMe(name, surname)
	local first, last = ParseName(name, surname)
	local me, mine = MyNames()
	if not (first and me) or first:lower() ~= me:lower() then return false end
	return not (last and mine) or last:lower() == mine:lower()
end

local function PlayerClass()
	local _, class = UnitClass("player")
	return class
end

-- Says hello to K-Maxing users in the group. 1.0.1 and 1.1.0 only name
-- players who did, so we still send it.
local function BroadcastPresence()
	SendComm("PING")
	SendComm("USER:" .. (PlayerClass() or "?"))
end

-- The rest of the group and their classes: { ["Name Surname"] = "ROGUE" }. Names are
-- SECRET in a dungeon fight, so this keeps the last readable ones.
local groupClasses = {}

-- The other group members' unit ids: "party1".."party4", or in a raid
-- "raid1".."raid40" (which include us; IsMe leaves us out).
local function GroupUnits()
	if IsInRaid and IsInRaid() then
		local units = {}
		for i = 1, 40 do units[i] = "raid" .. i end
		return units
	end
	return { "party1", "party2", "party3", "party4" }
end

local function RefreshGroupClasses()
	local fresh, complete = {}, true
	for _, unit in ipairs(GroupUnits()) do
		if UnitExists and UnitExists(unit) then
			local unitName, unitSurname = UnitName(unit)
			local _, unitClass = UnitClass(unit)
			local readable = type(unitName) == "string" and type(unitClass) == "string"
				and not (issecretvalue and (issecretvalue(unitName) or issecretvalue(unitClass)))
			if readable then
				if not IsMe(unitName, unitSurname) then
					fresh[DisplayName(unitName, unitSurname) or unitName] = unitClass
				end
			else
				complete = false
			end
		end
	end
	if complete then
		groupClasses = fresh
	else
		for unitName, unitClass in pairs(fresh) do groupClasses[unitName] = unitClass end
	end
end

-- The one other group member of this class, if there is exactly one. The
-- name is plain and, since we're left out, can never be ours.
local function OnlyGroupMemberOfClass(class)
	local found
	for memberName, memberClass in pairs(groupClasses) do
		if memberClass == class then
			if found then return nil end
			found = memberName
		end
	end
	return found
end

-- Who took #1, told by the mod itself: the backup for when the meter's row
-- has no name at all. Each K-Maxing user can see whether they themselves are
-- #1 (the meter's isLocalPlayer flag stays readable), so whoever takes #1
-- sends "TOP" to the group, and the player who lost it can name them.
--
-- In a dungeon lockdown the message can't go out. Then the claim is retried
-- until the client allows it, saying how long ago #1 was taken ("TOP:12.5"),
-- but only until the fight ends: the banner is for mid-fight, never after.
local TOP_CLAIM_WINDOW = 5 -- a claim must come from at most this long before we lost #1
local TOP_CLAIM_SLACK = 1 -- the two meters can disagree for about this long

local pendingClaimAt = nil -- when we took #1, until the claim gets out
local lastTopClaimName, lastTopClaimTime = nil, 0
local lastSeenTopTime = 0 -- last poll that saw us at #1
local pendingSteal = nil -- set when we lost #1 to a hidden name: { lostAt, seenTop }

-- Whether a claim of #1 made at claimTime explains losing #1 at lostAt.
local function ClaimFits(claimTime, seenTop, lostAt)
	return claimTime >= seenTop - TOP_CLAIM_SLACK
		and claimTime >= lostAt - TOP_CLAIM_WINDOW
		and claimTime <= lostAt + TOP_CLAIM_SLACK
end

local function SendPendingClaim()
	local ago = GetTime() - pendingClaimAt
	local message = ago < POLL_INTERVAL and "TOP" or string.format("TOP:%.1f", ago)
	if SendComm(message) then pendingClaimAt = nil end
end

-- /kmax fake <name>: a pretend K-Maxing user for testing in game. Each time
-- we lose #1, the fake user claims it. The claim is sent as an addon message
-- ("FAKETOP", which other clients ignore), so a lockdown holds it back and
-- it is retried like a real one; once a send goes through, we take the
-- claim ourselves rather than waiting for the message to come back.
local fakeUserName = nil
local pendingFakeClaimAt = nil

-- /kmax lose [name]: for testing in game, the meter is read as if someone
-- had passed you (shown as <name>, or with no name at all, which leaves it
-- to /kmax fake), until combat ends or /kmax lose off. Holds the pretend
-- #1's name, HIDDEN_NAME for none, or false when off.
local simulatedLoss = false

-- The top row's name when the meter won't give it (hidden, or missing).
local HIDDEN_NAME = {}

-- The K-Maxing user who claimed #1 since we were last seen there, if any.
local function TakeRecentTopClaimer()
	local name = lastTopClaimName
	if not name then return nil end
	lastTopClaimName = nil
	if not ClaimFits(lastTopClaimTime, lastSeenTopTime, GetTime()) then return nil end
	return name
end

-----------------------------------------------------------------------
-- Strobe effects
-----------------------------------------------------------------------

local STROBE_SEQUENTIAL = 1
local STROBE_RANDOM_JUMP = 2
local STROBE_FLASH = 3
local STROBE_RAINBOW = 4

local STROBE_MODE_SWITCH_INTERVAL = 4

local function PickStrobeMode(intensity)
	local roll = math.random()
	if intensity < 0.35 then
		return STROBE_SEQUENTIAL
	elseif intensity < 0.6 then
		return (roll < 0.5) and STROBE_SEQUENTIAL or STROBE_RANDOM_JUMP
	elseif intensity < 0.8 then
		if roll < 0.34 then return STROBE_RANDOM_JUMP
		elseif roll < 0.67 then return STROBE_RAINBOW
		else return STROBE_FLASH end
	else
		return (roll < 0.6) and STROBE_FLASH or STROBE_RAINBOW
	end
end

local function HSVtoRGB(h, s, v)
	local i = math.floor(h * 6) % 6
	local f = h * 6 - math.floor(h * 6)
	local p = v * (1 - s)
	local q = v * (1 - f * s)
	local u = v * (1 - (1 - f) * s)
	if i == 0 then return v, u, p
	elseif i == 1 then return q, v, p
	elseif i == 2 then return p, q, v
	elseif i == 3 then return p, q, v
	elseif i == 4 then return u, p, v
	else return v, p, q end
end

-----------------------------------------------------------------------
-- Real, measured loudness envelope of the track
-----------------------------------------------------------------------

local ENERGY_ENVELOPE = {
	0.000, 0.142, 0.135, 0.188, 0.175, 0.135, 0.244, 0.192, 0.095, 0.225,
	0.282, 0.128, 0.074, 0.220, 0.379, 0.089, 0.300, 0.322, 0.425, 0.158,
	0.426, 0.436, 0.135, 0.259, 0.455, 0.610, 0.694, 0.149, 0.152, 0.181,
	0.240, 0.181, 0.283, 0.327, 0.280, 0.114, 0.226, 0.263, 0.164, 0.316,
	0.374, 0.343, 0.669, 0.996, 0.916, 0.883, 0.715, 0.623, 0.426, 0.430,
	0.430, 0.459, 0.397, 0.395, 0.745, 0.838, 0.363, 0.254, 0.249, 0.238,
	0.281, 0.294, 0.232, 0.278, 0.326, 0.144, 0.189, 0.256, 0.094, 0.407,
	0.722, 0.524, 0.519, 0.514, 0.486, 0.411, 0.362, 0.381, 0.542, 0.734,
	0.961, 0.916, 0.766, 0.585, 0.080, 0.397, 0.639, 0.766, 0.228, 0.155,
	0.304, 0.340, 0.243, 0.318, 0.301, 0.300, 0.293, 0.160, 0.149, 0.218,
	0.292, 0.423, 0.557, 0.881, 1.000, 0.916, 0.707, 0.510, 0.609, 0.461,
	0.560, 0.548, 0.491, 0.144, 0.602, 0.583, 0.971, 0.615, 0.255, 0.142,
	0.100, 0.087, 0.039, 0.268, 0.299, 0.183, 0.478, 0.825, 0.866, 0.824,
	0.704, 0.489, 0.659, 0.117, 0.289, 0.256, 0.150, 0.159, 0.036, 0.470,
	0.636, 0.608, 0.187, 0.183, 0.419, 0.116, 0.108, 0.078, 0.197, 0.173,
	0.401, 0.432, 0.548, 0.415, 0.386, 0.336,
}

local function EnergyAt(t)
	local n = #ENERGY_ENVELOPE
	if n == 0 then return 0.3 end
	if t <= 0 then return ENERGY_ENVELOPE[1] end
	local lastSampleTime = n - 1
	if t >= lastSampleTime then return ENERGY_ENVELOPE[n] end
	local i0 = math.floor(t)
	local frac = t - i0
	local v0 = ENERGY_ENVELOPE[i0 + 1]
	local v1 = ENERGY_ENVELOPE[i0 + 2] or v0
	return v0 + (v1 - v0) * frac
end

-----------------------------------------------------------------------
-- Built-in DamageMeter integration (Forever)
--
-- Confirmed via /dmdump against DamageMeterSessionWindow1: the ScrollBox's
-- DataProvider entries carry an `isLocalPlayer` flag directly, so we don't
-- need to name-match against UnitName("player")/realm suffixes at all --
-- the game tells us which row is us.
-----------------------------------------------------------------------

local function GetMeterDataProvider()
	if not (C_DamageMeter and C_DamageMeter.IsDamageMeterAvailable and C_DamageMeter.IsDamageMeterAvailable()) then
		return nil
	end
	local win = _G.DamageMeterSessionWindow1
	if not win or type(win.GetScrollBox) ~= "function" then return nil end
	local scrollBoxOk, scrollBox = pcall(win.GetScrollBox, win)
	if not scrollBoxOk or not scrollBox then return nil end
	if type(scrollBox.HasDataProvider) == "function" then
		local hasOk, has = pcall(scrollBox.HasDataProvider, scrollBox)
		if not hasOk or not has then return nil end
	end
	local providerOk, provider = pcall(scrollBox.GetDataProvider, scrollBox)
	if not providerOk or not provider then return nil end
	return provider
end

-- The current fight's damage rows straight from the game, already ranked
-- (row 1 = top), the way Details! reads them on Forever. Doesn't need the
-- meter window open, and the rows are the game's own, not the window's.
local function GetSessionTopSource()
	if not (C_DamageMeter and C_DamageMeter.GetCombatSessionFromType) then return nil end
	local sessionTypes, meterTypes = Enum and Enum.DamageMeterSessionType, Enum and Enum.DamageMeterType
	local current = sessionTypes and sessionTypes.Current or 1
	local damageDone = meterTypes and meterTypes.DamageDone or 0
	local ok, session = pcall(C_DamageMeter.GetCombatSessionFromType, current, damageDone)
	if not ok or type(session) ~= "table" or type(session.combatSources) ~= "table" then return nil end
	return session.combatSources[1]
end

-- Details! on Forever shows the same game rows, but each of its windows
-- picks its own fight and view. Many players read Details instead of the
-- game's meter, so when it's loaded K-Maxing follows the first open Details
-- window showing this fight's Damage Done or DPS: what they see is what
-- counts. Any other view (healing, Overall, an older fight) is skipped.
local DETAILS_DAMAGE, DETAILS_DAMAGE_DONE, DETAILS_DPS = 1, 1, 2
local DETAILS_CURRENT_FIGHT = 1

local function GetDetailsWindow()
	local details = _G.Details
	if type(details) ~= "table" or type(details.GetInstance) ~= "function" then return nil end
	local ok, window = pcall(function()
		for id = 1, details:GetNumInstances() do
			local w = details:GetInstance(id)
			if w and w.GetSegmentObject and w:IsEnabled() then
				local display, sub = w:GetDisplay()
				if display == DETAILS_DAMAGE and (sub == DETAILS_DAMAGE_DONE or sub == DETAILS_DPS)
					and w:GetSegmentType() == DETAILS_CURRENT_FIGHT then
					return w
				end
			end
		end
	end)
	if ok then return window end
end

local function GetDetailsTopSource()
	local window = GetDetailsWindow()
	if not window then return nil end
	local ok, session = pcall(window.GetSegmentObject, window)
	if not ok or type(session) ~= "table" or type(session.combatSources) ~= "table" then return nil end
	return session.combatSources[1]
end

-- The meter window's top row: the fallback when the session API is missing.
local function GetWindowTopEntry()
	local provider = GetMeterDataProvider()
	if not provider or type(provider.Enumerate) ~= "function" then return nil end

	-- The top row = the one Blizzard's meter ranks first. Confirmed with
	-- /bmdiag: IN COMBAT (even in the open world on Forever) the amounts,
	-- names and GUIDs are SECRET -- comparing totalAmount errored ("attempt
	-- to compare ... a secret number value"), the pcall here swallowed it,
	-- and the addon never saw the player as #1. But the meter already sorts
	-- its rows by the (secret) amounts, and each row's `index` (its
	-- position; 1 = top) and `isLocalPlayer` stay readable. So: take the row
	-- with index 1 -- or, if index is ever missing, the first row in the
	-- provider's order, which is the displayed order -- and ask whether it's
	-- us. No amounts are compared at all.
	local topEntry, firstEntry
	local ok = pcall(function()
		for _, entry in provider:Enumerate() do
			if not firstEntry then firstEntry = entry end
			local index = entry.index
			if index ~= nil and not (issecretvalue and issecretvalue(index)) and index == 1 then
				topEntry = entry
				break
			end
		end
	end)
	if not ok then return nil end
	return topEntry or firstEntry
end

-- Returns: topName (may be a SECRET string in combat -- only display it,
-- never compare/index with it), topIsLocal (true/false, or nil if
-- unknown), the row's GUID (may be SECRET too) and class (nil if hidden).
local function GetTopEntry()
	local top = GetDetailsTopSource()
	if top then return top, "Details" end
	top = GetSessionTopSource()
	if top then return top, "game rows" end
	top = GetWindowTopEntry()
	if top then return top, "meter window" end
end

local lastTopSource
local function GetTopDamagePlayerName()
	local topEntry, source = GetTopEntry()
	if not topEntry then return nil end
	if source ~= lastTopSource then
		lastTopSource = source
		Debug("reading #1 from " .. source)
	end
	local isLocal = topEntry.isLocalPlayer
	if isLocal ~= nil and issecretvalue and issecretvalue(isLocal) then isLocal = nil end
	local class = topEntry.classFilename
	if class ~= nil and issecretvalue and issecretvalue(class) then class = nil end
	return topEntry.name, isLocal, topEntry.sourceGUID, class
end

-- The name to show for a meter row: "Name Surname" when readable. Like the
-- name itself, it may be a SECRET string: the game will draw it, but we
-- can't read it. (UnitNameFromGUID takes the row's GUID even when that is
-- secret too.) This row is never us, so a readable answer that names us is
-- wrong and is dropped.
local function MeterDisplayName(name, guid)
	if IsMe(name) then name = nil end
	if Readable(name) then return DisplayName(name) end
	if guid and UnitNameFromGUID then
		local ok, guidName, guidSurname = pcall(UnitNameFromGUID, guid)
		if ok and guidName and not IsMe(guidName, guidSurname) then
			return DisplayName(guidName, guidSurname) or guidName
		end
	end
	return name
end

local combatStartTime = nil

-- K-Maxing runs in 5-man dungeons and, unless turned off in the options
-- (BalenciagaMaxingDB.raids == false), in raids too.
local function RaidsOn()
	return not (BalenciagaMaxingDB and BalenciagaMaxingDB.raids == false)
end

local function CountsHere(inInstance, instanceType)
	if not inInstance then return false end
	return instanceType == "party" or (instanceType == "raid" and RaidsOn())
end

local function InTrackedInstance()
	return CountsHere(IsInInstance())
end

local function AmITopDamage()
	if not (UnitAffectingCombat and UnitAffectingCombat("player")) then
		return false
	end

	local topName, topIsLocal, topGUID, topClass = GetTopDamagePlayerName()
	if topIsLocal == nil then return false end -- no rows, or can't tell
	if topIsLocal then return true end
	topName = MeterDisplayName(topName, topGUID)
	return false, topName or HIDDEN_NAME, topClass
end

-----------------------------------------------------------------------
-- Visual display & Draggable Frames
-----------------------------------------------------------------------

local isUnlocked = false
local isCurrentlyTop = false
local testModeActive = false

local LOGO_BASE_WIDTH = LOGO_WIDTH_MIN
local LOGO_BASE_HEIGHT = LOGO_BASE_WIDTH / LOGO_ASPECT
local GLOW_BASE_WIDTH = LOGO_BASE_WIDTH * GLOW_SCALE_OF_LOGO
local GLOW_BASE_HEIGHT = LOGO_BASE_HEIGHT * GLOW_SCALE_OF_LOGO

local logoFrame = nil
local timerFrame = nil
local stolenFrame = nil
local stolenTextFrame = nil

local function SaveFramePosition(frame)
	if not BalenciagaMaxingDB then BalenciagaMaxingDB = {} end
	local key = "logoPos"
	if frame == timerFrame then key = "timerPos"
	elseif frame == stolenFrame then key = "stolenPos" 
	elseif frame == stolenTextFrame then key = "stolenTextPos" end

	local cx, cy = frame:GetCenter()
	if cx and cy then
		BalenciagaMaxingDB[key] = { x = cx, y = cy }
	end
end

local function SetupDraggableFrame(frame, titleText, isTopLabel)
	frame:SetClampedToScreen(false)

	local bg = frame:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints()
	-- Forever/retail no longer treats numeric args to SetTexture() as a color
	-- fill (they're read as a texture fileID instead) -- SetColorTexture is
	-- the modern call for a flat rgba fill. SetTexture(0,0,0,0.6) here would
	-- silently fail to draw anything on Forever.
	bg:SetColorTexture(0, 0, 0, 0.6)
	bg:Hide()
	frame.dragBg = bg

	local label = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	if isTopLabel then
		label:SetPoint("BOTTOM", frame, "TOP", 0, 4)
	else
		label:SetPoint("TOP", frame, "BOTTOM", 0, -4)
	end
	label:SetText(titleText)
	label:Hide()
	frame.dragLabel = label

	frame:SetScript("OnMouseDown", function(self, button)
		if isUnlocked and button == "LeftButton" then
			local scale = UIParent:GetEffectiveScale()
			local x, y = GetCursorPosition()
			self.dragStartX = x / scale
			self.dragStartY = y / scale
			
			local cx, cy = self:GetCenter()
			self.frameStartX = cx
			self.frameStartY = cy
			self.isDragging = true
		end
	end)

	frame:SetScript("OnMouseUp", function(self, button)
		if button == "LeftButton" and self.isDragging then
			self.isDragging = false
			SaveFramePosition(self)
		end
	end)

	frame:SetScript("OnUpdate", function(self)
		if self.isDragging then
			local scale = UIParent:GetEffectiveScale()
			local curX, curY = GetCursorPosition()
			curX = curX / scale
			curY = curY / scale

			local deltaX = curX - self.dragStartX
			local deltaY = curY - self.dragStartY

			local targetX = self.frameStartX + deltaX
			local targetY = self.frameStartY + deltaY

			local framesToSnap = { logoFrame, timerFrame, stolenFrame, stolenTextFrame }
			for _, otherFrame in ipairs(framesToSnap) do
				if otherFrame ~= self and otherFrame:IsShown() then
					local otherTop = otherFrame:GetTop()
					local otherBottom = otherFrame:GetBottom()
					local otherX = otherFrame:GetCenter()
					local myHeight = self:GetHeight()

					if otherBottom and math.abs((targetY + myHeight/2) - otherBottom) <= SNAP_THRESHOLD then
						targetY = otherBottom - (myHeight / 2)
					elseif otherTop and math.abs((targetY - myHeight/2) - otherTop) <= SNAP_THRESHOLD then
						targetY = otherTop + (myHeight / 2)
					end

					if otherX and math.abs(targetX - otherX) <= SNAP_THRESHOLD then
						targetX = otherX
					end
				end
			end

			if IsAltKeyDown() then
				local screenCenterX = GetScreenWidth() / 2
				targetX = screenCenterX
				for _, otherFrame in ipairs(framesToSnap) do
					if otherFrame ~= self and otherFrame:IsShown() then
						local otherX = otherFrame:GetCenter()
						if otherX and math.abs(otherX - screenCenterX) <= SNAP_THRESHOLD then
							targetX = otherX
						end
					end
				end
			end

			self:ClearAllPoints()
			self:SetPoint("CENTER", UIParent, "BOTTOMLEFT", targetX, targetY)
		end
	end)
end

-- 1. Logo Frame Anchor
logoFrame = CreateFrame("Frame", "BalenciagaLogoFrame", UIParent)
logoFrame:SetSize(GLOW_BASE_WIDTH, GLOW_BASE_HEIGHT)
logoFrame:SetPoint("TOP", UIParent, "TOP", 0, -120)
logoFrame:SetFrameStrata("HIGH")
logoFrame:Hide()
SetupDraggableFrame(logoFrame, "Logo Anchor\n(Drag to snap, hold Alt for center axis)", true)

local headline = CreateFrame("Frame", nil, logoFrame)
headline:SetSize(GLOW_BASE_WIDTH, GLOW_BASE_HEIGHT)
headline:SetPoint("CENTER", logoFrame, "CENTER", 0, 0)

local glowTexture = headline:CreateTexture(nil, "BACKGROUND")
glowTexture:SetTexture("Interface\\AddOns\\" .. addonName .. "\\Media\\Glow.tga")
glowTexture:SetSize(GLOW_BASE_WIDTH, GLOW_BASE_HEIGHT)
glowTexture:SetPoint("CENTER", headline, "CENTER", 0, 0)
glowTexture:SetBlendMode("ADD")
glowTexture:SetVertexColor(1, 1, 1, 0.8)

local logoTexture = headline:CreateTexture(nil, "ARTWORK")
logoTexture:SetTexture("Interface\\AddOns\\" .. addonName .. "\\Media\\BalenciagaMaxingLogo.tga")
logoTexture:SetTexCoord(LOGO_TEXCOORD_LEFT, LOGO_TEXCOORD_RIGHT, LOGO_TEXCOORD_TOP, LOGO_TEXCOORD_BOTTOM)
logoTexture:SetSize(LOGO_BASE_WIDTH, LOGO_BASE_HEIGHT)
logoTexture:SetPoint("CENTER", headline, "CENTER", 0, 0)

-- 2. Timer Frame Anchor
timerFrame = CreateFrame("Frame", "BalenciagaTimerFrame", UIParent)
timerFrame:SetSize(250, 40)
timerFrame:SetPoint("TOP", UIParent, "TOP", 0, -430)
timerFrame:SetFrameStrata("HIGH")
timerFrame:Hide()
SetupDraggableFrame(timerFrame, "Timer Anchor\n(Drag to snap, hold Alt for center axis)", false)

local timerText = timerFrame:CreateFontString(nil, "OVERLAY")
timerText:SetFont("Fonts\\SKURRI.TTF", 22, "OUTLINE")
timerText:SetPoint("CENTER", timerFrame, "CENTER", 0, 0)
timerText:SetTextColor(1, 1, 1)

-- 3. Stolen Image Frame Anchor
stolenFrame = CreateFrame("Frame", "BalenciagaStolenFrame", UIParent)
stolenFrame:SetSize(GLOW_BASE_WIDTH, GLOW_BASE_HEIGHT)
stolenFrame:SetPoint("TOP", UIParent, "TOP", 0, -250)
stolenFrame:SetFrameStrata("HIGH")
stolenFrame:Hide()
SetupDraggableFrame(stolenFrame, "Stolen Image Anchor\n(Drag to snap, hold Alt for center axis)", true)

local stolenHeadline = CreateFrame("Frame", nil, stolenFrame)
stolenHeadline:SetSize(GLOW_BASE_WIDTH, GLOW_BASE_HEIGHT)
stolenHeadline:SetPoint("CENTER", stolenFrame, "CENTER", 0, 0)

local stolenGlow = stolenHeadline:CreateTexture(nil, "BACKGROUND")
stolenGlow:SetTexture("Interface\\AddOns\\" .. addonName .. "\\Media\\Glow.tga")
stolenGlow:SetSize(GLOW_BASE_WIDTH, GLOW_BASE_HEIGHT)
stolenGlow:SetPoint("CENTER", stolenHeadline, "CENTER", 0, 0)
stolenGlow:SetBlendMode("ADD")
stolenGlow:SetVertexColor(0.34, 0.85, 0.05, 0.9)

local stolenTexture = stolenHeadline:CreateTexture(nil, "ARTWORK")
stolenTexture:SetTexture("Interface\\AddOns\\" .. addonName .. "\\Media\\Avada_Balenciaga.tga")
stolenTexture:SetTexCoord(0, 1, 0, 1)
stolenTexture:SetSize(LOGO_BASE_WIDTH, LOGO_BASE_HEIGHT)
stolenTexture:SetPoint("CENTER", stolenHeadline, "CENTER", 0, 0)

-- 4. Stolen Text Frame Anchor
stolenTextFrame = CreateFrame("Frame", "BalenciagaStolenTextFrame", UIParent)
stolenTextFrame:SetSize(350, 40)
stolenTextFrame:SetPoint("TOP", UIParent, "TOP", 0, -400)
stolenTextFrame:SetFrameStrata("HIGH")
stolenTextFrame:Hide()
SetupDraggableFrame(stolenTextFrame, "Stolen Text Anchor\n(Drag to snap, hold Alt for center axis)", false)

local stolenText = stolenTextFrame:CreateFontString(nil, "OVERLAY")
stolenText:SetFont("Fonts\\SKURRI.TTF", 20, "OUTLINE")
stolenText:SetPoint("CENTER", stolenTextFrame, "CENTER", 0, 0)
stolenText:SetTextColor(1, 0.2, 0.2)

-----------------------------------------------------------------------
-- Font options
-----------------------------------------------------------------------

local LSM = nil
if LibStub then
	LSM = LibStub("LibSharedMedia-3.0", true)
end

local FALLBACK_FONTS = {
	{ name = "Friz Quadrata (Default)", path = "Fonts\\FRIZQT__.TTF" },
	{ name = "Skurri (Battleground)", path = "Fonts\\SKURRI.TTF" },
	{ name = "Morpheus (Quest)", path = "Fonts\\MORPHEUS.TTF" },
	{ name = "Arial Narrow", path = "Fonts\\ARIALN.TTF" },
}

local DEFAULT_FONT_PATH = "Fonts\\SKURRI.TTF"

local FONT_SLOTS = {
	timer = { dbKey = "timerFont", getTarget = function() return timerText end, size = 22 },
	stolen = { dbKey = "stolenFont", getTarget = function() return stolenText end, size = 20 },
}

local function GetAvailableFonts()
	if LSM then
		local list = {}
		for _, fontName in ipairs(LSM:List(LSM.MediaType.FONT)) do
			table.insert(list, { name = fontName, path = LSM:Fetch(LSM.MediaType.FONT, fontName) })
		end
		return list
	end
	return FALLBACK_FONTS
end

local function GetSelectedFontPath(slotKey)
	local slot = FONT_SLOTS[slotKey]
	local stored = BalenciagaMaxingDB and BalenciagaMaxingDB[slot.dbKey]
	if not stored then
		return DEFAULT_FONT_PATH
	end
	if LSM then
		local path = LSM:Fetch(LSM.MediaType.FONT, stored)
		if path then return path end
		return DEFAULT_FONT_PATH
	end
	return stored
end

local function ApplyFontSlot(slotKey)
	local slot = FONT_SLOTS[slotKey]
	local target = slot.getTarget()
	local path = GetSelectedFontPath(slotKey)
	local ok = pcall(function() target:SetFont(path, slot.size, "OUTLINE") end)
	if not ok then
		target:SetFont(DEFAULT_FONT_PATH, slot.size, "OUTLINE")
	end
end

local function ApplyAllFontSlots()
	ApplyFontSlot("timer")
	ApplyFontSlot("stolen")
end

-----------------------------------------------------------------------
-- Options window -- /kmax
-----------------------------------------------------------------------

local optionsFrame = CreateFrame("Frame", "BalenciagaOptionsFrame", UIParent)
optionsFrame:SetSize(340, 480)
optionsFrame:SetPoint("CENTER")
optionsFrame:SetFrameStrata("DIALOG")
optionsFrame:EnableMouse(true)
optionsFrame:SetMovable(true)
optionsFrame:RegisterForDrag("LeftButton")
optionsFrame:SetScript("OnDragStart", optionsFrame.StartMoving)
optionsFrame:SetScript("OnDragStop", optionsFrame.StopMovingOrSizing)
optionsFrame:Hide()

local optBg = optionsFrame:CreateTexture(nil, "BACKGROUND")
optBg:SetAllPoints()
optBg:SetColorTexture(0, 0, 0, 0.8) -- see note above re: SetTexture color fills on Forever

local optTitle = optionsFrame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
optTitle:SetPoint("TOP", 0, -14)
optTitle:SetText("Balenciaga Maxing Options")

local function TryPreviewFontOnButton(level, index, fontPath)
	pcall(function()
		local buttonName = "DropDownList" .. level .. "Button" .. index
		local fontString = _G[buttonName .. "NormalText"]
		if fontString then
			fontString:SetFont(fontPath, 14, "")
		end
	end)
end

local function CreateFontDropdown(slotKey, label, yOffset)
	local slot = FONT_SLOTS[slotKey]

	local optLabel = optionsFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	optLabel:SetPoint("TOPLEFT", 20, yOffset)
	optLabel:SetText(label)

	local dropdown = CreateFrame("Frame", "BalenciagaFontDropdown_" .. slotKey, optionsFrame, "UIDropDownMenuTemplate")
	dropdown:SetPoint("TOPLEFT", optLabel, "BOTTOMLEFT", -16, -4)
	UIDropDownMenu_SetWidth(dropdown, 220)

	local function SelectFont(fontEntry)
		if not BalenciagaMaxingDB then BalenciagaMaxingDB = {} end
		BalenciagaMaxingDB[slot.dbKey] = LSM and fontEntry.name or fontEntry.path
		ApplyFontSlot(slotKey)
		UIDropDownMenu_SetText(dropdown, fontEntry.name)
	end

	UIDropDownMenu_Initialize(dropdown, function(self, level)
		local fonts = GetAvailableFonts()
		for i, fontEntry in ipairs(fonts) do
			local info = UIDropDownMenu_CreateInfo()
			info.text = fontEntry.name
			info.func = function() SelectFont(fontEntry) end
			info.notCheckable = true
			UIDropDownMenu_AddButton(info, level)
			TryPreviewFontOnButton(level, i, fontEntry.path)
		end
	end)

	return dropdown
end

local function CreateScaleSlider(dbKey, labelText, yOffset, targetFrame)
	local slider = CreateFrame("Slider", "BalenciagaSlider_"..dbKey, optionsFrame, "OptionsSliderTemplate")
	slider:SetPoint("TOPLEFT", 20, yOffset)
	slider:SetMinMaxValues(0.5, 3.0)
	slider:SetValueStep(0.05)
	slider:SetWidth(300)
	
	_G[slider:GetName() .. "Low"]:SetText("0.5x")
	_G[slider:GetName() .. "High"]:SetText("3.0x")
	_G[slider:GetName() .. "Text"]:SetText(labelText)

	slider:SetScript("OnValueChanged", function(self, value)
		local step = 0.05
		local roundedValue = math.floor((value / step) + 0.5) * step
		
		if not BalenciagaMaxingDB then BalenciagaMaxingDB = {} end
		BalenciagaMaxingDB[dbKey] = roundedValue
		targetFrame:SetScale(roundedValue)
	end)
	return slider
end

local timerFontDropdown = CreateFontDropdown("timer", "Timer Font:", -45)
local timerScaleSlider = CreateScaleSlider("timerScale", "Timer Text Scale", -125, timerFrame)

local stolenFontDropdown = CreateFontDropdown("stolen", "\"Stole Your Balenciaga\" Font:", -175)
local stolenTextScaleSlider = CreateScaleSlider("stolenTextScale", "Stolen Text Scale", -255, stolenTextFrame)

-- GUI Buttons
local previewTimerButton = CreateFrame("Button", nil, optionsFrame, "UIPanelButtonTemplate")
previewTimerButton:SetSize(140, 22)
previewTimerButton:SetPoint("TOPLEFT", 20, -300)
previewTimerButton:SetText("Preview Timer")

local previewStolenButton = CreateFrame("Button", nil, optionsFrame, "UIPanelButtonTemplate")
previewStolenButton:SetSize(140, 22)
previewStolenButton:SetPoint("TOPLEFT", 170, -300)
previewStolenButton:SetText("Preview Banner")

local previewStealButton = CreateFrame("Button", nil, optionsFrame, "UIPanelButtonTemplate")
previewStealButton:SetSize(140, 22)
previewStealButton:SetPoint("TOPLEFT", 20, -330)
previewStealButton:SetText("Test 3s Steal")

local previewStopButton = CreateFrame("Button", nil, optionsFrame, "UIPanelButtonTemplate")
previewStopButton:SetSize(140, 22)
previewStopButton:SetPoint("TOPLEFT", 170, -330)
previewStopButton:SetText("Stop Preview")

local unlockUIButton = CreateFrame("Button", nil, optionsFrame, "UIPanelButtonTemplate")
unlockUIButton:SetSize(140, 22)
unlockUIButton:SetPoint("TOP", 0, -370)
unlockUIButton:SetText("Unlock Frames")

local raidsCheckbox = CreateFrame("CheckButton", "BalenciagaRaidsCheckbox", optionsFrame, "UICheckButtonTemplate")
raidsCheckbox:SetSize(24, 24)
raidsCheckbox:SetPoint("TOPLEFT", 20, -405)
local raidsLabel = optionsFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
raidsLabel:SetPoint("LEFT", raidsCheckbox, "RIGHT", 4, 0)
raidsLabel:SetText("Also run in raids")

local optCloseButton = CreateFrame("Button", nil, optionsFrame, "UIPanelButtonTemplate")
optCloseButton:SetSize(90, 22)
optCloseButton:SetPoint("BOTTOM", 0, 16)
optCloseButton:SetText("Close")
optCloseButton:SetScript("OnClick", function() optionsFrame:Hide() end)

-- Purge global dropdown changes when hiding the options menu so unit frames remain untouched
optionsFrame:SetScript("OnHide", function()
	pcall(function()
		for level = 1, 3 do
			for index = 1, 30 do
				local buttonName = "DropDownList" .. level .. "Button" .. index
				local fontString = _G[buttonName .. "NormalText"]
				if fontString then
					fontString:SetFont("Fonts\\FRIZQT__.TTF", 12, "")
				end
			end
		end
	end)
end)

local function FindFontDisplayName(slotKey)
	local slot = FONT_SLOTS[slotKey]
	local stored = BalenciagaMaxingDB and BalenciagaMaxingDB[slot.dbKey]
	if not stored then return nil end
	if LSM then
		return stored 
	end
	for _, fontEntry in ipairs(FALLBACK_FONTS) do
		if fontEntry.path == stored then return fontEntry.name end
	end
	return nil
end

local function OpenOptions()
	UIDropDownMenu_SetText(timerFontDropdown, FindFontDisplayName("timer") or "(default)")
	UIDropDownMenu_SetText(stolenFontDropdown, FindFontDisplayName("stolen") or "(default)")
	
	local tScale = (BalenciagaMaxingDB and BalenciagaMaxingDB.timerScale) or 1.0
	local sScale = (BalenciagaMaxingDB and BalenciagaMaxingDB.stolenTextScale) or 1.0
	timerScaleSlider:SetValue(tScale)
	stolenTextScaleSlider:SetValue(sScale)
	raidsCheckbox:SetChecked(RaidsOn())
	
	optionsFrame:Show()
end

-----------------------------------------------------------------------
-- Combined Audio & Fade-Out Controllers
-----------------------------------------------------------------------

local originalMusicVolume = nil
local faderFrame = CreateFrame("Frame")
local isFading = false
local fadeTimer = 0
local activeFadeDuration = FADE_OUT_DURATION

local function StartFadeOut(duration)
	if isFading then return end
	originalMusicVolume = tonumber(GetCVar("Sound_MusicVolume")) or 1.0
	fadeTimer = 0
	activeFadeDuration = duration or FADE_OUT_DURATION
	isFading = true
	faderFrame:Show()
end

local function StopFadeImmediate()
	faderFrame:Hide()
	isFading = false
	if originalMusicVolume then
		SetCVar("Sound_MusicVolume", originalMusicVolume)
		originalMusicVolume = nil
	end
	timerFrame:SetAlpha(1.0)
	stolenFrame:SetAlpha(1.0)
	stolenTextFrame:SetAlpha(1.0)
	StopMusic()
end

faderFrame:SetScript("OnUpdate", function(self, elapsed)
	if not isFading then return end
	fadeTimer = fadeTimer + elapsed
	local progress = fadeTimer / activeFadeDuration
	if progress >= 1.0 then
		StopFadeImmediate()
		if not isUnlocked then
			if not isCurrentlyTop then timerFrame:Hide() end
			stolenFrame:Hide()
			stolenTextFrame:Hide()
		end
	else
		local alphaRemaining = 1.0 - progress
		local newVol = (originalMusicVolume or 1.0) * alphaRemaining
		SetCVar("Sound_MusicVolume", newVol)
		if not isCurrentlyTop then timerFrame:SetAlpha(alphaRemaining) end
		stolenFrame:SetAlpha(alphaRemaining)
		stolenTextFrame:SetAlpha(alphaRemaining)
	end
end)

-----------------------------------------------------------------------
-- Stolen Event Handler
-----------------------------------------------------------------------

local stolenTimerFrame = CreateFrame("Frame")
local isStolenActive = false
local stolenTimeElapsed = 0
local STOLEN_AUDIO_DURATION = 4.0

local function TriggerBalenciagaStolen(thiefName)
	StopFadeImmediate()
	isCurrentlyTop = false

	logoFrame:Hide()
	timerFrame:Hide()

	-- string.format (not ..) so a SECRET name from the meter still shows.
	stolenText:SetText(string.format("%s has stolen your Balenciaga", thiefName))
	
	stolenFrame:SetAlpha(1.0)
	stolenFrame:Show()
	stolenTextFrame:SetAlpha(1.0)
	stolenTextFrame:Show()

	PlaySoundFile("Interface\\AddOns\\" .. addonName .. "\\Music\\Avada_Balenciaga.mp3", "Master")

	stolenTimeElapsed = 0
	isStolenActive = true
	stolenTimerFrame:Show()
end

stolenTimerFrame:SetScript("OnUpdate", function(self, elapsed)
	if not isStolenActive then return end
	stolenTimeElapsed = stolenTimeElapsed + elapsed
	if stolenTimeElapsed >= STOLEN_AUDIO_DURATION then
		isStolenActive = false
		stolenTimerFrame:Hide()
		StartFadeOut(STOLEN_FADE_OUT_DURATION)
	end
end)

-----------------------------------------------------------------------
-- Timer Tick & Beat Logic
-----------------------------------------------------------------------

local topSince = nil
local frozenTime = nil
local colorIndex = 1
local colorTimer = 0
local pulsePhase = 0

local currentStrobeMode = STROBE_SEQUENTIAL
local strobeModeTimer = 0
local flashIsWhite = false
local rainbowHue = 0

local function ApplyStrobeColor(intensity, elapsed)
	if currentStrobeMode == STROBE_RAINBOW then
		rainbowHue = (rainbowHue + elapsed * (0.15 + intensity * 0.6)) % 1
		local r, g, b = HSVtoRGB(rainbowHue, 1, 1)
		glowTexture:SetVertexColor(r, g, b, 0.8)
		return
	end

	colorTimer = colorTimer + elapsed
	local effectiveCycleSeconds = COLOR_CYCLE_SECONDS / (0.5 + intensity * 1.5)
	if colorTimer < effectiveCycleSeconds then return end
	colorTimer = 0

	if currentStrobeMode == STROBE_SEQUENTIAL then
		colorIndex = (colorIndex % #RADICAL_COLORS) + 1
	elseif currentStrobeMode == STROBE_RANDOM_JUMP then
		colorIndex = math.random(1, #RADICAL_COLORS)
	elseif currentStrobeMode == STROBE_FLASH then
		flashIsWhite = not flashIsWhite
		if flashIsWhite then
			glowTexture:SetVertexColor(1, 1, 1, 0.8)
			return
		end
		colorIndex = math.random(1, #RADICAL_COLORS)
	end

	local c = RADICAL_COLORS[colorIndex]
	glowTexture:SetVertexColor(c[1], c[2], c[3], 0.8)
end

local timerTickerFrame = CreateFrame("Frame")
timerTickerFrame:SetScript("OnUpdate", function(self, elapsed)
	if frozenTime then
		local mins = math.floor(frozenTime / 60)
		local secs = frozenTime % 60
		timerText:SetText(string.format("%d:%06.3f", mins, secs))
		return
	end

	if not topSince then return end
	local t = GetTime() - topSince

	local intensity = EnergyAt(t)
	local smoothedIntensity = math.pow(intensity, 0.7)

	local effectivePeriod = BEAT_PERIOD / (0.6 + smoothedIntensity * 0.8)
	local amplitude = 0.08 + smoothedIntensity * 0.12
	pulsePhase = pulsePhase + (elapsed / effectivePeriod) * (2 * math.pi)

	local baseWidth = LOGO_WIDTH_MIN + smoothedIntensity * (LOGO_WIDTH_MAX - LOGO_WIDTH_MIN)
	local swingPx = baseWidth * amplitude
	local targetWidth = baseWidth + swingPx * math.sin(pulsePhase)

	headline:SetScale(targetWidth / LOGO_BASE_WIDTH)

	strobeModeTimer = strobeModeTimer + elapsed
	if strobeModeTimer >= STROBE_MODE_SWITCH_INTERVAL then
		strobeModeTimer = 0
		currentStrobeMode = PickStrobeMode(intensity)
	end
	ApplyStrobeColor(intensity, elapsed)

	local mins = math.floor(t / 60)
	local secs = t % 60
	timerText:SetText(string.format("%d:%06.3f", mins, secs))
end)

-----------------------------------------------------------------------
-- State Machine
-----------------------------------------------------------------------

local lastAnnounceTime = 0
local pollTimer = 0

local function LocalMusicPath()
	return "Interface\\AddOns\\" .. addonName .. "\\Music\\balenciaga.mp3"
end

local function OnBecameTop()
	StopFadeImmediate()
	isStolenActive = false
	stolenFrame:Hide()
	stolenTextFrame:Hide()

	isCurrentlyTop = true
	pendingSteal = nil
	topSince = GetTime()
	frozenTime = nil
	colorTimer = 0
	colorIndex = 1
	pulsePhase = 0
	currentStrobeMode = STROBE_SEQUENTIAL
	strobeModeTimer = 0
	flashIsWhite = false
	rainbowHue = 0

	timerFrame:SetAlpha(1.0)
	timerText:SetTextColor(1, 1, 1)
	headline:SetScale(LOGO_WIDTH_MIN / LOGO_BASE_WIDTH)
	
	logoFrame:Show()
	timerFrame:Show()

	PlayMusic(LocalMusicPath())

	if ANNOUNCE_ENABLED then
		local now = GetTime()
		if now - lastAnnounceTime >= ANNOUNCE_COOLDOWN then
			lastAnnounceTime = now
			SendChatMessage("is Balenciaga Maxing", "EMOTE")
		end
	end
end

-- Stops the #1 display: freezes the timer in the given colour, hides the logo.
local function StopMaxing(r, g, b)
	isCurrentlyTop = false

	if topSince and not frozenTime then
		frozenTime = GetTime() - topSince
	end
	topSince = nil
	timerText:SetTextColor(r, g, b)

	if not isUnlocked then
		logoFrame:Hide()
	end
	headline:SetScale(1)
	glowTexture:SetVertexColor(1, 1, 1, 0.8)
end

-- The fight ended with us still #1: the timer freezes green and fades out.
local function OnFightEndedTop()
	Debug("fight over while you held #1")
	StopMaxing(0.2, 1.0, 0.2)
	StartFadeOut(FADE_OUT_DURATION)
end

-- newTopClass: the new #1's class from the meter, if readable.
local function OnLostTop(newTopName, newTopClass)
	local wasTop = isCurrentlyTop
	StopMaxing(1.0, 0.2, 0.2)

	-- Anyone who passes us steals Balenciaga. In combat the meter's name is
	-- a SECRET string: the banner can show it, but we can't read it. So when
	-- one other group member plays the new #1's class (the meter's class
	-- column stays readable), we name them from the group list instead: a
	-- plain name that can't be ours. The meter's own name is for two of a
	-- kind. When the meter gives no name at all, a K-Maxing user's own claim
	-- names them (see TakeRecentTopClaimer and OnTopClaim). (A SECRET value
	-- is only ever truth-tested, never compared.)
	local secret = issecretvalue and issecretvalue(newTopName)
	local noName = not secret and newTopName == HIDDEN_NAME
	if (secret or noName) and newTopClass then RefreshGroupClasses() end
	local member = (secret or noName) and newTopClass and OnlyGroupMemberOfClass(newTopClass)
	local thief, namedBy
	if not newTopName then
		thief = nil
	elseif member then
		thief, namedBy = member, "group list"
	elseif not noName then
		thief, namedBy = newTopName, "meter"
	else
		thief, namedBy = TakeRecentTopClaimer(), "their claim"
	end
	if thief then lastTopClaimName = nil end
	local unexplained = wasTop and not thief and noName
	if unexplained and fakeUserName then pendingFakeClaimAt = GetTime() end
	local nameKind = secret and "hidden" or not newTopName and "none" or noName and "missing" or "readable"
	Debug("lost #1 (was showing: " .. tostring(wasTop) .. "), new #1's name: " .. nameKind
		.. ", class: " .. tostring(newTopClass or "unknown")
		.. ", banner: " .. (thief and ("yes, named by " .. namedBy) or "no"))
	if wasTop and thief then
		TriggerBalenciagaStolen(thief)
	else
		if unexplained then
			pendingSteal = { lostAt = GetTime(), seenTop = lastSeenTopTime }
			Debug("waiting for a claim from whoever took #1")
		end
		StartFadeOut(FADE_OUT_DURATION)
	end
end

-- Another K-Maxing user says they took #1 at claimTime.
local function OnTopClaim(name, claimTime)
	Debug(string.format("%s claims #1 from %.1fs ago", name, GetTime() - claimTime))
	lastTopClaimName, lastTopClaimTime = name, claimTime
	local steal = pendingSteal
	if not steal or isCurrentlyTop then return end
	if ClaimFits(claimTime, steal.seenTop, steal.lostAt) then
		pendingSteal = nil
		lastTopClaimName = nil
		TriggerBalenciagaStolen(name)
	else
		Debug("claim doesn't line up with when you lost #1; ignored")
	end
end

local function SendPendingFakeClaim()
	local ago = GetTime() - pendingFakeClaimAt
	local inGroup = (IsInRaid and IsInRaid()) or (IsInGroup and IsInGroup())
	local message = string.format("FAKETOP:%s:%.1f", fakeUserName, ago)
	if SendComm(message, not inGroup and UnitName("player") or nil) then
		pendingFakeClaimAt = nil
		OnTopClaim(fakeUserName, GetTime() - ago)
	end
end

-----------------------------------------------------------------------
-- Commands, GUI Actions & Drag Controls
-----------------------------------------------------------------------

local testSequenceFrame = CreateFrame("Frame")
local isTestStealActive = false
local testStealElapsed = 0

testSequenceFrame:SetScript("OnUpdate", function(self, elapsed)
	if not isTestStealActive then return end
	testStealElapsed = testStealElapsed + elapsed
	if testStealElapsed >= 3.0 then
		isTestStealActive = false
		testSequenceFrame:Hide()
		TriggerBalenciagaStolen("TestPlayer")
	end
end)

local function SetUnlockState(unlock)
	isUnlocked = unlock
	logoFrame:EnableMouse(unlock)
	timerFrame:EnableMouse(unlock)
	stolenFrame:EnableMouse(unlock)
	stolenTextFrame:EnableMouse(unlock)

	if unlockUIButton then
		if unlock then
			unlockUIButton:SetText("Lock Frames")
		else
			unlockUIButton:SetText("Unlock Frames")
		end
	end

	if unlock then
		StopFadeImmediate()
		logoFrame.dragBg:Show()
		logoFrame.dragLabel:Show()
		timerFrame.dragBg:Show()
		timerFrame.dragLabel:Show()
		stolenFrame.dragBg:Show()
		stolenFrame.dragLabel:Show()
		stolenTextFrame.dragBg:Show()
		stolenTextFrame.dragLabel:Show()

		logoFrame:Show()
		timerFrame:Show()
		stolenFrame:Show()
		stolenTextFrame:Show()
		timerFrame:SetAlpha(1.0)
		stolenFrame:SetAlpha(1.0)
		stolenTextFrame:SetAlpha(1.0)
		stolenText:SetText("Target Player has stolen your Balenciaga")
		timerText:SetTextColor(1, 1, 1)
		timerText:SetText("0:00.000")
		print("|cffff69b4Balenciaga Maxing:|r Frames UNLOCKED. Drag to snap elements, hold Alt to lock to center axis.")
	else
		logoFrame.dragBg:Hide()
		logoFrame.dragLabel:Hide()
		timerFrame.dragBg:Hide()
		timerFrame.dragLabel:Hide()
		stolenFrame.dragBg:Hide()
		stolenFrame.dragLabel:Hide()
		stolenTextFrame.dragBg:Hide()
		stolenTextFrame:Hide()

		stolenFrame:Hide()
		stolenTextFrame:Hide()
		if not isCurrentlyTop and not testModeActive then
			logoFrame:Hide()
			if not frozenTime or not isFading then
				timerFrame:Hide()
			end
		end
		print("|cffff69b4Balenciaga Maxing:|r Frames LOCKED.")
	end
end

local function SetRaidsOn(on)
	if not BalenciagaMaxingDB then BalenciagaMaxingDB = {} end
	BalenciagaMaxingDB.raids = on and true or false
	raidsCheckbox:SetChecked(on)
	print("|cffff69b4K-Maxing:|r raids " .. (on and "on" or "off") .. ".")
end

raidsCheckbox:SetScript("OnClick", function(self)
	SetRaidsOn(self:GetChecked() and true or false)
end)

-- Wire GUI Buttons
previewTimerButton:SetScript("OnClick", function()
	testModeActive = true
	OnBecameTop()
end)

previewStolenButton:SetScript("OnClick", function()
	TriggerBalenciagaStolen("TestPlayer")
end)

previewStealButton:SetScript("OnClick", function()
	print("|cffff69b4Balenciaga Maxing:|r Beginning 3s #1 test... get ready to be stolen!")
	OnBecameTop()
	testStealElapsed = 0
	isTestStealActive = true
	testSequenceFrame:Show()
end)

previewStopButton:SetScript("OnClick", function()
	if testModeActive then
		testModeActive = false
		OnLostTop(nil)
	end
	if isTestStealActive then
		isTestStealActive = false
		testSequenceFrame:Hide()
		StopFadeImmediate()
	end
end)

unlockUIButton:SetScript("OnClick", function()
	SetUnlockState(not isUnlocked)
end)


SLASH_KMAX1 = "/kmax"
SlashCmdList["KMAX"] = function(msg)
	local command, rest = (msg or ""):match("^%s*(%S*)%s*(.-)%s*$")
	if command:lower() == "debug" then
		debugOn = not debugOn
		print("|cffff69b4K-Maxing:|r debug log " .. (debugOn and "on" or "off") .. ".")
		return
	end
	if command:lower() == "lose" then
		if rest:lower() == "off" then
			simulatedLoss = false
		else
			simulatedLoss = rest ~= "" and rest or HIDDEN_NAME
		end
		if not simulatedLoss then
			print("|cffff69b4K-Maxing:|r back to reading the real meter.")
		elseif isCurrentlyTop then
			print("|cffff69b4K-Maxing:|r pretending someone passed you on the meter, until combat ends. "
				.. "|cffffffff/kmax lose off|r to stop.")
		else
			simulatedLoss = false
			print("|cffff69b4K-Maxing:|r you need to be #1 first: get into a dungeon or raid fight, then try again.")
		end
		return
	end
	if command:lower() == "raids" then
		local choice = rest:lower()
		if choice == "on" or choice == "off" then
			SetRaidsOn(choice == "on")
		else
			print("|cffff69b4K-Maxing:|r raids are " .. (RaidsOn() and "on" or "off")
				.. ". |cffffffff/kmax raids on|r or |cffffffff/kmax raids off|r to change.")
		end
		return
	end
	if command:lower() == "fake" then
		if rest == "" or rest:lower() == "off" then
			fakeUserName, pendingFakeClaimAt = nil, nil
			print("|cffff69b4K-Maxing:|r fake user off.")
		else
			fakeUserName = (rest:gsub(":", ""))
			print("|cffff69b4K-Maxing:|r fake user |cffffffff" .. fakeUserName
				.. "|r will claim #1 each time you lose it. |cffffffff/kmax fake off|r to stop.")
		end
		return
	end
	OpenOptions()
end

print("|cffff69b4Balenciaga Maxing:|r loaded. Type |cffffffff/kmax|r to open the options menu.")

-----------------------------------------------------------------------
-- Event & Comm Handling
-----------------------------------------------------------------------

local lostTopTimer = 0
local LOST_TOP_THRESHOLD = 1.5
local PRESENCE_RESEND = 5
local lastPresenceAt = -PRESENCE_RESEND
local wasPollTop = false

local eventsFrame = CreateFrame("Frame")
eventsFrame:RegisterEvent("ADDON_LOADED")
eventsFrame:RegisterEvent("PLAYER_REGEN_DISABLED")
eventsFrame:RegisterEvent("PLAYER_REGEN_ENABLED")
eventsFrame:RegisterEvent("PLAYER_ENTERING_WORLD")
eventsFrame:RegisterEvent("CHAT_MSG_ADDON")
eventsFrame:RegisterEvent("GROUP_ROSTER_UPDATE")

eventsFrame:SetScript("OnEvent", function(self, event, prefix, msg, channel, sender)
	if event == "ADDON_LOADED" and prefix == addonName then
		if not BalenciagaMaxingDB then BalenciagaMaxingDB = {} end

		if BalenciagaMaxingDB.logoPos then
			logoFrame:ClearAllPoints()
			logoFrame:SetPoint("CENTER", UIParent, "BOTTOMLEFT", BalenciagaMaxingDB.logoPos.x, BalenciagaMaxingDB.logoPos.y)
		end

		if BalenciagaMaxingDB.timerPos then
			timerFrame:ClearAllPoints()
			timerFrame:SetPoint("CENTER", UIParent, "BOTTOMLEFT", BalenciagaMaxingDB.timerPos.x, BalenciagaMaxingDB.timerPos.y)
		end

		if BalenciagaMaxingDB.stolenPos then
			stolenFrame:ClearAllPoints()
			stolenFrame:SetPoint("CENTER", UIParent, "BOTTOMLEFT", BalenciagaMaxingDB.stolenPos.x, BalenciagaMaxingDB.stolenPos.y)
		end
		
		if BalenciagaMaxingDB.stolenTextPos then
			stolenTextFrame:ClearAllPoints()
			stolenTextFrame:SetPoint("CENTER", UIParent, "BOTTOMLEFT", BalenciagaMaxingDB.stolenTextPos.x, BalenciagaMaxingDB.stolenTextPos.y)
		end
		
		if BalenciagaMaxingDB.timerScale then
			timerFrame:SetScale(BalenciagaMaxingDB.timerScale)
		end
		
		if BalenciagaMaxingDB.stolenTextScale then
			stolenTextFrame:SetScale(BalenciagaMaxingDB.stolenTextScale)
		end

		ApplyAllFontSlots()

	elseif event == "PLAYER_REGEN_DISABLED" then
		combatStartTime = GetTime()
	elseif event == "PLAYER_REGEN_ENABLED" then
		-- The fight is over: no late banners, and no late claims.
		if pendingSteal then Debug("fight over before a claim got through; no banner") end
		-- Still #1 at the last poll: you were maxing when the fight ended.
		if isCurrentlyTop and wasPollTop then OnFightEndedTop() end
		simulatedLoss = false
		pendingSteal, pendingClaimAt, pendingFakeClaimAt = nil, nil, nil
		combatStartTime = nil
		RefreshGroupClasses()
	elseif event == "PLAYER_ENTERING_WORLD" then
		pendingSteal = nil
		RefreshGroupClasses()

		if isCurrentlyTop then
			PlayMusic(LocalMusicPath())
		end
		BroadcastPresence()

	elseif event == "GROUP_ROSTER_UPDATE" then
		-- Someone joined: say hello again (at most every few seconds).
		local now = GetTime()
		if now - lastPresenceAt >= PRESENCE_RESEND then
			lastPresenceAt = now
			BroadcastPresence()
		end
		RefreshGroupClasses()

	elseif event == "CHAT_MSG_ADDON" and prefix == COMM_PREFIX then
		if issecretvalue and issecretvalue(sender) then return end
		-- PING/PONG: answered so 1.0.1 clients, which only name K-Maxing users,
		-- still know we run it.
		if IsMe(sender) then return end -- our own message, echoed back
		local senderName = DisplayName(sender) or sender
		if msg == "PING" then
			SendComm("PONG")
			SendComm("USER:" .. (PlayerClass() or "?"))
		elseif msg == "TOP" or msg:find("^TOP:") then
			local ago = tonumber(msg:match("^TOP:([%d.]+)$")) or 0
			OnTopClaim(senderName, GetTime() - ago)
		end
	end
end)

local ticker = CreateFrame("Frame")
ticker:SetScript("OnUpdate", function(self, elapsed)
	pollTimer = pollTimer + elapsed
	if pollTimer < POLL_INTERVAL then return end
	pollTimer = 0

	if testModeActive or isUnlocked then return end

	if pendingClaimAt then SendPendingClaim() end
	if pendingFakeClaimAt and fakeUserName then SendPendingFakeClaim() end

	if not InTrackedInstance() then
		wasPollTop = false
		if isCurrentlyTop then OnLostTop(nil) end
		return
	end

	local amTop, topPlayerName, topClass = AmITopDamage()
	if simulatedLoss and amTop then
		amTop, topPlayerName, topClass = false, simulatedLoss, nil
	end

	-- Tell other K-Maxing users the moment we take #1, so they can name us.
	if amTop and not wasPollTop then
		pendingClaimAt = GetTime()
		SendPendingClaim()
	end
	wasPollTop = amTop

	if amTop then
		lastSeenTopTime = GetTime()
		lostTopTimer = 0
		if not isCurrentlyTop then
			OnBecameTop()
		end
	elseif isCurrentlyTop then
		lostTopTimer = lostTopTimer + POLL_INTERVAL
		if lostTopTimer >= LOST_TOP_THRESHOLD then
			lostTopTimer = 0
			OnLostTop(topPlayerName, topClass)
		end
	end
end)

-----------------------------------------------------------------------
-- /bmdiag -- damage meter diagnostic (temporary; read-only)
--
-- Walks the same path GetTopDamagePlayerName() takes and prints what it
-- finds at each step, instead of letting a pcall swallow the failure.
-- Run it MID-COMBAT, once in the open world and once in a dungeon, and
-- compare. Changes nothing about how the addon behaves.
-----------------------------------------------------------------------

local function DiagState(v)
	if v == nil then return "nil" end
	if issecretvalue and issecretvalue(v) then return "SECRET" end
	local t = type(v)
	if t == "string" or t == "number" or t == "boolean" then return t .. " (" .. tostring(v) .. ")" end
	return t
end

local function DiagPrint(msg)
	print("|cffff69b4[bmdiag]|r " .. msg)
end

local function RunMeterDiagnostic()
	DiagPrint("---- damage meter diagnostic ----")

	-- 1. The conditions the poll loop checks before it even looks.
	local inInstance, instanceType = IsInInstance()
	DiagPrint(string.format("instance: %s, type: %s -> K-Maxing runs here: %s (dungeons, and raids when on: %s)",
		tostring(inInstance), tostring(instanceType), tostring(CountsHere(inInstance, instanceType)),
		RaidsOn() and "on" or "off"))
	DiagPrint("in combat (UnitAffectingCombat): " .. DiagState(UnitAffectingCombat and UnitAffectingCombat("player")))

	-- 2. The API itself, and every function it offers.
	if not C_DamageMeter then
		DiagPrint("C_DamageMeter: MISSING on this client")
	else
		local okAvail, avail = pcall(function() return C_DamageMeter.IsDamageMeterAvailable() end)
		DiagPrint("C_DamageMeter.IsDamageMeterAvailable(): " .. (okAvail and DiagState(avail) or "errored"))
		local fns = {}
		for k, v in pairs(C_DamageMeter) do fns[#fns + 1] = k .. (type(v) == "function" and "()" or "") end
		table.sort(fns)
		DiagPrint("C_DamageMeter offers: " .. table.concat(fns, ", "))
	end
	for _, enumName in ipairs({ "DamageMeterType", "DamageMeterSessionType" }) do
		local e = Enum and Enum[enumName]
		if e then
			local parts = {}
			for k, v in pairs(e) do parts[#parts + 1] = k .. "=" .. tostring(v) end
			table.sort(parts)
			DiagPrint("Enum." .. enumName .. ": " .. table.concat(parts, ", "))
		end
	end

	-- 3. The window the addon reads from.
	local win = _G.DamageMeterSessionWindow1
	if not win then
		DiagPrint("DamageMeterSessionWindow1: MISSING (window not created/open?)")
	else
		local okShown, shown = pcall(function() return win:IsShown() end)
		DiagPrint("DamageMeterSessionWindow1: exists, shown: " .. (okShown and tostring(shown) or "?"))
		-- Any field that looks like the window's mode (damage vs healing,
		-- current vs overall) -- names vary, so list likely candidates.
		local modeParts = {}
		for k, v in pairs(win) do
			if type(k) == "string" and (k:lower():find("type") or k:lower():find("session") or k:lower():find("mode")) then
				if type(v) ~= "function" and type(v) ~= "table" then modeParts[#modeParts + 1] = k .. "=" .. DiagState(v) end
			end
		end
		if #modeParts > 0 then DiagPrint("window mode fields: " .. table.concat(modeParts, ", ")) end
	end

	-- 4. The rows, exactly as the addon gets them.
	local provider = GetMeterDataProvider()
	if not provider then
		DiagPrint("data provider: NOT AVAILABLE (meter unavailable, window missing, or no data yet)")
	else
		local count, shownRows = 0, 0
		local okEnum, enumErr = pcall(function()
			for _, entry in provider:Enumerate() do
				count = count + 1
				if shownRows < 3 then
					shownRows = shownRows + 1
					DiagPrint(string.format("row %d: name=%s totalAmount=%s isLocalPlayer=%s",
						count, DiagState(entry.name), DiagState(entry.totalAmount), DiagState(entry.isLocalPlayer)))
					-- Every plain field on the first row, in case a name changed.
					if count == 1 then
						local keys = {}
						for k, v in pairs(entry) do
							if type(k) == "string" and type(v) ~= "function" then keys[#keys + 1] = k .. "=" .. DiagState(v) end
						end
						table.sort(keys)
						DiagPrint("row 1 all fields: " .. table.concat(keys, ", "))
					end
				end
			end
		end)
		DiagPrint("rows: " .. count .. (okEnum and "" or ("  |cffff5555enumerate errored:|r " .. tostring(enumErr))))
	end

	-- 4b. The game's own ranked rows (what the addon reads first).
	local okSession, top = pcall(GetSessionTopSource)
	if not okSession then
		DiagPrint("|cffff5555session top row errored:|r " .. tostring(top))
	elseif not top then
		DiagPrint("session top row: NOT AVAILABLE (falls back to the window)")
	else
		DiagPrint(string.format("session top row: name=%s sourceGUID=%s class=%s isLocalPlayer=%s",
			DiagState(top.name), DiagState(top.sourceGUID), DiagState(top.classFilename), DiagState(top.isLocalPlayer)))
	end

	-- 4c. Details!, read before the game's rows when it's loaded.
	if type(_G.Details) ~= "table" then
		DiagPrint("Details!: not loaded (reads the game's meter)")
	elseif GetDetailsWindow() then
		DiagPrint("Details!: loaded, following its open Damage Done/DPS window on this fight")
	else
		DiagPrint("Details!: loaded, but no open window shows this fight's Damage Done or DPS (reads the game's meter)")
	end
	local _, source = GetTopEntry()
	DiagPrint("top row read from: " .. (source or "nothing yet"))

	-- 5. The ranking itself, WITHOUT the swallowing pcall's silence.
	local okRank, a, b = pcall(GetTopDamagePlayerName)
	if not okRank then
		DiagPrint("|cffff5555ranking errored:|r " .. tostring(a))
	else
		DiagPrint("ranking result: top=" .. DiagState(a) .. ", isLocalPlayer=" .. DiagState(b)
			.. (a == nil and "  (nil = the ranking's internal pcall failed or there were no rows)" or ""))
	end
	-- Amounts are never compared: in combat they're SECRET, and comparing
	-- one errors and taints the addon. Just say whether they're readable.
	if provider then
		local okAmt, amountState = pcall(function()
			for _, entry in provider:Enumerate() do return DiagState(entry.totalAmount) end
		end)
		DiagPrint("amounts: " .. (okAmt and tostring(amountState) or "?"))
	end
	DiagPrint("---- end ----")
end

SLASH_BMDIAG1 = "/bmdiag"
SlashCmdList["BMDIAG"] = function() RunMeterDiagnostic() end
