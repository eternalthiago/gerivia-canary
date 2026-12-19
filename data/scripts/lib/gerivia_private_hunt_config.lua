-- Gerivia: respawns privados do bot (VIP).
-- Cada hunt tem uma ou mais salas. Uma sala é uma cópia fechada de um respawn,
-- montada no mapa num lugar sem acesso a pé (só por teleporte do bot).
-- O script cria as criaturas nos pontos de spawn quando o VIP entra, faz o respawn
-- enquanto ele está lá e remove tudo quando ele sai.
--
-- Exemplo de sala (troque pelas posições do seu mapa):
--   {
--       entry = Position(1000, 1000, 7),          -- onde o jogador aparece
--       area = { from = Position(995, 995, 7), to = Position(1015, 1010, 7) }, -- limites da sala
--       spawns = {                                -- uma criatura por ponto
--           Position(1005, 1000, 7),
--           Position(1008, 1003, 7),
--       },
--       route = {                                 -- opcional: rota do bot dentro da sala
--           Position(1003, 1000, 7),
--           Position(1010, 1004, 7),
--       },
--   },

Gerivia = Gerivia or {}

Gerivia.PrivateHuntConfig = {
	enabled = true,
	respawnSeconds = 30, -- tempo para uma criatura morta voltar
	checkEveryMs = 2000,
	orphanSweepMs = 10000, -- 19/12: tira da sala monstros que ela não conhece (PH.sweepOrphans)
	-- 14/12: ao entrar nascem entryFirst monstros (os mais longe) e depois um a cada entryEveryMs
	-- (o PH.check roda a cada checkEveryMs, então o intervalo real é o múltiplo de 2 s acima)
	entryFirst = 2,
	entryEveryMs = 3000,
	-- Empty map region reserved for isolated server-created rooms. Existing map
	-- tiles are never replaced. Disable when providing hand-built map rooms.
	-- 05/12/2026: salas 25x19 (eram 19x15) para caber a dificuldade alta.
	autoRooms = { enabled = true, dynamic = true, x = 59000, y = 59000, z = 7, width = 25, height = 19, gap = 8, perHunt = 4, groundId = 416 },
	-- Dificuldade escolhida pelo VIP: quantos monstros ficam vivos na sala ao mesmo tempo.
	-- Baixa = spawnPoints da hunt (6 quando não definido); as outras multiplicam isso,
	-- até o máximo de pontos da sala (18). 09/12: de meio em meio (6, 9, 12, 15, 18), antes
	-- era 6, 12, 18 e o pulo da baixa para a média dobrava os monstros. Média e Alta mantêm
	-- o número de antes (quem já escolheu não muda). XP e loot por monstro não mudam: rende mais
	-- porque há mais monstros, e o risco sobe junto.
	defaultSpawnPoints = 6,
	defaultDifficulty = "baixa",
	difficulties = {
		{ id = "baixa", name = "Baixa", multiplier = 1 },
		{ id = "normal", name = "Normal", multiplier = 1.5 },
		{ id = "media", name = "Média", multiplier = 2 },
		{ id = "forte", name = "Forte", multiplier = 2.5 },
		{ id = "alta", name = "Alta", multiplier = 3 },
	},
	hunts = {
		{
			id = "rotworms",
			name = "Caverna dos Rotworms",
			minLevel = 20, -- Carrion Worm puxa o nível (o idle de Rotworms também é 20)
			monsters = { "Rotworm", "Carrion Worm" },
			rooms = {},
		},
		{
			id = "minotauros",
			name = "Labirinto dos Minotauros",
			minLevel = 25,
			monsters = { "Minotaur", "Minotaur Archer" },
			rooms = {},
		},
		{
			id = "ciclopes",
			name = "Fortaleza dos Ciclopes",
			minLevel = 35,
			monsters = { "Cyclops", "Cyclops Drone" },
			rooms = {},
		},
		{
			id = "dragoes",
			name = "Ninho dos Dragões",
			minLevel = 45,
			monsters = { "Dragon", "Dragon Hatchling" },
			rooms = {},
		},
		{
			id = "aranhas",
			name = "Ninho das Aranhas Gigantes",
			minLevel = 80,
			monsters = { "Giant Spider" },
			rooms = {},
		},
        -- Append to preserve the physical rows of all existing private arenas.
        {
            id = "swamp_trolls",
            name = "Pântano dos Swamp Trolls",
            minLevel = 8,
            monsters = { "Swamp Troll" },
            spawnPoints = 3, -- fewer simultaneous monsters for a fresh level-8 character
            rooms = {},
        },
        -- 05/12/2026: hunts novas, do nível 10 ao 600. Níveis próximos do recomendado no Tibia
        -- para knight/paladin; spawnPoints menor nas salas mais perigosas.
        {
            id = "orcs",
            name = "Acampamento dos Orcs",
            minLevel = 10,
            monsters = { "Orc", "Orc Spearman", "Orc Warrior" },
            rooms = {},
        },
        {
            id = "cripta",
            name = "Cripta dos Mortos-Vivos",
            minLevel = 15,
            monsters = { "Ghoul", "Skeleton", "Crypt Shambler" },
            rooms = {},
        },
        {
            id = "amazonas",
            name = "Aldeia das Amazonas",
            minLevel = 15,
            monsters = { "Amazon", "Valkyrie" },
            rooms = {},
        },
        {
            id = "anoes",
            name = "Mina dos Anões",
            minLevel = 20,
            monsters = { "Dwarf", "Dwarf Soldier", "Dwarf Guard" },
            rooms = {},
        },
        {
            id = "elfos",
            name = "Floresta dos Elfos",
            minLevel = 20,
            monsters = { "Elf", "Elf Scout", "Elf Arcanist" },
            rooms = {},
        },
        {
            id = "dworcs",
            name = "Ilha dos Dworcs",
            minLevel = 20,
            monsters = { "Dworc Venomsniper", "Dworc Fleshhunter", "Dworc Voodoomaster" },
            rooms = {},
        },
        {
            id = "escaravelhos",
            name = "Areias dos Escaravelhos",
            minLevel = 20,
            monsters = { "Larva", "Scarab" },
            rooms = {},
        },
        {
            id = "barbaros",
            name = "Tribo dos Bárbaros",
            minLevel = 25,
            monsters = { "Barbarian Brutetamer", "Barbarian Skullhunter" },
            rooms = {},
        },
        {
            id = "gelo",
            name = "Montanha dos Gigantes de Gelo",
            minLevel = 30,
            monsters = { "Frost Giant", "Frost Giantess", "Ice Golem" },
            rooms = {},
        },
        {
            id = "golems",
            name = "Mina dos Golems de Pedra",
            minLevel = 30,
            monsters = { "Stone Golem" },
            rooms = {},
        },
        {
            id = "orc_fortaleza",
            name = "Fortaleza dos Orcs",
            minLevel = 30,
            monsters = { "Orc Berserker", "Orc Leader", "Orc Warrior" },
            rooms = {},
        },
        {
            id = "minotauros_templo",
            name = "Templo dos Minotauros",
            minLevel = 35,
            monsters = { "Minotaur Guard", "Minotaur Mage" },
            rooms = {},
        },
        {
            id = "piratas",
            name = "Enseada dos Piratas",
            minLevel = 35,
            monsters = { "Pirate Marauder", "Pirate Cutthroat", "Pirate Buccaneer", "Pirate Corsair" },
            rooms = {},
        },
        {
            id = "wyverns",
            name = "Ninho das Wyverns",
            minLevel = 40,
            monsters = { "Wyvern" },
            rooms = {},
        },
        {
            id = "bonelords",
            name = "Covil dos Bonelords",
            minLevel = 40,
            monsters = { "Bonelord", "Elder Bonelord", "Braindeath" },
            rooms = {},
        },
        {
            id = "mutantes",
            name = "Esgotos dos Mutantes",
            minLevel = 45,
            monsters = { "Mutated Rat", "Mutated Bat", "Mutated Tiger" },
            rooms = {},
        },
        {
            id = "tumba",
            name = "Tumba Antiga",
            minLevel = 50,
            monsters = { "Mummy", "Bonebeast", "Demon Skeleton" },
            rooms = {},
        },
        {
            id = "vampiros",
            name = "Covil dos Vampiros",
            minLevel = 50,
            monsters = { "Vampire", "Ghoul" },
            rooms = {},
        },
        {
            id = "necromantes",
            name = "Cripta dos Necromantes",
            minLevel = 50,
            monsters = { "Necromancer", "Priestess" },
            rooms = {},
        },
        {
            id = "ogros",
            name = "Planície dos Ogros",
            minLevel = 60,
            monsters = { "Ogre Brute", "Ogre Savage", "Ogre Shaman" },
            rooms = {},
        },
        {
            id = "lagartos",
            name = "Templo dos Lagartos",
            minLevel = 60,
            monsters = { "Lizard Legionnaire", "Lizard Dragon Priest", "Lizard High Guard" },
            rooms = {},
        },
        {
            id = "lobisomens",
            name = "Toca dos Lobisomens",
            minLevel = 65,
            monsters = { "Werewolf" },
            rooms = {},
        },
        {
            id = "herois",
            name = "Fortaleza dos Heróis",
            minLevel = 80,
            monsters = { "Hero", "Black Knight" },
            rooms = {},
        },
        {
            id = "wyrms",
            name = "Ninho dos Wyrms",
            minLevel = 80,
            monsters = { "Wyrm" },
            rooms = {},
        },
        {
            id = "werehyaenas",
            name = "Covil das Werehyaenas",
            minLevel = 80,
            monsters = { "Werehyaena", "Werehyaena Shaman" },
            rooms = {},
        },
        {
            id = "dragon_lords",
            name = "Covil dos Dragon Lords",
            minLevel = 90,
            monsters = { "Dragon Lord", "Dragon" },
            rooms = {},
        },
        {
            id = "liches",
            name = "Templo dos Liches",
            minLevel = 90,
            monsters = { "Lich", "Banshee" },
            rooms = {},
        },
        {
            id = "quaras",
            name = "Recife dos Quaras",
            minLevel = 90,
            monsters = { "Quara Predator", "Quara Constrictor", "Quara Mantassin", "Quara Hydromancer" },
            rooms = {},
        },
        {
            id = "hydras",
            name = "Ninho das Hydras",
            minLevel = 100,
            monsters = { "Hydra" },
            rooms = {},
        },
        {
            id = "frost_dragons",
            name = "Ninho dos Frost Dragons",
            minLevel = 110,
            monsters = { "Frost Dragon", "Frost Dragon Hatchling" },
            rooms = {},
        },
        {
            id = "behemoths",
            name = "Gruta dos Behemoths",
            minLevel = 120,
            monsters = { "Behemoth" },
            rooms = {},
        },
        {
            id = "elder_wyrms",
            name = "Ninho dos Elder Wyrms",
            minLevel = 120,
            monsters = { "Elder Wyrm", "Wyrm" },
            rooms = {},
        },
        {
            id = "deeplings",
            name = "Abismo dos Deeplings",
            minLevel = 120,
            monsters = { "Deepling Warrior", "Deepling Spellsinger" },
            rooms = {},
        },
        {
            id = "serpentes",
            name = "Templo das Serpentes",
            minLevel = 130,
            monsters = { "Serpent Spawn", "Medusa" },
            rooms = {},
        },
        {
            id = "warlocks",
            name = "Torre dos Warlocks",
            minLevel = 130,
            monsters = { "Warlock" },
            spawnPoints = 4,
            rooms = {},
        },
        {
            id = "inferno",
            name = "Portões do Inferno",
            minLevel = 130,
            monsters = { "Hellspawn", "Destroyer" },
            rooms = {},
        },
        {
            id = "werelions",
            name = "Santuário dos Werelions",
            minLevel = 150,
            monsters = { "Werelion", "Werelioness", "White Lion" },
            rooms = {},
        },
        {
            id = "golems_glooth",
            name = "Fábrica de Glooth",
            minLevel = 160,
            monsters = { "Rustheap Golem", "Glooth Golem", "Metal Gargoyle" },
            rooms = {},
        },
        {
            id = "draken",
            name = "Fortaleza dos Draken",
            minLevel = 170,
            monsters = { "Draken Warmaster", "Draken Spellweaver", "Draken Elite" },
            rooms = {},
        },
        {
            id = "demonios",
            name = "Antro dos Demônios",
            minLevel = 180,
            monsters = { "Demon" },
            spawnPoints = 3,
            rooms = {},
        },
        {
            id = "asuras",
            name = "Palácio das Asuras",
            minLevel = 200,
            monsters = { "Dawnfire Asura", "Midnight Asura", "Frost Flower Asura" },
            rooms = {},
        },
        {
            id = "torturadores",
            name = "Masmorra dos Torturadores",
            minLevel = 220,
            monsters = { "Dark Torturer", "Plaguesmith", "Undead Dragon" },
            spawnPoints = 4,
            rooms = {},
        },
        {
            id = "roshamuul",
            name = "Prisão de Roshamuul",
            minLevel = 220,
            monsters = { "Retching Horror", "Choking Fear", "Silencer" },
            rooms = {},
        },
        {
            id = "juggernauts",
            name = "Covil dos Juggernauts",
            minLevel = 250,
            monsters = { "Juggernaut" },
            spawnPoints = 3,
            rooms = {},
        },
        {
            id = "cobras",
            name = "Bastião das Cobras",
            minLevel = 250,
            monsters = { "Cobra Assassin", "Cobra Scout", "Cobra Vizier" },
            rooms = {},
        },
        {
            id = "usurpadores",
            name = "Fortaleza dos Usurpadores",
            minLevel = 250,
            monsters = { "Usurper Warlock", "Usurper Knight", "Usurper Archer" },
            rooms = {},
        },
        {
            id = "demonios_feru",
            name = "Fenda dos Demônios Menores",
            minLevel = 250,
            monsters = { "Grimeleech", "Vexclaw", "Hellflayer" },
            rooms = {},
        },
        {
            id = "falcoes",
            name = "Bastião dos Falcões",
            minLevel = 300,
            monsters = { "Falcon Knight", "Falcon Paladin" },
            rooms = {},
        },
        {
            id = "girtablilus",
            name = "Deserto dos Girtablilus",
            minLevel = 300,
            monsters = { "Juvenile Bashmu", "Bashmu", "Girtablilu Warrior", "Venerable Girtablilu" },
            rooms = {},
        },
        {
            id = "bulltaurs",
            name = "Forja dos Bulltaurs",
            minLevel = 300,
            monsters = { "Bulltaur Alchemist", "Bulltaur Brute", "Bulltaur Forgepriest" },
            rooms = {},
        },
        {
            id = "true_asuras",
            name = "Palácio das True Asuras",
            minLevel = 350,
            monsters = { "True Dawnfire Asura", "True Midnight Asura", "True Frost Flower Asura" },
            rooms = {},
        },
        {
            id = "almas_perdidas",
            name = "Vale das Almas Perdidas",
            minLevel = 400,
            monsters = { "Flimsy Lost Soul", "Mean Lost Soul", "Freakish Lost Soul" },
            rooms = {},
        },
        {
            id = "inferniarcas",
            name = "Domínio dos Inferniarcas",
            minLevel = 600,
            monsters = { "Hellhunter Inferniarch", "Spellreaper Inferniarch", "Sineater Inferniarch" },
            spawnPoints = 4,
            rooms = {},
        },
        -- 14/12: hunts só de party (salas maiores, partyRooms). Não aparecem na hunt dedicada solo.
        -- Sempre no FIM da lista: o índice define a linha física das salas.
        {
            id = "party_dragoes",
            name = "Ninho dos Dragões (party)",
            minLevel = 70,
            partyOnly = true,
            monsters = { "Dragon Lord", "Dragon", "Dragon Hatchling" },
            spawnPoints = 8,
            rooms = {},
        },
        {
            id = "party_cripta",
            name = "Cripta dos Lordes (party)",
            minLevel = 180, -- 15/12: no 140 o Undead Dragon matava em menos de 5 s
            partyOnly = true,
            monsters = { "Lich", "Grim Reaper", "Undead Dragon" },
            spawnPoints = 8,
            rooms = {},
        },
        {
            id = "party_vale",
            name = "Vale dos Behemoths (party)",
            minLevel = 150,
            partyOnly = true,
            monsters = { "Behemoth", "Hydra", "Serpent Spawn" },
            spawnPoints = 8,
            rooms = {},
        },
        {
            id = "party_inferno",
            name = "Portão do Inferno (party)",
            minLevel = 250,
            partyOnly = true,
            monsters = { "Demon", "Hellfire Fighter", "Dark Torturer" },
            spawnPoints = 8,
            rooms = {},
        },
        -- 14/12: hunt de época. Só aparece e só deixa entrar enquanto a época (seasons) está ativa.
        -- Sempre no FIM da lista: o índice define a linha física das salas.
        {
            id = "natal_yetis",
            name = "Vale dos Yetis (Natal)",
            minLevel = 25,
            season = "natal",
            monsters = { "Yeti", "Grynch Clan Goblin" },
            rooms = {},
        },
	},
	-- Salas das hunts de party: maiores que as solo, numa faixa própria da região reservada
	-- (abaixo de todas as linhas das salas solo). Ganham 6 pontos de monstros na volta (24).
	partyRooms = { width = 37, height = 29, y = 61000, perHunt = 2 },
	-- Tema de cada sala (14/12): chão, decoração na borda (a cada 2 quadrados, fora da área de
	-- caça), luz e detalhes nos cantos. Id que não existe no items.xml é ignorado.
	-- 16/12 (Thiago: "essas pedras de cima parecem pela metade"): 1779 (pedra), 3646 (cacto),
	-- 1992 (sarcófago) e 6986 (pilar) são pedaços de objetos de 2 quadrados; na borda apareciam
	-- cortados. Ficam só itens inteiros de 1 quadrado.
	themes = {
		padrao = { ground = 416, border = {}, light = 2110, details = {} },
		grama = { ground = 106, border = { 3614, 3681 }, light = 2110, details = { 9686 } },
		caverna = { ground = 372, border = { 1772, 1780, 1777 }, light = 2110, details = { 6411 } },
		deserto = { ground = 231, border = { 3638, 3650 }, light = 2110, details = { 213 } },
		-- 15/12 (Thiago): árvores com neve e manchas de gelo (água congelada) no chão
		gelo = { ground = 799, patchGround = 800, border = { 3609, 3609, 7020, 3609, 6999, 3609, 7022 }, light = 2110, details = {} },
		pantano = { ground = 372, border = { 958, 3624 }, light = 2110, details = { 9686, 6411 } },
		cripta = { ground = 420, border = { 7058, 4254, 10841, 4285 }, light = 2110, details = { 3114, 6411 } },
		inferno = { ground = 416, border = { 2144 }, light = 2110, details = { 3114, 6411 } },
		natal = { ground = 799, patchGround = 800, border = { 2986, 3609, 7173, 3609, 7020 }, light = 2110, details = { 6505, 6510 } },
	},
	-- Decoração de época (14/12): entre from e to (MMDD, pode virar o ano) as salas criadas
	-- ganham estes itens nos cantos no lugar dos detalhes do tema, e uma parte da borda.
	-- As salas são montadas quando o servidor liga: o enfeite entra e sai no próximo reinício.
	seasons = {
		{ id = "natal", from = 1201, to = 106, details = { 6505, 6510 }, border = { 2986, 7173 }, borderEvery = 4 },
	},
	huntThemes = {
		rotworms = "caverna", minotauros = "caverna", ciclopes = "caverna", dragoes = "caverna", aranhas = "caverna",
		swamp_trolls = "pantano", orcs = "grama", cripta = "cripta", amazonas = "grama", anoes = "caverna",
		elfos = "grama", dworcs = "grama", escaravelhos = "deserto", barbaros = "gelo", gelo = "gelo",
		golems = "caverna", orc_fortaleza = "caverna", minotauros_templo = "cripta", piratas = "deserto",
		wyverns = "grama", bonelords = "cripta", mutantes = "pantano", tumba = "deserto", vampiros = "cripta",
		necromantes = "cripta", ogros = "grama", lagartos = "grama", lobisomens = "grama", herois = "grama",
		wyrms = "caverna", werehyaenas = "deserto", dragon_lords = "caverna", liches = "cripta", quaras = "deserto",
		hydras = "grama", frost_dragons = "gelo", behemoths = "caverna", elder_wyrms = "caverna", deeplings = "pantano",
		serpentes = "pantano", warlocks = "cripta", inferno = "inferno", werelions = "grama", golems_glooth = "caverna",
		draken = "deserto", demonios = "inferno", asuras = "grama", torturadores = "inferno", roshamuul = "cripta",
		juggernauts = "inferno", cobras = "deserto", usurpadores = "grama", demonios_feru = "inferno",
		falcoes = "cripta", girtablilus = "deserto", bulltaurs = "caverna", true_asuras = "grama",
		almas_perdidas = "cripta", inferniarcas = "inferno", natal_yetis = "natal",
		party_dragoes = "caverna", party_cripta = "cripta", party_vale = "grama", party_inferno = "inferno",
	},
}

