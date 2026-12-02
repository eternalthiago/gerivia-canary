-- Account-wide trial deadline is recorded before granting the welcome benefit.
local root=arg[1] or 'data/scripts'
local now, rows, stores, legacy, failWrite, writes=1800000000,{},{},{},false,0
os.time=function() return now end
Gerivia={Config={newbie={days=7,welcomeVipDays=1}},AccountCreation={}}
kv={scoped=function() return {scoped=function(_,id)
 stores[id]=stores[id] or {}
 return {get=function(_,k) return stores[id][k] end,set=function(_,k,v) stores[id][k]=v end}
end} end}
db={query=function(sql)
 writes=writes+1
 if failWrite then return false end
 local id,deadline=sql:match('VALUES %((%d+), (%d+)%)')
 assert(id and deadline,'must persist a bounded numeric account/deadline')
 rows[tonumber(id)]=rows[tonumber(id)] or tonumber(deadline)
 return true
end}
local function player(id,age)
 Gerivia.AccountCreation[id]=now-age
 return {getAccountId=function() return id end,kv=function() return {scoped=function(self) return self end,get=function() return legacy[id] end} end}
end
local checks=0
local function check(v,m) assert(v,m);checks=checks+1 end
dofile(root..'/lib/gerivia_player.lua')
local p=player(1,1000)
check(Gerivia.claimWelcomeVip(p),'new account receives trial')
check(rows[1]==now+86400,'deadline is exactly 24 hours')
local first=rows[1];now=now+100
check(not Gerivia.claimWelcomeVip(p) and rows[1]==first and writes==1,'reconnect does not reset or extend the trial')
check(not Gerivia.claimWelcomeVip(player(1,1200)),'another character cannot restart the account trial')
failWrite=true
check(not Gerivia.claimWelcomeVip(player(2,1000)) and not stores['2']['welcome-vip'],'database failure does not grant an untracked trial')
failWrite=false
check(Gerivia.claimWelcomeVip(player(2,1000)) and rows[2]==now+86400,'failed registration can retry on next login')
local before=writes
check(not Gerivia.claimWelcomeVip(player(3,30*86400)) and writes==before,'old account is not marked as an active trial')
legacy[4]=true
check(not Gerivia.claimWelcomeVip(player(4,1000)) and writes==before,'legacy welcome benefit is not regranted')
print('market trial welcome: '..checks..' checks passed')
