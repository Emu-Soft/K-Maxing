-- Checks that K-Maxing runs in raids as it does in 5-man dungeons (the #1
-- music and the steal banner), that "Also run in raids" / /kmax raids off
-- turns it off in raids only, and that the group list is read from the
-- raid's units, so a hidden thief whose class is unique in the raid is named.
--
--   lua5.1 tests/raid_sim.lua [path to Maxing_Core.lua]

local Rig = dofile("tests/rig.lua")
local CORE = arg[1] or "K-Maxing/Maxing_Core.lua"
local t = Rig.Checker()

-- Kain holds #1, `thief` takes it, then combat ends.
local function Pull(options, thief, setup)
	local world = Rig.NewWorld(CORE, options)
	local kain = world:AddClient("Kain")
	local emu = world:AddClient("Emu")
	for i = 1, 8 do world:AddPlayer("Raider" .. i, "WARRIOR") end
	world:AddPlayer("Healer", "SHAMAN")
	if setup then setup(world, kain) end
	world:SetCombat(true)
	world:SetTop("Kain")
	world:Run(2)
	world:SetTop(thief)
	world:Run(3)
	local inCombatText = Rig.StolenText(kain)
	world:SetCombat(false)
	world:Run(3)
	return world, kain, emu, inCombatText
end

local function NoErrors(world, label)
	t.Check(#world.errors == 0, label .. ": no Lua errors" .. (world.errors[1] and (" (" .. world.errors[1] .. ")") or ""))
end

do
	local world, kain, emu, inCombat = Pull({ instance = "raid" }, "Emu")
	t.Check(kain.music == 1, "raid: Kain gets the #1 music")
	t.Check(emu.music == 1, "raid: Emu gets the #1 music after the steal")
	t.Check(inCombat == "Emu has stolen your Balenciaga", "raid: Kain sees Emu named during the fight")
	NoErrors(world, "raid")
end

do
	local world, kain, _, inCombat = Pull({ instance = "raid", noNames = true }, "Healer")
	t.Check(inCombat == "Healer has stolen your Balenciaga",
		"raid, no meter names: the only shaman in the raid is named from the raid list")
	NoErrors(world, "raid list")
end

do
	local world, kain, _, inCombat = Pull({ instance = "raid", noNames = true }, "Raider3")
	t.Check(inCombat ~= "Raider3 has stolen your Balenciaga" and (inCombat == nil or not inCombat:find("Raider")),
		"raid, no meter names: one of eight warriors is never guessed")
	NoErrors(world, "same class")
end

do
	local world, kain, emu, inCombat = Pull({ instance = "raid" }, "Emu", function(w, kain)
		w:Slash(kain, "KMAX", "raids off")
	end)
	t.Check(kain.music == 0, "raids off: no #1 music for Kain in a raid")
	t.Check(inCombat == nil, "raids off: no steal banner for Kain in a raid")
	t.Check(emu.music == 1, "raids off is per player: Emu still gets the music")
	t.Check(kain.env.BalenciagaMaxingDB.raids == false, "raids off is saved")
	NoErrors(world, "raids off")
end

do
	local world, kain = Pull({}, "Emu", function(w, kain)
		w:Slash(kain, "KMAX", "raids off")
	end)
	t.Check(kain.music == 1, "raids off: dungeons still play the #1 music")
	NoErrors(world, "raids off in a dungeon")
end

do
	local world, kain = Pull({ instance = "raid" }, "Emu", function(w, kain)
		w:Slash(kain, "KMAX", "raids off")
		w:Slash(kain, "KMAX", "raids on")
	end)
	t.Check(kain.music == 1, "raids back on: the #1 music plays again")
	NoErrors(world, "raids on")
end

do
	local world, kain = Pull({ instance = "none" }, "Emu")
	t.Check(kain.music == 0, "open world: still nothing")
	NoErrors(world, "open world")
end

t.Finish()
