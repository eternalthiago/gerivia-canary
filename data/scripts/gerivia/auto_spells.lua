-- Gerivia: magias liberadas sem comprar em NPC.
-- Ao logar e ao subir de nível, o personagem aprende todas as magias
-- instantâneas da própria vocação que o nível já permite. Magias marcadas
-- com needLearn (Wheel of Destiny, santuários do monk) seguem o caminho normal.

Gerivia = Gerivia or {}
Gerivia.AutoSpells = Gerivia.AutoSpells or {}
local AutoSpells = Gerivia.AutoSpells

-- Nomes das magias instantâneas de data/scripts/spells (gerado a partir de spell:name).
AutoSpells.names = {
	"Animate Dead Rune",
	"Annihilation",
	"Apprentice's Strike",
	"Arrow Call",
	"Avalanche Rune",
	"Avatar of Balance",
	"Avatar of Light",
	"Avatar of Nature",
	"Avatar of Steel",
	"Avatar of Storm",
	"Balanced Brawl",
	"Berserk",
	"Blank Rune",
	"Blood Rage",
	"Bruise Bane",
	"Brutal Strike",
	"Buzz",
	"Cancel Invisibility",
	"Cancel Magic Shield",
	"Chained Penance",
	"Challenge",
	"Chameleon Rune",
	"Charge",
	"Chill Out",
	"Chivalrous Challenge",
	"Conjure Arrow",
	"Conjure Bolt",
	"Conjure Explosive Arrow",
	"Conjure Piercing Bolt",
	"Conjure Poisoned Arrow",
	"Conjure Power Bolt",
	"Conjure Royal Star",
	"Conjure Sniper Arrow",
	"Conjure Wand of Darkness",
	"Convince Creature Rune",
	"Creature Illusion",
	"Cure Bleeding",
	"Cure Burning",
	"Cure Curse",
	"Cure Electrification",
	"Cure Poison",
	"Cure Poison Rune",
	"Curse",
	"Death Strike",
	"Destroy Field Rune",
	"Devastating Knockout",
	"Disintegrate Rune",
	"Divine Caldera",
	"Divine Dazzle",
	"Divine Empowerment",
	"Divine Grenade",
	"Divine Healing",
	"Divine Missile",
	"Double Jab",
	"Electrify",
	"Enchant Party",
	"Enchant Spear",
	"Enchant Staff",
	"Energy Beam",
	"Energy Bomb Rune",
	"Energy Field Rune",
	"Energy Strike",
	"Energy Wall Rune",
	"Energy Wave",
	"Enlighten Party",
	"Envenom",
	"Eternal Winter",
	"Ethereal Spear",
	"Executioner's Throw",
	"Explosion Rune",
	"Expose Weakness",
	"Fair Wound Cleansing",
	"Fierce Berserk",
	"Find Fiend",
	"Find Person",
	"Fire Bomb Rune",
	"Fire Field Rune",
	"Fire Wall Rune",
	"Fire Wave",
	"Fireball Rune",
	"Flame Strike",
	"Flurry of Blows",
	"Focus Harmony",
	"Focus Serenity",
	"Food",
	"Forceful Uppercut",
	"Front Sweep",
	"Great Death Beam",
	"Great Energy Beam",
	"Great Fire Wave",
	"Great Fireball Rune",
	"Great Light",
	"Greater Flurry of Blows",
	"Greater Tiger Clash",
	"Groundshaker",
	"Haste",
	"Heal Friend",
	"Heal Malice",
	"Heal Monster",
	"Heal Monster 9x9",
	"Heal Party",
	"Heavy Magic Missile Rune",
	"Hell's Core",
	"Holy Flash",
	"Holy Missile Rune",
	"House Door List",
	"House Guest List",
	"House Kick",
	"House Subowner List",
	"Ice Burst",
	"Ice Strike",
	"Ice Wave",
	"Icicle Rune",
	"Ignite",
	"Inflict Wound",
	"Intense Healing",
	"Intense Healing Rune",
	"Intense Recovery",
	"Intense Wound Cleansing",
	"Invisibility",
	"Lesser Ethereal Spear",
	"Lesser Front Sweep",
	"Levitate",
	"Light",
	"Light Healing",
	"Light Magic Missile Rune",
	"Light Stone Shower Rune",
	"Lightest Magic Missile",
	"Lightest Missile Rune",
	"Lightning",
	"Magic Patch",
	"Magic Rope",
	"Magic Shield",
	"Magic Wall Rune",
	"Mass Healing",
	"Mass Spirit Mend",
	"Mentor Other",
	"Monk familiar",
	"Mud Attack",
	"Mystic Repulse",
	"Nature's Embrace",
	"Paralyze Rune",
	"Physical Strike",
	"Poison Bomb Rune",
	"Poison Field Rune",
	"Poison Wall Rune",
	"Practise Fire Wave",
	"Practise Healing",
	"Protect Party",
	"Protector",
	"Rage of the Skies",
	"Recovery",
	"Restoration",
	"Restore Balance",
	"Salvation",
	"Sap Strength",
	"Scorch",
	"Sharpshooter",
	"Soulfire Rune",
	"Spirit Mend",
	"Spiritual Outburst",
	"Stalagmite Rune",
	"Stone Shower Rune",
	"Strong Energy Strike",
	"Strong Ethereal Spear",
	"Strong Flame Strike",
	"Strong Haste",
	"Strong Ice Strike",
	"Strong Ice Wave",
	"Strong Terra Strike",
	"Sudden Death Rune",
	"Summon Creature",
	"Summon Druid Familiar",
	"Summon Knight Familiar",
	"Summon Paladin Familiar",
	"Summon Sorcerer Familiar",
	"Sweeping Takedown",
	"Swift Foot",
	"Swift Jab",
	"Terra Burst",
	"Terra Strike",
	"Terra Wave",
	"Thunderstorm Rune",
	"Tiger Clash",
	"Train Party",
	"Ultimate Energy Strike",
	"Ultimate Flame Strike",
	"Ultimate Healing",
	"Ultimate Healing Rune",
	"Ultimate Ice Strike",
	"Ultimate Light",
	"Ultimate Terra Strike",
	"Virtue of Harmony",
	"Virtue of Justice",
	"Virtue of Sustain",
	"Whirlwind Throw",
	"Wild Growth Rune",
	"Wound Cleansing",
	"Wrath of Nature",
}

