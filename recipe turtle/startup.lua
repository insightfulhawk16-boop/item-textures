local function lg(e)
 pcall(function()local f=assert(fs.open("latest.log","a"));f.writeLine(os.epoch("utc").." "..tostring(e));f.close() end)
end
local function rd(n,v)
 if not fs.exists(n) then
  if fs.exists(n..".bak") then fs.move(n..".bak",n) else
   local f=assert(fs.open(n..".tmp","w"));f.write(v);f.close();fs.move(n..".tmp",n)
  end
 end
 local f=assert(fs.open(n,"r"))
 local s=f.readAll()
 f.close()
 return assert(textutils.unserialiseJSON(s,{parse_empty_array=false}))
end
local function wr(n,v)
 local f=assert(fs.open(n..".tmp","w"));f.write(textutils.serialiseJSON(v));f.close()
 if fs.exists(n..".bak") then fs.delete(n..".bak") end
 if fs.exists(n) then fs.move(n,n..".bak") end
 local ok,e=pcall(fs.move,n..".tmp",n)
 if not ok then if not fs.exists(n) and fs.exists(n..".bak") then fs.move(n..".bak",n) end;error(e,0) end
 if fs.exists(n..".bak") then pcall(fs.delete,n..".bak") end
end
local function bank(cf)
 local b={missing={},full=false,need=0}
 local mf="recipes.index.json"
 local ix=(fs.exists(mf) or fs.exists(mf..".bak")) and rd(mf,"{}") or nil
 local ca,mp,dr={}, {}, {}
 local blocked,bsig
 local function raw(n)
  local f=assert(fs.open(n,"r"));local s=f.readAll();f.close();return s
 end
 local function sum(s)
  local n=0;for i=1,#s do n=(n*131+s:byte(i))%2147483647 end;return n
 end
 local function mounts()
  mp={[false]=""};dr={{false,""}}
  for n,v in pairs(cf().diskDrives or {}) do
   if v==true and type(n)=="string" then
    local ok,i,p=pcall(function()return peripheral.call(n,"getDiskID"),peripheral.call(n,"getMountPath") end)
    if ok and type(i)=="number" and p and fs.exists(p) and not mp[i] then mp[i]=p;dr[#dr+1]={i,p} end
   end
  end
  table.sort(dr,function(a,b)if a[1]==false then return b[1]~=false elseif b[1]==false then return false else return a[1]<b[1] end end)
 end
 local function path(e)
  local p=mp[e[1]];if p~=nil then return fs.combine(p,e[2]) end
 end
 local function free(p)
  if fs.isReadOnly(p) then return 0 end
  local a=fs.getFreeSpace(p);return type(a)=="number" and a or a=="unlimited" and math.huge or 0
 end
 local function reserve()return math.max(16384,#textutils.serialiseJSON(ix or {})+4096,fs.exists("network.json") and fs.getSize("network.json")+4096 or 0) end
 local function usable(v)return math.max(0,free(v[2])-(v[1]==false and reserve() or 0)-512) end
 local function room(n)
  if free("")<reserve() then return false end
  for _,v in ipairs(dr) do if usable(v)>=n then return true end end
  return false
 end
 local function space()
  local a,h=0,{};for _,v in ipairs(dr) do a=a+usable(v);h[#h+1]=tostring(v[1]) end;return a,table.concat(h,",")
 end
 function b.refresh(force)
  mounts()
  local miss,changed={},false
  if ix then
   for _,e in ipairs(ix.files) do
    local n=path(e);local z=ca[e[2]];local a,ok=pcall(function()return n and fs.exists(n) and fs.getSize(n)==e[3] end);ok=a and ok
    if ok and (force or not z or not z.ok or z.path~=n) then
     local a,t=pcall(raw,n);ok=a and #t==e[3] and sum(t)==e[4]
     if ok then local a,v=pcall(textutils.unserialiseJSON,t,{parse_empty_array=false});ok=a and type(v)=="table";if ok then z={s=t,d=v,path=n,ok=true};ca[e[2]]=z;changed=true end end
    end
    if not ok then miss[#miss+1]={disk=e[1],file=e[2],bytes=e[3]};if z then z.ok=false end end
   end
  end
  b.missing=miss
  local a,s=space();if blocked and (a>blocked or s~=bsig) then blocked,bsig=nil,nil end
  b.full=blocked~=nil or not room(math.max(512,b.need))
  if not b.full then b.need=0 end
  if ix and (changed or force) then
   local h={};for _,e in ipairs(ix.files) do local z=ca[e[2]];if z then for k,g in pairs(z.d) do h[k]=h[k] or {};for _,r in ipairs(g) do h[k][#h[k]+1]=r end end end end
   return h,true
  end
  return nil,false
 end
 function b.info()
  local h={};for _,v in ipairs(dr) do local n=free(v[2]);h[#h+1]={disk=v[1],mount=v[2],free=n==math.huge and "unlimited" or n} end
  return {files=ix and ix.files or {},missing=b.missing,full=b.full,locked=b.full or #b.missing>0,need=b.need,drives=h,limit=128000,migrated=ix~=nil}
 end
 function b.save(d)
  b.refresh(true);if #b.missing>0 then return false,{"recipe_missing",b.missing} end
  local old=ix and ix.files or {};local by,ids,used,keep,files,added={}, {}, {}, {}, {}, {}
  for i,e in ipairs(old) do
   local z=ca[e[2]];by[z.s]=by[z.s] or {};by[z.s][#by[z.s]+1]=e;used[e[2]]=true
   for _,g in pairs(z.d) do for _,r in ipairs(g) do if r[11] then ids[r[11]]=i end end end
  end
  local keys,groups={},{};for k in pairs(d) do keys[#keys+1]=k end;table.sort(keys)
  for i=1,#old+1 do groups[i]={} end
  for _,k in ipairs(keys) do local first=#old+1;for _,r in ipairs(d[k]) do first=math.min(first,ids[r[11]] or #old+1) end;for _,r in ipairs(d[k]) do local g=groups[first];g[#g+1]={k,textutils.serialiseJSON(r)} end end
  local function pack(g)
   local h,a={},{};for _,v in ipairs(g) do if not h[v[1]] then h[v[1]]={};a[#a+1]=v[1] end;h[v[1]][#h[v[1]]+1]=v[2] end
   table.sort(a);local t={};for _,k in ipairs(a) do t[#t+1]=textutils.serialiseJSON(k)..":["..table.concat(h[k],",").."]" end
   return "{"..table.concat(t,",").."}"
  end
  local function add(s)
   assert(#s<=128000,"recipe_too_large")
   local q=by[s];if q and #q>0 then local e=table.remove(q);keep[e[2]]=true;files[#files+1]=e;return end
   for _,v in ipairs(dr) do if usable(v)>=#s then
    local i=(ix and ix.generation or 0)+1;local j=#files+1;local n
    repeat n="recipes-"..os.getComputerID().."-"..i.."-"..j..".json";j=j+1 until not used[n] and not fs.exists(fs.combine(v[2],n));used[n]=true
    local e={v[1],n,#s,sum(s)};local p=fs.combine(v[2],n);added[#added+1]={e,p,s};local f=assert(fs.open(p,"w"));f.write(s);f.close();assert(raw(p)==s);files[#files+1]=e;keep[n]=true;return
   end end
   b.need=math.max(b.need,#s);error("recipe_capacity",0)
  end
  local function split(g)
   local h,sz,lim,k={},2,0,{}
   for _,v in ipairs(g) do
    local z=#v[2]+#textutils.serialiseJSON(v[1])+4
    if #h>0 and sz+(k[v[1]] and #v[2]+1 or z)>lim then add(pack(h));h={};sz=2;k={} end
    if #h==0 then
     lim=0;for _,p in ipairs(dr) do local a=math.min(120000,usable(p));if a>=z+2 then lim=a;break end end
     if lim==0 then lim=math.min(128000,math.max(120000,z+2)) end
    end
    h[#h+1]=v;sz=sz+(k[v[1]] and #v[2]+1 or z);k[v[1]]=true
   end
   if #h>0 then add(pack(h)) end
  end
  local ok,e=pcall(function()
   if #old>0 and #groups[#old+1]>0 then
    local h={};for _,v in ipairs(groups[#old]) do h[#h+1]=v end;for _,v in ipairs(groups[#old+1]) do h[#h+1]=v end
    local z=pack(h);if #z<=120000 and room(#z) then groups[#old]=h;groups[#old+1]={} end
   end
   for i,g in ipairs(groups) do if #g>0 then local s=pack(g);if #s<=128000 and (by[s] and #by[s]>0 or i<=#old and room(#s)) then add(s) else split(g) end end end
   local ni={generation=(ix and ix.generation or 0)+1,files=files}
   mounts()
   for _,v in ipairs(added) do assert(path(v[1])==v[2] and raw(v[2])==v[3],"recipe_media_changed") end
   for _,e in ipairs(files) do local p=path(e);assert(p and fs.exists(p) and fs.getSize(p)==e[3],"recipe_media_changed") end
   assert(free("")>=#textutils.serialiseJSON(ni)+1024,"recipe_manifest_capacity")
   wr(mf,ni);ix=ni
  end)
  if not ok then
   if pcall(mounts) then for _,v in ipairs(added) do local p=path(v[1]);if p then pcall(fs.delete,p) end end end
   if tostring(e):find("capacity",1,true) or tostring(e):lower():find("space",1,true) then blocked,bsig=space();b.full=true end
   return false,{b.full and "recipe_capacity" or "recipe_write",tostring(e)}
  end
  for _,v in ipairs(added) do local e,p,s=v[1],v[2],v[3];ca[e[2]]={s=s,d=textutils.unserialiseJSON(s,{parse_empty_array=false}),path=p,ok=true} end
  for _,v in ipairs(old) do if not keep[v[2]] then local p=path(v);if p then pcall(fs.delete,p) end;ca[v[2]]=nil end end
  if fs.exists("recipes.json") then pcall(fs.delete,"recipes.json") end
  b.need=0;blocked,bsig=nil,nil;b.full=not room(512);return true
 end
 return b
end
local function scannerUI(ctx)
  local nm,isBox,tm,pj,allow,gr,fl,bk,ds,qs,rg,scan,scend,rid,vd,saveDB,rf=ctx.nm,ctx.isBox,ctx.tm,ctx.pj,ctx.allow,ctx.gr,ctx.fl,ctx.bk,ctx.ds,ctx.qs,ctx.rg,ctx.scan,ctx.scend,ctx.rid,ctx.vd,ctx.saveDB,ctx.rf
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
   local a={};local h={};for _,n in ipairs(ctx.ft) do h[#h+1]=function() a[n]=tm(n) end end;pj(h)
   ftt={};for p,v in pairs(a) do for k,n in pairs(v) do if allow(p,"~"..k,false) then ftt[k]=(ftt[k] or 0)+n end end end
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
   local a=nm[n];nm[n]=not r and v or nil;local ok,e=pcall(wr,"peripherals.json",nm);if not ok then nm[n]=a;error(e,0) end;lists();close()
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
  local function act(n)
   ms=nil;assert(not bk.full and #bk.missing==0,"Recipe storage unavailable");assert(not next(ds),"Recovery required: startup recover");assert(not next(qs) and not ctx.op and not ctx.pl,"Crafting queue busy")
   rg();ctx.op=true;ctx.dirty=false;stp=false;rsx=n;ix=n~=3 and strictScan;ex=n==1 and sel or n==2 and (io[1] or io[2] or io[3] or io[4]) or nil;rl={};ro=0;rt=nil;md=4;oc=textutils.unserialiseJSON(textutils.serialiseJSON(ctx.cf));draw()
   local ok,e=pcall(function()
    parallel.waitForAny(function() rt=scan(n,sel,io,n==3 and {} or ff,function()return stp end) end,function()
     while true do local e,a,x,y=os.pullEvent();if not stp and (e=="mouse_click" and y==10 and x>=26 and x<=34 or e=="key" and a==keys.escape) then stp=true;draw() elseif e=="term_resize" then draw() end end
    end)
   end)
   scend(n,sel,io,ok)
   if not ok or stp or not rt or not next(rt) then ctx.cf=oc;ctx.op=false;if not ok then fail(tostring(e)..(n~=3 and "\nCheck machine contents. Clear quarantine after cleanup." or "")) elseif stp then close() else fail(false) end;return end
   for k in pairs(rt) do rl[#rl+1]=k end;table.sort(rl);md=5
  end
  local function finish(k)
   if k then
    local names={}
    if ex and rsx~=3 then
     local seen={};local function addName(n)
      local k=ix and n or n:gsub("_%d+$","")
      if not seen[k] then seen[k]=true;names[#names+1]=k end
     end
     addName(ex)
     local endpointGroups=ctx.cf.machines and ctx.cf.machines[ex]
     local endpoints
     if endpointGroups then
      local ii,oo,fi,fo=table.unpack(io)
      if rsx==1 then
       ii=peripheral.hasType(ex,"inventory") and ex or false;oo=ii
       local f=peripheral.hasType(ex,"fluid_storage") and ex or false;fi=fi or f;fo=fo or f
      end
      local expected={ii or false,oo or false,fi or false,fo or false}
      for _,g in ipairs(endpointGroups) do if textutils.serialiseJSON(g)==textutils.serialiseJSON(expected) then endpoints=g;break end end
     end
     for _,n in ipairs(peripheral.getNames()) do
      if n~=ex and (not endpointGroups or endpoints) and n:find(":",1,true) and nmf(n)==nmf(ex) and not ctx.st[n] and not isBox(n) and not ctx.qt[n] then
       local valid=true;local group
       if endpoints then

        local matches={}
        for _,candidate in ipairs(ctx.cf.machines[n] or {}) do
         local ok=true
         for i,p in ipairs(endpoints) do
          local peer=candidate[i]
          if p then
           if not peer or peer==p or (p==ex and peer~=n) or nmf(peer)~=nmf(p) or not peripheral.hasType(peer,i<=2 and "inventory" or "fluid_storage") or ctx.st[peer] or isBox(peer) or ctx.qt[peer] then ok=false;break end
          elseif peer then ok=false;break end
         end
         if ok then matches[#matches+1]=candidate end
        end
        if #matches==1 then group=matches[1]
        elseif #matches>1 then valid=false
        else
        group={};local suffix=n:match("_(%d+)$")
        for i,p in ipairs(endpoints) do
         if not p then group[i]=false
         elseif p==ex then group[i]=n
         else
          local base=ex:match("_(%d+)$");local other=p:match("_(%d+)$")
          local number=suffix and base and other and tonumber(suffix)-tonumber(base)+tonumber(other)
          local peer=number and number>=0 and p:gsub("_%d+$", "_"..number)
          if not peer or peer==p or nmf(peer)~=nmf(p) or not peripheral.hasType(peer,i<=2 and "inventory" or "fluid_storage") or ctx.st[peer] or isBox(peer) or ctx.qt[peer] then valid=false;break end
          group[i]=peer
         end
        end
        end
       else valid=peripheral.hasType(n,"inventory")==peripheral.hasType(ex,"inventory") and peripheral.hasType(n,"fluid_storage")==peripheral.hasType(ex,"fluid_storage") end
       if valid then
        if group then
         ctx.cf.machines[n]=ctx.cf.machines[n] or {};local found=false
         for _,v in ipairs(ctx.cf.machines[n]) do if textutils.serialiseJSON(v)==textutils.serialiseJSON(group) then found=true end end
         if not found then ctx.cf.machines[n][#ctx.cf.machines[n]+1]=group end
        end
        addName(n)
       else lg("Scan peer skipped: "..n.." (incompatible or ambiguous I/O)") end
      end
     end
     table.sort(names)
    end
    local a={};for n,g in pairs(rt) do a[n]=ctx.db[n] and #ctx.db[n] or 0;ctx.db[n]=ctx.db[n] or {};for _,v in ipairs(g) do if #names>0 then v[1]=names end;ctx.db[n][#ctx.db[n]+1]=v end end
    local ok,e=pcall(function()rid(ctx.db);vd(ctx.db);wr("network.json",ctx.cf);saveDB(ctx.db);rf() end)
    if not ok then for n,z in pairs(a) do while #ctx.db[n]>z do table.remove(ctx.db[n]) end;if z==0 then ctx.db[n]=nil end end;ctx.cf=oc;pcall(wr,"network.json",ctx.cf);rf();ctx.op=false;rt=nil;close();error(type(e)=="table" and textutils.serialiseJSON(e) or e,0) end
   else ctx.cf=oc end
   ctx.op=false;rt=nil;close()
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
  while true do
   local ok,e=pcall(function()
    draw();local e,a,x,y
    repeat e,a,x,y=os.pullEvent() until e=="mouse_click" or e=="mouse_up" or e=="mouse_scroll" or e=="char" or e=="paste" or e=="key" or e=="term_resize" or e=="peripheral" or e=="peripheral_detach" or e=="turtle_inventory" or e=="recipe_storage" or e=="disk" or e=="disk_eject"
    if (bk.full or #bk.missing>0) and not ctx.rc and md~=5 then return end
    if e=="mouse_click" then ms={md,x,y};click(x,y)
    elseif e=="mouse_up" then ms=nil
    elseif e=="mouse_scroll" then
     if md==0 and x>=2 and x<=28 and y>=4 and y<=12 then of=math.max(0,math.min(#ls-9,of+a))
     elseif md==1 and x>=3 and x<=36 and y>=5 and y<=9 then fo=math.max(0,math.min(#fls-5,fo+a))
     elseif md==5 then ro=math.max(0,math.min(#rl-4,ro+a)) elseif md==6 then eo=math.max(0,math.min(#es-4,eo+a)) end
    elseif e=="char" or e=="paste" or e=="key" then
     if md==5 and ex and e=="char" and a:lower()=="n" then ix=not ix
     elseif md==0 and e=="key" and a==keys.f2 then strictScan=not strictScan
     elseif e=="key" and a==keys.escape then if md==5 then finish(false) elseif md==2 then back() elseif md~=0 then close() else aw=nil;focus(q) end
     elseif e=="key" and a==keys.enter then if md==2 then amt(false) elseif md==3 then save(false) elseif md==1 and fsx==1 then selectf(fls[fo+1]) end
     elseif (md==0 or md==1) and e=="key" and a==keys.tab then if fsx==0 then fsx=1 else focus(md==0 and q or fq) end
     elseif md==0 and fsx==1 and e=="key" and (a==keys.up or a==keys.down) then local i=0;for z,n in ipairs(ls) do if n==sel then i=z end end;i=math.max(1,math.min(#ls,i+(a==keys.up and -1 or 1)));selectn(ls[i]);of=math.max(0,math.min(of,i-1));of=math.max(of,i-9)
     elseif md==1 and fsx==1 and e=="key" and (a==keys.up or a==keys.down) then fo=math.max(0,math.min(#fls-5,fo+(a==keys.up and -1 or 1)))
     elseif md==2 or md==3 or (md==0 or md==1) and fsx==0 then edit(e,a) end
    elseif e=="recipe_storage" or e=="peripheral" or e=="peripheral_detach" then names();lists();if not next(qs) and not ctx.op and not ctx.pl then rg();rf() end end
   end)
   if not ok then if e=="Terminated" then error(e,0) end;fail(e) end
  end
 end

local function run(a)
 if a=="recover" then
  for _,n in ipairs({"quarantine.json","quarantine.json.bak","quarantine.json.tmp","active"}) do if fs.exists(n) then fs.delete(n) end end
 end
 local rc=fs.exists("active")
 if rc then lg("Recovery required: startup recover") end
 local cf=rd("network.json",'{"itemContainers":{"create:item_vault_0":true,"create:item_vault_1":true,"create:item_vault_2":true},"fluidContainers":{"create:fluid_tank_0":true},"machines":{},"cap":{},"stack":{},"timeout":300,"orderTimeout":3600,"limit":4096,"maxQueues":4,"maxPending":128,"diskDrives":{}}')
 local bk=bank(function()return cf end)
 local db=bk.refresh(true) or rd("recipes.json","{}")
 local function saveDB(d) local ok,e=bk.save(d);if not ok then os.queueEvent("recipe_storage");error(e,0) end;os.queueEvent("recipe_storage") end
 local nm=rd("peripherals.json","{}")
 local ch=false
 for _,g in pairs(db) do for _,r in ipairs(g) do
  local m=r[1]
  if #m==2 and type(m[1])=="string" and (m[2]==0 or m[2]==1) then m[2]=nil;ch=true end
 end end
 if not cf.maxQueues or not cf.maxPending then cf.maxQueues=cf.maxQueues or 4;cf.maxPending=cf.maxPending or 128;wr("network.json",cf) end
 local sp,tx,op={}, {},false
  local m=assert(peripheral.find("modem",function(_,v)return v.getNameLocal and not v.isWireless() end))
 local pc=peripheral.call
 local tn=assert(m.getNameLocal(),"Wired modem not enabled")
 local function pj(t) if #t>0 then parallel.waitForAll(table.unpack(t)) end end
 local mn,lk,rs,qs,ts,ds={},{},{},{},{},{}
 if rc then ds.recovery=true end
 local qt=rd("quarantine.json","{}")
 local se,rr={},{}
 local cq,aq,cm={},{},{}
 local sn,ce=0,os.epoch("utc")
 local function tr(v)
  if cf.trace then
   local f=assert(fs.open("instructions.jsonl","a"))
   f.writeLine(textutils.serialiseJSON(v));f.close()
  end
 end
 local function fl(n)return n:sub(1,1)=="~" end
 local function ky(n,s,k)return n.."\0"..s.."\0"..(s==0 and k or "") end
 local function rv(k,p,a)
  local x=ky(p[1],p[2],k)
  rs[x]=(rs[x] or 0)+a
  assert(rs[x]>=0)
  if rs[x]==0 then rs[x]=nil end
 end
 local pol={}
 local function ls(g)
  local t,h={},{}
  for k,v in pairs(cf[g] or {}) do
   local n=type(k)=="string" and (v==true or type(v)=="table" and v.enabled~=false) and k or type(v)=="string" and v
   if n and not h[n] then t[#t+1]=n;h[n]=true;pol[g][n]=type(v)=="table" and v or {} end
  end
  return t
 end
 local it,ft,st,si,sf,pin
 local function rg()
  pol={itemContainers={},fluidContainers={}}
  it,ft,st=ls("itemContainers"),ls("fluidContainers"),{}
  for _,g in ipairs({"itemContainers","fluidContainers"}) do for n,v in pairs(cf[g] or {}) do if type(n)=="string" then st[n]=true elseif type(v)=="string" then st[v]=true end end end
  for i,g in ipairs({it,ft}) do for j=#g,1,-1 do local n=g[j];if not peripheral.hasType(n,i==1 and "inventory" or "fluid_storage") then table.remove(g,j) end end end
  pin={};for _,g in ipairs({rs,sp}) do for x in pairs(g) do local n=x:sub(1,x:find("\0",1,true)-1);st[n]=true;if not pol.itemContainers[n] and not pol.fluidContainers[n] then pin[n]=true end end end
  si,sf={},{}
  for i,g in ipairs({it,ft}) do
   local p=pol[i==1 and "itemContainers" or "fluidContainers"]
   table.sort(g,function(a,b)local x,y=p[a].priority or 0,p[b].priority or 0;return x==y and a<b or x>y end)
   local z=i==1 and si or sf;for j=#g,1,-1 do z[#z+1]=g[j] end
  end
 end
 local function allow(n,k,out,both)
  local p=pol[fl(k) and "fluidContainers" or "itemContainers"][n]
  if not p or p.enabled==false or qt[n] then return false end
  local m=p.mode or "both"
  if both and m~="both" or out and m=="export" or not out and m=="input" then return false end
  if p.partition and next(p.partition) then
   local a=fl(k) and k:sub(2) or k
   for _,v in ipairs(p.partition) do if v==a then return true end end
   return false
  end
  return true
 end
 rg()
 local extras={seen=rd("peripheral-order.json","{}"),recipeOrders=rd("recipe-order.json","{}"),io=rd("automation-io.json",'{"imports":{},"exports":{}}')}
 extras.io.imports=extras.io.imports or {};extras.io.exports=extras.io.exports or {}
 function extras.exportEndpoint(n) return type(extras.io.exports[n])=="table" and next(extras.io.exports[n])~=nil end
 function extras.importEndpoint(n) return type(extras.io.imports[n])=="table" and extras.io.imports[n].enabled==true end
 function extras.ioEndpoint(n) return extras.importEndpoint(n) or extras.exportEndpoint(n) end
 function extras.observe()
  local names=peripheral.getNames();local new={};local seq=0
  for _,v in pairs(extras.seen) do if type(v)=="number" then seq=math.max(seq,v) end end
  for _,n in ipairs(names) do if n:find(":",1,true) and not extras.seen[n] then new[#new+1]=n end end
  table.sort(new,function(a,b)local x,y=tonumber(a:match("_(%d+)$")) or 0,tonumber(b:match("_(%d+)$")) or 0;if x~=y then return x<y end;return a<b end)
  for _,n in ipairs(new) do seq=seq+1;extras.seen[n]=seq end
  if #new>0 then local ok,e=pcall(wr,"peripheral-order.json",extras.seen);if not ok then lg(e) end end
 end
 function extras.orders(rows)
  local seq=0;local changed=false
  for _,v in pairs(extras.recipeOrders) do if type(v)=="number" then seq=math.max(seq,v) end end
  table.sort(rows,function(a,b)return a.id<b.id end)
  for _,v in ipairs(rows) do local id=string.format("%.0f",v.id);if not extras.recipeOrders[id] then seq=seq+1;extras.recipeOrders[id]=seq;changed=true end;v.createdOrder=extras.recipeOrders[id] end
  if changed then local ok,e=pcall(wr,"recipe-order.json",extras.recipeOrders);if not ok then lg(e) end end
 end
 function extras.capacity(n,k)
  if not n then return nil end
  local explicit=tonumber((cf.cap or {})[n]);if explicit and explicit>0 then return explicit end
  local methods={};for _,v in ipairs(peripheral.getMethods(n) or {}) do methods[v]=true end
  for _,method in ipairs({"getTankCapacity","getFluidCapacity"}) do
   if methods[method] then local ok,v=pcall(pc,n,method);if ok and type(v)=="number" and v>0 then return v end end
  end
  local total,known=0,false
  for _,v in pairs(pc(n,"tanks")) do
   local cap=tonumber(v.capacity or v.maxAmount or v.maxCapacity or v.limit)
   if cap and cap>0 then known=true;if not k or not v.name or (v.amount or 0)==0 or v.name==k then total=total+cap end end
  end
  return known and total or nil
 end
 function extras.machineBatch(r,k,v,base)
  if (#r[3]>0 and not v[1]) or (#r[4]>0 and not v[3]) or (fl(k) and not v[4]) or (not fl(k) and not v[2]) then return 0 end
  for _,n in ipairs(v) do if n and qt[n] then return 0 end end
  local bm=base
  for _,x in ipairs(r[3]) do for i=2,#x,2 do
   local ok,lim=pcall(pc,v[1],"getItemLimit",x[i]);if not ok or type(lim)~="number" then return 0 end
   bm=math.min(bm,math.floor(lim/x[i+1]))
  end end
  local fa=0
  for _,x in ipairs(r[4]) do
   fa=fa+x[2];local lim=extras.capacity(v[3],x[1]);if lim and lim>0 and lim<x[2] then return 0 end
  end
  if fa>0 then local lim=extras.capacity(v[3]);if lim and lim>0 then bm=math.min(bm,math.floor(lim/fa)) end end
  local function out(name,count,slot)
   if slot==0 then
    if not v[4] then return false end
    local lim=extras.capacity(v[4],name:sub(2));if lim and lim>0 and lim<count then return false end
   else
    if not v[2] then return false end
    local ok,lim=pcall(pc,v[2],"getItemLimit",slot);if not ok or type(lim)~="number" or lim<1 then return false end
   end
   return true
  end
  if not out(k,r[2],r[5]) then return 0 end
  for _,x in ipairs(r[8] or {}) do if not out(x[1],x[2],x[3]) then return 0 end end
  return bm
 end
 function extras.machineNames(ids,cache)
  local result={};cache=cache or {}
  for _,id in ipairs(ids) do
   if cache[id] then result[#result+1]=cache[id] else
   local seen,names={},{}
   local function add(n) if n and n~="" and not seen[n] then seen[n]=true;names[#names+1]=n end end
   if id=="turtle" then add("Crafting Turtle") elseif nm[id] then add(nm[id]) else
    for _,n in ipairs(peripheral.getNames()) do
     if n==id or n:gsub("_%d+$","")==id then if nm[n] then add(nm[n]) end end
    end
    if #names==0 then local label=(id:match("^[^:]+:(.+)$") or id):gsub("_"," ");add((label:gsub("%a[%w]*",function(w)return w:sub(1,1):upper()..w:sub(2) end))) end
   end
   table.sort(names);cache[id]=table.concat(names," / ");result[#result+1]=cache[id]
   end
  end
  return result
 end
 extras.itemLimits={}
 extras.capacityRequests={}
 function extras.itemCapacity(n)
  local size=pc(n,"size");local old=extras.itemLimits[n]
  if old and old.size==size and os.clock()-old.at<60 then return old.total end
  local total=0
  for start=1,size,64 do local calls={}
   for slot=start,math.min(size,start+63) do calls[#calls+1]=function()
    local lim=pc(n,"getItemLimit",slot);assert(type(lim)=="number" and lim>=0,"Unknown item capacity");total=total+lim
   end end
   pj(calls)
  end
  extras.itemLimits[n]={size=size,total=total,at=os.clock()};return total
 end
 extras.observe()
 local function tm(n)
  local t={}
  for _,v in pairs(pc(n,"tanks")) do
   if v.name and v.amount>0 then t[v.name]=(t[v.name] or 0)+v.amount end
  end
  return t
 end
 local function inflight()
  local h={}
  local function add(k,n,s,a)local x=ky(n,s,k);h[x]=(h[x] or 0)+a end
  for _,o in pairs(qs) do for _,j in ipairs(o[2]) do if j[9] then
   if j[14]=="o" then for _,x in ipairs(j[15]) do add(x[6],x[3],x[4],x[5]) end
   elseif j[14]=="b" then for _,w in ipairs(j[17]) do for _,p in ipairs(w[4]) do add(o[1][w[1]][1],p[1],p[2],p[3]) end end end
  end end end
  return h
 end
 local function avail(k,n,s,a,h)
  local x=ky(n,s,k);return math.max(0,a-(rs[x] or 0)-(h[x] or 0))
 end
 local function mk(k,n,s,a,t,h)
  if not allow(n,k,false) then return end
  a=avail(k,n,s,a,h)
  if a>0 then t[#t+1]={k,a,a,{{n,s,a}},0} end
 end
 local function pos(n)return type(n)=="number" and n>0 and n%1==0 end
 local function arr(t)
  assert(type(t)=="table")
  local n,c=#t,0;for k in pairs(t) do assert(pos(k) and k<=n);c=c+1 end;assert(c==n)
  return t
 end
 local function vd(db)
  assert(type(db)=="table")
  local ids={}
  for k,g in pairs(db) do
   assert(type(k)=="string" and #k>0)
   for _,r in ipairs(arr(g)) do
    arr(r);assert(#r>=5 and #r<=11 and (not r[6] or pos(r[6])) and (not r[7] or pos(r[7])) and (not r[10] or pos(r[10])) and #arr(r[1])>0 and pos(r[2]) and (fl(k) and r[5]==0 or not fl(k) and pos(r[5])))
    if r[11] then assert(pos(r[11]) and r[11]<=9007199254740991 and not ids[r[11]]);ids[r[11]]=true end
    local h,fs,ms={},{},{}
    for _,v in ipairs(arr(r[3])) do
     arr(v);assert(type(v[1])=="string" and #v[1]>0 and #v>=3 and #v%2==1)
     for i=2,#v,2 do assert(pos(v[i]) and pos(v[i+1]) and not h[v[i]]);h[v[i]]=v[1] end
    end
    for _,v in ipairs(arr(r[4])) do arr(v);assert(#v==2 and type(v[1])=="string" and #v[1]>0 and pos(v[2]) and not fs[v[1]]);fs[v[1]]=true end
    for _,v in ipairs(arr(r[8] or {})) do arr(v);assert(#v>=3 and #v<=4 and type(v[1])=="string" and #v[1]>0 and pos(v[2]) and (fl(v[1]) and v[3]==0 or not fl(v[1]) and pos(v[3])) and (not v[4] or pos(v[4]))) end
    local w=arr(r[9] or {});assert(#w<=2);for _,g in ipairs(w) do for _,s in ipairs(arr(g)) do assert(pos(s)) end end
    for _,n in ipairs(r[1]) do
     assert(type(n)=="string" and #n>0 and not ms[n]);ms[n]=true
     if n=="turtle" then
      assert(#r[1]==1 and not next(r[8] or {}) and r[5]==16 and not fl(k) and #r[4]==0)
      for i in pairs(h) do assert(i<=11 and i%4~=0) end
     end
    end
   end
  end
 end
 vd(db)
 local ri=rd("recipe-id.json","{\"n\":0}")
 assert(type(ri)=="table" and type(ri.n)=="number" and ri.n>=0 and ri.n%1==0)
 local function rid(d,all)
  local n=ri.n;local ch=false
  for _,g in pairs(d) do for _,r in ipairs(g) do if r[11] then n=math.max(n,r[11]) end end end
  for _,g in pairs(d) do for _,r in ipairs(g) do if all or not r[11] then
   n=math.max(n+1,os.epoch("utc"));assert(n<=9007199254740991);for i=6,10 do if r[i]==nil then r[i]=false end end;r[11]=n;ch=true
  end end end
  if n>ri.n then wr("recipe-id.json",{n=n});ri.n=n end
  return ch
 end
 local function migrate()
  if #bk.missing>0 then return end
  local ok,e=pcall(function()local x=rid(db);ch=ch or x;if ch or not bk.info().migrated then saveDB(db);ch=false end end)
  if not ok then lg(type(e)=="table" and textutils.serialiseJSON(e) or e) end
 end
 migrate()
 local function cap(t,j,ss,preview)
  local h,cl,dep,fluids,by={},{},{},{},{}
  for _,v in ipairs(j) do for _,x in ipairs(v[3]) do dep[x[1]]=true end end
  local function put(k,n,s,a)
   local x=ky(n,s,k);local z=h[x] or sp[x]
   if not h[x] then h[x]={k,z and z[2] or 0,0} end
   h[x][2]=h[x][2]+a;h[x][3]=h[x][3]+a
  end
  for _,v in ipairs(j) do for _,w in ipairs(v[17]) do
   local l=t[w[1]];local k,a=l[1],l[3];w[4]={}
   if fl(k) then
    local key=k..(dep[w[1]] and "\0both" or "\0out")
    local f=by[key];if not f then f={key=k,both=not not dep[w[1]],need=0,outputs={}};by[key]=f;fluids[#fluids+1]=f end
    f.need=f.need+a;f.outputs[#f.outputs+1]={w,a}
   else
    for _,n in ipairs(it) do if allow(n,k,true,dep[w[1]]) then
     local b=ss[n]
     for i=1,b[2] do
      local x=ky(n,i,k);local z=h[x] or sp[x];local u=b[1][i]
      if (not z or z[1]==k) and (not u or u.name==k and not u.nbt) then
       if not cl[x] then local q={};for slot=i,math.min(i+31,b[2]) do local y=ky(n,slot,k);if not cl[y] then q[#q+1]=function() cl[y]=pc(n,"getItemLimit",slot) end end end;pj(q) end
       local lim=math.min(w[3] or (cf.stack or {})[k] or 1,cl[x]);local q=math.min(a,math.max(0,lim-(u and u.count or 0)-(z and z[2] or 0)))
       if q>0 then put(k,n,i,q);w[4][#w[4]+1]={n,i,q};a=a-q end
       if a==0 then break end
      end
     end
    end;if a==0 then break end end
    if a>0 then return false,{"storage_capacity",k,a} end
   end
  end end
  local tanks,needed={},0
  for _,f in ipairs(fluids) do needed=needed+f.need end
  for _,n in ipairs(ft) do
   local b=ss.fluid[n];local kind,used,mixed=nil,0,false
   for k,a in pairs(b) do if a>0 then if kind and kind~="~"..k then mixed=true end;kind="~"..k;used=used+a end end
   for k,z in pairs(sp) do if k:sub(1,#n+3)==n.."\0".."0\0" then if kind and kind~=z[1] then mixed=true end;kind=z[1];used=used+z[2] end end
   local capacity=ss.capacity[n]
   local assumed=capacity==nil
   tanks[#tanks+1]={name=n,kind=kind,free=assumed and needed or math.max(0,(capacity or 0)-used),assumed=assumed,mixed=mixed}
  end
  local function eligible(f,tank) return not tank.mixed and (not tank.kind or tank.kind==f.key) and allow(tank.name,f.key,true,f.both) end
  for _,f in ipairs(fluids) do
   f.candidates=0;f.space=0
   for _,tank in ipairs(tanks) do if eligible(f,tank) then
    if tank.free>0 then f.candidates=f.candidates+1;f.space=f.space+tank.free end
   end end
  end
  table.sort(fluids,function(a,b) if a.both~=b.both then return a.both end;if a.candidates~=b.candidates then return a.candidates<b.candidates end;return a.key<b.key end)
  local tries,blocked=0,nil
  local function allocate(i,left,alloc)
   if i>#fluids then return true end
   tries=tries+1;if tries>8192 then return false end;if tries%128==0 then sleep(0) end
   local f=fluids[i];left=left or f.need;alloc=alloc or {};f.alloc=alloc
   if left==0 then return allocate(i+1) end
   local candidates,total={},0
   for _,tank in ipairs(tanks) do if eligible(f,tank) and tank.free>0 then candidates[#candidates+1]=tank;total=total+tank.free end end
   if total<left then blocked={f,left-total};return false end
   table.sort(candidates,function(a,b)
    if not not a.kind~=not not b.kind then return a.kind~=nil end
    if a.assumed~=b.assumed then return not a.assumed end
    local pa,pb=(pol.fluidContainers[a.name] or {}).priority or 0,(pol.fluidContainers[b.name] or {}).priority or 0
    if pa~=pb then return pa>pb end
    if a.free>=left and b.free>=left then if a.free~=b.free then return a.free<b.free end elseif (a.free>=left)~=(b.free>=left) then return a.free>=left else if a.free~=b.free then return a.free>b.free end end
    return a.name<b.name
   end)
   for _,tank in ipairs(candidates) do
    local old=tank.kind;local amount=math.min(left,tank.free);tank.kind=f.key;tank.free=tank.free-amount;alloc[#alloc+1]={tank.name,amount}
    if allocate(i,left-amount,alloc) then return true end
    alloc[#alloc]=nil;tank.free=tank.free+amount;tank.kind=old
    if tries>8192 then break end
   end
   return false
  end
  if not allocate(1) then
   if tries>8192 then return false,{"fluid_allocation_limit"} end
   local f=blocked and blocked[1] or fluids[1];local missing=blocked and blocked[2] or f.need
   return false,{"fluid_storage_capacity",f.key,missing,f.both and "both" or "out"}
  end
  for _,f in ipairs(fluids) do local i,remaining=1,0
   for _,v in ipairs(f.outputs) do local w,left=v[1],v[2]
    while left>0 do
     local a=f.alloc[i];if remaining==0 then remaining=a[2] end
     local q=math.min(left,remaining);put(f.key,a[1],0,q);w[4][#w[4]+1]={a[1],0,q};left=left-q;remaining=remaining-q;if remaining==0 then i=i+1 end
    end
   end
  end
  if not preview then for x,z in pairs(h) do sp[x]={z[1],z[2]} end end
  return true
 end
 local function un(k,p)
  local x=ky(p[1],p[2],k)
  local z=assert(sp[x]);z[2]=z[2]-p[3]
  if z[2]==0 then sp[x]=nil end
 end
 function extras.redirectFluid(o,w,p,k)
  local left=p[3];if left<=0 then return end
  w.blocked=w.blocked or {};w.blocked[p[1]]=true
  local both=false
  for _,j in ipairs(o[2]) do for _,x in ipairs(j[3]) do if x[1]==w[1] then both=true end end end
  local candidates={}
  for _,n in ipairs(ft) do if not w.blocked[n] and allow(n,k,true,both) then
   local ok,b,capacity=pcall(function()return tm(n),extras.capacity(n,k:sub(2)) end)
   if ok then candidates[#candidates+1]={name=n,fluids=b,capacity=capacity} end
  end end
  table.sort(candidates,function(a,b)
   local am,bm=(a.fluids[k:sub(2)] or 0)>0,(b.fluids[k:sub(2)] or 0)>0
   if am~=bm then return am end
   local pa,pb=(pol.fluidContainers[a.name] or {}).priority or 0,(pol.fluidContainers[b.name] or {}).priority or 0
   if pa~=pb then return pa>pb end
   return a.name<b.name
  end)
  local alloc={}
  for _,v in ipairs(candidates) do
   local n,b=v.name,v.fluids;local used,compatible=0,true
   for f,a in pairs(b) do if a>0 then used=used+a;if "~"..f~=k then compatible=false end end end
   for x,z in pairs(sp) do if x:sub(1,#n+3)==n.."\0".."0\0" then used=used+z[2];if z[1]~=k then compatible=false end end end
   if compatible and allow(n,k,true,both) then
    local free=v.capacity and math.max(0,v.capacity-used) or left
    local q=math.min(left,free)
    if q>0 then alloc[#alloc+1]={n,0,q};left=left-q end
    if left==0 then break end
   end
  end
  if left>0 then error({"fluid_storage_capacity",k,left,both and "both" or "out"},0) end
  un(k,p);p[3]=0
  for _,q in ipairs(alloc) do
   local x=ky(q[1],0,k);local z=sp[x];if z then z[2]=z[2]+q[3] else sp[x]={k,q[3]} end
   w[4][#w[4]+1]=q
  end
 end
 local function mt(k,n,v)
  if type(k)~="string" then return false end
  local function eq(x,y)return x==y or x:match("[^:]+$")==y end
  if k:match("_%d+$") then
   if eq(n,k) then return true end
   for _,x in ipairs(v) do if x and eq(x,k) then return true end end
   return false
  end
  return eq(n:gsub("_%d+$",""),k)
 end
 local function on(v)
  for i,n in ipairs(v) do if n and not peripheral.hasType(n,i<=2 and "inventory" or "fluid_storage") then return false end end
  return true
 end
 local function keep(r,v,n,s)
  for _,x in ipairs((cf.keep or {})[n] or {}) do if x==s then return true end end
  for i=1,2 do if v[i]==n then for _,x in ipairs((r[9] or {})[i] or {}) do if x==s then return true end end end end
  return false
 end
 local function group(t,j)
  local g,ix,nt,nj,mp={}, {}, {}, {}, {}
  for i,l in ipairs(t) do if l[5]==0 then nt[#nt+1]=l;mp[i]={{#nt,l[3]}} end end
  for i,v in ipairs(j) do
   local r=v[1];local k=t[v[2]][1]
   ix[r]=ix[r] or {};local x=ix[r][k]
   if not x then x={};ix[r][k]=x;g[#g+1]=x end
   x[#x+1]=i
  end
  local done,rem={},#j
  local function emit(ids)
   local r=j[ids[1]][1];local bm,ct=math.huge,0
   local h,ord,d,outs={},{},{},{}
   for _,id in ipairs(ids) do
    local v=j[id];bm=math.min(bm,v[25]);ct=ct+v[12]
    for _,x in ipairs(v[3]) do
     local k,s=t[x[1]][1],x[3];local key=s..":"..k
     local q=h[key];if not q then q={s,0,{},1,{}};h[key]=q;ord[#ord+1]=q end
     local a=x[2]
     for _,p in ipairs(mp[x[1]]) do
      local b=math.min(a,p[2]);if b>0 then
       q[2]=q[2]+b;local l=q[5][p[1]];if not l then l={p[1],0};q[5][p[1]]=l;q[3][#q[3]+1]=l end;l[2]=l[2]+b;p[2]=p[2]-b;a=a-b
       local z=nt[p[1]][5];if z>0 then d[z]=true end
      end
      if a==0 then break end
     end
     assert(a==0)
    end
   end
   for _,q in ipairs(ord) do q[2]=q[2]/ct end
   local left=ct
   while left>0 do
    local bc=math.min(left,bm);left=left-bc
    local h,dep={},{};for z in pairs(d) do dep[z]=true end
    for _,q in ipairs(ord) do
     local a=q[2]*bc
     while a>0 do local p=q[3][q[4]];local b=math.min(a,p[2]);h[#h+1]={p[1],b,q[1]};p[2]=p[2]-b;a=a-b;if p[2]==0 then q[4]=q[4]+1 end end
    end
    local v={r,#nt+1,h,dep,0};v[12]=bc;v[17]={};v[25]=bm
    nj[#nj+1]=v
    for i,w in ipairs(j[ids[1]][17]) do
     local k=t[w[1]][1];local a=t[w[1]][3]/j[ids[1]][12]*bc
     nt[#nt+1]={k,a,a,{},#nj};v[17][i]={#nt,w[2],w[3]}
     outs[i]=outs[i] or {};outs[i][#outs[i]+1]={#nt,a}
    end
   end
   local at={}
   for _,id in ipairs(ids) do
    for i,w in ipairs(j[id][17]) do
     local a=t[w[1]][3];local q={};mp[w[1]]=q;at[i]=at[i] or 1
     while a>0 do local p=outs[i][at[i]];local b=math.min(a,p[2]);q[#q+1]={p[1],b};p[2]=p[2]-b;a=a-b;if p[2]==0 then at[i]=at[i]+1 end end
    end
    done[id]=true;rem=rem-1
   end
  end
  while rem>0 do
   local ok=false
   for _,ids in ipairs(g) do
    local a,b={},true
    for _,id in ipairs(ids) do if not done[id] then
     a[#a+1]=id;for d in pairs(j[id][4]) do if not done[d] then b=false end end
    end end
    if b and #a>0 then emit(a);ok=true end
   end
   if not ok then
    for i,v in ipairs(j) do if not done[i] then
     local b=true;for d in pairs(v[4]) do if not done[d] then b=false;break end end
     if b then emit({i});ok=true;break end
    end end
    assert(ok)
   end
  end
  return nt,nj
 end


 local function planSummary(k,a,t,j)
  local map,rows={},{}
  local function row(n)
   if not map[n] then map[n]={name=n,available=0,craft=0};rows[#rows+1]=map[n] end
   return map[n]
  end
  for _,v in ipairs(t) do
   if v[5]==0 then local n=v[3]-v[2];if n>0 then local r=row(v[1]);r.available=r.available+n end
   else local r=row(v[1]);r.craft=r.craft+v[3] end
  end
  table.sort(rows,function(x,y)return x.name<y.name end)
  local sig={k,a}
  for _,r in ipairs(rows) do sig[#sig+1]={r.name,r.available,r.craft} end
  return {item=k,count=a,ready=true,rows=rows,token=textutils.serialiseJSON(sig),jobs=#j}
 end




 local function partialPlan(k,a,stock,detail)
  local have,made,by,active,undo={},{},{},{},{}
  local unresolved={count=0}
  local visits,limited=0,false
  local budget=math.max(4096,(cf.limit or 4096)*4)
  for _,v in ipairs(stock) do if v[5]==0 then have[v[1]]=(have[v[1]] or 0)+v[3] end end
  local function set(t,n,v) undo[#undo+1]={t,n,t[n],v};t[n]=v end
  local function add(t,n,v) if v~=0 then set(t,n,(t[n] or 0)+v) end end
  local function rollback(mark)
   for i=#undo,mark+1,-1 do local u=undo[i];u[1][u[2]]=u[3];undo[i]=nil end
  end
  local function capture(mark)
   local changes={};for i=mark+1,#undo do changes[#changes+1]=undo[i] end;return changes
  end
  local function replay(changes)
   for _,v in ipairs(changes) do set(v[1],v[2],v[4]) end
  end
  local function row(n)
   if not by[n] then by[n]={name=n,available=0,craft=0,missing=0} end
   return by[n]
  end
  local function step()
   visits=visits+1;if visits%128==0 then sleep(0) end
   if visits>budget then limited=true;return false end
   return true
  end
  local function output(n,r)
   local out=r[2];for _,v in ipairs(r[8] or {}) do if v[1]==n then out=out+v[2] end end;return out
  end
  local function consume(n,q,root)
   if not root then
    local z=math.min(q,have[n] or 0);add(have,n,-z);add(row(n),"available",z);q=q-z
    z=math.min(q,made[n] or 0);add(made,n,-z);q=q-z
   end
   return q
  end
  local strict,need
  local function produce(n,r,batches,depth,allowMissing)
   if batches<=0 or active[r] or depth>=64 or not step() then return false end
   local mark=#undo;active[r]=true
   local ok=true;local demands={}
   local function reserve(name,amount)
    local q=consume(name,amount,false)
    if q>0 then demands[#demands+1]={name,q,#demands+1,#(db[name] or {})} end
   end
   for _,v in ipairs(r[3]) do
    local amount=0;for i=3,#v,2 do amount=amount+v[i] end
    reserve(v[1],amount*batches)
   end
   for _,v in ipairs(r[4]) do reserve("~"..v[1],v[2]*batches) end
   table.sort(demands,function(a,b)return a[4]<b[4] or a[4]==b[4] and a[3]<b[3] end)
   for _,d in ipairs(demands) do
    if allowMissing then need(d[1],d[2],depth+1,false)
    elseif not strict(d[1],d[2],depth+1,false) then ok=false;break end
   end
   active[r]=nil
   if not ok then rollback(mark);return false end
   local function emit(name,amount) add(row(name),"craft",amount);add(made,name,amount) end
   emit(n,r[2]*batches);for _,v in ipairs(r[8] or {}) do emit(v[1],v[2]*batches) end
   return true
  end


  local function useStock(n,q,depth,strictOnly)
   if q<=0 or depth>=64 or not step() then return q end
   local choices=db[n] or {};local eligible={}
   for _,r in ipairs(choices) do
    if not active[r] and not limited then
     local out=output(n,r);local batches=math.ceil(q/out)
     if produce(n,r,batches,depth,false) then add(made,n,-q);return 0 end
     eligible[#eligible+1]={r,out,batches-1}
    end
   end
   if strictOnly and #eligible<=1 then return q end
   local best,left,mark=nil,q,#undo
   for _,candidate in ipairs(eligible) do
    if limited then break end
    local r,out,hi=candidate[1],candidate[2],candidate[3];local lo=0
    local feasible
    while lo<hi and not limited do
     local mid=math.floor((lo+hi+1)/2)
     if produce(n,r,mid,depth,false) then lo=mid;feasible=capture(mark);rollback(mark) else hi=mid-1 end
    end
    if feasible then
     replay(feasible);local z=lo*out;add(made,n,-z)
     active[r]=true
     local rem=useStock(n,q-z,depth+1,strictOnly)
     active[r]=nil
     if rem<left then best,left=capture(mark),rem end
     rollback(mark)
     if left==0 then break end
    end
   end
   if best then replay(best) end
   return left
  end
  strict=function(n,q,depth,root)
   local mark=#undo
   q=consume(n,q,root)
   if q>0 then q=useStock(n,q,depth,true) end
   if q==0 then return true end
   rollback(mark);return false
  end
  local function missingScore()
   local count,kinds=0,0
   for _,v in pairs(by) do if v.missing>0 then count=count+v.missing;kinds=kinds+1 end end
   return count,kinds
  end
  need=function(n,q,depth,root)
   if q<=0 then return end
   q=consume(n,q,root);if q<=0 then return end
   if depth>=64 or not step() then limited=true;add(row(n),"missing",q);return end
   q=useStock(n,q,depth);if q<=0 then return end
   local best,score,kinds,blocked
   local mark=#undo
   local candidates=db[n] or {}
   for _,r in ipairs(candidates) do
    if not active[r] and not limited then
     local batches=math.ceil(q/output(n,r))
     if produce(n,r,batches,depth,true) then
      local x,y=missingScore()
      local z=unresolved.count
      if not best or z<blocked or z==blocked and (x<score or x==score and y<kinds) then
       best,score,kinds,blocked=capture(mark),x,y,z
      end
     end
     rollback(mark)
    end
   end
   if best then replay(best);add(made,n,-q)
   else
    if #candidates>0 then add(unresolved,"count",1) end
    add(row(n),"missing",q)
   end
  end
  need(k,a,0,true)
  local rows={};for _,v in pairs(by) do if v.available>0 or v.craft>0 or v.missing>0 then rows[#rows+1]=v end end
  table.sort(rows,function(x,y)return x.name<y.name end)


  return {item=k,count=a,ready=false,rows=rows,detail=detail,diagnosticLimited=limited or unresolved.count>0}
 end
 local function plan(k,a,preview,expected)
  assert(type(k)=="string" and type(a)=="number" and a>0 and a%1==0)
  if k:sub(1,6)=="fluid:" then k="~"..k:sub(7) end
  local t,j,u,ac,ss,ps={},{},{},{},{},{}
  local er,depth,tries=nil,0,0
  local sk,sl,ml={},{},{}
  for _,n in ipairs(it) do ss[n]={};ps[#ps+1]=function() ss[n][1]=pc(n,"list") end;ps[#ps+1]=function() ss[n][2]=pc(n,"size") end end
  ss.fluid,ss.capacity={},{}
  for _,n in ipairs(ft) do ps[#ps+1]=function() ss.fluid[n]=tm(n);ss.capacity[n]=extras.capacity(n) end end
  pj(ps)
  local ih=inflight()
  for _,n in ipairs(si) do for s,v in pairs(ss[n][1]) do
   mk(v.name,n,s,v.count,t,ih)
   if not sk[v.name] or sk[v.name][3]<v.count then sk[v.name]={n,s,v.count} end
  end end
  for _,n in ipairs(sf) do for k,v in pairs(ss.fluid[n]) do mk("~"..k,n,0,v,t,ih) end end
  local function rb(x,y,z)
   for i=#u,x+1,-1 do local v=u[i];v[1][2]=v[1][2]+v[2];u[i]=nil end
   for i=#t,y+1,-1 do t[i]=nil end
   for i=#j,z+1,-1 do j[i]=nil end
  end
  local function tb(r,ip)
   local osz=r[6] or 1
   local tu=#r[1]==1 and r[1][1]=="turtle"
   local bm=tu and math.min(64,math.floor(16*math.min(64,osz)/r[2])) or 64
   if tu and r[7] and (r[7]>=64 or r[7]~=math.floor(osz/r[2])) then bm=math.min(bm,r[7]) end
   if not tu and r[10] then bm=math.min(bm,r[10]) end
   local h={}
   for i,v in ipairs(r[3]) do
    local k=v[1];local q=sk[k]
    if q and sl[k]==nil then
     if q[3]>=64 then sl[k]=64 else
      sl[k]=false
      h[#h+1]=function()
       local ok,x=pcall(pc,q[1],"getItemDetail",q[2])
       sl[k]=ok and x and x.name==k and x.maxCount or (cf.stack or {})[k] or false
      end
     end
    end
   end
   pj(h)
   for i,v in ipairs(r[3]) do
    local k=v[1];local lim=math.min(64,(cf.stack or {})[k] or 64)
    for _,x in ipairs(ip[i][1]) do
     local l=t[x[1]]
     if l[5]==0 then lim=math.min(lim,sl[k] or (tu and sk[k][3] or 64))
     else for _,w in ipairs(j[l[5]][17]) do if w[1]==x[1] then lim=math.min(lim,w[3] or (cf.stack or {})[k] or (tu and 1 or 64));break end end end
    end
    for z=3,#v,2 do bm=math.min(bm,math.floor(lim/v[z])) end
   end
   return bm
  end
  local function takeAvailable(k,a,s,b)
   if a<=0 or s==-1 then return a end
   for i,v in ipairs(t) do
    if s~=-1 and v[1]==k and v[2]>0 then
     local n=math.min(a,v[2])
     u[#u+1]={v,n};v[2]=v[2]-n
     b[#b+1]={i,n,s};a=a-n
     if a==0 then return 0 end
    end
   end
   return a
  end
  local get
  local function output(k,r)
   local out=r[2];for _,v in ipairs(r[8] or {}) do if v[1]==k then out=out+v[2] end end;return out
  end
  local function attempt(k,a,s,b,r)
   if ac[r] then er={"cycle",k,a};return false end
   tries=tries+1
   if tries%128==0 then sleep(0) end
   if tries>math.max(4096,(cf.limit or 4096)*4) then er={"planning_limit",k,a};return false end
   ac[r]=true
    local x,y,z,w=#u,#t,#j,#b
    local ok=true
    local mc=0;local sn={}
    for _,m in ipairs(r[1]) do
     if m=="turtle" then for n,v in pairs(ts) do if not sn[n] and not qt[n] and not rr[n] and (v[1] or lk[n]) and os.epoch("utc")-v[2]<5000 then sn[n]=true;mc=mc+1 end end
     else for n,g in pairs(mn) do for _,v in ipairs(g) do
      local ok=mt(m,n,v) and on(v) and (#r[3]==0 or v[1]) and (#r[4]==0 or v[3]) and (fl(k) and v[4] or not fl(k) and v[2]);for _,n in ipairs(v) do if n and (qt[n] or sn[n]) then ok=false end end
      if ok then mc=mc+1;for _,n in ipairs(v) do if n then sn[n]=true end end end
     end end end
    end
    local out=r[2];for _,v in ipairs(r[8] or {}) do if v[1]==k then out=out+v[2] end end
    local ct=math.ceil(a/out);local bm=1
    if mc==0 then ok=false;er={"machines",k,r[1]} end
    local tu=#r[1]==1 and r[1][1]=="turtle"
    local ip,fp,demands={},{},{}
    local function reserve(name,amount,slot,q)
     local left=takeAvailable(name,amount,slot,q)
     if left>0 then demands[#demands+1]={name,left,slot,q,#demands+1,#(db[name] or {})} end
    end
    if ok then
     for i,v in ipairs(r[3]) do
      local n=0;for z=3,#v,2 do n=n+v[z] end
      local q={};ip[i]={q,1};reserve(v[1],n*ct,-2,q)
     end
     for i,v in ipairs(r[4]) do local q={};fp[i]={q,1};reserve("~"..v[1],v[2]*ct,0,q) end
     table.sort(demands,function(a,b)return a[6]<b[6] or a[6]==b[6] and a[5]<b[5] end)
     for _,d in ipairs(demands) do if not get(d[1],d[2],d[3],d[4]) then ok=false;break end end
    end
    if ok then
     bm=tb(r,ip)
     if not tu then
      local best=0
      for n,g in pairs(mn) do for _,v in ipairs(g) do
       for _,m in ipairs(r[1]) do if mt(m,n,v) and on(v) then
        best=math.max(best,extras.machineBatch(r,k,v,bm));break
       end end
      end end
      bm=best
     end
     if bm<1 then ok=false;er={"machine_capacity",k,a,r[1]} end
    end
    local function take(p,n,s,h)
     while n>0 do
      local x=p[1][p[2]];local q=math.min(n,x[2]);h[#h+1]={x[1],q,s};n=n-q;x[2]=x[2]-q
      if x[2]==0 then p[2]=p[2]+1 end
     end
    end
    while ok and ct>0 do
     local bc=math.min(bm,ct);ct=ct-bc
     local h={}
     for i,v in ipairs(r[3]) do for z=2,#v,2 do take(ip[i],v[z+1]*bc,v[z],h) end end
     for i,v in ipairs(r[4]) do take(fp[i],v[2]*bc,0,h) end
     local d={}
     for _,v in ipairs(h) do local n=t[v[1]][5];if n>0 then d[n]=true end end
     local id=#j+1
     if id>(cf.limit or 4096) then ok=false;er={"planning_limit",k,a};break end
     t[#t+1]={k,r[2]*bc,r[2]*bc,{},id}
     local ji={r,#t,h,d,0};j[id]=ji;ji[12]=bc;ji[25]=bm;ji[17]={{#t,r[5],r[6]}}
     for _,v in ipairs(r[8] or {}) do
      t[#t+1]={v[1],v[2]*bc,v[2]*bc,{},id};ji[17][#ji[17]+1]={#t,v[3],v[4]}
     end
     for _,v in ipairs(ji[17]) do if a>0 and t[v[1]][1]==k then
      local z=t[v[1]];local n=math.min(a,z[2]);u[#u+1]={z,n};z[2]=z[2]-n;b[#b+1]={v[1],n,s};a=a-n
     end end
    end
    ac[r]=nil
    if ok then assert(a==0);return true end
    rb(x,y,z);for i=#b,w+1,-1 do b[i]=nil end
    return false
  end
  get=function(k,a,s,b)
   a=takeAvailable(k,a,s,b);if a==0 then return true end
   if not db[k] or #db[k]==0 then er={"ingredients",k,a};return false end
   if depth>=64 then er={"dependency_depth",k,a};return false end
   depth=depth+1
   local choices=db[k]

   for _,r in ipairs(choices) do
    if attempt(k,a,s,b,r) then depth=depth-1;return true end
   end
   local firstError=er


   if #choices>1 then
    for _,r in ipairs(choices) do
     if not ac[r] and tries<=math.max(4096,(cf.limit or 4096)*4) then
      local out=output(k,r);local lo,hi=0,math.ceil(a/out)-1
      local x,y,z,w=#u,#t,#j,#b
      while lo<hi and tries<=math.max(4096,(cf.limit or 4096)*4) do
       local mid=math.floor((lo+hi+1)/2)
       if attempt(k,mid*out,s,b,r) then
        lo=mid;rb(x,y,z);for i=#b,w+1,-1 do b[i]=nil end
       else hi=mid-1 end
      end
      if lo>0 and attempt(k,lo*out,s,b,r) then
       ac[r]=true
       local ok=get(k,a-lo*out,s,b)
       ac[r]=nil
       if ok then depth=depth-1;return true end
       rb(x,y,z);for i=#b,w+1,-1 do b[i]=nil end
      end
     end
    end
   end
   if tries>math.max(4096,(cf.limit or 4096)*4) then er={"planning_limit",k,a} else er=firstError end
   depth=depth-1
   return false
  end
  local b={}
  local stockCount=#t
  local ok=get(k,a,-1,b)
  if not ok then
   local detail=er or {"recipe",k,a}
   if preview then rb(0,stockCount,0);return partialPlan(k,a,t,detail) end
   return nil,detail
  end
  t,j=group(t,j)
  local summary
  do
   summary=planSummary(k,a,t,j)
   if expected and summary.token~=expected then return nil,{"plan_changed",k,a} end
  end
  local ok,e=cap(t,j,ss,preview);if not ok then
   if preview then summary.ready=false;summary.token=nil;summary.detail=e;return summary end
   return nil,e
  end
  if preview then return summary end
  for _,v in ipairs(t) do
   if v[5]==0 then local p=v[4][1];p[3]=v[3]-v[2];rv(v[1],p,p[3]) end
  end
  local q={}
  for i,v in ipairs(j) do
   if not next(v[4]) then q[#q+1]=i end
   for d in pairs(v[4]) do
    local x=j[d];x[11]=x[11] or {};x[11][#x[11]+1]=i
   end
  end
  local order={t,j,#j,q,false,false,{}};order[18]=summary.rows;return order
 end
 local terminalBoxes={}
 local function isBox(n)
  if extras.ioEndpoint(n) then return true end
  for _,v in pairs(terminalBoxes) do if v==n then return true end end
  return false
 end
 local function add(k,v)
  for _,n in ipairs(v) do if n and (st[n] or isBox(n)) then return end end
  mn[k]=mn[k] or {}
  mn[k][#mn[k]+1]=v
 end
 local function rf()
 extras.observe();mn={}
 local ex={}
 for _,g in pairs(cf.machines or {}) do for _,v in ipairs(g) do for _,n in ipairs(v) do if n then ex[n]=true end end end end
 for k,g in pairs(cf.machines or {}) do for _,v in ipairs(g) do add(k,v) end end
 for _,n in ipairs(peripheral.getNames()) do
  local k=n:gsub("_%d+$","")
  if k~=n and n~=tn and not st[n] and not isBox(n) and not ex[n] and not (cf.machines or {})[k] and not (cf.machines or {})[k:match("[^:]+$")] then
   if peripheral.hasType(n,"inventory") or peripheral.hasType(n,"fluid_storage") then
    local i=peripheral.hasType(n,"inventory") and n or false
    local f=peripheral.hasType(n,"fluid_storage") and n or false
    add(k,{i,i,f,f})
   end
  end
 end
 end
 rf()
 local function cand(r)
  local t={}
  for _,k in ipairs(r[1]) do
   if k=="turtle" then
    for n,v in pairs(ts) do if v[1] and not rr[n] and os.epoch("utc")-v[2]<5000 then t[#t+1]={n,n,false,false,n} end end
   else
    for n,g in pairs(mn) do for _,v in ipairs(g) do if mt(k,n,v) and on(v) then t[#t+1]=v end end end
   end
  end
  return t
 end
 local function mv(h,pa)
  local p,er,ms={},{},{}
  for i,x in ipairs(h) do p[#p+1]=function()
   local ok,a=pcall(function()
    if x[2]==0 then return pc(x[1],"pushFluid",x[3],x[5],(x[6]:gsub("^~",""))) end
    if x[1]==tn then return pc(x[3],"pullItems",tn,x[2],x[5],x[4]) end
    return pc(x[1],"pushItems",x[3],x[2],x[5],x[4])
   end)
   if not ok or type(a)~="number" or a<0 or a>x[5] or (not pa or pa=="fluid" and x[2]~=0) and a~=x[5] then er[#er+1]=textutils.serialiseJSON({x[1],x[2],x[3],x[4],x[5],x[6]}).." "..tostring(a) else ms[i]=a end
  end end
  pj(p);assert(not next(er),er[1]);return ms
 end
 local function clean(j,v,t)
  local r,k=j[1],t[j[2]][1]
  for _,n in ipairs(v) do if n and (lk[n] or qt[n]) then return false end end
  if v[5] then return r[5]==16 and not fl(k) and #(r[4] or {})==0 end
  if extras.machineBatch(r,k,v,j[12])<j[12] then return false end
  local il,ol
  if v[1] then il=pc(v[1],"list") end
  if v[2] then ol=v[2]==v[1] and il or pc(v[2],"list") end
  for _,x in ipairs(r[3]) do
   if not il then return false end
   for i=2,#x,2 do if keep(r,v,v[1],x[i]) or pc(v[1],"getItemLimit",x[i])<x[i+1]*j[12] then return false end end
  end
  if #r[4]>0 and not v[3] then return false end
  for _,w in ipairs(j[17]) do
   local s=w[2]
   if s==0 then
    if not v[4] then return false end
    if v[3]==v[4] then for _,x in ipairs(r[4]) do if "~"..x[1]==t[w[1]][1] then return false end end end
   elseif not ol or keep(r,v,v[2],s) or pc(v[2],"getItemLimit",s)<1 then return false end
  end
  local h,ss,us,vis,fluidCleanup={},{},{},{},{}
  for i,n in ipairs(v) do if n and not vis[n..(i<=2 and "i" or "f")] then
   vis[n..(i<=2 and "i" or "f")]=true
   if i<=2 then
    for s,x in pairs(i==1 and il or ol) do if not keep(r,v,n,s) then
     local a=x.count;local d=pc(n,"getItemDetail",s);local lim=d and d.maxCount or 1
     for _,dn in ipairs(it) do if allow(dn,x.name,true) then
      if not ss[dn] then ss[dn]={pc(dn,"list"),pc(dn,"size")} end
      local b=ss[dn]
      for z=1,b[2] do
       local y=ky(dn,z,x.name);local old=b[1][z]
       if not sp[y] and not rs[y] and (not us[y] or us[y][1]==x.name and not x.nbt) and (not old or old.name==x.name and not old.nbt and not x.nbt) then
        local q=math.min(a,math.max(0,math.min(lim,pc(dn,"getItemLimit",z))-(old and old.count or 0)-(us[y] and us[y][2] or 0)));if q>0 then h[#h+1]={n,s,dn,z,q,x.name};us[y]={x.name,(us[y] and us[y][2] or 0)+q};a=a-q end
       end
       if a==0 then break end
      end
      if a==0 then break end
     end end
     if a>0 then return false end
    end end
   else
    for k,a in pairs(tm(n)) do fluidCleanup[#fluidCleanup+1]={n,k,a} end
   end
  end end
  if #h>0 then
   if not fs.exists("active") then local f=assert(fs.open("active","w"));f.close() end
   for _,n in ipairs(v) do if n then lk[n]=j end end
   local ok,e=pcall(mv,h)
   for _,n in ipairs(v) do if n then lk[n]=nil;if not ok then qt[n]="machine" end end end
   if not ok then lg(e);wr("quarantine.json",qt);return false end
  end
  if #fluidCleanup>0 then
   if not fs.exists("active") then local f=assert(fs.open("active","w"));f.close() end
   for _,n in ipairs(v) do if n then lk[n]=j end end
   local success,done=pcall(function()
    for _,entry in ipairs(fluidCleanup) do
     local source,k,left=entry[1],entry[2],entry[3]
     local targets={}
     for _,dn in ipairs(ft) do if allow(dn,"~"..k,true) then
      local b=tm(dn);local compatible=true
      for f in pairs(b) do if f~=k then compatible=false end end
      for y in pairs(sp) do if y:sub(1,#dn+3)==dn.."\0".."0\0" then compatible=false;break end end
      if compatible then targets[#targets+1]={dn,b[k] or 0} end
     end end
     table.sort(targets,function(a,b)
      if (a[2]>0)~=(b[2]>0) then return a[2]>0 end
      local pa,pb=(pol.fluidContainers[a[1]] or {}).priority or 0,(pol.fluidContainers[b[1]] or {}).priority or 0
      if pa~=pb then return pa>pb end;return a[1]<b[1]
     end)
     for _,d in ipairs(targets) do
      local capacity=extras.capacity(d[1],k)
      local amount=capacity and math.min(left,math.max(0,capacity-d[2])) or left
      if amount>0 then
       local moved=pc(source,"pushFluid",d[1],amount,k)
       assert(type(moved)=="number" and moved>=0 and moved<=amount,"Invalid fluid transfer result")
       left=left-moved
      end
      if left==0 then break end
     end
     if left>0 then return false end
    end
    return true
   end)
   for _,n in ipairs(v) do if n then lk[n]=nil;if not success then qt[n]="machine" end end end
   if not success then lg(done);wr("quarantine.json",qt);return false end
   if not done then return false end
  end
  return true
 end
 local function send(o,j,ph,h,n)
  sn=sn+1
  ce=math.max(ce,os.epoch("utc"))
  local id=ce..":"..sn
  j[9]=id;j[14]=ph;j[15]=h;j[10]=nil;j[18]=nil;j[16]=n or o[8]
  tx[id]=j
  local w={}
  for _,x in ipairs(h) do w[#w+1]={x[1],x[2],x[3],x[4],x[5],x[6]};tr(w[#w]) end
  local z={ph,n or o[8],id,w}
  if ph=="b" then
   local r=j[1];local l=o[1][j[2]];z[5],z[6],z[7],z[8],z[9]=l[1],l[3],r[5],j[12],j[17][1][4]
   for _,p in ipairs(z[9]) do tr({z[2],z[7],p[1],p[2],p[3],z[5]}) end
  end
  j[19]=os.epoch("utc")
  if ph=="b" then z[10]=se[z[2]];j[20]=z;m.transmit(1821,1820,z)
  else j[20]=nil;cm[#cm+1]={id,h,ph=="i" or ph=="o" and "fluid"};os.queueEvent("transfer") end
 end
 local function worker()
  while true do
   if #cm==0 then os.pullEvent("transfer") end
   if #cm>0 then
    local x=table.remove(cm,1);local ok,e=pcall(mv,x[2],x[3]);aq[#aq+1]={x[1],ok,e};os.queueEvent("schedule")
   end
  end
 end
 local function lane(x)return x[4]==0 and x[6] or x[4] end
 local function feed(o,j,nt)
  if nt<(j[23] or 0) then return false end
  local g,all=j[12],j[24];j[24]=nil
  if not all then for k,l in pairs(j[22]) do if type(k)=="string" then g=math.min(g,math.floor(l[2]/l[1])) end end end
  local h,us={},{}
  for _,f in ipairs({false,true}) do
   for _,x in ipairs(j[21]) do if x[5]>0 and (x[4]==0)==f then
    local k=lane(x);local l=j[22][k];local a=math.min(x[5],(f and j[12] or g)*l[1]-l[2]-(us[k] or 0))
    if a>0 then h[#h+1]={x[1],x[2],x[3],x[4],a,x[6],x[7],x};us[k]=(us[k] or 0)+a end
   end end
   if #h>0 and not all then break end
  end
  if #h>0 then j[23]=nt+100;send(o,j,"i",h);return true end
  return false
 end
 local function start(o,j,v)
  local r,t=j[1],o[1]
  if not o[9] then local f=assert(fs.open("active","w"));f.close();o[9]=true end
  for _,n in ipairs(v) do if n then lk[n]=j end end
  j[5],j[6],j[7]=1,v,os.epoch("utc")
  local h,us={},{}
  for _,x in ipairs(j[3]) do
   local l,a,s=t[x[1]],x[2],x[3]
   for _,p in ipairs(l[4]) do
    local n=math.min(a,p[3]-(us[p] or 0))
    if n>0 then
     us[p]=(us[p] or 0)+n
     h[#h+1]={p[1],p[2],s==0 and v[3] or v[1],s,n,l[1],p}
     a=a-n
    end
    if a==0 then break end
   end
   assert(a==0)
  end
  for p,n in pairs(us) do p[3]=p[3]-n end
  if v[5] then ts[v[5]][1]=false;send(o,j,"b",h,v[5])
  else
   j[21],j[22]=h,{}
   for _,x in ipairs(h) do local k=lane(x);local l=j[22][k] or {0,0};l[1]=l[1]+x[5];j[22][k]=l end
   local fa=0;for k,l in pairs(j[22]) do if type(k)=="string" then fa=fa+l[1] end;l[1]=l[1]/j[12] end
   j[24]=fa>0 and (extras.capacity(v[3]) or 0)>=fa
   feed(o,j,j[7])
  end
 end
 local function poll(o,j)
  local r,v,l=j[1],j[6],o[1][j[2]]
  local k,s=l[1],r[5]
  local nt=os.epoch("utc")
  if j[9] and not j[10] then
   if j[20] and nt-j[19]>=2000 then
    j[19]=nt;m.transmit(1821,1820,j[20])
   end
   if j[20] and nt-j[7]>(cf.workerTimeout or 300)*1000 and (not ts[j[16]] or nt-ts[j[16]][2]>5000 or ts[j[16]][3]) then
    j[10]=0;j[18]="worker timeout "..k.." "..tostring(j[16])
   else return end
  end
  if j[9] then
   tx[j[9]]=nil;j[9]=nil
   assert(j[10]==1,j[18])
   if j[14]=="i" then
    for i,x in ipairs(j[15]) do
     local a=j[18][i];local l=j[22][lane(x)]
     x[8][5]=x[8][5]-a;l[2]=l[2]+a;rv(x[6],x[7],-a)
     if a>0 then j[7]=nt;j[23]=0 end
    end
   else j[7]=nt end
   if j[14]=="b" then for _,x in ipairs(j[15]) do rv(x[6],x[7],-x[5]) end end
   if j[14]=="o" then
    local short={}
    for i,x in ipairs(j[15]) do
     local w,p=x[7],x[8];local l=o[1][w[1]];local moved=j[18][i]
     if moved>0 then local q={p[1],p[2],moved};un(l[1],q);p[3]=p[3]-moved;l[4][#l[4]+1]=q;rv(l[1],q,moved) end
     if moved<x[5] then short[#short+1]={w,p,l[1]} end
    end
    for _,v in ipairs(short) do if v[2][3]>0 then extras.redirectFluid(o,v[1],v[2],v[3]) end end
   elseif j[14]=="b" then
    for _,w in ipairs(j[17]) do local l=o[1][w[1]];for _,p in ipairs(w[4]) do un(l[1],p);l[4][#l[4]+1]=p;rv(l[1],p,p[3]) end;w[4]={} end
   end
  end
  local h,il,ft,done={},{},nil,true
  if not v[5] then
   il=v[2] and pc(v[2],"list") or {}
   ft=v[4] and tm(v[4]) or {}
   local used={}
   for _,w in ipairs(j[17]) do
    local l,s=o[1][w[1]],w[2];local k=l[1];local a=0
    for _,p in ipairs(w[4]) do a=a+p[3] end
    if a>0 then
     done=false
     local src,q={},0
     local function add(z,n)
      n=n-(used[z..k] or 0);if n>0 then src[#src+1]={z,n};q=q+n end
     end
     if s==0 then add(0,ft[k:sub(2)] or 0) else
      local x=il[s];if x and x.name==k then add(s,x.count) end
      for z,x in pairs(il) do if z~=s and x.name==k and not keep(r,v,v[2],z) then
       local ok=true
       for _,y in ipairs(j[17]) do if y~=w and y[2]==z then ok=false end end
       if v[1]==v[2] then for _,y in ipairs(r[3]) do if y[1]==k then for i=2,#y,2 do if y[i]==z then ok=false end end end end end
       if ok then add(z,x.count) end
      end end
     end
     if w[5]~=q then w[5]=q;w[7]=nt;j[7]=nt end
     if not w[6] then w[6]=s==0 and (extras.capacity(v[4],k:sub(2)) or 1) or math.min(w[3] or 1,pc(v[2],"getItemLimit",s)) end
     if q>=math.min(a,w[6]) or q>0 and nt-(w[7] or nt)>=250 then
      local i=1
      for _,p in ipairs(w[4]) do
       local b=p[3]
       while b>0 and src[i] do
        local z=math.min(b,src[i][2]);local sl=src[i][1]
        h[#h+1]={s==0 and v[4] or v[2],sl,p[1],p[2],z,k,w,p};b=b-z;src[i][2]=src[i][2]-z;used[sl..k]=(used[sl..k] or 0)+z
        if src[i][2]==0 then i=i+1 end
       end
       if not src[i] then break end
      end
     end
    end
   end
   if #h>0 then send(o,j,"o",h);return end
   for _,x in ipairs(j[21]) do if x[5]>0 then done=false;break end end
   if not done then
    local to=cf.machineTimeout or cf.timeout or 300
    if to>0 and nt-j[7]>to*1000 then error("no output progress "..k.." "..tostring(v[2] or v[4]),0) end
    feed(o,j,nt);return
   end
  end
  for _,n in ipairs(v) do if n then lk[n]=nil end end
  if v[5] and ts[v[5]] then ts[v[5]]={true,nt} end
  j[5]=2;o[3]=o[3]-1
 end
 local function rebuild()
  rs,sp={},{}
  for _,o in pairs(qs) do
   for _,l in ipairs(o[1]) do for _,p in ipairs(l[4]) do rv(l[1],p,p[3]) end end
   for _,j in ipairs(o[2]) do
    if j[21] then for _,x in ipairs(j[21]) do if x[5]>0 then rv(x[6],x[7],x[5]) end end
    elseif j[9] and j[14]=="b" then for _,x in ipairs(j[15]) do rv(x[6],x[7],x[5]) end end
    for _,w in ipairs(j[17]) do local k=o[1][w[1]][1];for _,p in ipairs(w[4]) do if p[3]>0 then
     local x=ky(p[1],p[2],k);local z=sp[x] or {k,0};z[2]=z[2]+p[3];sp[x]=z
    end end end
   end
  end
 end
 local ht,hq={},{}
 local function stq(k,a)
  if k:sub(1,6)=="fluid:" then k="~"..k:sub(7) end
  return pos(a) and {[k]={0,a}} or {}
 end
 local function stat(o)
  local h={}
  for _,j in ipairs(o[2]) do for _,w in ipairs(j[17]) do
   local l=o[1][w[1]];local a=l[3];local n=0
   for _,p in ipairs(w[4]) do n=n+p[3] end
   local q=h[l[1]] or {0,0};q[1]=q[1]+a-n;q[2]=q[2]+a;h[l[1]]=q
  end end
  if not o[14] and not o[10] and not next(o[7]) and o[16] then h.awaiting=o[16] end
  return h
 end
 local function task(v,o,s,e,nt)
  local h=o and stat(o) or stq(v[2],v[3]);local w=h.awaiting;h.awaiting=nil
  local x={id=v[1],item=v[2],count=v[3],state=s,createdAt=v[6],deadline=v[5],replyChannel=v[4],progress=h,awaiting=w,detail=e}
  x.status=({[0]="failed","active","completed","queued","cancelling"})[s]
  if s==0 and type(e)=="table" and e[1]=="cancelled" then x.status="cancelled" end
  if s==1 and w then x.status="awaiting" end
  x.startedAt=o and o[6] or nil;x.finishedAt=(s==0 or s==2) and nt or nil
  x.elapsedMs=o and math.max(0,nt-o[6]) or 0;x.waitMs=math.max(0,(x.startedAt or nt)-v[6]);x.ageMs=math.max(0,nt-v[6])
  if o then
   x.materials=o[18]
   local z=s==0 or s==2
   x.jobs={total=#o[2],done=#o[2]-o[3],ready=z and 0 or #o[4],running=0};x.machines={};x.runningItems={}
   if not z then for i in pairs(o[7]) do for _,w in ipairs(o[2][i][17]) do local n=o[1][w[1]][1];local left=0;for _,p in ipairs(w[4]) do left=left+p[3] end;x.runningItems[n]=(x.runningItems[n] or 0)+left end end end
   if not z then for i in pairs(o[7]) do local j=o[2][i];local v=j[6] or {};x.jobs.running=x.jobs.running+1;x.machines[#x.machines+1]={item=o[1][j[2]][1],id=v[5] or v[2] or v[4] or v[1],endpoints=v,phase=j[14],batch=j[12]} end end
   x.jobs[z and "stopped" or "pending"]=x.jobs.total-x.jobs.done-x.jobs.running-x.jobs.ready
  end
  return x
 end
 local function hist(id,b,s,h,e,x)
  if not ht[id] then hq[#hq+1]=id end
  ht[id]={b,s,h,e,x}
  while #hq>math.max(0,math.floor(tonumber(cf.statusHistory) or 128)) do ht[table.remove(hq,1)]=nil end
 end
 local function fin(id,o,ok,e)
  if not ok then
   if not o[10] then o[10]=type(e)=="table" and e or {"execution",tostring(e)};lg(id.." "..textutils.serialiseJSON(o[10])) end
   for _,j in ipairs(o[2]) do if j[9] and j[10]==nil then
    if j[20] then
     local nt=os.epoch("utc")
     if nt-j[7]<(cf.workerTimeout or 300)*1000 or ts[j[16]] and nt-ts[j[16]][2]<=5000 and not ts[j[16]][3] then
      if nt-j[19]>=2000 then j[19]=nt;m.transmit(1821,1820,j[20]) end
      return
     end
     j[10]=0
    else return end
   end end
   local ch=false
   for _,j in ipairs(o[2]) do
    if j[9] then tx[j[9]]=nil end
    if j[5]==1 then for _,n in ipairs(j[6] or {}) do if n and lk[n]==j then
     lk[n]=nil;qt[n]=j[6][5] and "turtle" or "machine";ch=true
    end end end
   end
   if ch then wr("quarantine.json",qt) end
  end
  local h=stat(o);h.awaiting=nil;local e=not ok and o[10] or nil;hist(id,o[5],ok and 2 or 0,h,e,task(o[17],o,ok and 2 or 0,e,os.epoch("utc")))
  qs[id]=nil;rebuild();if next(pin) then rg();rf() end
  m.transmit(o[5],1818,{id,ok and 2 or 0,not ok and o[10] or nil})
  if not next(qs) and not next(ds) and fs.exists("active") then fs.delete("active") end
 end
 local function restart(n,v,b)
  local z=v[4]
  if se[n]~=z then
   if se[n] and z<se[n] then return end
   se[n]=z;rr[n]={b,z}
   for id,o in pairs(qs) do
    local hit=false
    for _,j in ipairs(o[2]) do if j[9] and j[16]==n then j[10]=0;j[18]="restart "..n;hit=true end end
    if hit then o[12]=o[12] or {};o[12][n]=true;fin(id,o,false,"restart "..n) end
   end
  end
  if v[5] then
   ts[n]={v[3] and not lk[n],os.epoch("utc"),v[3]}
   if not rc and v[3] and not lk[n] and qt[n]=="turtle" then qt[n]=nil;wr("quarantine.json",qt) end
  end
 end
 local function ready()
  for n,v in pairs(rr) do
   local ok=true
   for _,o in pairs(qs) do if o[12] and o[12][n] then ok=false;break end end
   if ok then m.transmit(v[1],1820,{0,n,v[2]});rr[n]=nil end
  end
 end
 m.open(1818);m.open(1820);m.open(1778)
 local nq={}
 local pl=false
 local function rx()
  while true do local _,_,c,b,v=os.pullEvent("modem_message");nq[#nq+1]={c,b,v};os.queueEvent("schedule") end
 end
 local function reply(b,id,st,e) m.transmit(b,1818,{id,st,e}) end
 local function exp(v)return v and os.epoch("utc")>=v end
 local function reject(v,e)
  local t=task(v,nil,0,e,os.epoch("utc"));hist(v[1],v[4],0,t.progress,e,t);reply(v[4],v[1],0,e);return t
 end
 local function status(b,id)
  local o=qs[id]
  if o then m.transmit(b,1818,{id,"status",stat(o),(o[14] or o[10]) and 4 or 1,o[14] or o[10]});return end
  for i,v in ipairs(cq) do if v[1]==id then m.transmit(b,1818,{id,"status",stq(v[2],v[3]),3,i});return end end
  local h=ht[id]
  m.transmit(b,1818,{id,"status",h and h[3] or false,h and h[2] or 0,h and h[4] or (not h and {"unknown"} or nil)})
 end
 local function recipe(b,v)
  local id=v[2]
  if v[1]=="getRecipes" then m.transmit(b,1818,{id,"recipes",true,textutils.serialiseJSON(db)});return end
  if op or pl or next(qs) or #cq>0 or next(ds) then m.transmit(b,1818,{id,"recipes",false,{next(ds) and "recovery" or "busy"}});return end
  local ok,e=pcall(function()
   assert(type(v[3])=="string");local x=assert(textutils.unserialiseJSON(v[3],{parse_empty_array=false}));vd(x);rid(x,true);saveDB(x);db=x
  end)
  if not ok then lg(type(e)=="table" and textutils.serialiseJSON(e) or e) end
  m.transmit(b,1818,{id,"recipes",ok,not ok and (type(e)=="table" and e or {"invalid_or_write"}) or nil})
 end
 local function admit()
  for i=#cq,1,-1 do local v=cq[i];if exp(v[5]) then table.remove(cq,i);reject(v,{"cancelled","deadline"}) end end
  if next(ds) then for _,v in ipairs(cq) do reject(v,{"recovery"}) end;cq={};return end
  local n=0;for _ in pairs(qs) do n=n+1 end
  if not op and not pl and #cq>0 and n<math.max(1,cf.maxQueues or 4) then
   local old=textutils.serialiseJSON({bk.full,bk.missing})
   local ok,e=pcall(function()local d,c=bk.refresh(false);if d and c then vd(d);db=d end end)
   if old~=textutils.serialiseJSON({bk.full,bk.missing}) then os.queueEvent("recipe_storage") end
   if not ok then lg(e);for _,v in ipairs(cq) do reject(v,{"recipe_storage"}) end;cq={};return end
  end
  if #bk.missing>0 then for _,v in ipairs(cq) do reject(v,{"recipe_missing",bk.missing}) end;cq={};return end
  while not next(ds) and not op and not pl and #cq>0 and n<math.max(1,cf.maxQueues or 4) do
   local v=table.remove(cq,1);local id,k,a,b=table.unpack(v)
   pl=true;local ok,o,e=pcall(function() rg();rf();return plan(k,a,false,v[7]) end);pl=false
   if ok and o and exp(v[5]) then rebuild();reject(v,{"cancelled","deadline"})
   elseif ok and o then o[5],o[6],o[15],o[17]=b,os.epoch("utc"),v[5],v;qs[id]=o;n=n+1;reply(b,id,1,#o[2])
   else rebuild();local z=ok and e or {"planning",tostring(o)};lg(id.." "..textutils.serialiseJSON(z));reject(v,z) end
  end
 end
 local function submit(b,v)
  sn=sn+1;local id=type(v[3])=="string" and v[3] or os.epoch("utc")..":"..sn
  local nt=os.epoch("utc");local o=qs[id]
  if o then
   if o[5]~=b then reply(b,id,0,{"id"});return false,{"id"} end
   reply(b,id,o[14] and 4 or 1,o[14] or #o[2]);return true,task(o[17],o,(o[14] or o[10]) and 4 or 1,o[14] or o[10],nt)
  end
  for i,x in ipairs(cq) do if x[1]==id then
   if x[4]~=b then reply(b,id,0,{"id"});return false,{"id"} end
   reply(b,id,3,i);local t=task(x,nil,3,nil,nt);t.position=i;return true,t
  end end
  local h=ht[id];if h then if h[1]~=b then reply(b,id,0,{"id"});return false,{"id"} end;reply(b,id,h[2],h[4]);return true,h[5] end
  local d=type(v[4])=="number" and v[4] or nil
  local q={id,v[1],v[2],b,d,nt,v[5]}
  if exp(d) then return true,reject(q,{"cancelled","deadline"})
  elseif next(ds) then return true,reject(q,{"recovery"})
  elseif not pos(v[2]) then return true,reject(q,{"count",v[2]})
  elseif #bk.missing>0 then return true,reject(q,{"recipe_missing",bk.missing})
  elseif #cq>=(cf.maxPending or 128) then return true,reject(q,{"queue_full"}) end
  cq[#cq+1]=q;reply(b,id,3,#cq);local t=task(q,nil,3,nil,nt);t.position=#cq;return true,t
 end
 local function held(n)
  local p=n.."\0";for _,g in ipairs({rs,sp}) do for k in pairs(g) do if k:sub(1,#p)==p then return true end end end
  return false
 end
 local function nc(h)
  local function eq(a,b)
   if type(a)~=type(b) then return false end
   if type(a)~="table" then return a==b end
   for k,v in pairs(a) do if not eq(v,b[k]) then return false end end
   for k in pairs(b) do if a[k]==nil then return false end end
   return true
  end
  for _,g in ipairs({"itemContainers","fluidContainers"}) do
   for k,v in pairs(h[g] or {}) do
    local n=type(k)=="string" and k or type(v)=="string" and v
    if n and (lk[n] or isBox(n)) and (v==true or type(v)=="table" and v.enabled~=false or type(v)=="string") then return false,{"reserved",n} end
   end
  end
  for _,g in ipairs({"cap","keep"}) do
   local a,b=cf[g] or {},h[g] or {};local z={};for k in pairs(a) do z[k]=true end;for k in pairs(b) do z[k]=true end
   for n in pairs(z) do if not eq(a[n],b[n]) and (lk[n] or g=="cap" and held(n) and (not b[n] or a[n] and b[n]<a[n])) then return false,{"reserved",n} end end
  end
  local oc=cf;cf=h;local ok,e=pcall(function()rg();rf();wr("network.json",h) end)
  if not ok then cf=oc;rg();rf();error(e,0) end
  os.queueEvent("recipe_storage");return true
 end

 local function withdraw(k,count,dest,target)
  if type(k)~="string" or k=="" or fl(k) or k:sub(1,6)=="fluid:" or not pos(count) or count>2147483647 or type(dest)~="string" or dest=="" then return false,{"invalid"} end
  if next(ds) then return false,{"recovery"} end
  if op then return false,{"training"} end
  rg();rf()
  if not peripheral.hasType(dest,"inventory") then return false,{"tbox_missing",dest} end
  if st[dest] or qt[dest] or lk[dest] or held(dest) or dest==tn or extras.importEndpoint(dest) then return false,{"tbox_reserved",dest} end
  if not isBox(dest) then for _,g in pairs(cf.machines or {}) do for _,v in ipairs(g) do for _,n in ipairs(v) do if n==dest then return false,{"tbox_reserved",dest} end end end end end
  for name,g in pairs(mn) do for _,v in ipairs(g) do
   local found=false;for _,n in ipairs(v) do if n==dest then found=true end end
   if found then for _,recipes in pairs(db) do for _,r in ipairs(recipes) do for _,machine in ipairs(r[1]) do if mt(machine,name,v) then return false,{"tbox_reserved",dest} end end end end end
  end end
  local ok,dl=pcall(pc,dest,"list");if not ok or type(dl)~="table" then return false,{"tbox_missing",dest} end
  if target then local have=0;for _,v in pairs(dl) do if v.name==k then have=have+v.count end end;count=math.min(count,math.max(0,target-have));if count==0 then return true,{requested=0,moved=0} end end
  local ok,size=pcall(pc,dest,"size");if not ok or not pos(size) then return false,{"tbox_missing",dest} end
  local slots,checks={},{}
  for i=1,size do
   local v=dl[i]
   if not v or v.name==k then slots[#slots+1]={slot=i,old=v,count=v and v.count or 0} end
  end
  if #slots==0 then return true,{requested=count,moved=0,reason="tbox_full"} end
  local function batch(jobs)
   for i=1,#jobs,32 do local q={};for z=i,math.min(i+31,#jobs) do q[#q+1]=jobs[z] end;pj(q) end
  end


  for _,d in ipairs(slots) do checks[#checks+1]=function()
   local ok,n=pcall(pc,dest,"getItemLimit",d.slot);d.limit=ok and type(n)=="number" and math.max(0,n) or 0
   if d.old and d.limit>d.count then
    local ok,v=pcall(pc,dest,"getItemDetail",d.slot)
    if ok and v and v.name==k and type(v.maxCount)=="number" then d.limit=math.min(d.limit,v.maxCount) else d.limit=d.count end
   end
  end end
  batch(checks)
  local open={};for _,d in ipairs(slots) do if d.limit>d.count then open[#open+1]=d end end
  if #open==0 then return true,{requested=count,moved=0,reason="tbox_full"} end
  table.sort(open,function(a,b) if (a.old~=nil)~=(b.old~=nil) then return a.old~=nil end;return a.slot<b.slot end)
  local sources,scans={},{};local ih=inflight()
  for _,n in ipairs(si) do if n~=dest and not lk[n] and allow(n,k,false) then scans[#scans+1]=function()
   local ok,l=pcall(pc,n,"list");if not ok then return end
   for i,v in pairs(l) do if v.name==k then
    local a=avail(k,n,i,v.count,ih)
    if a>0 then sources[#sources+1]={name=n,slot=i,left=a,nbt=v.nbt,stack=v.count} end
   end end
  end end end
  batch(scans)
  if #sources==0 then return true,{requested=count,moved=0,reason="not_in_stock"} end
  local ranks={};for i,n in ipairs(si) do ranks[n]=i end
  table.sort(sources,function(a,b)if a.name==b.name then return a.slot<b.slot end;return ranks[a.name]<ranks[b.name] end)


  local details={};for _,src in ipairs(sources) do details[#details+1]=function()
   local ok,v=pcall(pc,src.name,"getItemDetail",src.slot)
   if ok and v and v.name==k and v.nbt==src.nbt and type(v.maxCount)=="number" then src.limit=v.maxCount else src.limit=0 end
  end end
  batch(details)


  local jobs,remaining={},count
  for _,d in ipairs(open) do
   for _,src in ipairs(sources) do
    if remaining<=0 then break end
    if src.left>0 and src.limit>0 and (not d.old and not d.assigned or (d.old or d.assigned).nbt==src.nbt) then
     local n=math.min(src.left,remaining,math.max(0,math.min(d.limit,src.limit)-d.count))
     if n>0 then
      d.assigned=d.assigned or {nbt=src.nbt};d.count=d.count+n;src.left=src.left-n;remaining=remaining-n
      jobs[#jobs+1]={src.name,src.slot,d.slot,n}
     end
    end
    if d.count>=d.limit then break end
   end
   if remaining<=0 then break end
  end
  local moved,errors=0,0;local work={}
  for _,j in ipairs(jobs) do work[#work+1]=function()
   local ok,n=pcall(pc,j[1],"pushItems",dest,j[2],j[4],j[3])
   if ok and type(n)=="number" and n>=0 and n<=j[4] then moved=moved+n else errors=errors+1 end
  end end
  batch(work)
  local reason
  if moved<count then reason=errors>0 and "transfer_error" or (#jobs==0 and "no_compatible_space" or "partial") end
  return true,{requested=count,moved=moved,reason=reason,errors=errors}
 end
 function extras.ioSave(data)
  local ok,e=pcall(wr,"automation-io.json",data)
  if not ok then return false,{"invalid_or_write",tostring(e)} end
  extras.io=data;rf();return true
 end
 function extras.ioCopy()
  return textutils.unserialiseJSON(textutils.serialiseJSON(extras.io),{parse_empty_array=false})
 end
 function extras.ioValid(n)
  return type(n)=="string" and n:find(":",1,true) and peripheral.hasType(n,"inventory") and n~=tn and not st[n] and not qt[n] and not lk[n] and not held(n)
 end
 function extras.ioAPI(a,id,x,y)
  if a=="automation.export" then
   if type(id)~="string" or not id:match("^[%w_.%-]+:[%w_./%-]+$") then return false,{"invalid"} end
   if x==nil then
    local result={};for n,r in pairs(extras.io.exports) do if r[id] then result[n]=r[id] end end;return true,result
   end
   if type(x)~="string" or type(y)~="number" or y<0 or y>2147483647 or y%1~=0 then return false,{"invalid"} end
   if y>0 then
    if not extras.ioValid(x) then return false,{"invalid","Select a non-storage inventory"} end
    if extras.importEndpoint(x) then return false,{"invalid","Disable INP first"} end
   end
   if op or pl or (y>0 and not extras.exportEndpoint(x) and (next(qs) or #cq>0 or next(lk))) then return false,{"busy"} end
   local data=extras.ioCopy();local r=data.exports[x] or {};r[id]=y>0 and y or nil;data.exports[x]=next(r) and r or nil
   local ok,e=extras.ioSave(data);if not ok then return false,e end;return true,{target=y,dest=x}
  elseif a=="automation.import" then
   if type(id)~="string" or not id:find(":",1,true) then return false,{"invalid"} end
   if x==nil then return true,extras.io.imports[id] or {enabled=false,mode="whitelist",partition={}} end
   if type(x)~="table" or type(x.enabled)~="boolean" or (x.mode~="whitelist" and x.mode~="blacklist") or type(x.partition)~="table" then return false,{"invalid"} end
   if x.enabled then
    if not extras.ioValid(id) or extras.exportEndpoint(id) then return false,{"invalid","Select an external inventory without export rules"} end
    for _,n in pairs(terminalBoxes) do if n==id then return false,{"invalid","TBOX cannot be an importer"} end end
   end
   if op or pl or (x.enabled and not extras.importEndpoint(id) and (next(qs) or #cq>0 or next(lk))) then return false,{"busy"} end
   local seen,list={},{};for _,k in ipairs(arr(x.partition)) do if type(k)~="string" or #k>256 or not k:match("^[%w_.%-]+:[%w_./%-]+$") or seen[k] then return false,{"invalid"} end;seen[k]=true;list[#list+1]=k end
   local data=extras.ioCopy();data.imports[id]={enabled=x.enabled,mode=x.mode,partition=list}
   local ok,e=extras.ioSave(data);if not ok then return false,e end;return true,data.imports[id] or {enabled=false,mode=x.mode,partition=list}
  end
  return false,{"command"}
 end
 function extras.importItems(src,policy)
  if not extras.ioValid(src) then return 0 end
  local listed={};for _,k in ipairs(policy.partition or {}) do listed[k]=true end
  local source=pc(src,"list");local rows={};for sl,v in pairs(source) do
   if v.count>0 and ((policy.mode=="whitelist" and listed[v.name]) or (policy.mode=="blacklist" and not listed[v.name])) then rows[#rows+1]={slot=sl,name=v.name,count=v.count,nbt=v.nbt} end
  end
  if #rows==0 then return 0 end
  table.sort(rows,function(a,b)return a.slot<b.slot end)
  local dests={};local scans={};local ih=inflight()
  for _,n in ipairs(it) do if n~=src and not lk[n] and not qt[n] and not isBox(n) then
   local d={name=n};dests[#dests+1]=d;scans[#scans+1]=function() local ok,l,size=pcall(function()return pc(n,"list"),pc(n,"size") end);if ok and type(l)=="table" and type(size)=="number" then d.list=l;d.size=size end end
  end end
  local function batch(h) for i=1,#h,32 do local p={};for j=i,math.min(i+31,#h) do p[#p+1]=h[j] end;pj(p) end end
  batch(scans)
  local jobs={}
  for _,v in ipairs(rows) do
   if #jobs>=128 then break end
   local ok,detail=pcall(pc,src,"getItemDetail",v.slot)
   if ok and detail and detail.name==v.name and detail.nbt==v.nbt and type(detail.maxCount)=="number" then
    local left=math.min(v.count,detail.count or v.count)
    for _,d in ipairs(dests) do if d.list and allow(d.name,v.name,true) then
     for pass=1,2 do
      for sl=1,d.size do
       if left<=0 or #jobs>=128 then break end
       local old=d.list[sl];local key=ky(d.name,sl,v.name)
       if not rs[key] and not sp[key] and not ih[key] and ((pass==1 and old and old.name==v.name and old.nbt==v.nbt and old.count<detail.maxCount) or (pass==2 and not old)) then
        local ok,lim=pcall(pc,d.name,"getItemLimit",sl)
        if ok and type(lim)=="number" then
         local count=old and old.count or 0;local amount=math.min(left,math.max(0,math.min(lim,detail.maxCount)-count))
         if amount>0 then jobs[#jobs+1]={v.slot,d.name,sl,amount};d.list[sl]={name=v.name,nbt=v.nbt,count=count+amount};left=left-amount end
        end
       end
      end
      if left<=0 or #jobs>=128 then break end
     end
    end;if left<=0 or #jobs>=128 then break end end
   end
  end
  local moved=0;local work={};for _,j in ipairs(jobs) do work[#work+1]=function()
   local ok,n=pcall(pc,src,"pushItems",j[2],j[1],j[4],j[3]);if ok and type(n)=="number" and n>=0 and n<=j[4] then moved=moved+n end
  end end;batch(work);return moved
 end
 function extras.ioTick()
  if op or pl or next(ds) or os.clock()<(extras.ioNext or 0) then return end
  extras.ioNext=os.clock()+0.5
  local rules={};for n,r in pairs(extras.io.imports) do if r.enabled then rules[#rules+1]={n=n,policy=r,key="i:"..n} end end
  for n,items in pairs(extras.io.exports) do for k,v in pairs(items) do rules[#rules+1]={n=n,item=k,target=v,key="e:"..n..":"..k} end end
  if #rules==0 then return end
  table.sort(rules,function(a,b)return a.key<b.key end);local i=(extras.ioCursor or 0)%#rules+1;extras.ioCursor=i;local r=rules[i]
  if not extras.ioValid(r.n) then return end
  pl=true
  local ok,e=pcall(function()
   rg()
   if r.policy then extras.importItems(r.n,r.policy) else
    local count=0;for _,v in pairs(pc(r.n,"list")) do if v.name==r.item then count=count+v.count end end
    if count<r.target then withdraw(r.item,r.target-count,r.n,r.target) end
   end
  end)
  pl=false
  if not ok and os.clock()>=(extras.ioLog or 0) then extras.ioLog=os.clock()+30;lg("Automation: "..tostring(e)) end
 end
 local function api(v,b)
  local a,id,x,y=v[3],v[4],v[5],v[6]
  local nt=os.epoch("utc")
  local function one(id)
   local o=qs[id];if o then return task(o[17],o,(o[14] or o[10]) and 4 or 1,o[14] or o[10],nt) end
   for i,q in ipairs(cq) do if q[1]==id then local t=task(q,nil,3,nil,nt);t.position=i;return t end end
   return ht[id] and ht[id][5]
  end
  if a=="tasks.get" then
   if type(id)=="string" then local t=one(id);return t~=nil,t or {"unknown"} end
   local h={tasks={},active=0,queued=#cq,maxQueues=cf.maxQueues or 4,maxPending=cf.maxPending or 128,recovery=not not next(ds),training=op,now=nt,recipeStorage={locked=bk.full or #bk.missing>0,full=bk.full,missing=#bk.missing}}
   for k,o in pairs(qs) do h.active=h.active+1;h.tasks[#h.tasks+1]=one(k) end
   table.sort(h.tasks,function(a,b) return a.createdAt==b.createdAt and a.id<b.id or a.createdAt<b.createdAt end)
   for _,q in ipairs(cq) do h.tasks[#h.tasks+1]=one(q[1]) end
   if id==true then for i=#hq,1,-1 do local t=ht[hq[i]][5];if t then h.tasks[#h.tasks+1]=t end end end
   return true,h
  elseif a=="tasks.plan" then
   if type(id)~="string" or id=="" or not pos(x) then return false,{"invalid"} end
   if next(ds) then return false,{"recovery"} end
   if op then return false,{"training"} end
   if pl then return false,{"busy"} end

   pl=true
   local ok,result,detail=pcall(function()
    local d,c=bk.refresh(false);if d and c then vd(d);db=d end
    if #bk.missing>0 then return nil,{"recipe_missing",bk.missing} end
    rg();rf();return plan(id,x,true)
   end)
   pl=false
   if not ok then
    local e=type(result)=="table" and result or {"planning",tostring(result)}
    lg(textutils.serialiseJSON(e));return false,e
   end
   if not result then return true,{item=id,count=x,ready=false,rows={},detail=detail or {"recipe",id,x}} end
   return true,result
  elseif a=="tasks.submit" then
   if type(id)~="string" or id=="" or not pos(x) or type(y)~="string" or y=="" or v[7]~=nil and not pos(v[7]) or v[8]~=nil and type(v[8])~="string" then return false,{"invalid"} end
   return submit(b,{id,x,y,v[7],v[8]})
  elseif a=="tasks.cancel" then
   if type(id)~="string" then return false,{"invalid"} end
   local o=qs[id]
   if o then o[14]=o[14] or {"cancelled"};reply(o[5],id,4,o[14]);return true,one(id) end
   for i,q in ipairs(cq) do if q[1]==id then table.remove(cq,i);reject(q,{"cancelled"});return true,one(id) or task(q,nil,0,{"cancelled"},nt) end end
   local t=one(id);return t~=nil,t or {"unknown"}
  end
  if a=="automation.export" or a=="automation.import" then return extras.ioAPI(a,id,x,y) end
  if a=="storage.withdraw" then
   if pl then return false,{"busy"} end


   pl=true;local ok,success,result=pcall(withdraw,id,x,y);pl=false
   if not ok then error(success,0) end
   return success,result
  elseif a=="storage.get" then
   if next(ds) then return false,{"recovery"} end
   if op then return false,{"training"} end
   rg();local h={items={},fluids={},totalItems={},totalFluids={},storedItems={},storedFluids={},offline={},now=nt,itemUsage={used=0,capacity=0,unknown=0}};local ps={};local ih=inflight();local ti,tf={},{}
   for i,g in ipairs({it,ft}) do for _,n in ipairs(g) do ps[#ps+1]=function()
    local ok,v=pcall(function()return i==1 and pc(n,"list") or pc(n,"tanks") end)
    if not ok then h.offline[#h.offline+1]=n;if i==1 then h.itemUsage.unknown=h.itemUsage.unknown+1 end;return end
    if i==1 then
     for _,x in pairs(v) do h.itemUsage.used=h.itemUsage.used+x.count end
     local cached=extras.itemLimits[n]
     if not cached or os.clock()-cached.at>=60 then extras.capacityRequests[n]=true end
     if cached then h.itemUsage.capacity=h.itemUsage.capacity+cached.total else h.itemUsage.unknown=h.itemUsage.unknown+1 end
     local t=h.items
     for sl,x in pairs(v) do
      local a=avail(x.name,n,sl,x.count,ih)
      if a>0 then
       h.storedItems[x.name]=(h.storedItems[x.name] or 0)+a
       if allow(n,x.name,false) then t[#t+1]={name=x.name,count=a,container=n,slot=sl};ti[x.name]=(ti[x.name] or 0)+a end
      end
     end
    else
     local t,k,r=h.fluids,{},{}
     for sl,x in pairs(v) do if x.name and x.amount>0 then k[#k+1]=sl end end
     table.sort(k)
     for _,sl in ipairs(k) do
      local x=v[sl];local f=x.name;local y="~"..f
      if r[f]==nil then local q=ky(n,0,y);r[f]=(rs[q] or 0)+(ih[q] or 0) end
      local q=math.min(x.amount,r[f]);r[f]=r[f]-q;local a=x.amount-q
      if a>0 then
       h.storedFluids[f]=(h.storedFluids[f] or 0)+a
       if allow(n,y,false) then t[#t+1]={name=f,count=a,container=n,slot=sl};tf[f]=(tf[f] or 0)+a end
      end
     end
    end
   end end end
   pj(ps);for g,p in pairs(pol) do for n in pairs(p) do if not peripheral.hasType(n,g=="itemContainers" and "inventory" or "fluid_storage") then h.offline[#h.offline+1]=n end end end
   for _,t in ipairs({h.items,h.fluids}) do table.sort(t,function(a,b)return a.container==b.container and a.slot<b.slot or a.container<b.container end) end
   for i,g in ipairs({ti,tf}) do local t=i==1 and h.totalItems or h.totalFluids;for k,v in pairs(g) do t[#t+1]={name=k,count=v} end;table.sort(t,function(a,b)return a.name<b.name end) end
   return true,h
  elseif a=="recipes.storage" then
   if id==true and not op and not pl and not ch then local d,c=bk.refresh(true);if d and c then vd(d);db=d end;os.queueEvent("recipe_storage") end
   return true,bk.info()
  elseif a=="network.peripherals" then
   extras.observe();local h={};for _,n in ipairs(peripheral.getNames()) do h[#h+1]={id=n,name=nm[n] or n,added=extras.seen[n] or 0,types={peripheral.getType(n)},storage=not not st[n],itemSupport=peripheral.hasType(n,"inventory"),fluidSupport=peripheral.hasType(n,"fluid_storage"),excluded=isBox(n),importing=extras.importEndpoint(n),exporting=extras.exportEndpoint(n),quarantined=not not qt[n],busy=not not lk[n],reserved=held(n),draining=not not pin[n]} end
   table.sort(h,function(a,b)return a.added==b.added and a.id<b.id or a.added>b.added end);return true,h
  end
  if type(a)~="string" then return false,{"invalid"} end
  local d,f=a:match("^(%a+)%.(%a+)$")
  if d~="recipes" and d~="network" and d~="quarantine" then return false,{"command"} end
  local function cp(t)return textutils.unserialiseJSON(textutils.serialiseJSON(t),{parse_empty_array=false}) end
  local sec={itemContainers=true,fluidContainers=true,machines=true,cap=true,stack=true,keep=true,diskDrives=true}
  local machineLabels={}
  local function rec(k,r) return {id=r[11],name=k,machines=r[1],machineNames=extras.machineNames(r[1],machineLabels),output=r[2]} end
  local function ent(k,n,z)
   local t={id=n and k.."/"..n or k,section=k,name=n or k,value=z}
   if n and (k=="itemContainers" or k=="fluidContainers" or k=="cap" or k=="keep" or k=="diskDrives") then t.online=peripheral.isPresent(n);t.reserved=held(n);t.busy=not not lk[n] end
   return t
  end
  local function cfg()
   local t=cp(cf)
   for _,k in ipairs({"itemContainers","fluidContainers"}) do local h={};for n,z in pairs(t[k] or {}) do if (type(z)=="boolean" or type(z)=="table") and type(n)=="string" then h[n]=z elseif type(z)=="string" then h[z]=true end end;t[k]=h end
   return t
  end
  if a=="network.config" then return true,cfg() end
  if a=="network.set" and id=="maxQueues" then
   if not pos(x) or x>2147483647 then return false,{"invalid"} end
   local old=cf.maxQueues;cf.maxQueues=x
   local ok,e=pcall(wr,"network.json",cf)
   if not ok then cf.maxQueues=old;return false,{"invalid_or_write",tostring(e)} end
   os.queueEvent("schedule");return true,ent("maxQueues",nil,x)
  end
  if a=="network.partition" then
   if type(id)~="string" or id=="" then return false,{"invalid"} end
   local h=cfg()
   local sections={item="itemContainers",fluid="fluidContainers"}
   local function snapshot()
    local result={}
    for kind,k in pairs(sections) do
     local v=h[k][id]
     if v==true or type(v)=="table" and v.enabled~=false then
      local p=type(v)=="table" and v or {}
      result[kind]={mode=p.mode or "both",partition=p.partition or {},priority=p.priority or 0}
     end
    end
    return result
   end
   local current=snapshot()
   if not next(current) then return false,{"unknown","Not an enabled storage peripheral"} end
   if x==nil then return true,current end
   if type(x)~="table" or not next(x) then return false,{"invalid"} end
   if op or pl or next(qs) or #cq>0 or next(lk) or held(id) then return false,{"busy"} end
   for kind,p in pairs(x) do
    local k=sections[kind]
    if not k or not current[kind] or type(p)~="table" or type(p.partition)~="table" or (p.mode~="both" and p.mode~="input" and p.mode~="export") then return false,{"invalid"} end
    local seen,list={},{}
    for _,name in ipairs(arr(p.partition)) do
     if type(name)~="string" or #name==0 or #name>256 or seen[name] then return false,{"invalid"} end
     seen[name]=true;list[#list+1]=name
    end
    local old=h[k][id]
    if type(old)~="table" then old={enabled=true} end
    if p.priority~=nil and (type(p.priority)~="number" or p.priority%1~=0 or math.abs(p.priority)>2147483647) then return false,{"invalid"} end
    old.mode=p.mode;old.partition=list;if p.priority~=nil then old.priority=p.priority end;h[k][id]=old
   end
   local ok,e=nc(h);if not ok then return false,e end
   return true,snapshot()
  end
  if a=="network.tbox" then
   if type(id)~="string" then return false,{"invalid"} end
   if (terminalBoxes[b] or "")==id then return true,{name=id} end
   if op or pl then return false,{"busy"} end
   if id~="" then
    if extras.importEndpoint(id) then return false,{"invalid","Disable INP first"} end
    if not peripheral.hasType(id,"inventory") then return false,{"tbox_missing",id} end
    if st[id] or lk[id] or held(id) or qt[id] or id==tn then return false,{"tbox_reserved",id} end
    if next(qs) or #cq>0 then return false,{"busy"} end
   end
   terminalBoxes[b]=id~="" and id or nil;rf();os.queueEvent("recipe_storage");return true,{name=id}
  end
  if a=="network.role" then
   if type(id)~="string" or not id:find(":",1,true) or not peripheral.isPresent(id) or id==tn then return false,{"invalid"} end
   if x~="storage" and x~="machine" and x~="tbox" then return false,{"invalid"} end
   if extras.ioEndpoint(id) then return false,{"invalid","Disable automation rules first"} end
   if op or pl or next(qs) or #cq>0 or next(lk) or held(id) then return false,{"busy"} end
   if x=="tbox" and not peripheral.hasType(id,"inventory") then return false,{"invalid","TBOX needs inventory support"} end
   if (x=="storage" or x=="machine") and not peripheral.hasType(id,"inventory") and not peripheral.hasType(id,"fluid_storage") then return false,{"invalid","No inventory or fluid support"} end
   for channel,n in pairs(terminalBoxes) do if channel~=b and n==id and x~="tbox" then return false,{"busy","Another terminal uses this TBOX"} end end
   local h=cfg();local oldBox=terminalBoxes[b]
   for _,k in ipairs({"itemContainers","fluidContainers"}) do
    local supported=peripheral.hasType(id,k=="itemContainers" and "inventory" or "fluid_storage")
    if x=="storage" and supported then
     if type(h[k][id])=="table" then h[k][id].enabled=true else h[k][id]=true end
    else h[k][id]=nil end
   end
   if x=="machine" and not id:match("_%d+$") then
    h.machines=h.machines or {};if not h.machines[id] then
     local i=peripheral.hasType(id,"inventory") and id or false;local f=peripheral.hasType(id,"fluid_storage") and id or false
     h.machines[id]={{i,i,f,f}}
    end
   end
   if x=="tbox" then terminalBoxes[b]=id elseif oldBox==id then terminalBoxes[b]=nil end
   local called,ok,e=pcall(nc,h)
   if not called or not ok then terminalBoxes[b]=oldBox;rf();return false,called and e or {"invalid_or_write",tostring(ok)} end
   return true,{id=id,role=x,tbox=terminalBoxes[b] or ""}
  end
  local function parts(id)
   if type(id)~="string" then return end
   local k,n=id:match("^([^/]+)/(.+)$");if k then if sec[k] then return k,n end else if #id>0 and not id:find("/",1,true) then return id end end
  end
  if f=="list" then
   local h={}
   if d=="recipes" then for k,g in pairs(db) do for i,r in ipairs(g) do local v=rec(k,r);v.priority=i;h[#h+1]=v end end;extras.orders(h)
   elseif d=="network" then for k,z in pairs(cfg()) do if sec[k] then for n,v in pairs(z) do h[#h+1]=ent(k,n,v) end else h[#h+1]=ent(k,nil,z) end end
   else for k,z in pairs(qt) do h[#h+1]={id=k,name=k,reason=z,online=peripheral.isPresent(k)} end end
   table.sort(h,function(a,b) if a.name~=b.name then return a.name<b.name end;return a.id<b.id end);return true,h
  end
  if f~="get" and f~="add" and f~="set" and f~="delete" and not (d=="recipes" and (f=="machines" or f=="move")) then return false,{"command"} end
  if f~="get" and (op or pl or next(qs) or #cq>0 or next(lk)) then return false,{"busy"} end
  if f~="get" and next(ds) and d~="network" and not (d=="quarantine" and f=="delete") then return false,{"recovery"} end
  if d=="recipes" then
   local k,i,r
   if f~="add" then for n,g in pairs(db) do for j,z in ipairs(g) do if z[11]==id then k,i,r=n,j,z;break end end;if r then break end end
    if not r then return false,{"unknown"} end
   end
   if f=="get" then local t=rec(k,r);t.recipe=r;return true,t end
   if f=="move" then
    if x~=-1 and x~=1 then return false,{"invalid"} end
    local h=cp(db);local j=i+x;if j>=1 and j<=#h[k] then h[k][i],h[k][j]=h[k][j],h[k][i];saveDB(h);db=h end
    return true,{id=id}
   end
   if f=="machines" then local z=cp(r);z[1]=x;x=z;f="set";y=nil end
   local h=cp(db)
   if f=="delete" then table.remove(h[k],i);if #h[k]==0 then h[k]=nil end
   else
    if f=="add" then k=id end
    if type(k)~="string" or type(x)~="table" then return false,{"invalid"} end
    local z=cp(x);if #z>11 then return false,{"invalid"} end;z[11]=nil;arr(z)
    if f=="set" then
     for j=6,10 do if z[j]==nil then z[j]=false end end;z[11]=r[11]
     if y~=nil and y~=k then assert(type(y)=="string" and y~="");table.remove(h[k],i);if #h[k]==0 then h[k]=nil end;k=y;h[k]=h[k] or {};h[k][#h[k]+1]=z else h[k][i]=z end
    else h[k]=h[k] or {};h[k][#h[k]+1]=z end
    vd(h);rid(h);r=z
   end
   vd(h);saveDB(h);db=h
   return true,f=="delete" and {id=id} or rec(k,r)
  elseif d=="network" then
   local k,n=parts(id);if not k then return false,{"invalid"} end
   local h=cfg();local g=n and (h[k] or {}) or h;local key=n or k;local old=g[key]
   if f=="get" then if old==nil then return false,{"unknown"} end;return true,ent(k,n,old) end
   if f=="delete" then if old==nil then return false,{"unknown"} end;g[key]=nil
   else
    if f=="add" and old~=nil then return false,{"exists"} end
    if x==nil then return false,{"invalid"} end
    g[key]=cp({x})[1]
   end
   if n then h[k]=g end
   for k,z in pairs(h) do
    if sec[k] then
     assert(type(z)=="table");for n,v in pairs(z) do
      assert(type(n)=="string" and n~="")
      if k=="itemContainers" or k=="fluidContainers" then
       assert(type(v)=="boolean" or type(v)=="table")
       if type(v)=="table" then
        assert(v.enabled==nil or type(v.enabled)=="boolean")
        assert(v.mode==nil or v.mode=="both" or v.mode=="input" or v.mode=="export")
        assert(v.priority==nil or type(v.priority)=="number" and v.priority%1==0 and math.abs(v.priority)<math.huge)
        local h={};for _,x in ipairs(arr(v.partition or {})) do assert(type(x)=="string" and #x>0 and not h[x]);h[x]=true end
       end
      elseif k=="diskDrives" then assert(type(v)=="boolean")
      elseif k=="cap" or k=="stack" then assert(pos(v))
      elseif k=="keep" then for _,s in ipairs(arr(v)) do assert(pos(s)) end
      else for _,t in ipairs(arr(v)) do assert(#arr(t)==4);local ok=false;for _,p in ipairs(t) do assert(p==false or type(p)=="string" and p~="");if p then ok=true end end;assert(ok) end end
     end
    elseif k=="trace" then assert(type(z)=="boolean")
    elseif k=="maxQueues" or k=="maxPending" or k=="limit" or k=="transferWorkers" then assert(pos(z))
    elseif k=="statusHistory" then assert(type(z)=="number" and z>=0 and z%1==0)
    elseif k:match("Timeout$") or k=="timeout" then assert(type(z)=="number" and z>=0 and z<math.huge) end
   end
   local ok,e=nc(h);if not ok then return false,e end
   while #hq>math.max(0,math.floor(tonumber(cf.statusHistory) or 128)) do ht[table.remove(hq,1)]=nil end
   return true,f=="delete" and {id=id} or ent(k,n,g[key])
  else
   if type(id)~="string" or id=="" then return false,{"invalid"} end
   local old=qt[id]
   if f=="get" then if old==nil then return false,{"unknown"} end;return true,{id=id,name=id,reason=old,online=peripheral.isPresent(id)} end
   if f=="delete" and old==nil then return false,{"unknown"} end
   if f=="add" and old~=nil then return false,{"exists"} end
   if f~="delete" and (type(x)~="string" or x=="" or x=="turtle") then return false,{"invalid"} end
   local h=cp(qt);if f=="delete" then h[id]=nil else h[id]=x end
   wr("quarantine.json",h);qt=h;return true,{id=id,reason=h[id]}
  end
 end
 local function req(c,b,v)
  if type(v)=="table" then
   if c==1818 and v[1]=="ui" and type(v[2])=="string" then
    local ok,a,e=pcall(api,v,b);if not ok then lg(type(a)=="table" and textutils.serialiseJSON(a) or a);e=type(a)=="table" and a or {"invalid_or_write"};a=false end
    m.transmit(b,1818,{v[2],"ui",a,e})
   elseif c==1778 and not op and not next(qs) and not next(ds) then
    local oc=cf;local ok,er=pcall(function() cf=v;rg();rf();wr("network.json",cf) end)
    if not ok then cf=oc;rg();rf();lg(er) end
   elseif c==1818 and (v[1]=="getRecipes" or v[1]=="setRecipes") and type(v[2])=="string" then recipe(b,v)
   elseif c==1818 and v[1]=="status" and type(v[2])=="string" then status(b,v[2])
   elseif c==1818 and v[1]=="cancel" and type(v[2])=="string" then
    local id=v[2];local o=qs[id]
    if o then
     if o[5]~=b then reply(b,id,0,{"unknown"});return end
     o[14]=o[14] or {"cancelled"};reply(b,id,4,o[14]);return
    end
    for i,x in ipairs(cq) do if x[1]==id and x[4]==b then table.remove(cq,i);reject(x,{"cancelled"});return end end
    local h=ht[id];if h and h[1]==b then reply(b,id,h[2],h[4]) else reply(b,id,0,{"unknown"}) end
   elseif c==1818 and type(v[1])=="string" and type(v[2])=="number" then
    submit(b,{v[1],v[2],v[3],v[4]})
   elseif c==1820 then
    if v[1]==0 and type(v[2])=="string" and type(v[4])=="number" then
     restart(v[2],v,b);if se[v[2]]==v[4] and not rr[v[2]] and v[6] then m.transmit(b,1820,{0,v[2],v[4]}) end
    elseif v[1]==1 and se[v[2]]==v[6] then local j=tx[v[3]];if j and j[16]==v[2] and j[10]==nil then j[10]=v[4] and 1 or 0;j[18]=v[5] end end
   end
  elseif c==1778 and type(v)=="string" then
   m.transmit(b,1778,textutils.serialiseJSON(v:find("peripherals",1,true) and nm or cf))
  end
 end
 local function loop()
  local ti=os.startTimer(.05);local bt=0
  while true do
   local h=nq;nq={};for _,v in ipairs(h) do req(table.unpack(v)) end
   local a=aq;aq={};for _,x in ipairs(a) do local j=tx[x[1]];if j and not j[10] then j[10]=x[2] and 1 or 0;j[18]=x[3] end end
   if not op and os.epoch("utc")>=bt then
    bt=os.epoch("utc")+3000
    local old=textutils.serialiseJSON({bk.full,bk.missing})
    local ok,e=pcall(function()local d,c=bk.refresh(false);if d and c then vd(d);db=d end;if (ch or not bk.info().migrated) and not bk.full then migrate() end end)
    if not ok then lg(e) end
    if old~=textutils.serialiseJSON({bk.full,bk.missing}) then os.queueEvent("recipe_storage") end
   end
   ready()
   admit()
   if not op then for id,o in pairs(qs) do
    if exp(o[15]) then o[14]=o[14] or {"cancelled","deadline"} end
    if o[10] then fin(id,o,false,o[10]) else
    local ok,er=pcall(function()
     local h,es={},{};for i in pairs(o[7]) do h[#h+1]=function() local ok,e=pcall(poll,o,o[2][i]);if not ok then es[#es+1]=e end end end;pj(h)
     if #es>0 then error(es[1],0) end
     for i in pairs(o[7]) do
      local j=o[2][i]
      if j[5]==2 then
       o[7][i]=nil
       for _,d in ipairs(j[11] or {}) do
        local x=o[2][d][4];x[i]=nil
        if not next(x) then o[4][#o[4]+1]=d end
       end
      end
     end
     local i=1
     while not o[14] and not exp(o[15]) and i<=#o[4] do
      local d=o[4][i];local j=o[2][d]
      for _,v in ipairs(cand(j[1])) do
       if clean(j,v,o[1]) then o[7][d]=true;start(o,j,v);break end
      end
      if j[5]==1 then table.remove(o[4],i) else i=i+1 end
     end
     o[16]=nil
     if not o[14] and not next(o[7]) and #o[4]>0 then
      local h,w={},{};for _,i in ipairs(o[4]) do for _,k in ipairs(o[2][i][1][1]) do if not h[k] then h[k]=true;w[#w+1]=k end end end
      table.sort(w);o[16]=w
     end
     local nt=os.epoch("utc")
     if not o[14] and o[3]>0 and not next(lk) and not next(o[7]) and #o[4]>0 then
      o[13]=o[13] or nt;if nt-o[13]>=(cf.idleTimeout or 10)*1000 then error({"machines",o[1][o[2][o[4][1]][2]][1],o[2][o[4][1]][1][1]},0) end
     else o[13]=nil end
     if not o[14] and (cf.orderTimeout or 3600)>0 then assert(o[3]==0 or nt-o[6]<(cf.orderTimeout or 3600)*1000) end
    end)
    if not ok then fin(id,o,false,er)
    elseif o[14] and not next(o[7]) then fin(id,o,false,o[14])
    elseif o[3]==0 then fin(id,o,true) end
    end
   end
   end
   ready()
   admit()
   extras.ioTick()
   os.cancelTimer(ti);ti=os.startTimer(.05)
   if #nq==0 then repeat local e,x=os.pullEvent() until e=="schedule" or e=="timer" and x==ti end
  end
 end
 local gr={1,2,3,5,6,7,9,10,11}
 local dirty=false
 local function mark()
  if not dirty then local f=assert(fs.open("active","w"));f.close();dirty=true end
 end
 local function scan(md,n,io,ff,stop)
  assert(turtle and not next(qs) and not next(ds))
  local ii,oo,fi,fo=table.unpack(io)
  local r={ {},0,{}, {},0,1,1 }
  local h,old,orx,spare={},{},{},{}
  local function item(k,s,a)
   local x
   for _,v in ipairs(r[3]) do if v[1]==k then x=v;break end end
   if not x then x={k};r[3][#r[3]+1]=x end
   x[#x+1]=s;x[#x+1]=a
  end
  local function dest(k,a,src,sl,lim)
   local q={};lim=lim or 64
   if src~=tn then for _,i in ipairs({4,8,12,13,14,15,16}) do
    local x=tn.."\0"..i
    if not spare[x] and turtle.getItemCount(i)==0 then
     local z=math.min(a,lim);spare[x]=true;q[#q+1]={src,sl,tn,i,z,k};a=a-z;if a==0 then return q end
    end
   end end
   for _,n in ipairs(it) do if allow(n,k,true,src==tn) then
    local l=pc(n,"list")
    for i=1,pc(n,"size") do
     local x=n.."\0"..i
     if not l[i] and not spare[x] then
      local z=math.min(a,pc(n,"getItemLimit",i),lim)
      spare[x]=true;q[#q+1]={src,sl,n,i,z,k};a=a-z
      if a==0 then return q end
     end
    end
   end end
   assert(false,"No free item storage slots")
  end
  local function fluid(k,a,src)
   local q={}
   if src==fi then for _,x in ipairs(h) do if x[2]==0 and x[6]==k then
    local z=math.min(a,x[5]);if z>0 then q[#q+1]={src,0,x[1],0,z,k};a=a-z end
    if a==0 then break end
   end end end
   for _,x in ipairs(q) do local z=pc(src,"pushFluid",x[3],x[5],k);a=a+x[5]-z end
   if a==0 then return end
   for _,n in ipairs(ft) do if n~=src and allow(n,"~"..k,true) then
    local l=tm(n);local ok=true;for f in pairs(l) do if f~=k then ok=false end end
    if ok then
     local ok,z=pcall(pc,src,"pushFluid",n,a,k);if ok and type(z)=="number" then a=a-z end
     if a==0 then return end
    end
   end end
   assert(a==0,"fluid storage "..k.." "..a)
  end
  local out={}
  if md==3 then
   assert(not next(ff))
   r[1]={"turtle"};r[5]=16;r[7]=64
   local grid={};for _,s in ipairs(gr) do grid[s]=true;local x=turtle.getItemDetail(s,true);if x then item(x.name,s,1);r[7]=math.min(r[7],x.maxCount or 1) end end
   assert(#r[3]>0)
   for s=1,16 do
    if not grid[s] then local x=turtle.getItemDetail(s,true);if x then for _,v in ipairs(dest(x.name,x.count,tn,s)) do h[#h+1]=v end end end
   end
   mark();mv(h)
   local sl=turtle.getSelectedSlot();turtle.select(16)
   local cr=false
   local ok,e=pcall(function()
    local a,b=turtle.craft(1);assert(a,b);cr=true
    local x=assert(turtle.getItemDetail(16,true));r[2]=x.count;r[6]=x.maxCount or 1;out[x.name]={r}
    for _,v in ipairs(h) do if v[2]==16 then
     local z;for _,i in ipairs(gr) do if turtle.getItemCount(i)==0 then z=i;break end end
     if z then assert(turtle.transferTo(z,x.count)) else mv(dest(x.name,x.count,tn,16)) end;break
    end end
   end)
   if not ok and cr then turtle.select(sl);error(e,0) end
   local p={};for _,v in ipairs(h) do p[#p+1]={v[3],v[4],tn,v[2],v[5],v[6]} end
   mv(p);turtle.select(sl)
   if not ok then fs.delete("active");dirty=false;error(e,0) end;return out
  end
  if md==1 then
   assert(n)
   ii=peripheral.hasType(n,"inventory") and n or false;oo=ii
   local v=peripheral.hasType(n,"fluid_storage") and n or false;fi=fi or v;fo=fo or v
  end
  n=md==2 and (ii or oo or fi or fo) or n;assert(n)
  r[1]={(n:gsub("_%d+$",""))}
  for i,x in ipairs({ii or false,oo or false,fi or false,fo or false}) do if x then assert(not st[x] and not isBox(x) and not qt[x],"Machine I/O unavailable: "..x);assert(peripheral.hasType(x,i<=2 and "inventory" or "fluid_storage"),x) end end
  local il=ii and pc(ii,"list") or {};local base=oo and (oo==ii and il or pc(oo,"list")) or {}
  if md==2 then assert(ii~=oo or not ii,"Item I/O must be separate") end
  local bl=fo and tm(fo) or {};local bi=fi and tm(fi) or {}
  assert(not next(bi) and not next(bl),"Fluid I/O must be empty")
  local used={};local ki,ko={},{};for s in pairs(il) do used[s]=true;ki[#ki+1]=s end;for s in pairs(base) do ko[#ko+1]=s end;table.sort(ki);table.sort(ko)
  local fn=r[1][1]:match("[^:]+$");local fu=fn=="furnace" or fn=="blast_furnace" or fn=="smoker"
  for _,s in ipairs(gr) do
   local x=turtle.getItemDetail(s,true)
   if x then
    assert(ii);local z
    for i=1,pc(ii,"size") do if not used[i] and (not fu or i==1) then z=i;break end end
    assert(z);used[z]=true;orx[z]=s;old[z]=x;item(x.name,z,x.count)
    h[#h+1]={tn,s,ii,z,x.count,x.name}
   end
  end
  for k,a in pairs(ff) do
   assert(fi);r[4][#r[4]+1]={k,a};local b=a
   for _,n in ipairs(sf) do local z=allow(n,"~"..k,false) and math.min(b,tm(n)[k] or 0) or 0;if z>0 then h[#h+1]={n,0,fi,0,z,k};b=b-z end;if b==0 then break end end
   assert(b==0)
  end
  assert(#h>0)
  mark();mv(h)
  local pr,ri,rf,il,ol,bi,bl
  local function snap()
   pr,ri,rf={},{},{}
   il=ii and pc(ii,"list") or {};ol=oo and (oo==ii and il or pc(oo,"list")) or {}
   bi=fi and tm(fi) or {};bl=fo and (fo==fi and bi or tm(fo)) or {}
   for s,x in pairs(old) do
    local v=il[s];if v and v.name==x.name and v.nbt==x.nbt then ri[s]=math.min(v.count,x.count) end
   end
   for k,a in pairs(ff) do rf[k]=math.min(a,bi[k] or 0) end
   for s,x in pairs(ol) do
    local b=base[s];local a=x.count-(b and b.name==x.name and b.nbt==x.nbt and b.count or 0)-(ii==oo and (ri[s] or 0) or 0)
    if a>0 and not b then local d=pc(oo,"getItemDetail",s);pr[#pr+1]={x.name,a,s,d and d.maxCount or 1} end
   end
   for k,a in pairs(bl) do if fi~=fo or not ff[k] then pr[#pr+1]={"~"..k,a,0,1} end end
  end
  local ct,st,sg=os.epoch("utc")
  while true do
   snap()
   local nt=os.epoch("utc")
   if stop() or nt-ct>(cf.scanTimeout or 300)*1000 then break end
   if #pr>0 then
    local t={};for _,x in ipairs(pr) do t[#t+1]=table.concat(x,"\0") end
    for s,a in pairs(ri) do t[#t+1]="i"..s..":"..a end
    for k,a in pairs(rf) do t[#t+1]="f"..k..":"..a end
    table.sort(t);local v=table.concat(t,"\1")
    if v~=sg then sg,st=v,nt elseif nt-st>=300 then break end
   else sg=nil end
   sleep(.1)
  end
  local p,used={},false
  for s,x in pairs(old) do
   local a=ri[s] or 0
   if a>0 then p[#p+1]={ii,s,tn,orx[s],a,x.name} end
   if x.count>a then used=true end
   if ii~=oo then local v=il[s];if v and v.count>a then for _,z in ipairs(dest(v.name,v.count-a,ii,s)) do p[#p+1]=z end end end
  end
  for k,a in pairs(ff) do if a>(rf[k] or 0) then used=true end end
  for _,x in ipairs(pr) do if x[3]>0 then for _,v in ipairs(dest(x[1],x[2],oo,x[3],x[4])) do p[#p+1]=v end end end
  local cleanupErrors={}
  for k,a in pairs(bi) do local ok,e=pcall(fluid,k,a,fi);if not ok then cleanupErrors[#cleanupErrors+1]=tostring(e) end end
  if fo~=fi then for k,a in pairs(bl) do local ok,e=pcall(fluid,k,a,fo);if not ok then cleanupErrors[#cleanupErrors+1]=tostring(e) end end end
  local ok,e=pcall(mv,p);if not ok then cleanupErrors[#cleanupErrors+1]=tostring(e) end
  if #cleanupErrors>0 then error(table.concat(cleanupErrors,"; "),0) end
  if used and #pr==0 then
   lg(textutils.serialiseJSON({n,h,ri,rf}));error("Scan ended with ingredients unaccounted for",0)
  end
  fs.delete("active");dirty=false
  if stop() then return {} end
  assert(used and #pr>0,"No recipe detected")
  for i=#r[3],1,-1 do local x=r[3][i];for z=#x-1,2,-2 do
   x[z+1]=x[z+1]-(ri[x[z]] or 0)
   if x[z+1]==0 then table.remove(x,z+1);table.remove(x,z) end
  end;if #x==1 then table.remove(r[3],i) end end
  for i=#r[4],1,-1 do local x=r[4][i];x[2]=x[2]-(rf[x[1]] or 0);if x[2]==0 then table.remove(r[4],i) end end
  local bc=64
  for i,x in ipairs(pr) do
   local v={r[1],x[2],r[3],r[4],x[3],x[4],bc};local t={}
   for z,y in ipairs(pr) do if z~=i then t[#t+1]=y end end
   v[8]=t;v[9]={ki,ko}
   out[x[1]]=out[x[1]] or {};out[x[1]][#out[x[1]]+1]=v
  end
  if md==2 or fi and fi~=ii or fo and fo~=oo then
   cf.machines=cf.machines or {};cf.machines[n]=cf.machines[n] or {}
   local v={ii or false,oo or false,fi or false,fo or false}
   local g=cf.machines[n];local ex=false
   for _,x in ipairs(g) do if textutils.serialiseJSON(x)==textutils.serialiseJSON(v) then ex=true end end
   if not ex then g[#g+1]=v end
  end
  return out
 end
 local function scend(n,sel,io,ok)
 if dirty then
  if not ok then
   if n==3 then ds.scan=true;rc=true
   else
    for i,x in ipairs(io) do if x and (n==2 or i>=3) then qt[x]="machine" end end;if n==1 and sel then qt[sel]="machine" end
    local a,b=pcall(wr,"quarantine.json",qt);if not a then lg(b);ds.scan=true;rc=true end
   end
  end
  if not next(ds) and fs.exists("active") then fs.delete("active") end;dirty=false
 end
 end
 local function ui()
  local get={st=function()return st end,ft=function()return ft end,rc=function()return rc end,op=function()return op end,pl=function()return pl end,dirty=function()return dirty end,cf=function()return cf end,qt=function()return qt end,db=function()return db end}
  local set={op=function(v)op=v end,dirty=function(v)dirty=v end,cf=function(v)cf=v end}
  local ctx=setmetatable({nm=nm,isBox=isBox,tm=tm,pj=pj,allow=allow,gr=gr,fl=fl,bk=bk,ds=ds,qs=qs,rg=rg,scan=scan,scend=scend,rid=rid,vd=vd,saveDB=saveDB,rf=rf},{__index=function(_,k)return get[k]() end,__newindex=function(_,k,v)set[k](v) end})
  return scannerUI(ctx)
 end
 function extras.capacityWorker()
  while true do
   local requests=extras.capacityRequests;extras.capacityRequests={}
   for n in pairs(requests) do
    local ok=pcall(extras.itemCapacity,n);if not ok then extras.itemLimits[n]=nil end
    sleep(0)
   end
   sleep(0.5)
  end
 end
 local h={rx,loop,ui,extras.capacityWorker};for i=1,math.max(1,cf.transferWorkers or 16) do h[#h+1]=worker end
 parallel.waitForAny(table.unpack(h))

end
local ok,e=pcall(run,...)
if not ok then lg(e) end

