-- Real delivery controller, including failed saves and crash-after-commit recovery.
local root=arg[1] or 'data/scripts'
dofile(root..'/lib/gerivia_equipment_catalog.lua')
dofile(root..'/lib/gerivia_equipment.lua')
local E=Gerivia.Equipment
INDEX_WHEREEVER,FLAG_NOLIMIT,RETURNVALUE_NOERROR,MESSAGE_EVENT_ADVANCE=0,1,0,1
local rows,created,failMark,failCreate={},0,false,false
local checks=0
local function check(v,m) assert(v,m);checks=checks+1 end
local function copy(t) local out={};for k,v in pairs(t) do out[k]=type(v)=='table' and copy(v) or v end;return out end
local function reset() rows={};created=0;failMark=false;failCreate=false end
local function row(id,item,account,player)
 rows[#rows+1]={id=id,item_id=item or 60000,product_id='boots_vip',account=account or 1,player=player or 10,status='pending'}
 return rows[#rows]
end
db={storeQuery=function(sql)
 local guid=tonumber(sql:match('`player_id`=(%d+)'))
 local account=tonumber(sql:match('`account_id`=(%d+)'))
 assert(guid and account,'delivery query must enforce ownership')
 local found={}
 for _,r in ipairs(rows) do if r.player==guid and r.account==account and r.status=='pending' then found[#found+1]=r end end
 table.sort(found,function(a,b) return a.id<b.id end)
 if #found==0 then return false end
 return {list=found,index=1}
end,query=function(sql)
 if failMark then return false end
 local id=tonumber(sql:match('`id`=(%d+)'))
 for _,r in ipairs(rows) do if r.id==id then r.status='delivered' end end
 return true
end}
Result={getNumber=function(r,k) return r.list[r.index][k] end,getString=function(r,k) return r.list[r.index][k] end,
 next=function(r) r.index=r.index+1;return r.index<=#r.list end,free=function() end}
Game={createItem=function(id)
 if failCreate then return nil end
 created=created+1
 local item={id=id}
 function item:remove()
  if self.owner then for i,x in ipairs(self.owner.items) do if x==self then table.remove(self.owner.items,i);break end end end
  self.removed=true;return true
 end
 return item
end}
local function player(disk)
 local p={storage=copy(disk and disk.storage or {}),items={},messages={},disk=disk or {storage={},items={}}}
 for _,id in ipairs(disk and disk.items or {}) do local x=Game.createItem(id);x.owner=p;p.items[#p.items+1]=x end
 function p:getGuid() return 10 end
 function p:getAccountId() return 1 end
 function p:getStorageValue(k) return self.storage[k] or -1 end
 function p:setStorageValue(k,v) self.storage[k]=v end
 function p:getInbox() return {addItemEx=function(_,item) if self.reject then return 1 end;item.owner=self;self.items[#self.items+1]=item;return 0 end} end
 function p:saveNow()
  if self.throwSave then error('simulated database failure') end
  if self.failSave then return false end
  self.disk.storage=copy(self.storage);self.disk.items={}
  for _,x in ipairs(self.items) do self.disk.items[#self.disk.items+1]=x.id end
  return true
 end
 function p:sendTextMessage(_,text) self.messages[#self.messages+1]=text end
 return p
end
reset();row(1);local p=player()
check(E.deliverTo(p)==1 and #p.items==1 and rows[1].status=='delivered','paid equipment delivered')
check(p.disk.storage[E.receiptStorage]==1 and p.disk.items[1]==60000,'receipt and item committed together')
check(E.deliverTo(p)==0 and #p.items==1,'repeated poll never duplicates')
reset();row(2);p=player();p.failSave=true
local n,err=E.deliverTo(p)
check(n==0 and err=='player save failed' and #p.items==0,'failed save rolls back item')
check(p:getStorageValue(E.receiptStorage)==-1 and rows[1].status=='pending','failed save keeps receipt unchanged and purchase pending')
p.failSave=false;check(E.deliverTo(p)==1 and #p.items==1,'save failure can retry')
reset();row(3);p=player();p.throwSave=true
check(E.deliverTo(p)==0 and #p.items==0 and p:getStorageValue(E.receiptStorage)==-1,'exception also rolls back')
reset();row(4);p=player();failMark=true
check(E.deliverTo(p)==1 and rows[1].status=='pending','crash window after durable item before queue acknowledgement')
local disk=p.disk;disk.items={} -- item legitimately traded away after the committed receipt
p=player(disk);local before=created;failMark=false
check(E.deliverTo(p)==0 and created==before and rows[1].status=='delivered','restart after trade recovers receipt without recreating sold item')
reset();row(5,60000,2);p=player()
check(E.deliverTo(p)==0 and created==0,'purchase never delivered to a different account')
reset();row(6);p=player();p.saveNow=nil
check(E.deliverTo(p)==0 and created==0,'old engine without durability API cannot grant paid items')
reset();row(7);p=player();p.reject=true
check(E.deliverTo(p)==0 and #p.items==0 and rows[1].status=='pending','inbox failure keeps purchase pending')
reset();row(8,60001);p=player()
check(E.deliverTo(p)==0 and created==0,'SKU and registered item must match advertised product')
reset();row(2147483648);p=player()
check(E.deliverTo(p)==0 and created==0,'receipt integer bounds enforced')
reset();row(10);row(9);p=player()
check(E.deliverTo(p)==2 and p.disk.storage[E.receiptStorage]==10,'multiple purchases delivered in ascending receipt order')
check(#p.disk.items==2,'all items present after durable sequential deliveries')
local c=E.catalog();local oldEnabled=c.enabled;c.enabled=true
local offer={status='active',priceCents=1000}
Player=nil;check(not E.canSell(offer),'sales disabled without durable engine API')
Player={saveNow=function() end};check(E.canSell(offer),'active price with durable engine accepted')
offer.priceCents=0/0;check(not E.canSell(offer),'nonfinite price rejected')
c.enabled=oldEnabled
print('equipment delivery: '..checks..' checks passed')