local function vocationAllowed(spell, vocName)
	local vocations = spell:vocation()
	if type(vocations) ~= "table" then
		return false
	end
	for _, name in pairs(vocations) do
		if type(name) == "string" and name:lower() == vocName then
			return true
		end
	end
	return false
end

-- Ensina as magias que faltam. Devolve a lista de nomes aprendidos agora.
function AutoSpells.teach(player, level)
	if not player or not player.learnSpell then
		return {}
	end
	level = level or player:getLevel()
	local vocName = player:getVocation():getName():lower()
	local learned = {}
	for _, name in ipairs(AutoSpells.names) do
		local spell = Spell(name)
		if spell and not spell:needLearn() and spell:level() <= level and vocationAllowed(spell, vocName) and not player:hasLearnedSpell(name) then
			player:learnSpell(name)
			learned[#learned + 1] = name
		end
	end
	if #learned > 0 and Gerivia.Bot and Gerivia.Bot.forgetSpells then
		Gerivia.Bot.forgetSpells(player)
	end
	return learned
end

local function announce(player, learned)
	if #learned == 0 then
		return
	end
	if #learned <= 4 then
		player:sendTextMessage(MESSAGE_EVENT_ADVANCE, "Nova magia liberada: " .. table.concat(learned, ", ") .. ". Veja as palavras no painel do bot ou na lista de magias.")
	else
		player:sendTextMessage(MESSAGE_EVENT_ADVANCE, string.format("%d magias da sua vocação foram liberadas. Aqui as magias não precisam ser compradas.", #learned))
	end
end

local login = CreatureEvent("GeriviaAutoSpellsLogin")
function login.onLogin(player)
	announce(player, AutoSpells.teach(player))
	player:registerEvent("GeriviaAutoSpellsAdvance")
	return true
end
login:register()

local advance = CreatureEvent("GeriviaAutoSpellsAdvance")
function advance.onAdvance(player, skill, oldLevel, newLevel)
	if skill == SKILL_LEVEL and newLevel > oldLevel then
		announce(player, AutoSpells.teach(player, newLevel))
	end
	return true
end
advance:register()
