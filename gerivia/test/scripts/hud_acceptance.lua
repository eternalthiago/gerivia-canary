-- LOCAL TEST IMAGE ONLY. Restricted to the disposable test1 account (101).
local action = TalkAction('!hudtest')
function action.onSay(player, words, param)
	if player:getAccountId() ~= 101 then return true end
	if param == 'setup' then
		if not player:getSlotItem(CONST_SLOT_BACKPACK) then player:addItem(2854, 1) end
		player:addItem(239, 100)
		player:addItem(238, 100)
		player:addItem(3274, 1)
		player:setBankBalance(100000)
		player:learnSpell('Wound Cleansing')
		player:learnSpell('Berserk')
		Gerivia.Bot.set(player, 'healPotion', 'great health potion')
		Gerivia.Bot.set(player, 'healAt', 65)
		Gerivia.Bot.set(player, 'manaPotion', 'great mana potion')
		Gerivia.Bot.set(player, 'manaAt', 50)
		player:sendTextMessage(MESSAGE_EVENT_ADVANCE, 'HUD test ready. Choose a VIP hunt in the sidebar.')
	elseif param == 'half' then
		player:addHealth(math.floor(player:getMaxHealth() / 2) - player:getHealth())
		player:addMana(math.floor(player:getMaxMana() / 2) - player:getMana())
	elseif param == 'full' then
		player:addHealth(player:getMaxHealth())
		player:addMana(player:getMaxMana())
	elseif param == 'axe' then
		player:addSkillTries(SKILL_AXE, 1000)
	end
	return true
end
action:separator(' ')
action:groupType('normal')
action:register()
