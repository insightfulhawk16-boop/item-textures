local function lg(e)
 pcall(function()
  if fs.exists("latest.log") and fs.getSize("latest.log")>32768 then
   if fs.exists("previous.log") then fs.delete("previous.log") end
   fs.move("latest.log","previous.log")
  end
  local f=assert(fs.open("latest.log","a"));pcall(f.writeLine,os.epoch("utc").." "..tostring(e):sub(1,2048));f.close()
 end)
end
-- Scanner UI and optional crafting worker. All samples come from the shared TBOX.
assert(turtle,"Install on a turtle")
local server=require("api")
local modem=assert(peripheral.find("modem",function(_,m)return not m.isWireless() end))
local own=assert(modem.getNameLocal(),"Enable the turtle's wired modem")
local function rpc(...)
 local value,why=server.call(...)
 if not value then error(type(why)=="table" and textutils.serialiseJSON(why) or tostring(why),0) end
 return value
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
local function scannerUI(ctx)
  local nm,bk,gr={}, {missing={}}, {1,2,3,5,6,7,9,10,11}
  local function isBox(n) return ctx.st[n] end
  local function fl(n) return n:sub(1,1)=="~" end
  local c=colors
  local dk,mt,am=c.brown,c.pink,c.purple
  term.setPaletteColor(c.lightGray,0xBDBDBD);term.setPaletteColor(dk,0x262626);term.setPaletteColor(mt,0x3CE6A0);term.setPaletteColor(am,0xFFB343)
  local io,ff,ftt,fn={false,false,false,false},{},{},{}
  local q,fq,inp,ps,fc,sel,aw,of,fo,ro,eo,fsx="","","",0,1,nil,nil,0,0,0,0,0
  local md,rt,stp,es,err,rsx,oc=0,nil,false,{},nil,0,nil
  local pn={};local ls,fls,rl={},{},{};local ms,ix,ex;local strictScan=false
  local ik={" IT/INP "," IT/OUT "," FL/INP "," FL/OUT "}
  local iy={6,7,3,4};local ic={c.cyan,c.orange,c.lightBlue,c.lime}
  local function names()
   local info=rpc("scan.info")
   ctx.st=info.excluded;ctx.rc=info.recovery;ctx.tbox=info.tbox;ctx.tboxSlots=info.tboxSlots or {};nm=info.names
   bk.full=info.full;bk.missing=info.missing
   pn={};for _,n in ipairs(peripheral.getNames()) do if n:find(":",1,true) then pn[#pn+1]=n end end
  end
  names()
  local function nmf(n)return nm[n] or n:match("^[^:]+:(.+)$") or n end
  local function sorted(t,fn)
   table.sort(t,function(a,b)local x,y=fn(a):lower(),fn(b):lower();return x==y and a<b or x<y end)
  end
  local function match(s,t)t=t:lower():gsub("%s+","_");return s:lower():gsub("%s+","_"):sub(1,#t)==t end
  local function lists()
   ls={};for _,n in ipairs(pn) do if not ctx.st[n] and not isBox(n) and match(nmf(n),q) then ls[#ls+1]=n end end;sorted(ls,nmf)
   of=math.max(0,math.min(of,#ls-9))
   fls={};local a,b={},{};for n in pairs(ftt) do a[n]=true end;for n in pairs(ff) do a[n]=true end
   for n in pairs(a) do local s=(n:match(":(.+)$") or n):lower();b[s]=(b[s] or 0)+1 end
   fn={};for n in pairs(a) do local s=n:match(":(.+)$") or n;fn[n]=b[s:lower()]>1 and n or s:gsub("_"," ");if match(s,fq) then fls[#fls+1]=n end end
   sorted(fls,function(n)return fn[n] end);fo=math.max(0,math.min(fo,#fls-5))
  end
  local function fluids()
   ftt=rpc("scan.info",true).fluids
   fo=0;lists()
  end
  local function count(t)local a=0;for _ in pairs(t) do a=a+1 end;return a end
  local buf,prev,tw,th,cu={},{},0,0,nil
  local function put(x,y,w,s,f,b,ct)
   if y<1 or y>th or x>tw then return end
   s=tostring(s or ""):sub(1,w);local z=w-#s;local a=ct and math.floor(z/2) or 0
   s=(string.rep(" ",a)..s..string.rep(" ",z-a)):sub(1,tw-x+1)
   local r=buf[y];local h={s,string.rep(c.toBlit(f or c.white),#s),string.rep(c.toBlit(b or c.black),#s)}
   for i=1,3 do r[i]=r[i]:sub(1,x-1)..h[i]..r[i]:sub(x+#s) end
  end
  local function rect(x,y,w,h,b)for i=0,h-1 do put(x,y+i,w,"",c.white,b) end end
  local function box(x,y,w,h,s)rect(x,y,w,h,c.lightGray);put(x,y,w,s,c.lightGray,dk) end
  local function btn(x,y,w,s,b,f)f=f or c.white;if ms and ms[1]==md and ms[2]>=x and ms[2]<x+w and ms[3]==y then f,b=b,f end;put(x,y,w,s,f,b,true) end
  local function input(x,y,w,s,ph,on)
   local z=on and math.max(0,ps-w+1) or math.max(0,#s-w);local a=s=="" and ph or s:sub(z+1)
   put(x,y,w,a,mt,c.black)
   if on and x+ps-z<=tw and y<=th then cu={x+ps-z,y} end
  end
  local function has()
   if not ctx.tbox or ctx.tbox=="" then return false end
   local ok,items=pcall(peripheral.call,ctx.tbox,"list")
   if ok then for _,slot in ipairs(ctx.tboxSlots or {}) do if items[slot] then return true end end end
   return false
  end
  local function enc()
   local i,f=has(),next(ff)
   return (i or f) and (not i or io[1]) and (not f or io[3]) and (io[2] or io[4]) and not (io[1] and io[1]==io[2])
  end
  local function sc()return sel and (has() or next(ff)) end
  local function draw()
   local w,h=term.getSize();if w~=tw or h~=th then prev={};tw,th=w,h end;buf={};cu=nil
   for i=1,th do buf[i]={string.rep(" ",tw),string.rep(c.toBlit(c.white),tw),string.rep(c.toBlit(c.gray),tw)} end
   rect(1,1,29,39,c.black)
   put(2,2,2,"> ",mt,c.black);input(4,2,25,q,"Search for a peripheral",false)
   for i=1,9 do local n=ls[of+i];if n then
    local p={};local cl;for _,j in ipairs({3,4,1,2}) do if io[j]==n then p[#p+1]=ik[j]:sub(2,2)..ik[j]:sub(5,5)..":";cl=ic[j] end end
    local a=n==sel;put(2,i+3,27,table.concat(p,"/")..nmf(n),a and c.black or #p>1 and c.magenta or cl or c.white,a and c.lightBlue or c.black)
   elseif i==1 then put(2,4,27,"None",c.lightGray,c.black) end end
   if sel then btn(2,13,8,"Rename",c.blue) end
   if sc() then btn(13,13,6,"Scan",c.red) end
   btn(22,13,7,"Craft",am)
   put(2,14,27,ctx.tbox and ctx.tbox~="" and "Use shared TBOX grid" or "Set shared TBOX first",c.lightGray,c.black)
   put(30,1,10," Advanced",c.gray,c.lightGray)
   btn(30,14,10,strictScan and "Strict ON" or "Strict OFF",strictScan and c.blue or dk)
   for i=1,4 do put(31,iy[i],8,ik[i],(aw==i or io[i]) and c.black or c.lightGray,aw==i and c.yellow or io[i] and ic[i] or dk) end
   btn(31,9,8,"FLUIDS",next(ff) and c.green or dk,next(ff) and c.black or c.lightGray)
   if enc() then btn(31,12,8,"ENCODE",c.red) end
   if md==1 or md==2 then
    box(2,2,37,11," FLUIDS IN STORAGE");btn(36,2,3,"X",c.red)
    put(3,4,2,"> ",mt,c.black);input(5,4,32,fq,"Search fluids...",false);rect(3,5,34,5,c.black)
    for i=1,5 do local n=fls[fo+i];if n then local a=ff[n];put(3,i+4,34,(a and "[x] " or "[ ] ")..fn[n]..(a and " - "..a.."mB" or ""),a and c.lime or c.lightGray,c.black) elseif i==1 then put(3,5,34,"None",c.lightGray,c.black) end end
    local a=count(ff);put(3,10,34,a..(a==1 and " fluid selected" or " fluids selected"),c.black,c.lightGray)
    btn(3,11,9,"Refresh",c.gray);btn(29,11,8,"Close",c.gray)
   end
   if md==2 then
    box(5,3,30,8," SET FLUID AMOUNT (mB)");put(6,4,27,fn[fc] or fc,c.black,c.lightGray);put(6,5,27,"Stored: "..(ftt[fc] or 0).." mB",c.gray,c.lightGray)
    put(6,6,12,"Amount (mB):",c.black,c.lightGray);input(19,6,13,inp,"1000",false);put(6,7,27,err,c.red,c.lightGray)
    btn(6,9,7,"Save",c.lime,c.black);btn(15,9,8,"Remove",c.red);btn(26,9,7,"Back",c.gray)
   elseif md==3 then
    box(5,4,30,7," RENAME PERIPHERAL");put(6,5,27,sel:match(":(.+)$") or sel,c.black,c.lightGray);input(6,7,27,inp,"New name",false)
    btn(6,9,7,"Save",c.lime,c.black);btn(15,9,7,"Reset",c.red);btn(25,9,8,"Cancel",c.gray)
   elseif md==4 or md==5 then
    box(3,3,35,9,rsx==1 and " SCAN MACHINE" or rsx==2 and " ENCODE RECIPE" or " CRAFT RECIPE")
    local a=#rl;put(4,4,32,md==4 and (stp and "Cancelling..." or "Scanning...") or a..(a==1 and " recipe found" or " recipes found"),c.black,c.lightGray)
    rect(4,5,32,4,c.black);for i=1,4 do local n=rl[ro+i];if n then put(4,i+4,32,(n:match("([^:]+)$") or n):gsub("_"," ").." x"..rt[n][1][2]..(fl(n) and "mB" or ""),c.lime,c.black) elseif i==1 then put(4,5,32,"None",c.lightGray,c.black) end end
    put(4,9,32,md==4 and (stp and "Returning items and fluids" or "Cancel stops searching") or (ex and (ix and "[N] Specific machine" or "[N] Any machine of type") or "Keep saves; Discard skips"),c.gray,c.lightGray)
    if md==5 then btn(4,10,8,"Keep",c.lime,c.black);btn(14,10,10,"Discard",c.red) elseif not stp then btn(26,10,9,"Cancel",c.gray) end
   elseif md==6 then
    box(3,3,35,9," ERROR");put(4,4,32,"An operation failed",c.red,c.lightGray);rect(4,5,32,4,c.black)
    for i=1,4 do put(4,i+4,32,es[eo+i],c.red,c.black) end
    put(4,9,32,"Close to return",c.gray,c.lightGray);btn(29,10,7,"Close",c.gray)
   end
   if (bk.full or #bk.missing>0) and not ctx.rc then
    box(3,3,35,9," RECIPE STORAGE");put(4,4,32,#bk.missing>0 and "Recipe files missing" or "Recipe storage full",c.red,c.lightGray)
    rect(4,5,32,4,c.black)
    if #bk.missing>0 then for i=1,math.min(4,#bk.missing) do put(4,4+i,32,bk.missing[i].file,c.lightGray,c.black) end else put(4,5,32,"Insert/configure a disk drive.",c.lightGray,c.black);put(4,6,32,"Waiting for storage...",c.lightGray,c.black) end
    put(4,9,32,"Crafting and modem API active",c.gray,c.lightGray);cu=nil
   elseif md==0 and fsx==0 then input(4,2,25,q,"Search for a peripheral",true)
   elseif md==1 and fsx==0 then input(5,4,32,fq,"Search fluids...",true)
   elseif md==2 then input(19,6,13,inp,"1000",true)
   elseif md==3 then input(6,7,27,inp,"New name",true) end
   term.setCursorBlink(false)
   for i,r in ipairs(buf) do local p=prev[i];if not p or r[1]~=p[1] or r[2]~=p[2] or r[3]~=p[3] then term.setCursorPos(1,i);term.blit(table.unpack(r)) end end
   prev=buf;if cu then term.setCursorPos(table.unpack(cu));term.setTextColor(mt);term.setCursorBlink(true) end
  end
  local function focus(s)ps=#s;fsx=0 end
  local function close()md=0;focus(q) end
  local function back()md=1;fsx=1;err=nil;lists() end
  local function fail(e)
   lg(e);es={};for s in (tostring(e).."\n"):gmatch("(.-)\n") do repeat es[#es+1]=s:sub(1,31);s=s:sub(32) until s=="" end
   es[#es+1]="latest.log";eo=0;md=6
  end
  local function save(r)
   local n=sel;local v=inp:match("^%s*(.-)%s*$");assert(r or v~="")
   rpc("scan.rename",n,r and "" or v);nm[n]=not r and v or nil;lists();close()
  end
  local function amt(r)
   if r then ff[fc]=nil else local a=tonumber(inp);if not a or a<=0 or a%1~=0 then err="Enter a positive whole number";return end;if a>(ftt[fc] or 0) then err="Only "..(ftt[fc] or 0).." mB in storage";return end;ff[fc]=a end;back()
  end
  local function selectn(n)
   if not n then return end;sel=n;fsx=1;if aw then io[aw]=n;aw=nil;sel=nil end
  end
  local function selectf(n)
   if not n then return end;fc=n;inp=tostring(ff[n] or ((ftt[n] or 0)>0 and math.min(1000,ftt[n]) or 1000));err=nil;md=2;focus(inp)
  end
  local ticket
  local function act(n)
   ms=nil;stp=false;rsx=n;ix=n~=3 and strictScan
   ex=n==1 and sel or n==2 and (io[1] or io[2] or io[3] or io[4]) or nil
   rl={};ro=0;rt=nil;md=4;draw()
   ticket=server.id()
   rpc("scan.begin",{mode=n,sel=n==1 and sel or nil,io=io,ff=n==3 and {} or ff,source=own,fromBox=true,ticket=ticket})
   parallel.waitForAny(function()
    while true do
     if stp then rpc("scan.cancel",ticket) end
     local r=rpc("scan.status",ticket)
     if r.state=="error" then error(r.message,0) end
     if r.state=="cancelled" then ticket=nil;close();return end
     if r.state=="confirm" and not stp then rt=r.recipes;return end
     sleep(.15)
    end
   end,function()
    while true do
     local ev,a,x,y=os.pullEvent()
     if not stp and (ev=="mouse_click" and y==10 and x>=26 and x<=34 or ev=="key" and a==keys.escape) then stp=true;draw()
     elseif ev=="term_resize" then draw() end
    end
   end)
   if rt then for k in pairs(rt) do rl[#rl+1]=k end;table.sort(rl);md=5 end
  end
  local function finish(k)
   rpc("scan.finish",ticket,k,ix==true);ticket=nil;rt=nil;close()
  end
  local function edit(e,a)
   local s=md==0 and q or md==1 and fq or inp
   if e=="char" or e=="paste" then a=a:gsub("[\r\n]","");s=s:sub(1,ps)..a..s:sub(ps+1);ps=ps+#a
   elseif a==keys.backspace and ps>0 then s=s:sub(1,ps-1)..s:sub(ps+1);ps=ps-1
   elseif a==keys.delete then s=s:sub(1,ps)..s:sub(ps+2)
   elseif a==keys.left then ps=math.max(0,ps-1) elseif a==keys.right then ps=math.min(#s,ps+1)
   elseif a==keys.home then ps=0 elseif a==keys["end"] then ps=#s end
   if md==0 then if q~=s then q=s;of=0;lists() end elseif md==1 then if fq~=s then fq=s;fo=0;lists() end else inp=s end
  end
  local function hit(x,y,a,b,w)return y==b and x>=a and x<a+w end
  local function click(x,y)
   if md==6 then if hit(x,y,29,10,7) then close() end
   elseif md==5 then if ex and y==9 then ix=not ix elseif hit(x,y,4,10,8) then finish(true) elseif hit(x,y,14,10,10) then finish(false) end
   elseif md==3 then if hit(x,y,6,9,7) then save(false) elseif hit(x,y,15,9,7) then save(true) elseif hit(x,y,25,9,8) then close() elseif hit(x,y,6,7,27) then ps=math.min(#inp,math.max(0,#inp-26)+x-6) end
   elseif md==2 then if hit(x,y,6,9,7) then amt(false) elseif hit(x,y,15,9,8) then amt(true) elseif hit(x,y,26,9,7) then back() elseif hit(x,y,19,6,13) then ps=math.min(#inp,math.max(0,#inp-12)+x-19) end
   elseif md==1 then
    if hit(x,y,36,2,3) or hit(x,y,29,11,8) then close() elseif hit(x,y,3,11,9) then fluids()
    elseif hit(x,y,5,4,32) then focus(fq);ps=math.min(#fq,math.max(0,#fq-31)+x-5)
    elseif x>=3 and x<=36 and y>=5 and y<=9 then selectf(fls[fo+y-4]) end
   elseif md==0 then
    if hit(x,y,4,2,25) then focus(q);ps=math.min(#q,math.max(0,#q-24)+x-4)
    elseif x>=2 and x<=28 and y>=4 and y<=12 then selectn(ls[of+y-3])
    elseif sel and hit(x,y,2,13,8) then md=3;inp=nmf(sel);focus(inp)
    elseif sc() and hit(x,y,13,13,6) then act(1)
    elseif hit(x,y,22,13,7) then act(3)
    elseif enc() and hit(x,y,31,12,8) then act(2)
    elseif hit(x,y,30,14,10) then strictScan=not strictScan
    elseif hit(x,y,31,9,8) then fq="";fluids();md=1;focus(fq)
    else for i=1,4 do if hit(x,y,31,iy[i],8) then if aw==i then aw=nil elseif io[i] then io[i]=false;aw=nil else aw=i end;break end end end
   end
  end
  lists();focus(q)
  if ctx.rc then fail("Recovery required\nStop workers; inspect inventories.\nThen run startup recover") end
  local refresh=os.startTimer(5)
  while true do
   local ok,e=pcall(function()
    draw();local e,a,x,y
    repeat e,a,x,y=os.pullEvent() until e=="mouse_click" or e=="mouse_up" or e=="mouse_scroll" or e=="char" or e=="paste" or e=="key" or e=="term_resize" or e=="peripheral" or e=="peripheral_detach" or e=="turtle_inventory" or e=="recipe_storage" or e=="disk" or e=="disk_eject" or e=="timer" and a==refresh
    if e=="timer" then refresh=os.startTimer(5);if md~=5 then names();lists() end;return end
    if (bk.full or #bk.missing>0) and not ctx.rc and md~=5 then names();return end
    if e=="mouse_click" and a==1 then ms={md,x,y};click(x,y)
    elseif e=="mouse_up" then ms=nil
    elseif e=="mouse_scroll" then
     if md==0 and x>=2 and x<=28 and y>=4 and y<=12 then of=math.max(0,math.min(#ls-9,of+a))
     elseif md==1 and x>=3 and x<=36 and y>=5 and y<=9 then fo=math.max(0,math.min(#fls-5,fo+a))
     elseif md==5 then ro=math.max(0,math.min(#rl-4,ro+a)) elseif md==6 then eo=math.max(0,math.min(#es-4,eo+a)) end
    elseif e=="char" or e=="paste" or e=="key" then
     if md==5 and ex and e=="char" and a:lower()=="n" then ix=not ix
     elseif md==0 and e=="key" and not x and a==keys.f2 then strictScan=not strictScan
     elseif e=="key" and a==keys.escape then if md==5 then finish(false) elseif md==2 then back() elseif md~=0 then close() else aw=nil;focus(q) end
     elseif e=="key" and a==keys.enter then if md==2 then amt(false) elseif md==3 then save(false) elseif md==1 and fsx==1 then selectf(fls[fo+1]) end
     elseif (md==0 or md==1) and e=="key" and a==keys.tab then if fsx==0 then fsx=1 else focus(md==0 and q or fq) end
     elseif md==0 and fsx==1 and e=="key" and (a==keys.up or a==keys.down) then local i=0;for z,n in ipairs(ls) do if n==sel then i=z end end;i=math.max(1,math.min(#ls,i+(a==keys.up and -1 or 1)));selectn(ls[i]);of=math.max(0,math.min(of,i-1));of=math.max(of,i-9)
     elseif md==1 and fsx==1 and e=="key" and (a==keys.up or a==keys.down) then fo=math.max(0,math.min(#fls-5,fo+(a==keys.up and -1 or 1)))
     elseif md==2 or md==3 or (md==0 or md==1) and fsx==0 then edit(e,a) end
    elseif e=="recipe_storage" or e=="peripheral" or e=="peripheral_detach" then names();if sel and not peripheral.isPresent(sel) and md==0 then sel=nil end;lists()
     if e=="peripheral" or e=="peripheral_detach" then ctx.refresh=true end end
   end)
   if not ok then
    if ticket then pcall(server.call,"scan.cancel",ticket);ticket=nil;rt=nil end
    if e=="Terminated" then error(e,0) end
    fail(e)
   end
  end
 end

local function screen()
 if not term.isColor() then
  print("Scanner ready as "..own)
  while true do os.pullEvent("scanner_console") end
 end
 while true do
  local ok,e=pcall(scannerUI,{})
  if not ok and e=="Terminated" then error(e,0) end
  if not ok then lg(e);print("Waiting for controller") end
  sleep(2)
 end
end
if type(turtle.craft)=="function" then
 parallel.waitForAny(function()run()end,screen)
else screen() end
