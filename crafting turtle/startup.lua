local function lg(e)
 local f=fs.open("latest.log","a");f.writeLine(os.epoch("utc").." "..tostring(e));f.close()
end
local function run(...)
local m=assert(peripheral.find("modem",function(_,v)return v.getNameLocal and not v.isWireless() end))
local n=assert(m.getNameLocal(),"Wired modem not enabled")
local c=20000+os.getComputerID()%40000
local q,hi,hs,ack={},-1,-1,nil
local se=os.epoch("utc")
local rd,bz=false,false
local pc=peripheral.call
m.open(c);m.open(1821)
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
     os.cancelTimer(ct);r[4]=v[2]==4 and "cancelling" or v[2]==2 and "completed" or type(v[3])=="table" and v[3][1] or "failed";return false,r
    end
   end
  end
  if e=="modem_message" and y==c and z==1818 and type(v)=="table" and v[1]==id then
   if v[2]==0 or v[2]==2 then if t then os.cancelTimer(t) end;os.cancelTimer(o);return v[2]==2,v[3] end
   if t and (v[2]==1 or v[2]==3) then os.cancelTimer(t);t=nil end
  end
 end
end
local function rx()
 local t=os.startTimer(0)
 while true do
  local e,a,b,d,v=os.pullEvent()
  if e=="timer" and a==t then
   local ok=not bz;if turtle then for i=1,16 do if turtle.getItemCount(i)>0 then ok=false;break end end end
   m.transmit(1820,c,{0,n,ok,se,turtle~=nil,not rd});t=os.startTimer(1)
  elseif e=="modem_message" and b==c and d==1820 and type(v)=="table" and v[1]==0 and v[2]==n and v[3]==se then
   rd=true;os.queueEvent("registered")
  elseif e=="modem_message" and b==1821 and d==1820 and type(v)=="table" and v[2]==n and v[10]==se and rd then
   local a,b
   if type(v[3])=="string" then a,b=v[3]:match("^(%d+):(%d+)$");a,b=tonumber(a),tonumber(b) end
   if a and b then
    if a==hi and b==hs then if ack then m.transmit(1820,c,ack) end
    elseif (a>hi or a==hi and b>hs) and not bz and #q==0 then
     hi,hs,ack=a,b,nil;q[1]=v;os.queueEvent("work")
    end
   end
  end
 end
end
local function mv(h,ph)
 local er,p={},{}
 for _,x in ipairs(h) do p[#p+1]=function()
  local ok,a=pcall(function()
   if x[2]==0 then return pc(x[1],"pushFluid",x[3],x[5],x[6]:sub(2))
   elseif ph=="o" or x[1]==n then return pc(x[3],"pullItems",x[1],x[2],x[5],x[4])
   else return pc(x[1],"pushItems",x[3],x[2],x[5],x[4]) end
  end)
  if not ok or a~=x[5] then er[#er+1]=textutils.serialiseJSON(x).." "..tostring(a) end
 end end
 if #p>0 then parallel.waitForAll(table.unpack(p)) end
 assert(not next(er),er[1])
end
local function ex(v)
 bz=true
 local ok,e=pcall(function()
  if v[1]=="b" then
   for i=1,16 do assert(turtle.getItemCount(i)==0,i) end
   mv(v[4],"i")
   local h={};for _,x in ipairs(v[4]) do local y=h[x[4]] or {x[6],0};y[2]=y[2]+x[5];h[x[4]]=y end
   for i=1,16 do local x,y=turtle.getItemDetail(i),h[i];assert((not x and not y) or x and y and x.name==y[1] and x.count==y[2],i) end
   turtle.select(v[7]);assert(turtle.craft(v[8]))
   local h,z={},0
   for i=1,16 do local x=turtle.getItemDetail(i);if x then assert(x.name==v[5],i..":"..x.name..":"..x.count);h[#h+1]={i,x.count};z=z+x.count end end
   assert(z==v[6],v[5]..":"..z.."/"..v[6])
   local i,a=1,h[1][2];local o={}
   for _,p in ipairs(v[9]) do local q=p[3];while q>0 do
    local b=math.min(q,a);o[#o+1]={n,h[i][1],p[1],p[2],b,v[5]};q=q-b;a=a-b
    if a==0 then i=i+1;a=h[i] and h[i][2] or 0 end
   end end
   mv(o,"o")
   for i=1,16 do assert(turtle.getItemCount(i)==0,i) end
  else mv(v[4],v[1]) end
 end)
 if not ok then e=v[1].." "..v[3].." "..tostring(e);lg(e) end
 local z={1,n,v[3],ok,e,se};ack=z;bz=false;m.transmit(1820,c,z)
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
