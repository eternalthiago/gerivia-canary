-- Gerivia: segurança na inicialização.
-- O schema.sql do Canary cria a conta padrão "@god" com senha "god" (tipo 6) e o personagem
-- "GOD" (grupo 6, poder total de administrador). Num servidor aberto isso é uma porta dos fundos.
-- Aqui a senha dessa conta é trocada por um valor que nunca confere (não apaga nada) e os
-- personagens da equipe (grupo acima de jogador) aparecem no log a cada inicialização.
-- Para testes locais que precisam do @god/god: GERIVIA_KEEP_DEFAULT_ACCOUNTS=1.

local DEFAULT_GOD_SHA1 = "21298df8a3277357ee55b01df9530b535cf08ec1" -- sha1("god")
local DISABLED_PASSWORD = "!desativada-gerivia"

Gerivia = Gerivia or {}
Gerivia.Security = Gerivia.Security or {}

function Gerivia.Security.disableDefaultAccounts()
	if os.getenv("GERIVIA_KEEP_DEFAULT_ACCOUNTS") == "1" then
		logger.warn("[Gerivia] GERIVIA_KEEP_DEFAULT_ACCOUNTS=1: conta padrao @god/god mantida (so para testes locais)")
		return 0
	end
	local resultId = db.storeQuery("SELECT `id`, `email` FROM `accounts` WHERE `password` = " .. db.escapeString(DEFAULT_GOD_SHA1))
	if not resultId then
		return 0
	end
	local count = 0
	repeat
		local id = Result.getNumber(resultId, "id")
		local email = Result.getString(resultId, "email")
		if db.query("UPDATE `accounts` SET `password` = " .. db.escapeString(DISABLED_PASSWORD) .. " WHERE `id` = " .. id .. " AND `password` = " .. db.escapeString(DEFAULT_GOD_SHA1)) then
			count = count + 1
			logger.warn(string.format("[Gerivia] Seguranca: conta %d (%s) tinha a senha padrao do Canary e foi desativada", id, email))
		end
	until not Result.next(resultId)
	Result.free(resultId)
	return count
end

function Gerivia.Security.logStaff()
	local resultId = db.storeQuery("SELECT p.`name`, p.`group_id`, p.`account_id`, p.`lastlogin` FROM `players` p WHERE p.`group_id` > 1 ORDER BY p.`group_id` DESC LIMIT 50")
	if not resultId then
		return
	end
	repeat
		logger.info(string.format("[Gerivia] Seguranca: personagem da equipe '%s' (grupo %d, conta %d, ultimo login %d)",
			Result.getString(resultId, "name"), Result.getNumber(resultId, "group_id"),
			Result.getNumber(resultId, "account_id"), Result.getNumber(resultId, "lastlogin")))
	until not Result.next(resultId)
	Result.free(resultId)
end

local startup = GlobalEvent("GeriviaSecurityStartup")
function startup.onStartup()
	Gerivia.Security.disableDefaultAccounts()
	Gerivia.Security.logStaff()
	return true
end
startup:register()
