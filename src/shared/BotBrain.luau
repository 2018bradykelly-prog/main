--!strict
-- Pure decision-making for the AI OG Chad. The server body (ChadBot) measures
-- the world into a snapshot; this picks one intent. No Roblox APIs here, so the
-- priorities are unit tested in tests/rules.spec.luau.
-- The string require supports Lune tests; Studio uses the ModuleScript branch.
local Config = if script then require(script.Parent.Config) else require("./Config")

local BotBrain = {}

export type Seen = { Id: number, Distance: number, ClearPath: boolean? }
export type Snapshot = {
	Stunned: boolean,
	Carrying: boolean,
	Cage: { Id: string, Distance: number }?, -- nearest cage panel
	Downed: Seen?, -- nearest downed survivor
	Target: Seen?, -- nearest survivor the bot can see or hear right now
	LastSeen: { Distance: number, Age: number }?,
	Locker: { Id: string, Distance: number, Search: boolean }?, -- nearest locker to the last-seen spot
	Investigate: { Distance: number, Age: number }?, -- a terminal ping
	InRangeFor: number, -- seconds the target has been inside swing range
	AttackReady: boolean,
	ChargeReady: boolean,
	RevealReady: boolean,
	SinceSeen: number,
}
export type Intent = {
	Kind: string, -- Wait | Cage | MoveToCage | Pickup | MoveToDowned | Chase | Search | SearchLocker | Forget | Investigate | Patrol
	Id: any?,
	Attack: boolean?,
	Charge: boolean?,
	Reveal: boolean?,
	Open: boolean?,
}

function BotBrain.swingRange(): number
	return Config.AttackRange * 0.8
end

function BotBrain.decide(s: Snapshot): Intent
	if s.Stunned then
		return { Kind = "Wait" }
	end
	if s.Carrying then
		local cage = s.Cage
		if not cage then
			return { Kind = "Patrol" }
		end
		return { Kind = if cage.Distance <= Config.BotCageReach then "Cage" else "MoveToCage", Id = cage.Id }
	end
	local target = s.Target
	local downed = s.Downed
	local closeThreat = target ~= nil and target.Distance <= Config.BotCloseTargetRange
	if downed and not closeThreat then
		return { Kind = if downed.Distance <= Config.BotPickupReach then "Pickup" else "MoveToDowned", Id = downed.Id }
	end
	if target then
		local inRange = target.Distance <= BotBrain.swingRange()
		return {
			Kind = "Chase",
			Id = target.Id,
			Attack = inRange and s.AttackReady and s.InRangeFor >= Config.BotReactionSeconds,
			Charge = s.ChargeReady
				and target.ClearPath == true
				and target.Distance >= Config.BotChargeMin
				and target.Distance <= Config.BotChargeMax,
		}
	end
	local lastSeen = s.LastSeen
	if lastSeen and lastSeen.Age < Config.BotMemorySeconds then
		if lastSeen.Distance > 4 then
			return { Kind = "Search" }
		end
		local locker = s.Locker
		if locker and locker.Search and locker.Distance <= Config.BotLockerSearchRadius then
			return { Kind = "SearchLocker", Id = locker.Id, Open = locker.Distance <= 5 }
		end
		return { Kind = "Forget" }
	end
	local noise = s.Investigate
	if noise and noise.Age < Config.BotInvestigateSeconds and noise.Distance > 5 then
		return { Kind = "Investigate" }
	end
	return { Kind = "Patrol", Reveal = s.RevealReady and s.SinceSeen >= Config.BotRevealAfterSeconds }
end

return BotBrain
