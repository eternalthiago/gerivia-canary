-- Gerivia: utilidades de jogador usadas pelos sistemas idle, iniciante e VIP.

Gerivia = Gerivia or {}
Gerivia.AccountCreation = Gerivia.AccountCreation or {} -- cache: accountId -> timestamp

-- Contas de teste (gerivia_contas_teste): ficam fora de rankings, premiações e torneio.
-- Use dentro de um WHERE com `p` = players.
Gerivia.NOT_TEST_ACCOUNT = "NOT EXISTS (SELECT 1 FROM `gerivia_contas_teste` `ct` WHERE `ct`.`account_id` = `p`.`account_id`)"
Gerivia.TestAccountCache = Gerivia.TestAccountCache or {} -- accountId -> { value, at }

function Gerivia.isTestAccount(accountId)
	accountId = tonumber(accountId) or 0
	if accountId <= 0 then
		return false
	end
	local now = os.time()
	local cached = Gerivia.TestAccountCache[accountId]
	if cached and now - cached.at < 60 then
		return cached.value
	end
	local value = false
	local resultId = db.storeQuery(string.format("SELECT 1 AS `x` FROM `gerivia_contas_teste` WHERE `account_id` = %d", accountId))
	if resultId then
		value = true
		Result.free(resultId)
	end
	Gerivia.TestAccountCache[accountId] = { value = value, at = now }
	return value
end

-- Gear score simples: soma de ataque, defesa e armadura dos itens equipados.
function Gerivia.gearScore(player)
	local score = 0
	for slot = CONST_SLOT_FIRST, CONST_SLOT_LAST do
		local item = player:getSlotItem(slot)
		if item then
			local it = ItemType(item:getId())
			score = score + (it:getAttack() or 0) + (it:getDefense() or 0) + (it:getArmor() or 0)
		end
	end
	return score
end

function Gerivia.accountCreation(player)
	local accountId = player:getAccountId()
	local cached = Gerivia.AccountCreation[accountId]
	if cached then
		return cached
	end
	local creation = 0
	local resultId = db.storeQuery("SELECT `creation` FROM `accounts` WHERE `id` = " .. accountId)
	if resultId then
		creation = Result.getNumber(resultId, "creation")
		Result.free(resultId)
	end
	Gerivia.AccountCreation[accountId] = creation
	return creation
end

-- Início dos dias de iniciante (09/12): a criação da conta, mas nunca antes da abertura do
-- servidor (geriviaLaunchAt). Quem fez o pré-cadastro ganha os 7 dias inteiros a partir da
-- abertura, em vez de vê-los passar com o jogo ainda fechado.
function Gerivia.newbieStart(player)
	local creation = Gerivia.accountCreation(player)
	if creation <= 0 then
		return 0
	end
	local launchAt = configKeys and configKeys.GERIVIA_LAUNCH_AT and tonumber(configManager.getNumber(configKeys.GERIVIA_LAUNCH_AT)) or 0
	return math.max(creation, launchAt)
end

-- Conta com menos de N dias (bônus de iniciante).
function Gerivia.isNewbie(player)
	local cfg = Gerivia.Config.newbie
	if not cfg.enabled then
		return false
	end
	local start = Gerivia.newbieStart(player)
	return start > 0 and (os.time() - start) < cfg.days * 86400
end

-- VIP de boas-vindas: uma vez por CONTA (antes ficava no kv do personagem, e cada personagem
-- novo da mesma conta ganhava mais 24 h de VIP). Só para conta nova (dentro dos dias de iniciante).
-- Devolve true se esta chamada ganhou o VIP agora.
function Gerivia.claimWelcomeVip(player)
	local store = kv:scoped("gerivia-account"):scoped(tostring(player:getAccountId()))
	if store:get("welcome-vip") then
		return false
	end
	local legacy = player:kv():scoped("account"):scoped("gerivia"):get("welcome-vip")
	local start = Gerivia.newbieStart(player)
	local isNew = start > 0 and (os.time() - start) < Gerivia.Config.newbie.days * 86400
	-- marca a conta de qualquer jeito: conta antiga ou que já ganhou por um personagem não ganha de novo
	if isNew and not legacy and Gerivia.Config.newbie.welcomeVipDays > 0 then
        -- Registro imediato no banco: site e jogo compartilham a mesma restrição,
        -- mesmo antes de o cache KV ser salvo. Nunca estende um prazo já gravado.
        local untilAt = os.time() + 86400
        if not db.query(string.format("INSERT IGNORE INTO `gerivia_market_trials` (`account_id`, `until_at`) VALUES (%d, %d)", player:getAccountId(), untilAt)) then
            return false -- sem conceder um teste que não pôde ser registrado; tenta no próximo login
        end
    end
	store:set("welcome-vip", os.time())
	return isNew and not legacy
end

function Gerivia.newbieSecondsLeft(player)
	return math.max(0, Gerivia.newbieStart(player) + Gerivia.Config.newbie.days * 86400 - os.time())
end

-- Snapshot em formato "chave=valor;..." (simples de gravar e ler de volta).
function Gerivia.encodeSnapshot(t)
	local parts = {}
	for k, v in pairs(t) do
		if type(v) == "boolean" then
			v = v and 1 or 0
		end
		parts[#parts + 1] = k .. "=" .. tostring(v)
	end
	table.sort(parts)
	return table.concat(parts, ";")
end

function Gerivia.decodeSnapshot(s)
	local t = {}
	for k, v in string.gmatch(s or "", "([%w_]+)=([^;]*)") do
		t[k] = tonumber(v) or v
	end
	t.vip = t.vip == 1
	t.newbie = t.newbie == 1
	return t
end

function Gerivia.formatDuration(seconds)
	local h = math.floor(seconds / 3600)
	local m = math.floor((seconds % 3600) / 60)
	if h > 0 then
		return string.format("%dh%02d", h, m)
	end
	return string.format("%d min", m)
end
