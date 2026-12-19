local function lg(e)
 pcall(function()
  if fs.exists("latest.log") and fs.getSize("latest.log")>32768 then
   if fs.exists("previous.log") then fs.delete("previous.log") end
   fs.move("latest.log","previous.log")
  end
  local f=assert(fs.open("latest.log","a"));pcall(f.writeLine,os.epoch("utc").." "..tostring(e):sub(1,2048));f.close()
 end)
end
-- UI client and the two physical operations only a crafting turtle can do.
assert(turtle,"Install on a crafting turtle")
local server=require("api")
local modem=assert(peripheral.find("modem",function(_,m)return not m.isWireless() end))
local own=assert(modem.getNameLocal(),"Enable the turtle's wired modem")
modem.open(1823)
local function rpc(...)
 local value,why=server.call(...)
 if not value then error(type(why)=="table" and textutils.serialiseJSON(why) or tostring(why),0) end
 return value
end
local function physical(z)
 local sel=z[4]
 assert(type(sel)=="number" and sel%1==0 and sel>=1 and sel<=16)
 if z[3]=="craft" then
  assert(sel==16 and (z[5]==0 or z[5]==1) and type(z[6])=="table","Invalid craft")
  for i=1,16 do
   local a,b=turtle.getItemDetail(i),z[6][i]
   assert(not a and not b or a and b and a.name==b.name and a.count==b.count and a.nbt==b.nbt,"Grid changed in slot "..i)
  end
  turtle.select(sel);return turtle.craft(z[5])
 elseif z[3]=="transfer" then
  assert(sel==16 and z[5]<=11 and z[5]>0 and z[5]%4~=0)
  turtle.select(sel);return turtle.transferTo(z[5],z[6])
 end
 error("Invalid scanner operation")
end
local function agent()
 local recent,ids={},{}
 while true do
  local _,side,ch,from,z=os.pullEvent("modem_message")
  if ch==1823 and from==1822 and type(z)=="table" and z[1]==own and type(z[2])=="string"
     and type(z[7])=="number" and z[7]>=os.epoch("utc") then
   local id=z[2]
   if not recent[id] then
    local selected=turtle.getSelectedSlot()
    local ok,a,b=pcall(physical,z)
    turtle.select(selected)
    if not ok then a,b=false,tostring(a) end
    recent[id]={own,id,a,b};ids[#ids+1]=id
    if #ids>64 then recent[table.remove(ids,1)]=nil end
   end
   pcall(modem.transmit,1822,1823,recent[id])
  end
 end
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
   ctx.st=info.excluded;ctx.rc=info.recovery;nm=info.names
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
   if turtle then for _,s in ipairs(gr) do if turtle.getItemCount(s)>0 then return true end end end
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
   rpc("scan.begin",{mode=n,sel=n==1 and sel or nil,io=io,ff=n==3 and {} or ff,source=own,ticket=ticket})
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
parallel.waitForAny(agent,screen)
