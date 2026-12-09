local setting = {
	[16198] = SKILL_SWORD,
	[16199] = SKILL_AXE,
	[16200] = SKILL_CLUB,
	[16201] = SKILL_DISTANCE,
	[16202] = SKILL_MAGLEVEL,
	[50296] = SKILL_FIST,
}

local skillTrainer = Action()

function skillTrainer.onUse(player, item, fromPosition, target, toPosition, isHotkey)
	local skill = setting[item:getId()]
	if not player:isPremium() then
		player:sendCancelMessage(RETURNVALUE_YOUNEEDPREMIUMACCOUNT)
		return true
	end

	if player:isPzLocked() then
		return false
	end

	player:setOfflineTrainingSkill(skill)
	-- Gerivia: saída de propósito. O cliente web reconecta sozinho quando a conexão cai, e esse
	-- login cancelaria o treino offline: avisa antes ({"t":"noreconnect"}, opcode 201) e só tira o
	-- personagem depois, para o aviso chegar (Canary perde o que é mandado no mesmo tick do remove).
	if Gerivia and Gerivia.BotHud and Gerivia.BotHud.send then
		local notice = Gerivia.Training and Gerivia.Training.leaveNotice and Gerivia.Training.leaveNotice("training") or { t = "noreconnect" }
		pcall(Gerivia.BotHud.send, player, notice) -- 09/12: e vai para o app do site
		local pid = player:getId()
		addEvent(function()
			local p = Player(pid)
			if p and p:getOfflineTrainingSkill() == skill then
				p:remove(false)
			end
		end, 1000)
		return true
	end
	player:remove(false)
	return true
end

for index, value in pairs(setting) do
	skillTrainer:id(index)
end

skillTrainer:register()
