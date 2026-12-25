local function lg(e)
 pcall(function()
  if fs.exists("latest.log") and fs.getSize("latest.log")>32768 then
   if fs.exists("previous.log") then fs.delete("previous.log") end
   fs.move("latest.log","previous.log")
  end
  local f=assert(fs.open("latest.log","a"));pcall(f.writeLine,os.epoch("utc").." "..tostring(e):sub(1,2048));f.close()
 end)
end
local function run(...)
local m=assert(peripheral.find("modem",function(_,v)return v.getNameLocal and not v.isWireless() end))
local n=assert(m.getNameLocal(),"Wired modem not enabled")
local c=20000+os.getComputerID()%40000
local q,hi,hs,ack={},-1,-1,nil
local se=os.epoch("utc")
local rd,bz,dirty=false,false,false
local pc=peripheral.call
m.open(c);m.open(1821);m.open(1823)
function craft(k,a)
 local id=os.getComputerID()..":"..os.epoch("utc")..":"..os.startTimer(0)
 local jt=settings.get("autocraft.jobTimeout",3600)
 local t=os.startTimer(settings.get("autocraft.ackTimeout",10))
 local o=os.startTimer(jt)
 m.transmit(1818,c,{k,a,id,os.epoch("utc")+jt*1000})
 while true do
  local e,x,y,z,v=os.pullEvent()
  if e=="timer" and (x==t or x==o) then
   if t then os.cancelTimer(t) end;os.cancelTimer(o)
   local r={"timeout",x==t and "ack" or "job",id,"unconfirmed"}
   if not pcall(m.transmit,1818,c,{"cancel",id}) then return false,r end
   local ct=os.startTimer(settings.get("autocraft.cancelTimeout",2))
   while true do
    local e,x,y,z,v=os.pullEvent()
    if e=="timer" and x==ct then return false,r end
    if e=="modem_message" and y==c and z==1818 and type(v)=="table" and v[1]==id and (v[2]==0 or v[2]==2 or v[2]==4) then
     os.cancelTimer(ct)
     if v[2]==2 then return true,v[3] end
     r[4]=v[2]==4 and "cancelling" or type(v[3])=="table" and v[3][1] or "failed";return false,r
    end
   end
  end
  if e=="modem_message" and y==c and z==1818 and type(v)=="table" and v[1]==id then
   if v[2]==0 or v[2]==2 then if t then os.cancelTimer(t) end;os.cancelTimer(o);return v[2]==2,v[3] end
   if t and (v[2]==1 or v[2]==3) then os.cancelTimer(t);t=nil end
  end
 end
end
-- Startup and failure recovery only. Idle heartbeats use cached state.
local function scanFailure()
 local items={}
 for i=1,16 do
  local x=turtle.getItemDetail(i)
  if x then items[i]=x end
 end
 return items