-- UI order is independent of arena allocation order. Never sort .hunts in place:
-- its indexes determine the physical rows of existing private rooms.
-- party = true: só as hunts de party; sem isso, só as solo.
-- Época ativa (natal etc.) na data now (os.time(); padrão agora), ou nil.
function Gerivia.privateHuntSeason(now)
    local t = os.date("*t", now or os.time())
    local md = t.month * 100 + t.day
    for _, s in ipairs(Gerivia.PrivateHuntConfig.seasons or {}) do
        local on
        if s.from <= s.to then on = md >= s.from and md <= s.to else on = md >= s.from or md <= s.to end
        if on then return s end
    end
    return nil
end

-- Hunt de época fora da época não aparece nem deixa entrar.
function Gerivia.privateHuntAvailable(hunt, now)
    if not hunt.season then return true end
    local s = Gerivia.privateHuntSeason(now)
    return s ~= nil and s.id == hunt.season
end

function Gerivia.privateHuntsForMenu(party)
    local ordered = {}
    for _, hunt in ipairs(Gerivia.PrivateHuntConfig.hunts) do
        if (hunt.partyOnly == true) == (party == true) and Gerivia.privateHuntAvailable(hunt, Gerivia.privateHuntNow) then
            ordered[#ordered + 1] = hunt
        end
    end
    table.sort(ordered, function(a, b)
        if a.minLevel ~= b.minLevel then return a.minLevel < b.minLevel end
        return a.id < b.id
    end)
    return ordered
end

function Gerivia.privateHuntDifficulty(id)
    for _, d in ipairs(Gerivia.PrivateHuntConfig.difficulties) do
        if d.id == id then return d end
    end
end

-- Monstros vivos ao mesmo tempo numa sala desta hunt, na dificuldade pedida.
-- maxPoints: pontos de spawn da sala (salas automáticas têm 18).
function Gerivia.privateHuntMonsterCount(hunt, difficultyId, maxPoints)
    local cfg = Gerivia.PrivateHuntConfig
    local d = Gerivia.privateHuntDifficulty(difficultyId) or Gerivia.privateHuntDifficulty(cfg.defaultDifficulty)
    local base = math.max(1, math.floor(tonumber(hunt.spawnPoints) or cfg.defaultSpawnPoints))
    local n = math.floor(base * d.multiplier)
    if maxPoints then n = math.min(n, maxPoints) end
    return math.max(1, n)
end

-- "Baixa 6 · Média 12 · Alta 18"
function Gerivia.privateHuntCountsText(hunt, maxPoints)
    local parts = {}
    for _, d in ipairs(Gerivia.PrivateHuntConfig.difficulties) do
        parts[#parts + 1] = d.name .. " " .. Gerivia.privateHuntMonsterCount(hunt, d.id, maxPoints)
    end
    return table.concat(parts, " · ")
end
