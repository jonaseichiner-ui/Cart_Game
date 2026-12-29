--!nonstrict
--[[
	DriveState
	Shared per-client mailbox for the live drive state, in the same spirit as
	shared/InputRelay. CartDrive owns the table and publishes it here;
	ScoreHud, DebugHud and CartAudio read it each frame.

	ModuleScripts are cached per client, so every LocalScript that requires
	this module sees the same `state` table. CartDrive also mirrors it to
	_G.CartDriveState for command-bar debugging (backwards compatibility).
]]

local DriveState = {
	state = nil, -- populated by CartDrive at startup
}

return DriveState