end
-- A nonempty worker stays unavailable until the controller returns its items
-- to configured storage. Each attempt is acknowledged exactly once per session.
local startup,attempt,retryAt,blocked=nil,0,0,false
local profile=settings.get("autocraft.profileTransfers",false)
local function startupScan()
 local items=scanFailure();local rows={}
 for i=1,16 do local x=items[i];if x then rows[#rows+1]={i,x.name,x.count} end end
 return #rows>0 and rows or nil
end
if turtle and type(turtle.craft)=="function" then
 startup=startupScan();dirty=startup~=nil
 if startup then attempt=1 end
 turtle.select(16)
end
local function heartbeat()
 local ok=not bz and #q==0 and not dirty
 local canCraft=turtle~=nil and type(turtle.craft)=="function"
 if ok and canCraft then for i=1,16 do if turtle.getItemCount(i)>0 then ok=false;break end end end
 local v={0,n,ok,se,canCraft,not rd};v[9]=canCraft
 if startup and not blocked and os.epoch("utc")>=retryAt then v[7]=startup;v[8]=attempt end
 pcall(m.transmit,1820,c,v)
end
-- The same idle worker can test a single sample for the scanner. Keep
-- sample requests idempotent independently of production dispatch IDs.
local sampleReplies,sampleIds={},{}
local function sample(v)
 local id=v[2]
 if sampleReplies[id] then m.transmit(1822,1823,sampleReplies[id]);return end
 local selected=turtle.getSelectedSlot()
 local ok,a,b=pcall(function()
  assert(not bz and not dirty and #q==0 and rd,"Worker busy")
  assert(v[3]=="craft" and v[4]==16 and (v[5]==0 or v[5]==1) and type(v[6])=="table","Invalid sample operation")
  for i=1,16 do
   local x,y=turtle.getItemDetail(i),v[6][i]
   assert(not x and not y or x and y and x.name==y.name and x.count==y.count and x.nbt==y.nbt,"Sample grid changed in slot "..i)
  end
  turtle.select(16);return turtle.craft(v[5])
 end)
 turtle.select(selected)
 if not ok then a,b=false,tostring(a) end
 local reply={n,id,a,b};sampleReplies[id]=reply;sampleIds[#sampleIds+1]=id
 if #sampleIds>64 then sampleReplies[table.remove(sampleIds,1)]=nil end
 m.transmit(1822,1823,reply)
end
local function rx()
 local t=os.startTimer(0)
 while true do
  local e,a,b,d,v=os.pullEvent()
  if e=="timer" and a==t then
   if #q>0 and not bz then os.queueEvent("work") end
   if dirty and not startup and not blocked and not bz and #q==0 then
    local checked,items=pcall(scanFailure)
    if checked and not next(items) then dirty=false end
   end
   heartbeat();t=os.startTimer(1)
  elseif e=="modem_message" and b==1823 and d==1822 and type(v)=="table" and v[1]==n
    and type(v[2])=="string" and type(v[7])=="number" and os.epoch("utc")<=v[7] and turtle and type(turtle.craft)=="function" then
   local ok,e=pcall(sample,v);if not ok then lg(e) end
  elseif e=="modem_message" and b==c and d==1820 and type(v)=="table" and v[1]==2 and v[2]==n and v[3]==se and startup and not blocked and v[4]==attempt then
   if v[5]~=true then blocked=true;lg("Startup clearing blocked: "..tostring(v[6]))
   else
    startup=startupScan();dirty=startup~=nil;attempt=attempt+1
    retryAt=os.epoch("utc")+5000
    if not dirty then heartbeat() else lg("Startup clearing: waiting for storage space") end
   end
  elseif e=="modem_message" and b==c and d==1820 and type(v)=="table" and v[1]==0 and v[2]==n and v[3]==se then
   rd=true;os.queueEvent("registered")
  elseif e=="modem_message" and b==1821 and d==1820 and type(v)=="table" and v[2]==n and v[10]==se and rd then
   local a,b
   if type(v[3])=="string" then a,b=v[3]:match("^(%d+):(%d+)$");a,b=tonumber(a),tonumber(b) end
   if a and b then
    if a==hi and b==hs then if ack then pcall(m.transmit,1820,c,ack) end
    elseif (a>hi or a==hi and b>hs) and (v[11]==nil or type(v[11])=="number" and os.epoch("utc")<=v[11]) and not bz and not dirty and #q==0 then
     hi,hs,ack=a,b,nil;q[1]=v;os.queueEvent("work")
    end
   end
  end
 end
end
local function positive(a)
 return type(a)=="number" and a>0 and a<=2147483647 and a%1==0
end
-- Join all outstanding calls, even when one fails. This is important for
-- rollback: another lane can finish after the first error.
local function batch(calls)
 if #calls==0 then return end
 if #calls==1 then calls[1]();return end
 local nextJob,why,threads=1,nil,{}
 local function lane()
  while nextJob<=#calls do
   local fn=calls[nextJob];nextJob=nextJob+1
   local ok,e=pcall(fn);if not ok then why=why or tostring(e) end
  end
 end
 for i=1,math.min(64,#calls) do threads[i]=lane end
 parallel.waitForAll(table.unpack(threads))
 if why then error(why,0) end
end
-- Join identical routes before calling a peripheral; preserve per-entry receipts.
-- Different slots remain independent and run in the same parallel wave.
local function mv(h,ph,ledger,deadline,receipts)
 local groups,by,moves={},{},{}
 local started=profile and os.epoch("utc")
 for i,x in ipairs(h) do
  assert(positive(x[5]),"Invalid transfer")
  local key=table.concat({x[1],x[2],x[3],x[4],x[6],tostring(x[7])},"\0")
  local g=by[key]
  if not g or g.total+x[5]>2147483647 then
   g={x=x,total=0,rows={}};groups[#groups+1]=g;by[key]=g
  end
  g.total=g.total+x[5];g.rows[#g.rows+1]={i,x}
 end
 for _,g in ipairs(groups) do
  moves[#moves+1]=function()
   local x=g.x
   if deadline and os.epoch("utc")>=deadline then error("Transfer deadline expired",0) end
   local count,unknown=0,false
   for attempt=1,4 do
    local amount=g.total-count
    if deadline and os.epoch("utc")>=deadline then break end
    local ok,part=pcall(function()
     if x[2]==0 then return pc(x[1],"pushFluid",x[3],amount,(x[6]:gsub("^~","")))
     elseif ph=="o" or x[1]==n then return pc(x[3],"pullItems",x[1],x[2],amount,x[4])
     else return pc(x[1],"pushItems",x[3],x[2],amount,x[4]) end
    end)
    if not ok or type(part)~="number" or part%1~=0 or part<0 or part>amount then
     unknown=tostring(part);break
    end
    count=count+part
    if count==g.total then break end
    if attempt<4 and part==0 then sleep(.05) end
   end
   local left=count
   for _,row in ipairs(g.rows) do
    local i,y=row[1],row[2];local moved=math.min(left,y[5]);left=left-moved
    if ledger then ledger[i]=moved end
    if receipts and moved>0 then local id=y[8];receipts[id]=(receipts[id] or 0)+moved end
   end
   if unknown then error("Unconfirmed transfer: "..unknown,0) end
   if count~=g.total then error("Short transfer: "..x[6].." "..count.."/"..g.total,0) end
  end
 end
 local ok,e=pcall(batch,moves)
 if profile then lg("PROFILE "..ph.." "..(os.epoch("utc")-started).."ms calls="..#moves.." planned="..#h) end
 if not ok then error(e,0) end
end
local function ex(v)
 bz=true
 local staged,receipts={},{}
 local state="before"
 local ok,e=pcall(function()
  if v[1]~="b" then
   assert(v[1]=="i" or v[1]=="o","Invalid phase");mv(v[4],v[1]);return
  end
  assert(turtle and v[7]==16 and positive(v[8]) and v[8]<=64 and positive(v[6]),"Invalid craft batch")
  local limit=v[12]
  assert(positive(limit) and limit<=64 and v[6]<=16*limit,"Missing or invalid output stack limit; update controller")
  local grid,total={},0
  for _,x in ipairs(v[4]) do
   local slot=x[4]
   assert(x[3]==n and x[1]~=n and positive(x[2]) and positive(slot) and slot<=11 and slot%4~=0 and positive(x[5]),"Invalid grid transfer")
   local req=grid[slot] or {x[6],0,x[7]}
   assert(req[1]==x[6] and (req[3]==nil or x[7]==nil or req[3]==x[7]),"Mixed grid ingredients")
   if req[3]==nil then req[3]=x[7] end
   req[2]=req[2]+x[5];grid[slot]=req
  end
  assert(next(grid),"Empty grid")
  for _,x in pairs(grid) do assert(x[2]==v[8],"Incorrect ingredient multiple") end
  for _,p in ipairs(v[9]) do
   assert(p[1]~=n and positive(p[2]) and positive(p[3]),"Invalid destination")
   total=total+p[3]
  end
  assert(total==v[6],"Destination total differs from expected output")
  -- Best-fit whole destination amounts into the predicted output stacks.
  -- Avoid splitting a destination across multiple source slots when possible.
  local moves,stacks,dests={}, {}, {}
  local remaining=total;local slot=16
  while remaining>0 do
   local amount=math.min(remaining,limit);stacks[#stacks+1]={slot,amount,amount}
   remaining=remaining-amount;slot=slot%16+1
  end
  for id,p in ipairs(v[9]) do dests[#dests+1]={id,p} end
  table.sort(dests,function(a,b)return a[2][3]==b[2][3] and a[1]<b[1] or a[2][3]>b[2][3] end)
  for _,d in ipairs(dests) do
   local id,p=d[1],d[2];local left=p[3]
   while left>0 do
    local best,largest
    for _,s in ipairs(stacks) do if s[2]>0 then
     if s[2]>=left and (not best or s[2]<best[2]) then best=s end
     if not largest or s[2]>largest[2] then largest=s end
    end end
    local s=assert(best or largest,"Output exhausted")
    local amount=math.min(left,s[2]);moves[#moves+1]={n,s[1],p[1],p[2],amount,v[5],nil,id}
    left=left-amount;s[2]=s[2]-amount
   end
  end
  state="staging"
  mv(v[4],"i",staged,v[11])
  if v[11] and os.epoch("utc")>=v[11] then error("Craft deadline expired",0) end
  -- These shallow reads are local to the turtle. They add no wired
  -- calls or extra transfer waves on the normal two-wave worker path.
  for slot,x in pairs(grid) do
   local v=turtle.getItemDetail(slot)
   assert(v and v.name==x[1] and v.count==x[2] and (x[3]==nil or (v.nbt or false)==x[3]),"Grid changed in slot "..slot)
  end
  for i=1,16 do if not grid[i] then assert(turtle.getItemCount(i)==0,"Unexpected item in slot "..i) end end
  state="crafting"
  local at=profile and os.epoch("utc")
  turtle.select(16)
  local made,why=turtle.craft(v[8])
  if profile then lg("PROFILE craft "..(os.epoch("utc")-at).."ms batch="..v[8]) end
  if not made then state="refused";error(why or "Craft refused",0) end
  state="output"
  for _,s in ipairs(stacks) do
   local x=turtle.getItemDetail(s[1])
   assert(x and x.name==v[5] and x.count==s[3],"Unexpected craft output in slot "..s[1])
  end
  mv(moves,"o",nil,v[11],receipts)
  for i=1,16 do if turtle.getItemCount(i)>0 then receipts={};error("Unexpected craft remainder in slot "..i,0) end end
 end)
 if not ok and turtle then
  dirty=true
  local recovered,why=pcall(function()
   local items=scanFailure()
   -- Roll back only if the failure scan matches every confirmed staged item.
   -- Never replay a call with an unknown result or undo an executed craft.
   if (state=="staging" or state=="refused") and (not v[11] or os.epoch("utc")<v[11]) then
    local expected,returns={},{}
    for i,x in ipairs(v[4]) do
     local count=staged[i] or 0
     if count>0 then
      local slot=x[4];local d=expected[slot] or {name=x[6],count=0,nbt=x[7]}
      d.routes=(d.routes or 0)+1;d.count=d.count+count;if d.nbt==nil then d.nbt=x[7] end;expected[slot]=d
      returns[#returns+1]={n,slot,x[1],x[2],count,x[6]}
     end
    end
    local same=true
    for i=1,16 do
     local a,b=items[i],expected[i]
     if not ((not a and not b) or a and b and a.name==b.name and a.count==b.count and (b.routes==1 or b.nbt==nil or (a.nbt or false)==b.nbt)) then same=false;break end
    end
    if same and #returns>0 then
     local returned,err=pcall(mv,returns,"o",nil,v[11])
     if not returned then lg("Check staged input: "..tostring(err)) end
     items=scanFailure()
    end
   end
   dirty=next(items)~=nil
   if dirty then lg("Worker inventory requires clearing after failure") end
  end)
  if not recovered then lg("Failure recovery: "..tostring(why)) end
 end
 if not ok then e=tostring(v[1]).." "..tostring(v[3]).." "..tostring(e);lg(e) end
 local z={1,n,v[3],ok,e,se}
 if not ok and next(receipts) then z[7]=receipts end
 ack=z;bz=false;pcall(m.transmit,1820,c,z)
end
local function wk()
 while true do
  if #q==0 then os.pullEvent("work") end
  if #q>0 then ex(table.remove(q,1)) end
 end
end
parallel.waitForAll(rx,wk)
end
local ok,e=pcall(run,...)
if not ok then lg(e) end
