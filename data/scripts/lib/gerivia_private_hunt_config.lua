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
	-- Empty map region reserved for isolated server-created rooms. Existing map
	-- tiles are never replaced. Disable when providing hand-built map rooms.
	autoRooms = { enabled = true, dynamic = true, x = 59000, y = 59000, z = 7, width = 19, height = 15, gap = 8, perHunt = 4, groundId = 416 },
	hunts = {
		{
			id = "rotworms",
			name = "Caverna dos Rotworms",
			minLevel = 20,
			monsters = { "Rotworm", "Carrion Worm" },
			rooms = {},
		},
		{
			id = "minotauros",
			name = "Labirinto dos Minotauros",
			minLevel = 15,
			monsters = { "Minotaur", "Minotaur Archer" },
			rooms = {},
		},
		{
			id = "ciclopes",
			name = "Fortaleza dos Ciclopes",
			minLevel = 28,
			monsters = { "Cyclops", "Cyclops Drone" },
			rooms = {},
		},
		{
			id = "dragoes",
			name = "Ninho dos Dragões",
			minLevel = 42,
			monsters = { "Dragon", "Dragon Hatchling" },
			rooms = {},
		},
		{
			id = "aranhas",
			name = "Ninho das Aranhas Gigantes",
			minLevel = 65,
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
	},
}

-- UI order is independent of arena allocation order. Never sort .hunts in place:
-- its indexes determine the physical rows of existing private rooms.
function Gerivia.privateHuntsForMenu()
    local ordered = {}
    for _, hunt in ipairs(Gerivia.PrivateHuntConfig.hunts) do ordered[#ordered + 1] = hunt end
    table.sort(ordered, function(a, b)
        if a.minLevel ~= b.minLevel then return a.minLevel < b.minLevel end
        return a.id < b.id
    end)
    return ordered
end
