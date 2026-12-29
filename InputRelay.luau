--!nonstrict
--[[
	InputRelay
	Tiny per-client mailbox so the touch controls (a separate LocalScript) can
	feed the same input the driving script reads from the keyboard.

	ModuleScripts are cached per client, so `require` from both scripts returns
	the same table.
]]

local InputRelay = {
	active = false, -- true once a touch control has been used
	steer = 0, -- -1 .. 1
	throttle = 0, -- 0 .. 1
	brake = 0, -- 0 .. 1
	drift = false,
	boost = false,
	resetRequest = false, -- set by the touch RESET button, consumed by CartDrive
}

function InputRelay.reset()
	InputRelay.active = false
	InputRelay.steer = 0
	InputRelay.throttle = 0
	InputRelay.brake = 0
	InputRelay.drift = false
	InputRelay.boost = false
	InputRelay.resetRequest = false
end

return InputRelay
