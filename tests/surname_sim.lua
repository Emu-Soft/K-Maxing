-- Forever surnames: every character has one, and the game hands it to
-- addons where other clients put the realm. The steal banner must name the
-- thief as "Name Surname", never with the server's internal name
-- ("CAMWOWAU1Realm2PvP") or "Unknown", and our own messages (which come
-- back from "Kain Mercer-Unknown") must still count as ours.
--
--   lua5.1 tests/surname_sim.lua [path to Maxing_Core.lua]

local Rig = dofile("tests/rig.lua")
local CORE = arg[1] or "K-Maxing/Maxing_Core.lua"
local t = Rig.Checker()

local SURNAMES = {
	Kain = "Mercer", Emu = "Felfingers", Rogue = "Stabbings", RogueA = "Ashdown",
	RogueB = "Blackwood", Healer = "Lightly", Tank = "Ironside", Stranger = "Nobody",
}

local function Junk(text)
	return text and (text:find("CAMWOW") or text:find("Unknown") or text:find("Realm"))
end

-- Kain (class) holds #1, then `thief` passes him mid-fight.
local function Steal(label, extra, kainClass, clients, players, thief, want)
	local opts = { surnames = SURNAMES }
	for k, v in pairs(extra) do opts[k] = v end
	local w = Rig.NewWorld(CORE, opts)
	local k = w:AddClient("Kain", kainClass)
	for name, class in pairs(clients) do w:AddClient(name, class) end
	for name, class in pairs(players) do w:AddPlayer(name, class) end
	w:SetCombat(true)
	w:SetTop("Kain")
	w:Run(2)
	w:SetTop(thief)
	w:Run(3)
	local text = Rig.StolenText(k)
	t.Check(text == want .. " has stolen your Balenciaga", label .. ": " .. want .. " is named (got: " .. tostring(text) .. ")")
	t.Check(not Junk(text), label .. ": no server name or Unknown")
	t.Check(not (text and text:find("Kain")), label .. ": the banner doesn't name Kain")
	t.Check(#w.errors == 0, label .. ": no Lua errors" .. (w.errors[1] and (": " .. w.errors[1]) or ""))
end

local lockdown = function(x) return x.combat end

-- Readable meter names: the meter's "Name Surname" is shown as it is.
Steal("readable meter", { plainNames = true }, "MAGE", { Emu = "PRIEST" }, {}, "Emu", "Emu Felfingers")
-- Hidden meter names, one of the class: the group list gives the full name.
Steal("group list", {}, "MAGE", {}, { Rogue = "ROGUE", Healer = "PRIEST" }, "Rogue", "Rogue Stabbings")
Steal("group list, lockdown", { lockdown = lockdown }, "MAGE", {}, { Rogue = "ROGUE", Tank = "WARRIOR" }, "Rogue", "Rogue Stabbings")
-- No name on the meter: the K-Maxing user's own claim, sent from
-- "Emu Felfingers-Unknown", names them without the "Unknown".
Steal("their claim", { noNames = true }, "MAGE", { Emu = "PRIEST" }, {}, "Emu", "Emu Felfingers")
Steal("their claim, lockdown", { noNames = true, lockdown = lockdown }, "MAGE", { Emu = "PRIEST" }, {}, "Emu", "Emu Felfingers")
-- Kain's own class: his own "Kain Mercer-Unknown" messages must not make
-- him a K-Maxing rogue of his own.
Steal("same class as Kain", {}, "ROGUE", { Emu = "ROGUE" }, {}, "Emu", "Emu Felfingers")
Steal("same class as Kain, no names", { noNames = true }, "ROGUE", { Emu = "ROGUE" }, {}, "Emu", "Emu Felfingers")
Steal("rogue without K-Maxing passes rogue Kain", {}, "ROGUE", {}, { Stranger = "ROGUE" }, "Stranger", "Stranger Nobody")
-- The meter window carries Kain's own "Kain Mercer": dropped as him.
Steal("window names Kain", { windowShowsSelf = true, plainNames = true }, "MAGE", { Emu = "PRIEST" }, {}, "Emu", "Emu Felfingers")

-- Two rogues and hidden names: the game draws the meter's own hidden name,
-- which can't be read or tidied, but must never be Kain's.
do
	local w = Rig.NewWorld(CORE, { surnames = SURNAMES })
	local k = w:AddClient("Kain", "MAGE")
	w:AddPlayer("RogueA", "ROGUE")
	w:AddPlayer("RogueB", "ROGUE")
	w:SetCombat(true)
	w:SetTop("Kain")
	w:Run(2)
	w:SetTop("RogueB")
	w:Run(3)
	local text = Rig.StolenText(k)
	t.Check(text ~= nil and text:find("^RogueB") ~= nil, "two rogues: RogueB is named (got: " .. tostring(text) .. ")")
	t.Check(not Junk(text), "two rogues: no server name or Unknown")
end

t.Finish()
