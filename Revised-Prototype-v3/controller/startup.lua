local function lg(e)
pcall(function()
if fs.exists("latest.log") and fs.getSize("latest.log")>32768 then
if fs.exists("previous.log") then fs.delete("previous.log") end
fs.move("latest.log","previous.log")
end
local f=assert(fs.open("latest.log","a"));pcall(f.writeLine,os.epoch("utc").." "..tostring(e):sub(1,2048));f.close()
end)
end
local codec={}
function codec.compress(s)
local len=#s
assert(len<16777216,"Recipe data too large")
local header=string.char(len%256,math.floor(len/256)%256,math.floor(len/65536))
local out,seen={},{}
local from,i=1,1
local function literals(last)
while from<=last do
local n=math.min(128,last-from+1)
out[#out+1]=string.char(n-1)..s:sub(from,from+n-1)
from=from+n
end
end
while i<=len-3 do
local k=s:sub(i,i+3)
local p=seen[k]
seen[k]=i
if p and i-p<=65535 then
local count,limit=4,math.min(131,len-i+1)
while count<limit and s:byte(p+count)==s:byte(i+count) do count=count+1 end
literals(i-1)
local distance=i-p
out[#out+1]=string.char(124+count,distance%256,math.floor(distance/256))
for j=i+1,math.min(i+count-1,len-3) do seen[s:sub(j,j+3)]=j end
i=i+count;from=i
else i=i+1 end
end
literals(len)
local body=table.concat(out)
if #body>=len then return "RZ0"..header..s end
return "RZ1"..header..body
end
function codec.expand(s,limit)
local tag=s:sub(1,3)
assert(#s>=6 and (tag=="RZ1" or tag=="RZ0"),"Bad recipe header")
local len=s:byte(4)+s:byte(5)*256+s:byte(6)*65536
assert(len<=limit,"Invalid recipe block size")
if tag=="RZ0" then assert(#s==len+6,"Truncated raw block");return s:sub(7) end
local out,n,i={},0,7
while i<=#s do
local op=s:byte(i);i=i+1
if op<128 then
local count=op+1
assert(i+op<=#s and n+count<=len,"Truncated literal")
for j=1,count do out[n+j]=s:sub(i,i);i=i+1 end
n=n+count
else
local count=op-124
assert(i+1<=#s and n+count<=len,"Truncated match")
local distance=s:byte(i)+256*s:byte(i+1);i=i+2
assert(distance>0 and distance<=n,"Invalid recipe match")
for j=1,count do out[n+j]=out[n+j-distance] end
n=n+count
end
end
assert(n==len,"Truncated recipe block")
return table.concat(out)
end
function codec.binary(n)
return n:match("%.rcp$") or n:match("%.rcp%.tmp$") or n:match("%.rcp%.bak$")
end
local function readBytes(n)
local f=assert(fs.open(n,codec.binary(n) and "rb" or "r"));local ok,s=pcall(f.readAll);f.close()
assert(ok and s,s or "Empty file "..n);return s
end
local function writeBytes(n,s)
local f=assert(fs.open(n,codec.binary(n) and "wb" or "w"));local ok,e=pcall(f.write,s);f.close();assert(ok,e)
assert(readBytes(n)==s,"Write verification failed: "..n)
end
local function wr(n,v)
local s=textutils.serialiseJSON(v)
if n=="recipe-order.rcp" then
local bytes=codec.compress(s)
assert(codec.expand(bytes,16777215)==s,"Recipe order compression failed");s=bytes
end
local tmp,bak=n..".tmp",n..".bak"
writeBytes(tmp,s)
if fs.exists(n) then
if fs.exists(bak) then fs.delete(bak) end
fs.move(n,bak)
end
local ok,e=pcall(fs.move,tmp,n)
if not ok then
if not fs.exists(n) and fs.exists(bak) then pcall(fs.move,bak,n) end
error(e,0)
end
if (n=="recipes.index.json" or n=="recipe-order.rcp") and fs.exists(bak) then pcall(fs.delete,bak) end
end
local function rd(n,v)
local found=false
for _,path in ipairs({n,n..".bak",n..".tmp"}) do
if fs.exists(path) then
found=true
local ok,t=pcall(function()
local contents=readBytes(path)
if n=="recipe-order.rcp" then contents=codec.expand(contents,16777215) end
return textutils.unserialiseJSON(contents,{parse_empty_array=false})
end)
if ok and type(t)=="table" then
if path~=n then
if fs.exists(n) then fs.delete(n) end
fs.move(path,n);lg("Restored "..n.." from "..path)
end
if fs.exists(n..".tmp") then pcall(fs.delete,n..".tmp") end
return t
end
end
end
assert(not found,"Unreadable "..n.." (files preserved)")
local t=assert(textutils.unserialiseJSON(v,{parse_empty_array=false}));wr(n,t);return t
end
function codec.readOrder()
local n,old="recipe-order.rcp","recipe-order.json"
if fs.exists(n) or fs.exists(n..".bak") or (not fs.exists(old) and fs.exists(n..".tmp")) then return rd(n,"{}") end
if not (fs.exists(old) or fs.exists(old..".tmp") or fs.exists(old..".bak")) then return {} end
codec.oldOrder=rd(old,"{}")
return codec.oldOrder
end
function codec.saveOrder(rows)
local n="recipe-order.rcp"
local ok,e=pcall(wr,n,rows)
if not ok then pcall(fs.delete,n..".tmp");lg(e);return end
if codec.oldOrder then pcall(fs.delete,"recipe-order.json");codec.oldOrder=nil end
end
local function bank(cf)
local b={missing={},full=false,need=0}
local mf="recipes.index.json"
local committed=fs.exists(mf) or fs.exists(mf..".bak")
local ix=(committed or not fs.exists("recipes.json") and fs.exists(mf..".tmp")) and rd(mf,"{}") or nil
if ix then
assert(type(ix.files)=="table" and (ix.format==nil or ix.format==2),"Unsupported recipe index")
end
local ca,mp,dr={}, {}, {}
local blocked,bsig
local raw=readBytes
local function sum(s)
local n=0;for i=1,#s do n=(n*131+s:byte(i))%2147483647 end;return n
end
local function mounts()
mp={[false]=""};dr={{false,""}}
for n,v in pairs(cf().diskDrives or {}) do
if v==true and type(n)=="string" then
local ok,i,p=pcall(function()local call=b.call or peripheral.call;return call(n,"getDiskID"),call(n,"getMountPath") end)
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
local a,t=pcall(raw,n);ok=a and type(t)=="string" and #t==e[3] and sum(t)==e[4]
if ok and not (z and z.ok and z.path==n and z.bytes==t) then
local bytes=t
if e[5]~=nil then
local valid,data=pcall(codec.expand,t,128000)
ok=e[5]==1 and valid and #data==e[6]
if ok then t=data end
end
if ok then
local a,v=pcall(textutils.unserialiseJSON,t,{parse_empty_array=false})
ok=a and type(v)=="table"
if ok then z={s=t,bytes=bytes,d=v,path=n,ok=true};ca[e[2]]=z;changed=true end
end
end
end
if not ok then miss[#miss+1]={disk=e[1],file=e[2],bytes=e[3]};if z then z.ok=false end end
end
end
b.missing=miss
local a,s=space();if blocked and (a>blocked or s~=bsig) then blocked,bsig=nil,nil end
b.full=blocked~=nil or not room(math.max(512,b.need))
if not b.full then b.need=0 end
if ix and (changed or force) then
local h={};for _,e in ipairs(ix.files) do local z=ca[e[2]];if z and z.ok then for k,g in pairs(z.d) do h[k]=h[k] or {};for _,r in ipairs(g) do h[k][#h[k]+1]=r end end end end
return h,true
end
return nil,false
end
function b.info()
local h={};for _,v in ipairs(dr) do local n=free(v[2]);h[#h+1]={disk=v[1],mount=v[2],free=n==math.huge and "unlimited" or n} end
local stored,plain=0,0
for _,e in ipairs(ix and ix.files or {}) do stored=stored+e[3];plain=plain+(e[6] or e[3]) end
return {files=ix and ix.files or {},missing=b.missing,full=b.full,locked=b.full or #b.missing>0,need=b.need,drives=h,limit=128000,migrated=ix~=nil and ix.format==2,stored=stored,plain=plain}
end
function b.save(d)
local legacy=not ix
b.refresh(true);if #b.missing>0 then return false,{"recipe_missing",b.missing} end
local old=ix and ix.files or {};local by,ids,used,keep,files,added={}, {}, {}, {}, {}, {}
for i,e in ipairs(old) do
local z=ca[e[2]]
if e[5]==1 then by[z.s]=by[z.s] or {};by[z.s][#by[z.s]+1]=e end
used[e[2]]=true
if e[5]==1 then
for _,g in pairs(z.d) do for _,r in ipairs(g) do if r[11] then ids[r[11]]=i end end end
end
end
local keys,groups={},{};for k in pairs(d) do keys[#keys+1]=k end;table.sort(keys)
for i=1,#old+1 do groups[i]={} end
for _,k in ipairs(keys) do local first=#old+1;for _,r in ipairs(d[k]) do first=math.min(first,ids[r[11]] or #old+1) end;for _,r in ipairs(d[k]) do local g=groups[first];g[#g+1]={k,textutils.serialiseJSON(r)} end end
local function pack(g)
local h,a={},{};for _,v in ipairs(g) do if not h[v[1]] then h[v[1]]={};a[#a+1]=v[1] end;h[v[1]][#h[v[1]]+1]=v[2] end
table.sort(a);local t={};for _,k in ipairs(a) do t[#t+1]=textutils.serialiseJSON(k)..":["..table.concat(h[k],",").."]" end
return "{"..table.concat(t,",").."}"
end
local candidate,data
local function add(s)
if #s>128000 then return false end
local q=by[s]
if q and #q>0 then
local e=table.remove(q);keep[e[2]]=true;files[#files+1]=e;return true
end
local encoded=s==candidate and data or codec.compress(s)
if s==candidate then candidate,data=nil,nil end
assert(codec.expand(encoded,128000)==s,"Recipe compression failed")
local decoded=assert(textutils.unserialiseJSON(s,{parse_empty_array=false}),"Invalid recipe data")
for _,v in ipairs(dr) do if usable(v)>=#encoded then
local i=(ix and ix.generation or 0)+1;local j=#files+1;local n
repeat n="recipes-"..os.getComputerID().."-"..i.."-"..j..".rcp";j=j+1 until not used[n] and not fs.exists(fs.combine(v[2],n));used[n]=true
local e={v[1],n,#encoded,sum(encoded),1,#s}
local p=fs.combine(v[2],n)
added[#added+1]={e,p,encoded,s,decoded}
writeBytes(p,encoded)
files[#files+1]=e;keep[n]=true;return true
end end
return false,#encoded
end
local function split(g)
local s=pack(g)
local ok,need=add(s)
if ok then return end
if #g==1 then
if not need then error("recipe_too_large",0) end
b.need=math.max(b.need,need);error("recipe_capacity",0)
end
local left,right={},{}
for i,row in ipairs(g) do
local part=i<=math.floor(#g/2) and left or right
part[#part+1]=row
end
split(left);split(right)
end
local ok,e=pcall(function()
local tail=groups[#old+1]
if #old>0 and #tail>0 and #groups[#old]>0 then
local combined={}
for _,row in ipairs(groups[#old]) do combined[#combined+1]=row end
for _,row in ipairs(tail) do combined[#combined+1]=row end
local s=pack(combined)
if #s<=120000 then
local bytes=codec.compress(s)
if room(#bytes) then candidate,data=s,bytes;groups[#old]=combined;groups[#old+1]={} end
end
end
for _,g in ipairs(groups) do
local chunk,size,prev={},2
for _,row in ipairs(g) do
local cost=#row[2]+1+(prev~=row[1] and #textutils.serialiseJSON(row[1])+3 or 0)
if #chunk>0 and size+cost>128000 then split(chunk);chunk={};size=2;cost=#row[2]+#textutils.serialiseJSON(row[1])+4 end
chunk[#chunk+1]=row;size=size+cost;prev=row[1]
end
if #chunk>0 then split(chunk) end
end
local ni={generation=(ix and ix.generation or 0)+1,format=2,files=files}
mounts()
for _,v in ipairs(added) do assert(path(v[1])==v[2] and raw(v[2])==v[3],"recipe_media_changed") end
for _,e in ipairs(files) do
local p=path(e);assert(p and fs.exists(p) and fs.getSize(p)==e[3] and sum(raw(p))==e[4],"recipe_media_changed")
end
assert(free("")>=#textutils.serialiseJSON(ni)+1024,"recipe_manifest_capacity")
wr(mf,ni);ix=ni
end)
if not ok then
if fs.exists(mf..".tmp") then pcall(fs.delete,mf..".tmp") end
if pcall(mounts) then for _,v in ipairs(added) do local p=path(v[1]);if p and p==v[2] then pcall(fs.delete,p) end end end
if tostring(e):find("capacity",1,true) or tostring(e):lower():find("space",1,true) then blocked,bsig=space();b.full=true end
return false,{b.full and "recipe_capacity" or "recipe_write",tostring(e)}
end
for _,v in ipairs(added) do ca[v[1][2]]={s=v[4],bytes=v[3],d=v[5],path=v[2],ok=true} end
for _,v in ipairs(old) do if not keep[v[2]] then local p=path(v);if p then pcall(function() local old=raw(p);if #old==v[3] and sum(old)==v[4] then fs.delete(p) end end) end;ca[v[2]]=nil end end
if legacy and fs.exists("recipes.json") then pcall(fs.delete,"recipes.json") end
if codec.oldOrder then codec.saveOrder(codec.oldOrder) end
b.need=0;blocked,bsig=nil,nil;local check,spaceOK=pcall(room,512);b.full=not check or not spaceOK;return true
end
return b
end
local function commitScan(ctx,rt,oc,rsx,ex,io,ix,k,selectors)
local nm,isBox,rid,vd,rf,saveDB=ctx.nm,ctx.isBox,ctx.rid,ctx.vd,ctx.rf,ctx.saveDB
local function nmf(n)return nm[n] or n:match("^[^:]+:(.+)$") or n end
if k then
local names={}
if selectors then
for _,name in ipairs(selectors) do names[#names+1]=name end
elseif ex and rsx~=3 then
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
if not ix and n~=ex and (not endpointGroups or endpoints) and n:find(":",1,true) and nmf(n)==nmf(ex) and not ctx.st[n] and not isBox(n) and not ctx.qt[n] then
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
local d=textutils.unserialiseJSON(textutils.serialiseJSON(ctx.db,{allow_repetitions=true}),{parse_empty_array=false})
for n,g in pairs(rt) do
d[n]=d[n] or {}
for _,v in ipairs(g) do if #names>0 then v[1]=names end;d[n][#d[n]+1]=v end
end
local ok,e=pcall(function()
rid(d);vd(d);rf();wr("network.json",ctx.cf);saveDB(d)
end)
if not ok then
ctx.cf=oc;pcall(wr,"network.json",oc);ctx.op=false;rf()
error(type(e)=="table" and textutils.serialiseJSON(e) or e,0)
end
ctx.db=d
else ctx.cf=oc end
ctx.op=false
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
local function has() return ctx.hasSample() end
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
put(2,14,27,"Use shared TBOX grid",c.lightGray,c.black)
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
ms=nil;assert(not bk.full and #bk.missing==0,"Recipe storage unavailable");assert(not next(ds),"Recovery required: startup recover");assert(ctx.canTrain() and not ctx.op and not ctx.pl and not ctx.busy,"Crafting queue busy")
ctx.op=true;rg();ctx.dirty=false;stp=false;rsx=n;ix=n~=3 and strictScan;ex=n==1 and sel or n==2 and (io[1] or io[2] or io[3] or io[4]) or nil;rl={};ro=0;rt=nil;md=4;oc=textutils.unserialiseJSON(textutils.serialiseJSON(ctx.cf),{parse_empty_array=false});draw()
local ok,e=pcall(function()
parallel.waitForAny(function() rt=ctx.train(n,sel,io,n==3 and {} or ff,function()return stp end) end,function()
while true do local e,a,x,y=os.pullEvent();if not stp and (e=="mouse_click" and y==10 and x>=26 and x<=34 or e=="key" and a==keys.escape) then stp=true;draw() elseif e=="term_resize" then draw() end end
end)
end)
scend(n,sel,io,ok)
if not ok or stp or not rt or not next(rt) then ctx.cf=oc;ctx.op=false;if not ok then fail(tostring(e)..(n~=3 and ctx.qt[ex] and "\nCheck machine contents. Clear quarantine after cleanup." or "")) elseif stp then close() else fail(false) end;return end
for k in pairs(rt) do rl[#rl+1]=k end;table.sort(rl);md=5
end
local function finish(k)
commitScan(ctx,rt,oc,rsx,ex,io,ix,k);rt=nil;close()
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
if e=="peripheral" or e=="peripheral_detach" then ctx.refresh=true;os.queueEvent("schedule") end end
end)
if not ok then
if e=="Terminated" then error(e,0) end
if ctx.op then
if ctx.dirty then scend(rsx,sel,io,false) end
if oc then ctx.cf=oc end
ctx.op=false;rt=nil;pcall(rf)
end
fail(e)
end
end
end
local powered
local function run(a)
if a=="recover" then
for _,n in ipairs({"quarantine.json","quarantine.json.bak","quarantine.json.tmp","active","active.tmp","active.bak","grid-active.json","requests.json","requests.json.bak","requests.json.tmp"}) do if fs.exists(n) then fs.delete(n) end end
end
local rc=fs.exists("active") or fs.exists("active.tmp") or fs.exists("active.bak")
local cf=rd("network.json",'{"itemContainers":{},"fluidContainers":{},"machines":{},"cap":{},"stack":{},"machinePollInterval":1,"timeout":300,"orderTimeout":3600,"limit":4096,"maxQueues":4,"maxPending":128,"diskDrives":{}}')
local bk=bank(function()return cf end)
if type(cf.machinePollInterval)~="number" or cf.machinePollInterval<.05 then cf.machinePollInterval=1 end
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
local m,tn
local running,waiting=0,false
local ioState={limits={},cool={},display={},pending={}}
local function invalidate(n)
ioState.display[n]=nil;ioState.pending[n]=nil
ioState.revision=(ioState.revision or 0)+1
end
local function invoke(...) return peripheral.call(...) end
local function guarded(n,method,...)
local now=os.clock()
if (ioState.cool[n] or 0)>now then error("Peripheral not responding: "..n,0) end
local co=coroutine.create(invoke)
local ok,v=coroutine.resume(co,n,method,...)
if coroutine.status(co)~="dead" then
local write=method=="pushItems" or method=="pullItems" or method=="pushFluid" or method=="pullFluid"
local deadline=now+math.max(.25,cf.peripheralTimeout or (write and 10 or 2))
repeat
local event,id,success,result,detail=os.pullEvent()
if not v or v==event then ok,v=coroutine.resume(co,event,id,success,result,detail) end
if coroutine.status(co)=="dead" then break end
if os.clock()>=deadline then
ioState.cool[n]=os.clock()+10
if write then ioState.uncertain(n,(...)) end
error("Peripheral timed out: "..n.."."..method,0)
end
until false
end
if not ok then error(v,0) end
return v
end
local function pc(n,method,...)
local limits=ioState.limits[n]
local slot=...
if method=="getItemLimit" and limits and limits[slot]~=nil and os.clock()<limits.untilTime then
return limits[slot]
end
local revision=ioState.revision
local write=method=="pushItems" or method=="pullItems" or method=="pushFluid" or method=="pullFluid"
if write then invalidate(n);invalidate(slot) end
while running>=128 do waiting=true;os.pullEvent() end
running=running+1
local ok,value=pcall(guarded,n,method,...)
running=running-1
if waiting then waiting=false;os.queueEvent("autocraft_free") end
if write then invalidate(n);invalidate(slot) end
if not ok then error(value,0) end
if method=="getItemLimit" or method=="size" then
if type(value)=="number" and value>=0 and value%1==0 then
limits=ioState.limits[n]
if not limits or limits.untilTime<=os.clock() or method=="size" and limits.size and limits.size~=value then
limits={untilTime=os.clock()+300};ioState.limits[n]=limits
end
if method=="size" then limits.size=value else limits[slot]=value end
end
elseif revision==ioState.revision and (method=="list" or method=="tanks") and type(value)=="table" then
local d=ioState.display[n] or {};ioState.display[n]=d
d[method]={at=os.clock(),value=value}
end
return value
end
bk.call=pc
function ioState.connect()
local found=peripheral.find("modem",function(_,v)
if not v.getNameLocal or v.isWireless() then return false end
local ok,name=pcall(v.getNameLocal)
if not ok or not name or tn and name~=tn then return false end
for _,channel in ipairs({1818,1820,1778,1822}) do
if not pcall(v.open,channel) then return false end
end
tn=name;return true
end)
if found then m=found;return true end
end
if not ioState.connect() then
if print then print("Waiting for an enabled wired modem...") end
repeat sleep(.5) until ioState.connect()
end
local function pj(t)
if #t==0 then return end
if #t==1 then t[1]();return end
local nextJob,err,lanes=1,nil,{}
local function lane()
while nextJob<=#t do
local fn=t[nextJob];nextJob=nextJob+1
local ok,e=pcall(fn)
if not ok then err=err or e or "Parallel operation failed" end
end
end
for i=1,math.min(64,#t) do lanes[i]=lane end
parallel.waitForAll(table.unpack(lanes))
if err then error(err,0) end
end
local mn,lk,rs,qs,ts,ds={},{},{},{},{},{}
if rc then ds.recovery=true end
local qt=rd("quarantine.json","{}")
ioState.conditions={}
for n,row in pairs(qt) do
if type(row)=="table" and row.scan then
qt[n]=row.reason or "machine"
row.reason=nil;ioState.conditions[n]=row
elseif row=="machine" then ioState.conditions[n]={legacy=true} end
end
function ioState.saveHolds(holds)
local saved={}
for n,why in pairs(holds) do if why~="cleanup" then saved[n]=why end end
for n,c in pairs(ioState.conditions) do
if c.scan and (c.scanning or saved[n]=="machine" or saved[n]=="unconfirmed transfer") then
saved[n]={scan=true,reason=saved[n] or "machine",items=c.items,fluids=c.fluids,ignore=c.ignore,inventory=c.inventory,tank=c.tank}
end
end
wr("quarantine.json",saved)
end
function ioState.uncertain(a,b)
for _,n in ipairs({a,b}) do qt[n]="unconfirmed transfer";invalidate(n) end
if not pcall(ioState.saveHolds,qt) then ds.recovery=true;rc=true end
end
local se,rr={},{}
local cq,aq,cm={},{},{}
local sn,ce=0,os.epoch("utc")
local function tr(v)
if cf.trace then
pcall(function()
if fs.exists("instructions.jsonl") and fs.getSize("instructions.jsonl")>131072 then
if fs.exists("instructions.old.jsonl") then fs.delete("instructions.old.jsonl") end
fs.move("instructions.jsonl","instructions.old.jsonl")
end
local f=assert(fs.open("instructions.jsonl","a"));pcall(f.writeLine,textutils.serialiseJSON(v));f.close()
end)
end
end
local function fl(n)return n:sub(1,1)=="~" end
local function ky(n,s,k)return n.."\0"..s.."\0"..(s==0 and k or "") end
local function rv(k,p,a)
local x=ky(p[1],p[2],k)
assert(a%1==0 and (rs[x] or 0)+a>=0,"Invalid reservation for "..k);rs[x]=(rs[x] or 0)+a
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
local extras={seen=rd("peripheral-order.json","{}"),recipeOrders=codec.readOrder(),io=rd("automation-io.json",'{"imports":{},"exports":{}}')}
extras.io.imports=extras.io.imports or {};extras.io.exports=extras.io.exports or {}
extras.io.stock=extras.io.stock or {}
extras.io.stockRevision=tonumber(extras.io.stockRevision) or 0
for k,r in pairs(extras.io.stock) do
assert(type(k)=="string" and type(r)=="table" and type(r.amount)=="number" and r.amount>=1 and r.amount<=2147483647 and r.amount%1==0
and type(r.delay)=="number" and r.delay>=0 and r.delay<=86400 and r.delay%1==0,"Invalid stock rule in automation-io.json")
r.limit=r.limit or 2147483647
assert(type(r.limit)=="number" and r.limit>=1 and r.limit<=2147483647 and r.limit%1==0,"Invalid stock limit in automation-io.json")
end
extras.stockTimers={}
extras.writers={};extras.waiters={}
extras.depotSlots={};extras.depotReleased={}
function extras.dequeue(j)
for key in pairs(j.wants or {}) do
local q=extras.waiters[key]
for i,v in ipairs(q) do if v==j then table.remove(q,i);break end end
if #q==0 then extras.waiters[key]=nil end
end
j.wants=nil
end
function extras.claim(j,h,outputs)
if not j.wants then
local set={}
local function add(n,s,k,dir)
local key=ky(n,s,k)
if dir=="out" and not rs[key] or dir=="in" and not sp[key] then dir="both" end
if set[key] and set[key]~=dir then dir="both" end
set[key]=dir
end
for _,x in ipairs(h) do
add(x[1],x[2],x[6],"out");add(x[3],x[4],x[6],"in")
end
for _,p in ipairs(outputs or {}) do add(p[1],p[2],"","in") end
j.wants=set;j.queuedAt=os.epoch("utc")
for key in pairs(set) do
local q=extras.waiters[key] or {};extras.waiters[key]=q;q[#q+1]=j
end
end
for key,dir in pairs(j.wants) do
local held=extras.writers[key]
if held and (dir=="both" or held.dir~=dir) or extras.waiters[key][1]~=j then return false end
end
j.writing=j.wants
for key,dir in pairs(j.writing) do
local h=extras.writers[key] or {dir=dir,count=0}
h.count=h.count+1;extras.writers[key]=h
end
extras.dequeue(j)
j[7]=j[7]+math.max(0,os.epoch("utc")-j.queuedAt)
return true
end
function extras.release(j)
if j.wants then extras.dequeue(j) end
for key in pairs(j.writing or {}) do
local h=extras.writers[key];h.count=h.count-1
if h.count==0 then extras.writers[key]=nil end
end
j.writing=nil
end
function extras.exportEndpoint(n) return type(extras.io.exports[n])=="table" and next(extras.io.exports[n])~=nil end
function extras.importPolicy(n,kind)
local r=extras.io.imports[n]
if type(r)~="table" then return nil end
return r[kind] or (kind=="item" and r.enabled~=nil and r or nil)
end
function extras.importEndpoint(n)
for _,kind in ipairs({"item","fluid"}) do local r=extras.importPolicy(n,kind);if r and r.enabled==true then return true end end
return false
end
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
if #bk.missing==0 then
local valid={}
for _,entry in ipairs(rows) do valid[string.format("%.0f",entry.id)]=true end
for id in pairs(extras.recipeOrders) do if not valid[id] then extras.recipeOrders[id]=nil;changed=true end end
end
for _,v in pairs(extras.recipeOrders) do if type(v)=="number" then seq=math.max(seq,v) end end
table.sort(rows,function(a,b)return a.id<b.id end)
for _,v in ipairs(rows) do local id=string.format("%.0f",v.id);if not extras.recipeOrders[id] then seq=seq+1;extras.recipeOrders[id]=seq;changed=true end;v.createdOrder=extras.recipeOrders[id] end
if changed and bk.info().migrated then codec.saveOrder(extras.recipeOrders) end
end
function extras.displayRead(n,method)
local d=ioState.display[n];local hit=d and d[method]
if hit and os.clock()-hit.at<.5 then return hit.value end
local key=method
local requests=ioState.pending[n] or {};ioState.pending[n]=requests
local pending=requests[key]
if pending then
while not pending.done do os.pullEvent() end
else
pending={};requests[key]=pending
pending.ok,pending.value=pcall(pc,n,method)
pending.done=true;requests[key]=nil
if not next(requests) and ioState.pending[n]==requests then ioState.pending[n]=nil end
end
if not pending.ok then error(pending.value,0) end
return pending.value
end
local function tm(n,raw)
local t={}
for _,v in pairs(raw or pc(n,"tanks")) do
if v.name and type(v.amount)=="number" and v.amount>0 then t[v.name]=(t[v.name] or 0)+v.amount end
end
return t
end
local function reads(advisory)
local data,calls,errors={},{},{}
local q={data=data}
function q.add(n,method,slot)
if not n then return end
local d=data[n] or {};data[n]=d
local key=slot and (method=="getItemLimit" and slot or "d"..slot) or method
if d[key]~=nil then return end
d[key]=false
calls[#calls+1]=function()
local ok,v
if slot then ok,v=pcall(pc,n,method,slot) else ok,v=pcall(advisory and extras.displayRead or pc,n,method) end
if ok and (method=="list" or method=="tanks") and type(v)~="table" then ok,v=false,"Invalid "..method end
if ok and (method=="size" or method=="getItemLimit") and (type(v)~="number" or v<0 or v%1~=0) then ok,v=false,"Invalid "..method end
if ok and method=="tanks" then
local parsed,contents=pcall(tm,n,v)
if parsed then d.fluids=contents else ok,v=false,contents end
end
if ok then d[key]=v or false
else errors[#errors+1]=n.." "..method.." "..tostring(v) end
end
end
function q.inventory(n) q.add(n,"list");q.add(n,"size") end
function q.tank(n)
if not n then return end
q.add(n,"tanks")
local d=data[n];if d.probed then return end
d.probed=true
if (tonumber((cf.cap or {})[n]) or 0)>0 then return end
local ok,available=pcall(peripheral.getMethods,n)
local methods={};for _,m in ipairs(ok and available or {}) do methods[m]=true end
if methods.getTankCapacity or methods.getFluidCapacity then
calls[#calls+1]=function()
for _,method in ipairs({"getTankCapacity","getFluidCapacity"}) do
if methods[method] then
local ok,v=pcall(pc,n,method)
if ok and type(v)=="number" and v>0 then d.capacity=v;return end
end
end
end
end
end
function q.run(optional)
pj(calls);calls={}
if not optional and errors[1] then error(errors[1],0) end
errors={}
return data
end
function q.limit(n,slot,width)
local d=data[n]
if d[slot]==nil then
for i=slot,math.min(slot+math.min(64,width or 24)-1,d.size) do q.add(n,"getItemLimit",i) end
q.run(true)
end
return tonumber(d[slot]) or 0
end
return q
end
function extras.capacity(n,k,d)
if not n then return nil end
local explicit=tonumber((cf.cap or {})[n]);if explicit and explicit>0 then return explicit end
if not d then local q=reads();q.tank(n);d=q.run()[n] end
if d.capacity then return d.capacity end
local total,known=0,false
for _,v in pairs(d.tanks or {}) do
local cap=tonumber(v.capacity or v.maxAmount or v.maxCapacity or v.limit)
if cap and cap>0 then known=true;if not k or not v.name or (v.amount or 0)==0 or v.name==k then total=total+cap end end
end
return known and total or nil
end
function extras.ports(v,r,k)
local items,fluids=not fl(k) or r[13],fl(k) or r[14]
for _,w in ipairs(r[8] or {}) do
if w[3]==0 then fluids=true else items=true end
end
return {#r[3]>0 and v[1] or false,items and v[2] or false,
#r[4]>0 and v[3] or false,fluids and v[4] or false}
end
function extras.machineReads(q,v,r,contents,k)
if r then v=extras.ports(v,r,k) end
if contents then
q.add(v[1],"list");q.add(v[2],"list")
q.add(v[3],"tanks");q.add(v[4],"tanks")
end
if r then
q.add(v[1],"size");q.add(v[2],"size")
q.tank(v[3]);q.tank(v[4])
end
end
function extras.snapshot(v)
local q=reads();extras.machineReads(q,v,nil,true);local d=q.run()
return v[1] and d[v[1]].list or {},v[2] and d[v[2]].list or {},
v[3] and d[v[3]].fluids or {},v[4] and d[v[4]].fluids or {}
end
extras.outputOnly={}
function extras.protected(r,v,n,s)
for _,x in ipairs((cf.keep or {})[n] or {}) do if x==s then return true end end
if extras.outputOnly[n] then return false end
for i=1,2 do if v[i]==n then for _,x in ipairs((r[9] or {})[i] or {}) do if x==s then return true end end end end
return false
end
function extras.machineBatch(r,k,v,base,d)
for _,n in ipairs(v) do if n and qt[n] then return 0 end end
if #r[3]>0 and (not v[1] or not d[v[1]] or not d[v[1]].size or d[v[1]].size<1) then return 0 end
if #r[4]>0 then
if not v[3] or not d[v[3]] or not d[v[3]].fluids then return 0 end
local total=0
for _,x in ipairs(r[4]) do total=total+x[2] end
local limit=extras.capacity(v[3],nil,d[v[3]])
if limit and limit<total then return 0 end
end
local function out(name,slot)
if slot==0 then
if not v[4] or not d[v[4]] or not d[v[4]].fluids then return false end
if v[3]==v[4] then for _,x in ipairs(r[4]) do if "~"..x[1]==name then return false end end end
return true
end
if not v[2] or not d[v[2]] or not d[v[2]].size or slot>d[v[2]].size then return false end
if extras.protected(r,v,v[2],slot) then return false end
if v[1]==v[2] then
for _,x in ipairs(r[3]) do if x[1]==name then
for i=2,#x,2 do if x[i]==slot then return false end end
end end
end
return true
end
if r[12]==true and not v[2] then return 0 end
if not out(k,r[5]) then return 0 end
for _,x in ipairs(r[8] or {}) do if not out(x[1],x[3]) then return 0 end end
return base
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
extras.capacityRequests={};extras.measuring={}
function extras.itemCapacity(requests)
local q=reads()
for n in pairs(requests) do q.add(n,"size") end
local data=q.run(true)
local calls={}
for n,d in pairs(data) do
local old=extras.itemLimits[n]
if not d.size then extras.itemLimits[n]=nil;extras.measuring[n]=nil
elseif old and old.size==d.size then old.at=os.clock()
else
local scan=extras.measuring[n]
if not scan or scan.size~=d.size then scan={size=d.size,total=0,slot=1};extras.measuring[n]=scan end
while scan.slot<=scan.size and #calls<64 do
local slot=scan.slot;scan.slot=slot+1
calls[#calls+1]=function()
local ok,v=pcall(pc,n,"getItemLimit",slot)
if ok and type(v)=="number" and v>=0 then scan.total=scan.total+v else scan.failed=true end
end
end
end
end
pj(calls)
for n in pairs(data) do
local scan=extras.measuring[n]
if scan then
if scan.failed then extras.measuring[n]=nil
elseif scan.slot>scan.size then
extras.itemLimits[n]={size=scan.size,total=scan.total,at=os.clock()};extras.measuring[n]=nil
else extras.capacityRequests[n]=true end
end
end
end
extras.observe()
local function inflight()
local h={revision=ioState.revision or 0}
local function add(k,n,s,a)local x=ky(n,s,k);h[x]=(h[x] or 0)+a end
for _,o in pairs(qs) do for _,j in ipairs(o[2]) do if j[9] then
if j[14]=="o" then for _,x in ipairs(j[15]) do add(x[6],x[3],x[4],x[5]) end
elseif j[14]=="b" then for _,w in ipairs(j[17]) do for _,p in ipairs(w[4]) do add(o[1][w[1]][1],p[1],p[2],p[3]) end end end
end end end
return h
end
local function avail(k,n,s,a,h)
local x=ky(n,s,k)
if extras.depotSlots[x] or (extras.depotReleased[x] or 0)>(h.revision or 0) then return 0 end
return math.max(0,a-(rs[x] or 0)-(h[x] or 0))
end
local function mk(k,n,s,a,t,h)
if not allow(n,k,false) then return end
a=avail(k,n,s,a,h)
if a>0 then t[#t+1]={k,a,a,{{n,s,a}},0} end
end
local function pos(n)return type(n)=="number" and n>0 and n<=9007199254740991 and n%1==0 end
local function arr(t)
assert(type(t)=="table")
local n,c=#t,0;for k in pairs(t) do assert(pos(k) and k<=n);c=c+1 end;assert(c==n)
return t
end
local function timedSeconds(n)
return type(n)=="number" and n>=.05 and n<math.huge/1000
end
local function validChance(p)
return type(p)=="number" and p>0 and p<=100
end
local function vd(db)
assert(type(db)=="table")
local ids={}
for k,g in pairs(db) do
assert(type(k)=="string" and #k>0)
for _,r in ipairs(arr(g)) do
arr(r)
if r[13]~=nil then
assert(validChance(r[13]) and (r[12]==true or timedSeconds(r[12])) and not next(r[8] or {}),"Invalid probability recipe")
assert(r[14]==nil or type(r[14])=="boolean")
end
assert(#r>=5 and #r<=14 and (r[12]==nil or (timedSeconds(r[12]) or r[12]==true and r[13]) and (#arr(r[3])>0 or #arr(r[4])>0)) and (not r[6] or pos(r[6])) and (not r[7] or pos(r[7])) and (not r[10] or pos(r[10])) and #arr(r[1])>0 and pos(r[2]) and (fl(k) and r[5]==0 or not fl(k) and pos(r[5])))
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
assert(not r[12] and #r[1]==1 and not next(r[8] or {}) and r[5]==16 and not fl(k) and #r[4]==0)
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
local ok,e=pcall(function()local x=rid(db);ch=ch or x;if ch or not bk.info().migrated then saveDB(db);ch=false elseif codec.oldOrder then codec.saveOrder(codec.oldOrder) end end)
if not ok then lg(type(e)=="table" and textutils.serialiseJSON(e) or e) end
end
migrate()
local function cap(t,j,ss,preview,cl)
local h,dep,fluids,by={},{},{},{}
local distinct,first=false,nil
for _,v in ipairs(j) do
for _,x in ipairs(v[3]) do dep[x[1]]=true end
for _,w in ipairs(v[17]) do
local k=t[w[1]][1]
if not fl(k) then first=first or k;distinct=distinct or first~=k end
end
end
local function put(k,n,s,a)
local x=ky(n,s,k);local z=h[x] or sp[x]
if not h[x] then h[x]={k,z and z[2] or 0,0} end
h[x][2]=h[x][2]+a;h[x][3]=h[x][3]+a
end
for _,v in ipairs(j) do for _,w in ipairs(v[17]) do
local l=t[w[1]];local k,a=l[1],l[3];w[4]={}
if a>0 then
if fl(k) then
local key=k..(dep[w[1]] and "\0both" or "\0out")
local f=by[key];if not f then f={key=k,both=not not dep[w[1]],need=0,outputs={}};by[key]=f;fluids[#fluids+1]=f end
f.need=f.need+a;f.outputs[#f.outputs+1]={w,a}
else
for _,n in ipairs(it) do if allow(n,k,true,dep[w[1]]) then
local b=ss[n]
local stack=w[3] or (cf.stack or {})[k] or 1
local stackFirst=distinct or v[1][1][1]~="turtle"
for pass=1,stackFirst and 2 or 1 do
for i=1,b[2] do
local x=ky(n,i,k);local z=h[x] or sp[x];local u=b[1][i]
local used=(u and u.count or 0)+(z and z[2] or 0)
if not extras.depotSlots[x] and used<stack and (not stackFirst or (pass==1)==(z~=nil or u~=nil))
and (not z or z[1]==k) and (not u and not rs[x] or u and u.name==k and not u.nbt) then
if not cl[x] then
local q={}
local width=math.min(32,math.max(1,math.ceil(a/stack),math.min(#j,math.ceil(#j*v[12]/stack))))
for slot=i,math.min(i+width-1,b[2]) do
local y=ky(n,slot,k)
if not cl[y] then q[#q+1]=function()cl[y]=pc(n,"getItemLimit",slot)end end
end
pj(q)
end
local amount=math.min(a,math.max(0,math.min(stack,cl[x])-used))
if amount>0 then put(k,n,i,amount);w[4][#w[4]+1]={n,i,amount};a=a-amount end
if a==0 then break end
end
end
if a==0 then break end
end
end;if a==0 then break end end
if a>0 then return false,{"storage_capacity",k,a} end
end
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
if not preview then
for x in pairs(h) do if extras.depotSlots[x] then return false,{"storage_capacity",h[x][1],h[x][3]} end end
for x,z in pairs(h) do sp[x]={z[1],z[2]} end
end
return true
end
local function un(k,p)
local x=ky(p[1],p[2],k)
local z=assert(sp[x]);assert(z[1]==k and z[2]>=p[3],"Invalid output reservation");z[2]=z[2]-p[3]
if z[2]==0 then sp[x]=nil end
end
function extras.redirectFluid(o,w,p,k)
local left=p[3];if left<=0 then return end
w.blocked=w.blocked or {};w.blocked[p[1]]=true
local both=false
for _,j in ipairs(o[2]) do for _,x in ipairs(j[3]) do if x[1]==w[1] then both=true end end end
local candidates,q={},reads()
for _,n in ipairs(ft) do if not w.blocked[n] and allow(n,k,true,both) then q.tank(n) end end
for n,d in pairs(q.run(true)) do
if d.fluids then candidates[#candidates+1]={name=n,fluids=d.fluids,capacity=extras.capacity(n,k:sub(2),d)} end
end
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
if left>0 then return false end
un(k,p);p[3]=0
for _,q in ipairs(alloc) do
local x=ky(q[1],0,k);local z=sp[x];if z then z[2]=z[2]+q[3] else sp[x]={k,q[3]} end
w[4][#w[4]+1]=q
end
end
function extras.redirectItem(o,w,p,k)
if p[3]<=0 then return end
local both=false
for _,j in ipairs(o[2]) do for _,x in ipairs(j[3]) do if x[1]==w[1] then both=true end end end
w.blocked=w.blocked or {}
local old=ky(p[1],p[2],k);w.blocked[old]=true
w.refusedStores=w.refusedStores or {};w.refusedStores[p[1]]=true
local left=p[3];local replacement={}
local q=reads()
for _,n in ipairs(it) do if allow(n,k,true,both) then q.inventory(n) end end
local data=q.run(true)
local targets={}
for _,n in ipairs(it) do if not w.refusedStores[n] then targets[#targets+1]=n end end
for _,n in ipairs(it) do if w.refusedStores[n] then targets[#targets+1]=n end end
for _,n in ipairs(targets) do if data[n] and data[n].list and data[n].size then
local list=data[n].list
for slot=1,data[n].size do
local key=ky(n,slot,k);local actual=list[slot]
if not w.blocked[key] and not rs[key] and not extras.depotSlots[key] and not extras.protected({}, {}, n,slot)
and (not actual or actual.name==k and not actual.nbt) then
local lim=math.min(w[3] or (cf.stack or {})[k] or 1,q.limit(n,slot,1))
local z=sp[key]
if not z then
local q=math.min(left,lim-(actual and actual.count or 0))
if q>0 then replacement[#replacement+1]={n,slot,q};left=left-q end
end
end
if left==0 then break end
end
if left==0 then break end
end end
if left>0 then return false end
for _,x in ipairs(replacement) do
local key=ky(x[1],x[2],k)
if extras.writers[key] or rs[key] or sp[key] then return false end
end
un(k,p);p[3]=0
for _,x in ipairs(replacement) do sp[ky(x[1],x[2],k)]={k,x[3]};w[4][#w[4]+1]=x end
return true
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
local keep=extras.protected
local P={cursor={},idle={}}
P.scanLocks={};P.scans={};P.cleanSince={};P.conditions=ioState.conditions;P.reasons={}
function P.blocked()
for k in pairs(ds) do if k~="gridRecovery" then return true end end
return false
end
function P.busy(n)
if not n then return end
if lk[n] then return {"busy",n,"processing an order"} end
if P.scanLocks[n] then return {"busy",n,"being scanned"} end
if n==P.delivering then return {"busy",n,"receiving an order"} end
if n==cf.commandBox and P.boxOwner then return {"busy",n,"transferring a sample"} end
end
function P.status(n)
if qt[n] then
local why=P.reasons[n]
if not why then
if not peripheral.isPresent(n) then why="disconnected"
elseif qt[n]=="machine" then why="awaiting inventory checks"
elseif qt[n]=="turtle" then why="awaiting an idle turtle"
else why=tostring(qt[n]) end
end
return {"quarantined",n,why}
end
if not lk[n] and P.reconnecting(n) then return {"recovering",n,"reconnecting an existing order"} end
return P.busy(n)
end
function P.problem(names)
local q,b,waiting={},{}
for n in pairs(names) do
if qt[n] then q[#q+1]=n elseif P.busy(n) then b[#b+1]=n elseif P.reconnecting(n) then waiting=n end
end
if #q==1 then return P.status(q[1]) end
if #q>0 then
table.sort(q)
local reasons={}
for _,n in ipairs(q) do reasons[#reasons+1]=n.." ("..P.status(n)[3]..")" end
return {"quarantined",table.concat(q,", "),table.concat(reasons,", ")}
end
if #b>0 then table.sort(b);return P.busy(b[1]) end
if waiting then return P.status(waiting) end
end
function P.isolate(n,reason,m)
if not n then return end
qt[n]=qt[n] or reason;P.checks[n]=nil;P.cleanSince[n]=nil;P.reasons[n]=nil
if m and m.base and not (P.conditions[n] and P.conditions[n].manual) then
local c={items={},fluids={},protected={}}
for i,port in ipairs(m.v) do if port==n then
if i<=2 then
c.inventory=true
if not extras.outputOnly[n] then
for _,s in ipairs(((m.r or {})[9] or {})[i] or {}) do c.protected[tostring(s)]=true end
for s,x in pairs(m.base[i]) do c.items[tostring(s)]={x.name,x.count,x.nbt} end
end
else
c.tank=true
for k,a in pairs(m.base[i]) do c.fluids[k]=a end
end
end end
P.conditions[n]=c
end
end
function P.diagnose(r,k,reason)
local seen={}
for _,key in ipairs(r[1]) do
if key=="turtle" then
for n in pairs(ts) do seen[n]=true end
for n,why in pairs(qt) do if why=="turtle" or extras.vanilla(n) then seen[n]=true end end
for _,n in ipairs(extras.grids) do seen[n]=true end
if cf.buffer then seen[cf.buffer]=true end
if extras.relay then seen[extras.relay]=true end
else
for n,g in pairs(mn) do for _,v in ipairs(g) do if mt(key,n,v) then
for _,p in ipairs(v) do if p then seen[p]=true end end
end end end
for n in pairs(qt) do if mt(key,n,{n}) then seen[n]=true end end
end
end
local issue=P.problem(seen)
if issue then issue[4]=k;return issue end
if r[1][1]=="turtle" and fs.exists("grid-active.json") and not extras.gridInFlight then
return {"recovering",cf.buffer or "craft buffer",extras.gridIssue or reason or "Waiting for grid recovery"}
end
return {"machines",k,r[1],reason}
end
function P.isDepot(name)
local base=name and name:gsub("_%d+$","")
return base=="create:depot" or base=="depot"
end
function P.interval()
local seconds=tonumber(cf.machinePollInterval)
if not seconds or seconds<=0 or seconds==math.huge then seconds=1 end
return math.max(50,math.floor(seconds*1000+.5))
end
function P.estimate(r,successes)
if not r[13] then return successes end
local expected=successes*100.0/r[13]
if expected>2147483647 then return 2147483648 end
local rounded=math.floor(expected)
if rounded*r[13]>=successes*100.0 then return rounded end
return math.ceil(expected)
end
function P.required(r)
return not r[12] and r[8] or {}
end
function P.units(r,product)
if r[12] then
local copy={table.unpack(r)}
copy[8]={}
for _,x in ipairs(r[8] or {}) do
if x[1]==product then copy[2]=copy[2]+x[2] else copy[8][#copy[8]+1]=x end
end
return copy
end
local input=r[3][1]
if #r[3]~=1 or #input~=3 or input[2]~=1 or input[3]<=1
or #r[4]>0 or r[5]==0 then return r end
for _,name in ipairs(r[1]) do
if not P.isDepot(name) then return r end
end
local amount=r[2]
for _,extra in ipairs(r[8] or {}) do
if extra[1]~=product or extra[3]==0 then return r end
amount=amount+extra[2]
end
if amount~=input[3] then return r end
local copy={table.unpack(r)}
copy[2]=1;copy[3]={{input[1],1,1}};copy[8]={}
if r[10] then copy[10]=r[10]*amount end
return copy
end
function P.choices(group,product)
if #group==1 then return {P.units(group[1],product)} end
local rows,seen={},{}
for _,encoded in ipairs(group) do
local pattern=P.units(encoded,product)
if pattern[1][1]=="turtle" then rows[#rows+1]=pattern
else
local key=textutils.serialiseJSON({pattern[2],pattern[3],pattern[4],pattern[5],
pattern[6] or 1,pattern[8] or {},pattern[9] or {},pattern[10] or false,pattern[12] or false,pattern[13] or false,pattern[14] or false})
local dest=seen[key]
if not dest then
dest={};for i,x in ipairs(pattern) do dest[i]=x end
dest[1]={};seen[key]=dest;rows[#rows+1]=dest
end
for _,id in ipairs(pattern[1]) do
local found=false
for _,n in ipairs(dest[1]) do if n==id then found=true;break end end
if not found then dest[1][#dest[1]+1]=id end
end
end
end
return rows
end
function P.id(v)
return table.concat({v[1] or "",v[2] or "",v[3] or "",v[4] or ""},"\0")
end
function P.rotate(t,r)
if r[1][1]=="turtle" then return t end
local seen,sorted={},{}
for _,v in ipairs(t) do
local id=P.id(v)
if not seen[id] then seen[id]=true;sorted[#sorted+1]=v end
end
local last=P.cursor[table.concat(r[1],"\0")]
table.sort(sorted,function(a,b)
local x,y=P.id(a),P.id(b)
if last and (x>last)~=(y>last) then return x>last end
return x<y
end)
return sorted
end
P.tickets={};P.awaiting={}
function P.saveRequests()
local name="requests.json"
if next(P.tickets) then wr(name,P.tickets) end
if fs.exists(name..".bak") then fs.delete(name..".bak") end
if not next(P.tickets) and fs.exists(name) then fs.delete(name) end
end
function P.request(q)
if q[9] or q[10] then return end
local id=q[1]
local t={item=q[2],count=q[3],channel=q[4],deadline=q[5],created=q[6],delivery=q.delivery,ports={}}
P.tickets[id]=t
local ok,e=pcall(P.saveRequests)
if not ok then P.tickets[id]=nil;error(e,0) end
end
function P.totals(ss)
if ss.totals then return ss.totals end
local totals={}
for _,name in ipairs(it) do
for _,x in pairs(ss[name][1]) do totals[x.name]=(totals[x.name] or 0)+x.count end
end
for _,fluids in pairs(ss.fluid) do for k,a in pairs(fluids) do
totals["~"..k]=(totals["~"..k] or 0)+a
end end
ss.totals=totals
return totals
end
function P.admitted(q,o,ss)
local t=P.tickets[q[1]]
if not t then return end
for _,j in ipairs(o[2]) do if j.carry then
P.awaiting[j.carry.name]=P.awaiting[j.carry.name] or {}
P.awaiting[j.carry.name][q[1]]=j.carry.batches
end end
local changed=false
for _,n in ipairs(q.emptyPorts or {}) do
P.releaseWaiting(q[1],n)
t.ports[n]=nil;changed=true
if not P.awaiting[n] and not lk[n] then P.untrack(n) end
end
q.emptyPorts=nil
if t.goal then if changed then P.saveRequests() end;return end
local totals=P.totals(ss)
local have=totals[t.item] or 0
for _,other in pairs(P.tickets) do
if other.item==t.item and other.goal then have=math.max(have,other.goal) end
end
t.goal=have+t.count;t.before={}
for _,j in ipairs(o[2]) do if j[1][1][1]=="turtle" then t.grid=true end;if o[1][j[2]][1]==t.item then
for _,x in ipairs(j[3]) do
local lot=o[1][x[1]]
if lot[5]==0 then t.before[lot[1]]=totals[lot[1]] end
end
end end
P.saveRequests()
end
function P.reconnecting(name)
for n in pairs(P.awaiting) do
for _,port in ipairs(P.active[n] or {}) do if name==port then return true end end
end
return false
end
function P.releaseWaiting(id,port)
local owners=P.awaiting[port]
if owners then
owners[id]=nil
if not next(owners) then P.awaiting[port]=nil end
end
end
function P.portFloor(m,item)
local floor={}
local products={ [item]=true }
for _,x in ipairs(m.r[8] or {}) do products[x[1]]=true end
for i=1,4 do for slot,x in pairs(m.base[i]) do
local key=i<=2 and x.name or "~"..slot
if (i%2==1 and m.byName[key]) or (i%2==0 and (products[key] or m.r[13])) then
local k=tostring(i);floor[k]=floor[k] or {}
floor[k][tostring(slot)]=i<=2 and {name=x.name,count=x.count,nbt=x.nbt} or x
end
end end
return floor
end
function P.checkpoint(o,j)
local t=P.tickets[o[17][1]]
local port=t and t.ports[j.activePort]
local m=j.provider
if not port or not m or not port.progress or port.shared or m.head or m.tail then return end
local progress=port.progress
if m.r[12] then
progress.target=o[1][j[2]][3]+(j[17][1].credit or 0)
progress.batches=m.batches
progress.retry=m.retry
if m.r[13] then progress.produced=m.produced;progress.failures=m.failures;progress.placed=m.placed end
end
for _,row in ipairs(m.order) do progress.sent[row.key]=row.sent end
for i,w in ipairs(j[17]) do
local remaining=0;for _,p in ipairs(w[4]) do remaining=remaining+p[3] end
progress.collected[tostring(i)]=(w.credit or 0)+o[1][w[1]][3]-remaining
end
port.floor=P.portFloor(m,port.item)
P.saveRequests()
end
function P.assigned(o,j)
local id=o[17][1];local t=P.tickets[id]
local m=j.provider
if not m then return end
local n=j.activePort
if m.head then
local parent=m.head.provider
local lead=P.tickets[parent.owner]
if lead and lead.ports[n] then lead.ports[n].shared=true;lead.ports[n].progress=nil end
if not t then if lead then P.saveRequests() end;return end
end
if not t then return end
P.releaseWaiting(id,n)
local item=o[1][j[2]][1]
if m.prior then
t.goal=t.goal+(m.prior[t.item] or 0)
m.prior=nil
end
local port={item=item,recipe=j[1][11],floor=P.portFloor(m,item)}
if m.head then port.shared=true
else port.progress={batches=j[12],sent={},collected={}} end
t.ports[n]=port
if port.progress then P.checkpoint(o,j) else P.saveRequests() end
end
function P.forget(id)
local t=P.tickets[id]
if not t then return end
P.tickets[id]=nil
for n in pairs(t.ports) do
P.releaseWaiting(id,n)
if not P.awaiting[n] and P.active[n] and not lk[n] and not P.scanLocks[n] then
P.pending[n]={}
for _,name in ipairs(P.active[n]) do if name and not qt[name] then qt[name]="cleanup" end end
end
end
P.saveRequests()
end
function P.loadRequests()
if not (fs.exists("requests.json") or fs.exists("requests.json.bak") or fs.exists("requests.json.tmp")) then return end
local ok,saved=pcall(rd,"requests.json","{}")
if not ok then lg("Could not read requests. Leaving the file for inspection.");ds.requests=true;rc=true;return end
for id,t in pairs(saved) do
if type(id)=="string" and type(t)=="table" and type(t.item)=="string" and pos(t.count) and type(t.ports)=="table" then
P.tickets[id]=t
local q={id,t.item,t.count,t.channel,t.deadline,t.created,delivery=t.delivery,restart=true}
cq[#cq+1]=q
for n in pairs(t.ports) do
P.awaiting[n]=P.awaiting[n] or {};P.awaiting[n][id]=true
end
end
end
table.sort(cq,function(a,b)
local x,y=P.tickets[a[1]],P.tickets[b[1]]
if a[6]~=b[6] then return a[6]<b[6] end
if x.item~=y.item then return x.item<y.item end
if x.goal~=y.goal then return (x.goal or math.huge)<(y.goal or math.huge) end
return a[1]<b[1]
end)
end
function P.ratios(r)
local amounts,slots={},{}
for _,x in ipairs(r[3]) do
slots[x[1]]=x[2]
for i=3,#x,2 do amounts[x[1]]=(amounts[x[1]] or 0)+x[i] end
end
for _,x in ipairs(r[4]) do amounts["~"..x[1]]=x[2];slots["~"..x[1]]=0 end
return amounts,slots
end
function P.reconcileLegacy(q)
local ticket=P.tickets[q[1]]
if not ticket then return true end
for n,info in pairs(ticket.ports) do
local v=P.active[n];local owners=P.awaiting[n]
if v and owners and owners[q[1]] and not info.progress then
local exclusive=true
for id in pairs(owners) do if id~=q[1] then exclusive=false;break end end
for _,port in ipairs(v) do if port and (lk[port] or P.scanLocks[port] or qt[port]) then exclusive=false;break end end
if exclusive then
local r
for _,pattern in ipairs(P.choices(db[info.item] or {},info.item)) do if pattern[11]==info.recipe then r=pattern;break end end
if not r then return false,{"recipe_missing",info.item} end
local ok,frame=pcall(P.read,v)
if not ok then return false,{"offline",n} end
local inputs=P.ratios(r)
local products={[info.item]=true};for _,x in ipairs(r[8] or {}) do products[x[1]]=true end
local function itemRows(data)
local result={}
for slot,x in pairs(data[2]) do
if products[x.name] and not (v[1]==v[2] and inputs[x.name]) and not keep(r,v,v[2],slot) then result[slot]=x end
end
return result
end
local function fluidRows(data)
local result={}
for name,count in pairs(data[4]) do if count>0 and products["~"..name] and not (v[3]==v[4] and inputs["~"..name]) then result[name]=count end end
return result
end
local items,fluids=itemRows(frame),fluidRows(frame)
if next(items) then P.returnItems(v[2],items,{}, {},nil,true) end
if next(fluids) then extras.importFluids(v[4],{source=fluids,mode="blacklist",cleanup=true,refused={}}) end
if next(items) or next(fluids) then
local good,after=pcall(P.read,v)
if not good then return false,{"offline",n} end
local left=itemRows(after);local slot,x=next(left)
if slot then return false,{"storage_capacity",x.name,x.count} end
local name,count=next(fluidRows(after))
if name then return false,{"fluid_storage_capacity","~"..name,count} end
for i,values in pairs(info.floor or {}) do
local index=tonumber(i)
for slot,x in pairs(values) do
local key=index<=2 and tonumber(slot) or slot
local current=after[index][key]
if index<=2 then
if not P.same(x,current) then values[slot]=nil
elseif current.count<x.count then values[slot]={name=x.name,count=current.count,nbt=x.nbt} end
elseif (current or 0)<x then values[slot]=current or 0 end
end
end
P.saveRequests()
lg("Recovered visible outputs to storage for "..q[1].." on "..n)
end
end
end
end
return true
end
function P.feedSlot(r,placed,key,slot)
if not r[13] or placed and placed[tostring(slot)]==key then return true end
for _,x in ipairs(r[3]) do
if x[1]==key then
for i=2,#x,2 do if x[i]==slot then return true end end
end
end
return false
end
function P.readRunning(q,ss,remaining)
local ticket=P.tickets[q[1]]
local result,totals={},P.totals(ss)
local assigned,timedAssigned=0,0
q.emptyPorts={}
local function only(t) local first=next(t);return first and not next(t,first) end
for n,info in pairs(ticket.ports) do
local v=P.active[n]
if v and P.awaiting[n] and P.awaiting[n][q[1]] then
local k,r=info.item
for _,pattern in ipairs(P.choices(db[k] or {},k)) do
if pattern[11]==info.recipe then r=pattern;break end
end
if not r then return nil,{"recipe_missing",k} end
local ok,frame=pcall(P.read,v)
if not ok then return nil,{"offline",n} end
local per,slots=P.ratios(r)
local base={{},{},{},{}}
for i,values in pairs(info.floor or {}) do
local index=tonumber(i)
for s,x in pairs(values) do base[index][index<=2 and tonumber(s) or s]=index<=2 and {name=x.name,count=x.count,nbt=x.nbt} or x end
end
P.lower(base,frame)
local sent,visible={},{}
local placed=info.progress and info.progress.placed
for s,x in pairs(frame[1]) do
if per[x.name] and (v[1]~=v[2] or P.feedSlot(r,placed,x.name,s)) and not keep(r,v,v[1],s) then visible[x.name]=(visible[x.name] or 0)+P.delta(base[1][s],x) end
end
for name,a in pairs(frame[3]) do visible["~"..name]=a-(base[3][name] or 0) end
local output=0
for s,x in pairs(frame[2]) do
if x.name==k and not keep(r,v,v[2],s) then output=output+P.delta(base[2][s],x) end
end
if fl(k) then output=(frame[4][k:sub(2)] or 0)-(base[4][k:sub(2)] or 0) end
local unit=r[2]
for _,x in ipairs(r[8] or {}) do if x[1]==k then unit=unit+x[2] end end
local progress=info.progress
local credit,sets,owed
if r[12] and type(progress)=="table" and pos(progress.batches) and pos(progress.target) and type(progress.sent)=="table" and type(progress.collected)=="table" then
sets=progress.batches
credit={math.min(progress.target,math.max(0,tonumber(progress.collected["1"]) or 0))}
owed=progress.target-credit[1]
if k==ticket.item then
owed=math.max(0,math.min(owed,remaining-timedAssigned))
timedAssigned=timedAssigned+owed
end
if owed<=0 then sets=0 end
local observed=0
if output>0 and not (per[k] and (fl(k) and v[3]==v[4] or not fl(k) and v[1]==v[2])) then
observed=output>=owed and sets or math.min(sets,math.ceil(output/unit))
end
if r[12]==true and observed<sets then
for slot,x in pairs(frame[2]) do
if x.name~=k and not (v[1]==v[2] and per[x.name] and P.feedSlot(r,placed,x.name,slot)) and not keep(r,v,v[2],slot) then observed=math.min(sets,observed+P.delta(base[2][slot],x)) end
end
end
for key,a in pairs(per) do
sent[key]=math.min(sets*a,math.max(observed*a,tonumber(progress.sent[key]) or 0,visible[key] or 0))
end
elseif type(progress)=="table" and pos(progress.batches) and type(progress.sent)=="table" and type(progress.collected)=="table"
and only(P.awaiting[n]) and not lk[n] then
credit={};local units,seen,received={},{},{}
local products={{k,r[2],r[5]}}
for _,x in ipairs(P.required(r)) do products[#products+1]=x end
for i,x in ipairs(products) do
local amount=tonumber(progress.collected[tostring(i)]) or 0
credit[i]=math.max(0,math.min(progress.batches*x[2],amount))
units[x[1]]=(units[x[1]] or 0)+x[2]
received[x[1]]=(received[x[1]] or 0)+credit[i]
end
for slot,x in pairs(frame[2]) do
if units[x.name] and not (v[1]==v[2] and per[x.name]) and not keep(r,v,v[2],slot) then
seen[x.name]=(seen[x.name] or 0)+P.delta(base[2][slot],x)
end
end
for name,a in pairs(frame[4]) do local key="~"..name
if units[key] and not (v[3]==v[4] and per[key]) then seen[key]=math.max(0,a-(base[4][name] or 0)) end
end
local ready=0
for key,a in pairs(units) do ready=math.max(ready,math.ceil(((received[key] or 0)+(seen[key] or 0))/a)) end
sets=math.min(progress.batches,ready)
for key,a in pairs(per) do
sent[key]=math.min(progress.batches*a,math.max(0,tonumber(progress.sent[key]) or 0,ready*a+(visible[key] or 0)))
sets=math.max(sets,math.ceil(sent[key]/a))
end
local outstanding=false
for i,x in ipairs(products) do if sets*x[2]>credit[i] then outstanding=true;break end end
if not outstanding then sets=0 end
else
local ready=math.ceil(output/unit)
sets=ready
for key,a in pairs(per) do
sent[key]=ready*a+(visible[key] or 0)
sets=math.max(sets,math.ceil(sent[key]/a))
end
local earlier=0
local lead=lk[n]
if lead and lead.provider and lead.provider.r[11]==r[11] then
for _,p in ipairs(lead[17][1][4]) do earlier=earlier+p[3] end
earlier=math.ceil(earlier/unit)
end
for id,count in pairs(P.awaiting[n]) do
if id~=q[1] and type(count)=="number" then earlier=earlier+count end
end
if earlier>0 then
sets=math.max(0,sets-earlier)
for key,a in pairs(per) do sent[key]=math.max(0,sent[key]-earlier*a) end
end
if k==ticket.item then
local limit=math.max(0,math.ceil(remaining/unit)-assigned)
if only(ticket.ports) and assigned==0 and earlier==0 and only(P.awaiting[n]) and not lead then
local done=math.floor((ticket.count-remaining)/unit)
for key,a in pairs(per) do
local before=ticket.before and ticket.before[key]
if before then
for _,other in pairs(P.tickets) do
if other~=ticket and other.before and other.before[key] then before=nil;break end
end
end
if before then
sent[key]=math.max(sent[key],before-(totals[key] or 0)-done*a)
sets=math.max(sets,math.ceil(sent[key]/a))
end
end
end
sets=math.min(sets,limit);assigned=assigned+sets
end
end
if sets>0 then
for key,a in pairs(per) do sent[key]=math.min(sets*a,sent[key]) end
result[#result+1]={name=n,ports=v,base=base,key=k,r=r,per=per,slots=slots,sent=sent,placed=placed,batches=sets,credit=credit,owed=owed,retry=progress and progress.retry,produced=progress and progress.produced,failures=progress and progress.failures}
else
q.emptyPorts[#q.emptyPorts+1]=n
end
end
end
return result
end
function P.seedRunning(rows,t,j,get)
local indexed,seen,ordered={},{},{}
for _,c in ipairs(rows) do
local function produces(k)
indexed[k]=indexed[k] or {}
indexed[k][#indexed[k]+1]=c
end
produces(c.key)
for _,x in ipairs(P.required(c.r)) do produces(x[1]) end
end
local function visit(c)
if seen[c] then return end
seen[c]=true
for key,per in pairs(c.per) do
if c.sent[key]<c.batches*per then
for _,prior in ipairs(indexed[key] or {}) do visit(prior) end
end
end
ordered[#ordered+1]=c
end
for _,c in ipairs(rows) do visit(c) end
for _,c in ipairs(ordered) do
local h,d={},{}
for key,per in pairs(c.per) do
local need=c.batches*per-c.sent[key]
if need>0 and not get(key,need,c.slots[key],h) then return false end
end
for _,x in ipairs(h) do local p=t[x[1]][5];if p>0 then d[p]=true end end
local r={};for i,x in ipairs(c.r) do r[i]=x end
local job={r,#t+1,h,d,0,carry=c}
job[12]=c.batches;job[25]=c.batches;job[17]={}
j[#j+1]=job
local function product(k,n,slot,limit)
local credited=c.credit and c.credit[#job[17]+1] or 0
local a=c.owed or math.max(0,n*c.batches-credited)
t[#t+1]={k,a,a,{},#j,running=true}
job[17][#job[17]+1]={#t,slot,limit,unit=n,credit=credited}
end
product(c.key,r[2],r[5],r[6])
for _,x in ipairs(P.required(r)) do product(x[1],x[2],x[3],x[4]) end
end
return true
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
local quota=0
if r[12] then
for _,id in ipairs(ids) do
local product=t[j[id][2]]
quota=quota+product[3]-product[2]
end
end
local left=ct
local lanes=math.min(ct,j[ids[1]].width or 1)
if r[13] then lanes=math.min(lanes,math.max(1,math.ceil(quota/r[2]))) end
local width=lanes
local turtleJob=r[1][1]=="turtle"
local full=turtleJob and ct>lanes*bm
while left>0 do
local bc=full and bm or math.ceil(left/lanes);left=left-bc;lanes=lanes-1
if lanes==0 and left>0 then lanes=math.min(width,left);full=left>lanes*bm end
local h,dep={},{};if turtleJob then for z in pairs(d) do dep[z]=true end end
for _,q in ipairs(ord) do
local a=q[2]*bc
while a>0 do local p=q[3][q[4]];local b=math.min(a,p[2]);h[#h+1]={p[1],b,q[1]};p[2]=p[2]-b;a=a-b;if p[2]==0 then q[4]=q[4]+1 end end
end
if not turtleJob then for _,x in ipairs(h) do local producer=nt[x[1]][5];if producer>0 then dep[producer]=true end end end
local v={r,#nt+1,h,dep,0};v.stack=j[ids[1]].stack;v[12]=bc;v[17]={};v[25]=bm
v.carry=j[ids[1]].carry
nj[#nj+1]=v
for i,w in ipairs(j[ids[1]][17]) do
local k=t[w[1]][1];local a=t[w[1]][3]/j[ids[1]][12]*bc
if r[12] then
if r[13] then a=math.min(quota,math.ceil(math.ceil(quota/r[2])/(lanes+1))*r[2])
else a=left==0 and quota or math.min(quota,r[2]*bc) end
quota=quota-a
end
nt[#nt+1]={k,a,a,{},#nj};v[17][i]={#nt,w[2],w[3],unit=w.unit,credit=w.credit}
outs[i]=outs[i] or {};outs[i][#outs[i]+1]={#nt,a}
end
end
local at={}
for _,id in ipairs(ids) do
for i,w in ipairs(j[id][17]) do
local a=t[w[1]][3]-(r[12] and t[w[1]][2] or 0);local q={};mp[w[1]]=q;at[i]=at[i] or 1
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
local selected,keys={},{}
local timed=false
local rates,probabilities={},{}
for _,job in ipairs(j) do
if job[1][13] then
local id=job[1][11]
local entry=rates[id]
if not entry then
entry={name=t[job[2]][1],chance=job[1][13],attempts=0}
rates[id]=entry;probabilities[#probabilities+1]=entry
end
entry.attempts=entry.attempts+job[12]
end
if job[1][12] then timed=true end
local r=job[1];local key=keys[r] or textutils.serialiseJSON(r,{allow_repetitions=true});keys[r]=key
selected[key]=(selected[key] or 0)+job[12]
end
local route={};for key,n in pairs(selected) do route[#route+1]=key.."="..n end
table.sort(route);sig[#sig+1]=route
return {item=k,count=a,ready=true,timed=timed,chances=next(probabilities) and probabilities or nil,rows=rows,token=textutils.serialiseJSON(sig),jobs=#j}
end
local function partialPlan(k,a,stock,detail)
local have,made,by,active,undo={},{},{},{},{}
local unitGroups={}
local function options(n)
if not unitGroups[n] then
local rows={}
for i,r in ipairs(db[n] or {}) do rows[i]=P.units(r,n) end
unitGroups[n]=rows
end
return unitGroups[n]
end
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
local function produce(n,r,batches,depth,allowMissing,goal)
local successes=batches
batches=P.estimate(r,successes)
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
emit(n,r[13] and math.min(goal or math.huge,r[2]*successes) or r[2]*batches);for _,v in ipairs(P.required(r)) do emit(v[1],v[2]*batches) end
return true
end
local function useStock(n,q,depth,strictOnly)
if q<=0 or depth>=64 or not step() then return q end
local choices=options(n);local eligible={}
for _,r in ipairs(choices) do
if not active[r] and not limited then
local out=output(n,r);local batches=math.ceil(q/out)
if produce(n,r,batches,depth,false,q) then add(made,n,-q);return 0 end
eligible[#eligible+1]={r,out,batches-1}
end
end
if strictOnly and #eligible<=1 or #choices==1 and choices[1][13] then return q end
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
local candidates=options(n)
for _,r in ipairs(candidates) do
if not active[r] and not limited then
local batches=math.ceil(q/output(n,r))
if produce(n,r,batches,depth,true,q) then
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
local function plan(k,a,preview,expected,target,automatic,view)
assert(type(k)=="string" and type(a)=="number" and a<=2147483647 and a>0 and a%1==0)
if k:sub(1,6)=="fluid:" then k="~"..k:sub(7) end
view=view or {}
local t,j,u,ac={},{},{},{}
local er,depth,tries=nil,0,0
local it,ft,si,sf=it,ft,si,sf
local ss=view.ss
if not ss then
view.depotRevision=ioState.revision or 0
local q=reads()
if view.seed then
for n,row in pairs(view.seed) do
if st[n] then q.data[n]={list=row.list,tanks=row.tanks,fluids=row.fluids} end
end
view.seed=nil
end
for _,n in ipairs(it) do q.inventory(n) end
for _,n in ipairs(ft) do q.tank(n) end
local data=q.run(true)
ss={fluid={},capacity={}}
for _,n in ipairs(it) do
local d=data[n]
if not d.list or not d.size then ss[n]={{},0};ss.offline=n
else ss[n]={d.list,d.size} end
end
for _,n in ipairs(ft) do
local d=data[n]
if not d.fluids then ss.fluid[n]={};ss.capacity[n]=0;ss.offline=n
else ss.fluid[n]=d.fluids;ss.capacity[n]=extras.capacity(n,nil,d) end
end
view.ss,view.machines,view.stack,view.limits=ss,reads(),{},{}
end
if target and ss.offline then return nil,{"offline",ss.offline} end
local machines=view.machines
view.online=view.online or {}
local function online(v)
if view.online[v]==nil then view.online[v]=on(v) end
return view.online[v]
end
local sk,sl={},view.stack
local ih=inflight()
ih.revision=view.depotRevision or ih.revision
for _,n in ipairs(si) do for s,v in pairs(ss[n][1]) do
local prev=#t;mk(v.name,n,s,v.count,t,ih);if #t>prev then local p=t[#t][4][1];p.expectNBT=true;p.nbt=v.nbt end
if not sk[v.name] or sk[v.name][3]<v.count then sk[v.name]={n,s,v.count} end
end end
for _,n in ipairs(sf) do for k,v in pairs(ss.fluid[n]) do mk("~"..k,n,0,v,t,ih) end end
local restart=view.restart
if restart then
local ticket=P.tickets[restart[1]]
if ss.offline then return nil,{"offline",ss.offline} end
for kind,containers in pairs(pol) do for n in pairs(containers) do
if not peripheral.hasType(n,kind=="itemContainers" and "inventory" or "fluid_storage") then return nil,{"offline",n} end
end end
if ticket.grid and fs.exists("grid-active.json") then return nil,{"recovering",cf.buffer} end
if ticket.goal then
a=math.min(ticket.count,math.max(0,ticket.goal-(P.totals(ss)[k] or 0)))
restart.credit=ticket.count-a
if a==0 then return {{},{},0,{},false,false,{}} end
end
end
if target then
for _,o in pairs(qs) do if o[17][2]==k then return nil,{"already_requested",k} end end
local have=0
for _,entry in ipairs(t) do if entry[1]==k then have=have+entry[2] end end
if automatic then
for kind,containers in pairs(pol) do
for n in pairs(containers) do
if not peripheral.hasType(n,kind=="itemContainers" and "inventory" or "fluid_storage") then
return nil,{"offline",n}
end
end
end
if fl(k) then
for n,b in pairs(ss.fluid) do if not allow(n,k,false) then have=have+avail(k,n,0,b[k:sub(2)] or 0,ih) end end
else
for _,n in ipairs(it) do if not allow(n,k,false) then
for slot,v in pairs(ss[n][1]) do if v.name==k then have=have+avail(k,n,slot,v.count,ih) end end
end end
end
if a~=math.min(automatic.limit,target-have) then return nil,{"plan_changed",k,a} end
elseif have+a>target then return nil,{"plan_changed",k,a,have} end
end
local function rb(x,y,z)
for i=#u,x+1,-1 do local v=u[i];v[1][2]=v[1][2]+v[2];u[i]=nil end
for i=#t,y+1,-1 do t[i]=nil end
for i=#j,z+1,-1 do j[i]=nil end
end
local function tb(r,ip,limits)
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
if tu then for z=3,#v,2 do bm=math.min(bm,math.floor(lim/v[z])) end
else limits[k]=lim end
end
return bm
end
local function takeAvailable(k,a,s,b)
if a<=0 or s==-1 and not restart then return a end
for i,v in ipairs(t) do
if (s~=-1 or v.running) and v[1]==k and v[2]>0 then
local n=math.min(a,v[2])
u[#u+1]={v,n};v[2]=v[2]-n
b[#b+1]={i,n,s};a=a-n
if a==0 then return 0 end
end
end
return a
end
local get
local pools={}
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
if m=="turtle" then for n,v in pairs(ts) do if not sn[n] and not st[n] and not qt[n] and not P.scanLocks[n] and not rr[n] and (v[1] or lk[n]) and os.epoch("utc")-v[2]<5000 and peripheral.hasType(n,"inventory") then sn[n]=true;mc=mc+1 end end
else for n,g in pairs(mn) do for _,v in ipairs(g) do
local ok=mt(m,n,v) and online(v) and (#r[3]==0 or v[1]) and (#r[4]==0 or v[3]) and (fl(k) and v[4] or not fl(k) and v[2]);for _,n in ipairs(v) do if n and (qt[n] or P.scanLocks[n] or sn[n]) then ok=false end end
if ok then mc=mc+1;for _,n in ipairs(v) do if n then sn[n]=true end end end
end end end
end
local gridCount,gridReason=extras.gridCount(r)
mc=mc+gridCount
local out=r[2];for _,v in ipairs(r[8] or {}) do if v[1]==k then out=out+v[2] end end
local ct=P.estimate(r,math.ceil(a/out));local bm=1
if ct>64*(cf.limit or 4096) then ok=false;er={"planning_limit",k,a} end
if mc==0 then ok=false;er=P.diagnose(r,k,gridReason) end
local tu=#r[1]==1 and r[1][1]=="turtle"
local ip,fp,demands,stackLimits={},{},{},{}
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
local markU,markT,markJ=#u,#t,#j
for _,d in ipairs(demands) do d.mark=#d[4] end
for _,d in ipairs(demands) do if not get(d[1],d[2],d[3],d[4]) then ok=false;break end end
if not ok and #demands>1 and er and er[1]=="ingredients" then
local why=er;rb(markU,markT,markJ)
for _,d in ipairs(demands) do for i=#d[4],d.mark+1,-1 do d[4][i]=nil end end
ok=true
for i=#demands,1,-1 do
local d=demands[i]
if not get(d[1],d[2],d[3],d[4]) then ok=false;er=why;break end
end
end
end
if ok then
bm=tb(r,ip,stackLimits)
if not tu then
local best,candidates=0,{}
for n,g in pairs(mn) do for _,v in ipairs(g) do
for _,m in ipairs(r[1]) do if mt(m,n,v) and online(v) then
extras.machineReads(machines,v,r,false,k);candidates[#candidates+1]=v;break
end end
end end
local limits=machines.run(true)
for _,v in ipairs(candidates) do
best=math.max(best,extras.machineBatch(r,k,v,bm,limits))
end
local count,used=0,{}
for _,v in ipairs(candidates) do
local usable=extras.machineBatch(r,k,v,bm,limits)>0
for _,n in ipairs(v) do if used[n] then usable=false end end
if usable then count=count+1;for _,n in ipairs(v) do if n then used[n]=true end end end
end
bm=best;mc=math.min(mc,count)
end
if s==-1 and (view.shares or 1)>1 and mc%view.shares==0 then mc=mc/view.shares end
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
local quantity=r[13] and math.min(a,r[2]*bc) or r[2]*bc
t[#t+1]={k,quantity,quantity,{},id}
local ji={r,#t,h,d,0};j[id]=ji;ji.width=mc;ji.stack=stackLimits;ji[12]=bc;ji[25]=bm;ji[17]={{#t,r[5],r[6]}}
for _,v in ipairs(P.required(r)) do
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
pools[k]=pools[k] or P.choices(db[k],k)
local choices=pools[k]
local unavailable
for _,r in ipairs(choices) do
if attempt(k,a,s,b,r) then depth=depth-1;return true end
if er and (er[1]=="quarantined" or not unavailable and er[1]=="busy") then unavailable=er end
end
local firstError=er and er[1]=="machines" and unavailable or er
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
if restart then
local rows,why=P.readRunning(restart,ss,a)
if not rows then return nil,why end
if not P.seedRunning(rows,t,j,get) then return nil,er end
end
local stockCount=#t
local ok
if view.refill then
local m=view.refill
local counts={}
for _,lot in ipairs(t) do counts[lot[1]]=(counts[lot[1]] or 0)+lot[2] end
for _,row in ipairs(m.order) do a=math.min(a,math.floor((counts[row.key] or 0)/row.per)) end
a=math.max(1,a)
local h,d={},{}
pools[k]={}
for _,row in ipairs(m.order) do
if not get(row.key,row.per*a,next(row.preferred) or 0,h) then return nil,er end
end
for _,x in ipairs(h) do local index=t[x[1]][5];if index>0 then d[index]=true end end
local consumer={{{"refill"}},h[1][1],h,d,0}
consumer[12]=a;consumer[17]={};consumer[25]=a
j[#j+1]=consumer
ok=true
else ok=get(k,a,-1,b) end
if not ok then
local detail=er or {"recipe",k,a}
if preview and not view.probe then rb(0,stockCount,0);return partialPlan(k,a,t,detail) end
return nil,detail
end
t,j=group(t,j)
if #j>(cf.limit or 4096) then return nil,{"planning_limit",k,a} end
local summary
do
if view.probe then
summary={ready=true}
else summary=planSummary(k,a,t,j) end
if expected and summary.token~=expected then return nil,{"plan_changed",k,a} end
end
local ok,e=cap(t,j,ss,preview,view.limits);if not ok then
if preview then summary.ready=false;summary.token=nil;summary.detail=e;return summary end
return nil,e
end
if preview then return summary end
if summary.timed or view.refill then
for _,job in ipairs(j) do
for _,x in ipairs(job[3]) do
local lot=t[x[1]]
if lot[5]>0 and lot[1]~=k then lot.spare=(lot.spare or lot[3])-x[2] end
end
end
end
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
extras.grids={};extras.gridQ={};extras.relayOrder={};extras.crafterTypes={}
function extras.crafterType(n)
local kinds=table.pack(pcall(peripheral.getType,n))
if kinds[1] then for i=2,kinds.n do local kind=kinds[i];if type(kind)=="string" and (kind=="minecraft:crafter" or kind:match("^minecraft:crafter_%d+$")) then return true end end end
return false
end
function extras.vanilla(n)
return type(n)=="string" and (n:match("^minecraft:crafter_%d+$")~=nil or extras.crafterTypes[n]==true)
end
function extras.crafterNames(names)
local grids,seen,complete={},{},true
for _,n in ipairs(names or peripheral.getNames()) do
if not seen[n] then
seen[n]=true
if not n:match("^minecraft:crafter_%d+$") and extras.crafterTypes[n]==nil then extras.crafterTypes[n]=extras.crafterType(n) end
if extras.vanilla(n) then
grids[#grids+1]=n
if not peripheral.hasType(n,"inventory") then complete=false end
end
end
end
for n in pairs(extras.crafterTypes) do if not seen[n] then extras.crafterTypes[n]=nil end end
return grids,complete
end
function extras.gridConnected(relay,buffer,grids)
if cf.buffer~=buffer or extras.relay~=relay or not relay or not buffer or not peripheral.isPresent(relay) or not peripheral.hasType(buffer,"inventory") then return false end
local live,complete=extras.crafterNames()
if not complete or #live~=#grids then return false end
local expected={};for _,n in ipairs(grids) do expected[n]=true end
for _,n in ipairs(live) do if not expected[n] then return false end end
return true
end
function extras.turtleReady(n,v)
return v and v[1] and not st[n] and not qt[n] and not P.scanLocks[n] and not lk[n] and not rr[n]
and os.epoch("utc")-v[2]<5000 and peripheral.hasType(n,"inventory")
end
function extras.role(n)
if extras.vanilla(n) then return "Vanilla crafter" end
if n==cf.buffer then return "Craft buffer" end
if n==cf.commandBox then return "TBOX" end
if n==cf.commandFluidBox then return "Shell fluid TBOX" end
if n==extras.relay then return "Redstone relay" end
end
function extras.reserved(n)
return n and (extras.vanilla(n) or n==cf.buffer or n==extras.relay)
end
function extras.special(n) return extras.reserved(n) or n and (n==cf.commandBox or n==cf.commandFluidBox) end
function extras.attachment(n,present)
P.idle={}
local t=extras.relayOrder
local known=false
for i=#t,1,-1 do if t[i]==n then known=true;if not present then table.remove(t,i) end end end
if present and not known and (n:match("^redstone_relay_%d+$") or n:match(":redstone_relay_%d+$") or peripheral.hasType(n,"redstone_relay")) then t[#t+1]=n end
if not present and n==extras.relay then extras.gridLow=nil end
if not present then extras.crafterTypes[n]=nil end
end
function extras.discover()
local types={["create:item_vault"]="itemContainers",["create_connected:item_silo"]="itemContainers",
["create:fluid_tank"]="fluidContainers",["create_connected:fluid_vessel"]="fluidContainers"}
local names,assigned,relays=peripheral.getNames(),{},{}
local grids=extras.crafterNames(names)
local changed=cf.crafter~=nil
cf.crafter=nil
cf.autoSeen=cf.autoSeen or {}
for _,key in ipairs({"itemContainers","fluidContainers"}) do
if type((cf[key] or {})[1])=="string" then
local byName={}
for _,name in ipairs(cf[key]) do byName[name]=true end
cf[key]=byName;changed=true
end
end
for _,key in ipairs({"itemContainers","fluidContainers"}) do
for n in pairs(cf[key] or {}) do
if type(n)=="string" and (n==cf.commandBox or n==cf.commandFluidBox or extras.vanilla(n)) then cf[key][n]=nil;changed=true end
end
end
for key,g in pairs(cf.machines or {}) do
for i=#g,1,-1 do
local reserved=false
for _,n in ipairs(g[i]) do if n and (extras.vanilla(n) or n==cf.commandBox or n==cf.commandFluidBox) then reserved=true;break end end
if reserved then table.remove(g,i);changed=true end
end
if #g==0 then cf.machines[key]=nil;changed=true else for _,v in ipairs(g) do for _,n in ipairs(v) do if n then assigned[n]=true end end end end
end
if cf.commandBox then assigned[cf.commandBox]=true end
for _,n in ipairs(names) do
local kind=types[n:match("^(.+)_%d+$")]
if kind and not cf.autoSeen[n] and peripheral.hasType(n,kind=="itemContainers" and "inventory" or "fluid_storage") then
if not st[n] and not assigned[n] and not extras.special(n) and not extras.ioEndpoint(n) then
cf[kind]=cf[kind] or {};cf[kind][n]=true
end
cf.autoSeen[n]=true;changed=true
elseif extras.vanilla(n) then
for _,k in ipairs({"itemContainers","fluidContainers"}) do
if cf[k] and cf[k][n]~=nil then cf[k][n]=nil;changed=true end
end
elseif n:match("^redstone_relay_%d+$") or n:match(":redstone_relay_%d+$") or peripheral.hasType(n,"redstone_relay") then relays[n]=true end
end
local order,boot={},{}
if not extras.discovered and cf.firstRelay and relays[cf.firstRelay] then
order[1]=cf.firstRelay;relays[cf.firstRelay]=nil
end
extras.discovered=true
for _,n in ipairs(extras.relayOrder) do if relays[n] then order[#order+1]=n;relays[n]=nil end end
for n in pairs(relays) do boot[#boot+1]=n end
local function earlier(a,b)
local x,y=tonumber(a:match("_(%d+)$")) or 0,tonumber(b:match("_(%d+)$")) or 0
if x==y then return a<b end;return x<y
end
table.sort(boot,earlier);table.sort(grids,earlier)
for _,n in ipairs(boot) do order[#order+1]=n end
if order[1]~=extras.relay or table.concat(grids,"\0")~=table.concat(extras.grids,"\0") then
extras.gridRevision=(extras.gridRevision or 0)+1
end
if cf.firstRelay~=order[1] then cf.firstRelay=order[1];changed=true end
extras.relayOrder=order;extras.relay=order[1];extras.grids=grids
if changed then rg();wr("network.json",cf) end
end
function extras.gridCount(r,owner)
if #r[1]~=1 or r[1][1]~="turtle" then return 0 end
for _,x in ipairs(r[3]) do for i=3,#x,2 do if x[i]~=1 then return 0,"Vanilla crafter requires one item per recipe cell" end end end
if not extras.relay or not peripheral.isPresent(extras.relay) then return 0,"No connected redstone relay" end
if not cf.buffer then return 0,"Craft buffer not configured (peripheral set buffer)" end
if fs.exists("grid-active.json") and not extras.gridInFlight then return 0,"Interrupted craft: awaiting automatic recovery of shared buffer" end
if P.scanLocks[cf.buffer] and P.scanLocks[cf.buffer]~=owner then return 0,"Craft buffer in use by scan" end
if qt[extras.relay] then return 0,"Relay quarantined: "..extras.relay end
if qt[cf.buffer] then return 0,"Craft buffer quarantined: "..cf.buffer end
if not peripheral.isPresent(cf.buffer) then return 0,"Craft buffer disconnected: "..cf.buffer end
local grids=extras.grids
local stale=#grids==0
for _,n in ipairs(grids) do if not peripheral.isPresent(n) then stale=true;break end end
if stale then grids=extras.crafterNames() end
if #grids==0 then return 0,"No connected vanilla crafter" end
for _,n in ipairs(grids) do
if P.scanLocks[n] and P.scanLocks[n]~=owner then return 0,"Crafter in use by scan: "..n end
if qt[n] then return 0,"Crafter quarantined: "..n end
end
return #grids,nil,grids
end
local function isBox(n)
if extras.special(n) then return true end
if extras.ioEndpoint(n) then return true end
return false
end
local function add(k,v)
for _,n in ipairs(v) do if n and (st[n] or isBox(n) or n==tn or ts[n]) then return end end
mn[k]=mn[k] or {}
mn[k][#mn[k]+1]=v
end
local function rf()
extras.observe();mn={};P.rebuildPorts=true
local ex,outputs={},{}
for _,g in pairs(cf.machines or {}) do for _,v in ipairs(g) do
for _,n in ipairs(v) do if n then ex[n]=true end end
if v[1] then outputs[v[1]]=false end
if v[2] and outputs[v[2]]==nil then outputs[v[2]]=true end
end end
extras.outputOnly=outputs
for k,g in pairs(cf.machines or {}) do for _,v in ipairs(g) do add(k,v) end end
for _,n in ipairs(peripheral.getNames()) do
local k=n:gsub("_%d+$","")
if k~=n and n~=tn and not ts[n] and not st[n] and not isBox(n) and not ex[n] and not (cf.machines or {})[k] and not (cf.machines or {})[k:match("[^:]+$")] then
if peripheral.hasType(n,"inventory") or peripheral.hasType(n,"fluid_storage") then
local i=peripheral.hasType(n,"inventory") and n or false
local f=peripheral.hasType(n,"fluid_storage") and n or false
add(k,{i,i,f,f})
end
end
end
end
extras.discover()
rf()
local function cand(r)
local t={}
for _,k in ipairs(r[1]) do
if k=="turtle" then
local workers={}
for n,v in pairs(ts) do if extras.turtleReady(n,v) and not isBox(n) then workers[#workers+1]=n end end
table.sort(workers)
for _,n in ipairs(workers) do t[#t+1]={n,n,false,false,n} end
local count,_,grids=extras.gridCount(r)
if count>0 then for _,n in ipairs(grids) do t[#t+1]={n,n,false,false,n,vanilla=true} end end
else
for n,g in pairs(mn) do for _,v in ipairs(g) do if mt(k,n,v) and on(v) then t[#t+1]=v end end end
end
end
return P.rotate(t,r)
end
local function mv(h,phase,gridOutput,removed)
if not cf.verifyTransfers and gridOutput and (phase=="i" or phase=="o") then
local counts,moves,groups,by={},{},{},{}
local at=cf.profileTransfers and os.epoch("utc")
local function fail(i,e)
local x=h[i];local detail=textutils.serialiseJSON({x[1],x[2],x[3],x[4],x[5],x[6]}).." "..tostring(e)
counts.error=counts.error or detail;counts.errors=counts.errors or {};counts.errors[i]=detail
end
for i,x in ipairs(h) do
x.checked=nil
if not pos(x[5]) or x[5]>2147483647 then fail(i,"Invalid transfer size") else
local key=table.concat({x[1],x[2],x[3],x[4],x[6],tostring(x.expectNBT),tostring(x.nbt)},"\0")
local g=by[key]
if not g or g.total+x[5]>2147483647 then g={x=x,total=0,ids={}};groups[#groups+1]=g;by[key]=g end
g.total=g.total+x[5];g.ids[#g.ids+1]=i
end
end
for _,g in ipairs(groups) do moves[#moves+1]=function()
local x,a=g.x,g.total;local ok,z
if x[2]==0 then ok,z=pcall(pc,x[1],"pushFluid",x[3],a,(x[6]:gsub("^~","")))
elseif x[1]==tn then ok,z=pcall(pc,x[3],"pullItems",tn,x[2],a,x[4])
else ok,z=pcall(pc,x[1],"pushItems",x[3],x[2],a,x[4]) end
if not ok or type(z)~="number" or z%1~=0 or z<0 or z>a then
counts.unknown=counts.unknown or {};for _,i in ipairs(g.ids) do counts.unknown[i]=true;fail(i,z) end;return
end
for _,i in ipairs(g.ids) do local moved=math.min(z,h[i][5]);counts[i]=moved;z=z-moved end
end end
pj(moves)
if at then lg("PROFILE "..phase.." "..(os.epoch("utc")-at).."ms calls="..#moves.." planned="..#h) end
return counts
end
local counts,src,dst,checks={},{},{},{}
local function read(t,x,isDest,queue)
local n,s=x[isDest and 3 or 1],x[isDest and 4 or 2]
local key=ky(n,s,x[6]);if t[key] then return t[key] end
local d={n=n,s=s,k=x[6],sum=0,ids={}};t[key]=d
function d.read()
if n==tn then return turtle.getItemDetail(s) end
return pc(n,"getItemDetail",s)
end
if not isDest and x.checked then
d.ok,d.before=true,x.checked;x.checked=nil
else queue[#queue+1]=function()
if gridOutput then
d.ok,d.before=pcall(extras.gridSettle,function()
local items=extras.gridList(n);local item=items[s]
if not item then return nil end
local detail=d.read()
assert(type(detail)=="table" and detail.name==item.name and detail.count==item.count and detail.nbt==item.nbt,"Inventory detail unavailable: "..n)
return detail
end,not isDest and function(v)return v~=nil end or nil)
else d.ok,d.before=pcall(d.read) end
end end
return d
end
local inputs,outputs={},{}
for i,x in ipairs(h) do
if x[2]~=0 then inputs[i]=read(src,x,false,checks) end
if phase=="o" and x[2]~=0 then outputs[i]=read(dst,x,true,checks) end
end
pj(checks)
local function fail(i,e)
local x=h[i]
local detail=textutils.serialiseJSON({x[1],x[2],x[3],x[4],x[5],x[6]}).." "..tostring(e)
counts.error=counts.error or detail
counts.errors=counts.errors or {};counts.errors[i]=detail
end
local moves={}
for i,x in ipairs(h) do
local d,u=outputs[i],inputs[i]
local a=x[5]
if not pos(a) or a>2147483647 then fail(i,"Invalid transfer size")
elseif u and not u.ok or d and not d.ok then fail(i,"Transfer read failed")
elseif u and (not u.before or u.before.name~=x[6] or x.expectNBT and u.before.nbt~=x.nbt) then
if phase=="o" or phase=="bus" then counts[i]=0 else fail(i,"Source slot changed") end
elseif d and u and (d.before and (d.before.name~=x[6] or d.before.nbt~=u.before.nbt)
or d.assigned and (d.k~=x[6] or d.nbt~=u.before.nbt)) then counts[i]=0
else
if u then
if phase=="i" and not gridOutput and not x.expectNBT then x.nbt=u.before.nbt;x.expectNBT=true end
a=math.min(a,math.max(0,u.before.count-u.sum));u.sum=u.sum+a
if d then d.assigned=true;d.nbt=u.before.nbt end
end
if a==0 then counts[i]=0
else
moves[#moves+1]=function()
local ok,z
if x[2]==0 then ok,z=pcall(pc,x[1],"pushFluid",x[3],a,(x[6]:gsub("^~","")))
elseif x[1]==tn then ok,z=pcall(pc,x[3],"pullItems",tn,x[2],a,x[4])
else ok,z=pcall(pc,x[1],"pushItems",x[3],x[2],a,x[4]) end
if not ok or type(z)~="number" or z%1~=0 or z<0 or z>a then
counts.unknown=counts.unknown or {};counts.unknown[i]=true
fail(i,z);return
end
counts[i]=z
if removed and z>0 then removed[x[2]]=(removed[x[2]] or 0)+z end
if d and z>0 then d.sum=d.sum+z;d.ids[#d.ids+1]=i end
end
end
end
end
pj(moves)
local verify={}
for _,d in pairs(dst) do if d.sum>0 then verify[#verify+1]=function()
local function matches(v)return v and v.name==d.k and v.nbt==d.nbt and v.count>=(d.before and d.before.count or 0)+d.sum end
local ok,v
if gridOutput then ok,v=pcall(extras.gridSettle,function()return extras.gridList(d.n)[d.s] end,matches)
else ok,v=pcall(d.read) end
if not ok or not matches(v) then
counts.unknown=counts.unknown or {}
for _,i in ipairs(d.ids) do counts[i]=nil;counts.unknown[i]=true;fail(i,"Unconfirmed delivery") end
end
end end end
pj(verify)
if not phase then
for i,x in ipairs(h) do if counts[i]~=x[5] then fail(i,counts[i]);error(counts.error,0) end end
end
return counts
end
function extras.fillFluids(rows,data,maxCalls)
local moved,calls=0,0
local budget={}
for n,d in pairs(data) do if d.fluids then
local b={};budget[n]=b
for k in pairs(d.fluids) do b.kind=b.kind and "mixed:" or k end
end end
while calls<maxCalls do
local jobs={}
for _,r in ipairs(rows) do
local left=r.left;r.at=r.at or 1
while left>0 and r.targets[r.at] and calls<maxCalls do
local n=r.targets[r.at];r.at=r.at+1
local d,b=data[n],budget[n]
if b and (not b.kind or b.kind==r.name) then
local cap=extras.capacity(n,r.name,d)
local used=(d.fluids[r.name] or 0)+(b.reserved or 0)
local a=math.min(left,2147483647,cap and math.max(0,cap-used) or left)
if a>0 then
b.kind=r.name;b.reserved=(b.reserved or 0)+a
jobs[#jobs+1]={r.src,0,n,0,a,r.name,r};calls=calls+1;left=left-a
end
end
end
end
if #jobs==0 then break end
local result=mv(jobs,"bus")
for i,x in ipairs(jobs) do
local z=result[i] or 0;local r=x[7];r.left=r.left-z;moved=moved+z
local b=budget[x[3]];b.reserved=b.reserved-(x[5]-z)
if b.reserved==0 and not next(data[x[3]].fluids) then b.kind=nil end
end
if result.error then error(result.error,0) end
end
return moved
end
function P.read(v,probe)
local q=reads()
q.inventory(v[1]);q.add(v[2],"list");q.tank(v[3]);q.add(v[4],"tanks")
local d=q.run(probe)
local input=v[1] and d[v[1]]
if input and input.size then
for slot=1,input.size do q.add(v[1],"getItemLimit",slot) end
q.run(true)
end
return {input and input.list or {},v[2] and d[v[2]].list or {},
v[3] and d[v[3]].fluids or {},v[4] and d[v[4]].fluids or {},
size=input and input.size or 0,limit=input,tank=v[3] and d[v[3]],
valid={input and input.size and input.list,v[2] and d[v[2]].list,
v[3] and d[v[3]].fluids,v[4] and d[v[4]].fluids}}
end
function P.same(a,b)
return a and b and a.name==b.name and a.nbt==b.nbt
end
function P.delta(before,x)
return x and math.max(0,x.count-(P.same(before,x) and before.count or 0)) or 0
end
function P.copy(snapshot)
local copy={}
for i=1,4 do
copy[i]={}
for k,x in pairs(snapshot[i]) do
copy[i][k]=i<=2 and {name=x.name,count=x.count,nbt=x.nbt} or x
end
end
return copy
end
function P.lower(base,now)
local changed=false
for i=1,4 do
for k,b in pairs(base[i]) do
local x=now[i][k]
if i<=2 then
if not P.same(b,x) then base[i][k]=nil;changed=true
elseif x.count<b.count then b.count=x.count;changed=true end
elseif (x or 0)<b then base[i][k]=x or 0;changed=true end
end
end
return changed
end
function P.bind(m,t,preview)
if #m.pendingLots==0 then return end
local remaining,used={},{}
for _,x in ipairs(m.pendingLots) do
local lot,left,slot=t[x[1]],x[2],x[3]
for _,p in ipairs(lot[4]) do
local amount=math.min(left,p[3]-(used[p] or 0))
if amount>0 then
used[p]=(used[p] or 0)+amount
local source={p[1],p[2],slot==0 and m.v[3] or m.v[1],slot,amount,lot[1],p,
expectNBT=p.expectNBT,nbt=p.nbt}
local row=m.byName[lot[1]]
row.sources[#row.sources+1]=source
m.sources[#m.sources+1]=source
left=left-amount
end
if left==0 then break end
end
if left>0 then
assert(lot[5]~=0,"Reserved input unavailable: "..lot[1])
remaining[#remaining+1]={x[1],left,slot}
end
end
m.pendingLots=remaining
if preview then m.used=used
else for p,n in pairs(used) do p[3]=p[3]-n end end
end
function P.wake(o)
for i in pairs(o[7]) do
local parent=o[2][i]
if parent.provider then
for _,id in ipairs(parent[11] or {}) do
local j=o[2][id]
if not j.offered and j[5]==0 and j[1][1][1]~="turtle" then
local live=true
for d in pairs(j[4]) do if not o[2][d].provider then live=false;break end end
if live then
for _,x in ipairs(j[3]) do
local lot=o[1][x[1]]
if lot[5]~=0 and #lot[4]==0 then live=false;break end
end
end
if live then j.offered=true;o[4][#o[4]+1]=id end
end
end
end
end
end
function P.pattern(j,t,v)
local r=j[1]
local m={v=extras.ports(v,r,t[j[2]][1]),r=r,goal=0,order={},byName={},
input={},output={},denied={},history={},batches=j[12],stack=j.stack or {}}
for _,x in ipairs(j[3]) do
local key=t[x[1]][1]
local row=m.byName[key]
if not row then
row={key=key,per=0,sent=0,sources={},preferred={}}
m.order[#m.order+1]=row;m.byName[key]=row
end
row.per=row.per+x[2]
if x[3]~=0 then row.preferred[x[3]]=true;m.input[x[3]]=true end
end
if j.carry then
for key,amount in pairs(j.carry.sent) do
local row=m.byName[key]
if not row then
row={key=key,per=0,sources={},preferred={}}
m.order[#m.order+1]=row;m.byName[key]=row
end
row.sent=amount;row.per=row.per+amount
local s=j.carry.slots[key]
if s>0 then m.input[s]=true;row.preferred[s]=true end
end
end
for _,row in ipairs(m.order) do
row.per=row.per/j[12];assert(pos(row.per),"Non-integral pattern ratio")
end
m.sources={};m.pendingLots=j[3]
P.bind(m,t,true)
for _,w in ipairs(j[17]) do
if w[2]>0 then
m.output[w[2]]=true
if not m.v[2] or keep(r,v,m.v[2],w[2]) then return end
elseif not m.v[4] then return end
end
if (#r[3]>0 and not m.v[1]) or (#r[4]>0 and not m.v[3]) then return end
if r[12]==true and not m.v[2] then return end
if r[12] then
for _,extra in ipairs(r[8]) do if extra[3]>0 then m.output[extra[3]]=true end end
end
m.depot=P.isDepot(m.v[1]) and #m.order==1 and not m.v[3]
return m
end
function P.pack(m,now,groups)
local slots={}
local furnace=(m.v[1] or ""):gsub("_%d+$",""):match("([^:]+)$")
local single=furnace=="furnace" or furnace=="blast_furnace" or furnace=="smoker" or P.isDepot(m.v[1])
local function capacity(group,slot)
if (m.denied[group.key] or {})[slot] then return 0 end
return math.min(group.limit,now.limit[slot] or 0)
end
for slot=1,now.size do
local actual=now[1][slot]
if (not single or slot==1) and not keep(m.r,m.v,m.v[1],slot)
and not (m.v[1]==m.v[2] and m.output[slot] and not m.input[slot]) then
if actual then
for _,g in ipairs(groups) do
if g.left>0 and actual.name==g.key and actual.nbt==g.nbt then
local amount=math.min(g.left,capacity(g,slot)-actual.count)
if amount>0 then
g.left=g.left-amount;g.slots[#g.slots+1]={slot,amount}
end
end
end
elseif (now.limit[slot] or 0)>0 then slots[#slots+1]=slot end
end
end
local uniform=not next(m.denied)
local width=slots[1] and now.limit[slots[1]]
for _,s in ipairs(slots) do if now.limit[s]~=width then uniform=false;break end end
if uniform then
local reserved={}
for pass=1,3 do
for _,g in ipairs(groups) do if g.left>0 then
for _,slot in ipairs(slots) do
local rank=g.row.preferred[slot] and 1 or m.input[slot] and 3 or 2
if not reserved[slot] and pass==rank then
local n=math.min(g.left,capacity(g,slot))
reserved[slot]=true;g.slots[#g.slots+1]={slot,n};g.left=g.left-n
if g.left==0 then break end
end
end
end end
end
for _,g in ipairs(groups) do if g.left>0 then return false end end
return true
end
local used,attempts,taken={},0,0
local function place()
local nextGroup,choices,score,need=nil,nil,nil,0
for _,g in ipairs(groups) do if g.left>0 then
local opts,total,best={},0,0
for _,slot in ipairs(slots) do if not used[slot] then
local size=capacity(g,slot)
if size>0 then
opts[#opts+1]=slot;total=total+size;best=math.max(best,size)
end
end end
if total<g.left then return false end
local required=math.ceil(g.left/best)
need=need+required
local slack=#opts-required
if not score or slack<score then nextGroup,choices,score=g,opts,slack end
end end
if not nextGroup then return true end
if need>#slots-taken or attempts>4096 then return false end
local g=nextGroup
local function rank(s)
return g.row.preferred[s] and 0 or m.input[s] and 2 or 1
end
table.sort(choices,function(a,b)
local ha,hb=rank(a),rank(b)
if ha~=hb then return ha<hb end
local x,y=capacity(g,a),capacity(g,b)
if x~=y then return x>y end
return a<b
end)
local tried={}
for _,slot in ipairs(choices) do
local sig={};for _,other in ipairs(groups) do sig[#sig+1]=capacity(other,slot) end
local key=table.concat(sig,",")
if not tried[key] then
tried[key]=true;attempts=attempts+1
local n=math.min(g.left,capacity(g,slot))
taken=taken+1;used[slot]=true;g.slots[#g.slots+1]={slot,n};g.left=g.left-n
if place() then return true end
g.left=g.left+n;g.slots[#g.slots]=nil;used[slot]=nil;taken=taken-1
end
end
return false
end
return place()
end
function P.layout(m,now,goal)
local groups,fluid,volume={}, {},0
for _,row in ipairs(m.order) do
local left=goal*row.per-row.sent
if left>0 then
local variants={}
for _,src in ipairs(row.sources) do
local n=math.min(src[5],left)
if n>0 then
local variant=src.nbt or false
local g=variants[variant]
if not g then
g={row=row,key=row.key,nbt=src.nbt,slots={},left=0,parts={},
limit=math.min(m.stack[row.key] or 64,(cf.stack or {})[row.key] or math.huge)}
variants[variant]=g
local list=fl(g.key) and fluid or groups;list[#list+1]=g
end
g.parts[#g.parts+1]={src,n};g.left=g.left+n;left=left-n
end
if left==0 then break end
end
if left~=0 then return end
end
end
for _,g in ipairs(fluid) do
local key=g.key:sub(2)
local cap=extras.capacity(m.v[3],key,now.tank)
if cap and g.left+(now[3][key] or 0)>cap then return end
volume=volume+g.left;g.slots[1]={0,g.left}
end
local h={}
if volume>0 then
local total=extras.capacity(m.v[3],nil,now.tank)
if not total and #m.order>1 then h.meter=true end
for _,a in pairs(now[3]) do volume=volume+a end
if total and volume>total then return end
end
if #groups>0 and not P.pack(m,now,groups) then return end
for _,g in ipairs(fluid) do groups[#groups+1]=g end
for _,g in ipairs(groups) do
local at=1
for _,part in ipairs(g.parts) do
local x,left=part[1],part[2]
while left>0 do
local to=g.slots[at]
local n=math.min(left,to[2],2147483647)
h[#h+1]={x[1],x[2],x[3],to[1],n,x[6],x[7],x,
nbt=x.nbt,expectNBT=x.expectNBT}
left=left-n;to[2]=to[2]-n
if to[2]==0 then at=at+1 end
end
end
end
return h
end
function P.fed(m)
local n=m.batches
for _,row in ipairs(m.order) do n=math.min(n,math.floor(row.sent/row.per)) end
return n
end
function P.bestOffer(m,now,fed)
if m.goal>fed then
local h=P.layout(m,now,m.goal)
if not h and next(m.denied) then m.denied={} end
return h,m.goal
end
local lo,hi,best=fed,m.offerLimit or m.batches
if m.r[10] then
for _,row in ipairs(m.order) do
local have=0
if fl(row.key) then have=now[3][row.key:sub(2)] or 0
else
for s,x in pairs(now[1]) do
if x.name==row.key and not keep(m.r,m.v,m.v[1],s) then have=have+x.count end
end
end
hi=math.min(hi,fed+math.max(0,m.r[10]-math.ceil(have/row.per)))
end
end
while lo<hi do
local mid=math.ceil((lo+hi)/2)
local h=P.layout(m,now,mid)
if h then lo=mid;best=h else hi=mid-1 end
end
return best,lo
end
function P.offer(m,now)
local fed=P.fed(m)
if fed==m.batches then return end
if not m.depot then return P.bestOffer(m,now,fed) end
for s in pairs(now[1]) do if s~=1 then return end end
local row,b,held=m.order[1],m.stage,now[1][1]
local owned=row.sent
if m.head then
for _,p in ipairs(m.head[17][1][4]) do owned=owned+p[3] end
end
if held and (held.name~=row.key or held.count>owned) then return end
if row.sent==fed*row.per then m.goal=fed end
if b then
local x=b.wait[1]
if held and held.nbt~=x.nbt then return end
local count=b.old+(held and held.count or 0)
if count>owned then return end
local item={name=row.key,nbt=x.nbt,count=count}
now={{item},size=now.size,limit=now.limit}
end
local h,goal=P.bestOffer(m,now,fed)
if not h then return end
h.held=held
if b then
local staged={}
for _,x in ipairs(b.wait) do staged[x[8]]=x[5] end
h.staged={}
for i,x in ipairs(h) do
if (staged[x[8]] or 0)>x[5] then return end
h.staged[i]=staged[x[8]];staged[x[8]]=nil
end
if next(staged) then return end
end
return h,goal
end
function P.noteSlots(m,h)
if not m.r[13] or m.v[1]~=m.v[2] then return end
local changed=false
for _,x in ipairs(h) do
if x[4]>0 and not m.byName[x[6]].preferred[x[4]] then
local s=tostring(x[4])
m.placed=m.placed or {}
if m.placed[s]~=x[6] then m.placed[s]=x[6];changed=true end
end
end
return changed
end
function P.prepare(j,v,t,now,lead)
if not now then return false end
local m=P.pattern(j,t,v)
if not m then return false end
local port=m.v[1] or m.v[2] or m.v[3] or m.v[4]
if not j.carry and P.awaiting[port] then return false end
if j.carry and (lead or P.id(j.carry.ports)~=P.id(m.v)) then return false end
for i,n in ipairs(m.v) do if n and not now.valid[i] then return false end end
if not lead and not j.carry then
local moved,prior=P.surplus(m,now)
if moved>0 then m.prior=prior;now=P.read(m.v) end
end
if j.carry then
m.goal=j[12]
if m.r[12] then
m.goal=0
for _,row in ipairs(m.order) do m.goal=math.max(m.goal,math.ceil(row.sent/row.per)) end
end
m.retry=j.carry.retry;m.first={};m.base=j.carry.base;j.provider=m
m.produced=j.carry.produced;m.failures=j.carry.failures;m.placed=j.carry.placed
return true
end
if m.depot and next(now[1]) then
if not lead or not lead.provider.depot or #j[17]~=1 or m.r[2]~=1 or m.order[1].per~=1 then return false end
m.head=lead
end
for _,w in ipairs(j[17]) do
if w[2]==0 and m.v[3]==m.v[4] and m.byName[t[w[1]][1]] then return false end
if w[2]>0 and m.v[1]==m.v[2] and m.byName[t[w[1]][1]] and m.input[w[2]] then return false end
end
if m.r[13] then m.offerLimit=math.min(m.batches,math.ceil(t[j[2]][3]/m.r[2])) end
local h,goal=P.offer(m,now)
if not h or #h==0 then return false end
P.noteSlots(m,h)
m.goal=goal;m.first=h;m.base=P.copy(now);j.provider=m
return true
end
local function clean(j,v,t,snapshot)
local r,k=j[1],t[j[2]][1]
for _,n in ipairs(v) do if n and (lk[n] or P.scanLocks[n] or qt[n] or not v[5] and ts[n]) then return false end end
if v[5] then
if v.vanilla then
for n,state in pairs(ts) do if extras.turtleReady(n,state) and not isBox(n) then return false end end
if extras.gridCount(r)==0 then return false end
elseif not extras.turtleReady(v[5],ts[v[5]]) then return false end
return r[5]==16 and not fl(k) and #(r[4] or {})==0
end
return P.prepare(j,v,t,snapshot)
end
function extras.power(relay,value)
if value then powered=relay end
local calls={}
for _,face in ipairs({"top","bottom","left","right","front","back"}) do
calls[#calls+1]=function() pc(relay,"setOutput",face,value) end
end
pj(calls)
if not value and powered==relay then powered=nil end
end
function extras.edge(relay)
local verify=false
for _,method in ipairs(peripheral.getMethods(relay) or {}) do
if method=="getOutput" then verify=true;break end
end
local function check(value)
if not verify then return true end
local calls,match={},true
for _,side in ipairs({"top","bottom","left","right","front","back"}) do
calls[#calls+1]=function() if pc(relay,"getOutput",side)~=value then match=false end end
end
pj(calls)
return match
end
local ok,e=pcall(function()
if not check(false) then
extras.power(relay,false);sleep(.25)
assert(check(false),"Relay remained high before pulse: "..relay)
end
extras.power(relay,true)
assert(check(true),"Relay did not go high: "..relay)
sleep(.10)
end)
extras.power(relay,false)
assert(ok,e)
assert(check(false),"Relay remained high after pulse: "..relay)
end
function extras.undoGrid(stage,results,buffer)
local data,back={},{}
local clean=not results.unknown
for i,x in ipairs(stage) do
if not data[x[3]] then data[x[3]]=extras.gridList(x[3]) end
local item=data[x[3]][x[4]]
if results[i]==1 and item and item.name==x[6] and item.count==1
and (not x.expectNBT or item.nbt==x.nbt) and not qt[x[3]] and not qt[x[1]] then
back[#back+1]={x[3],x[4],x[1],x[2],1,x[6],expectNBT=true,nbt=item.nbt}
elseif results[i]==1 then clean=false end
end
local returned=mv(back,"restore")
if returned.error then clean=false end
for i in ipairs(back) do if returned[i]~=1 then clean=false end end
for n in pairs(data) do if next(extras.gridList(n)) then clean=false end end
return clean and not next(extras.gridList(buffer))
end
function extras.gridEnd(g,ok,why,clean)
local j=g.j
if j[10]~=nil then return end
j[10]=ok and 1 or 0;j[18]=why;j.recovered=clean
if not ok then j.workerReceipts=g.receipts end
os.queueEvent("schedule")
end
function extras.gridList(n)
local q=reads();q.add(n,"list");return q.run()[n].list
end
function extras.gridSettle(snapshot,ready,stop)
local deadline=os.epoch("utc")+math.max(1,tonumber(cf.scanTimeout) or 300)*1000
while true do
local result=table.pack(pcall(snapshot))
if result[1] and (not ready or ready(table.unpack(result,2,result.n))) then
return table.unpack(result,2,result.n)
end
if stop and stop() then
error("Cancelled during crafter verification. Inspect crafter and buffer before recovery.",0)
end
if os.epoch("utc")>=deadline then
if result[1] then return table.unpack(result,2,result.n) end
error("Crafter rescan timed out: "..tostring(result[2])..". Inspect crafter and buffer before recovery.",0)
end
sleep(.1)
end
end
function extras.gridSnapshot(relay,buffer,grids,box,withSize)
local function connected()
assert(extras.gridConnected(relay,buffer,grids),"Crafter network changed: check relay, buffer and connected crafters")
end
connected()
local data={}
for _,n in ipairs(grids) do data[n]={list=extras.gridList(n)} end
if box then data[box]={list=extras.gridList(box)} end
data[buffer]={list=extras.gridList(buffer)}
if withSize then
local size=pc(buffer,"size")
assert(pos(size),buffer.." Invalid size")
data[buffer].size=size
end
connected()
return data
end
function P.gridMark(relay,buffer,names)
table.sort(names)
local key=relay.."\0"..buffer.."\0"..table.concat(names,"\0")
if extras.gridInFlight==key then return end
assert(extras.gridInFlight or not fs.exists("grid-active.json"),"Shared grid awaiting cleanup")
writeBytes("grid-active.json",textutils.serialiseJSON({relay=relay,buffer=buffer,grids=names}))
extras.gridInFlight=key
end
function P.gridClear()
fs.delete("grid-active.json");extras.gridInFlight=nil
end
function extras.gridPulse(batch,relay,buffer,revision,grids)
local function connected()
assert(extras.gridConnected(relay,buffer,grids) and not next(ds),"Crafter network changed: check relay, buffer and connected crafters")
end
local function snapshot()
assert(not next(ds),"Controller requires recovery")
assert(not qt[buffer],"Craft buffer quarantined: "..buffer)
for _,n in ipairs(grids) do assert(not qt[n],"Crafter quarantined: "..n) end
return extras.gridSnapshot(relay,buffer,grids)
end
local function checkEmpty(d)
for _,n in ipairs(grids) do assert(not next(d[n].list),"Clear crafter "..n) end
end
local initial=extras.gridSettle(snapshot)
assert(not next(initial[buffer].list),"Clear shared output buffer")
checkEmpty(initial)
local stage,expected,outputs={},{},{}
for _,g in ipairs(batch) do
local z=g.z;local cells={};expected[z[2]]=cells
local amount=z[6]/z[8];assert(pos(amount),"Invalid output multiple")
outputs[z[5]]=(outputs[z[5]] or 0)+amount
for i,x in ipairs(g.j[15]) do
if (g.used[i] or 0)<x[5] and not cells[x[4]] then
g.used[i]=(g.used[i] or 0)+1
local move={x[1],x[2],z[2],x[4],1,x[6],nbt=x.nbt,expectNBT=x.expectNBT}
stage[#stage+1]=move;cells[x[4]]=move
end
end
assert(next(cells),"No grid ingredients")
end
local active={}
for n in pairs(expected) do active[#active+1]=n end
P.gridMark(relay,buffer,active)
for _,g in ipairs(batch) do g.clean=false end
local results=mv(stage,"i",true)
local stock,settled,data
local checked,err=pcall(function()
assert(not results.error,results.error)
for i,x in ipairs(stage) do assert(results[i]==1,"Ingredient refused by "..x[3]) end
local complete=false
extras.gridSettle(snapshot,function(d)
assert(not next(d[buffer].list),"Clear shared output buffer")
complete=true
for _,n in ipairs(grids) do
local items,cells=d[n].list,expected[n] or {}
for s,v in pairs(items) do
local x=cells[s]
assert(x and v.name==x[6] and v.count==1 and (not x.expectNBT or x.nbt==v.nbt),"Unexpected item in "..n.." slot "..s)
end
for s in pairs(cells) do if not items[s] then complete=false end end
end
return complete
end,function()for _,g in ipairs(batch) do if g.j.stop then return true end end end)
assert(complete,"Crafter staging did not settle")
connected()
for _,g in ipairs(batch) do assert(not g.j.stop,"Cancelled before pulse") end
extras.edge(relay)
data=extras.gridSettle(snapshot,function(data)
stock={}
local totals,complete={},true
for s,x in pairs(data[buffer].list) do
local k=x.name;totals[k]=(totals[k] or 0)+x.count
assert(outputs[k] and totals[k]<=outputs[k],"Unexpected buffer output "..k)
stock[k]=stock[k] or {};table.insert(stock[k],{slot=s,left=x.count})
end
for k,a in pairs(outputs) do if totals[k]~=a then complete=false end end
for _,n in ipairs(grids) do if next(data[n].list) then complete=false end end
settled=complete
return complete
end)
assert(settled,"Crafter or buffer did not settle. Check wiring, slots and outputs.")
checkEmpty(data)
end)
if not checked then
local low=pcall(extras.power,relay,false)
local ok,clean=pcall(extras.undoGrid,stage,results,buffer)
if low and ok and clean then
local verified=pcall(function()
local d=snapshot();checkEmpty(d);assert(not next(d[buffer].list))
P.gridClear()
end)
clean=verified
end
for _,g in ipairs(batch) do g.clean=low and ok and clean end
error(err,0)
end
local details=extras.gridSettle(function()
local d={}
for slot,item in pairs(data[buffer].list) do
local detail=pc(buffer,"getItemDetail",slot)
assert(type(detail)=="table" and detail.name==item.name and detail.count==item.count and detail.nbt==item.nbt,buffer.." output detail unavailable or changed")
d[slot]=detail
end
return d
end)
local moves,credited={},{}
for _,g in ipairs(batch) do
local old={};credited[g]=old;for i,a in pairs(g.receipts) do old[i]=a end
local z=g.z;local left=z[6]/z[8]
for i,p in ipairs(z[9]) do
local amount=math.min(left,p[3]-(g.receipts[i] or 0))
for _,x in ipairs(stock[z[5]]) do
local a=math.min(amount,x.left)
if a>0 then
moves[#moves+1]={buffer,x.slot,p[1],p[2],a,z[5],g,i,checked=details[x.slot],expectNBT=true,nbt=details[x.slot].nbt}
amount=amount-a;left=left-a;x.left=x.left-a
end
if amount==0 then break end
end
if left==0 then break end
end
assert(left==0,"Buffer receipt exceeds reserved space")
end
for attempt=1,4 do
local result=mv(moves,"o",true);local retry={}
for i,x in ipairs(moves) do
local a=result[i] or 0;local receipts=x[7].receipts
receipts[x[8]]=(receipts[x[8]] or 0)+a
if a<x[5] then x[5]=x[5]-a;x.checked=nil;retry[#retry+1]=x end
end
assert(not result.error,result.error)
if #retry==0 then
local remaining=extras.gridSettle(snapshot,function(d)
if next(d[buffer].list) then return false end
for _,n in ipairs(grids) do if next(d[n].list) then return false end end
return true
end)
local empty=not next(remaining[buffer].list)
for _,n in ipairs(grids) do if next(remaining[n].list) then empty=false end end
if not empty then
for _,g in ipairs(batch) do g.receipts=credited[g] end
error("Unexpected contents after draining "..buffer,0)
end
for _,g in ipairs(batch) do g.clean=true end
return
end
assert(attempt<4,"Output refused. Check shared buffer and storage.")
moves=retry;sleep(.1)
end
end
function extras.gridRound()
local queue=extras.gridQ;extras.gridQ={}
local relay,buffer,rev=extras.relay,cf.buffer,extras.gridRevision
local grids
local batch={}
for _,g in ipairs(queue) do g.clean=true end
local ok,why=pcall(function()
assert(relay and buffer,"Crafter network unavailable")
grids=extras.gridSettle(function()
local names,complete=extras.crafterNames()
assert(complete and #names>0,"Crafter inventory metadata unavailable")
local members={};for _,n in ipairs(names) do members[n]=true end
for _,g in ipairs(queue) do assert(members[g.z[2]],"Crafter disconnected: "..g.z[2]) end
return names
end)
assert(not qt[buffer],"Craft buffer quarantined: "..buffer)
for _,n in ipairs(grids) do assert(not qt[n],"Crafter quarantined: "..n) end
if extras.gridLow~=rev then
extras.power(relay,false);sleep(.25);extras.gridLow=rev
end
local d=extras.gridSettle(function()
assert(not next(ds),"Controller requires recovery")
return extras.gridSnapshot(relay,buffer,grids,nil,true)
end)
assert(not next(d[buffer].list),"Clear shared output buffer")
for _,n in ipairs(grids) do assert(not next(d[n].list),"Clear crafter "..n) end
local used,counts=0,{}
for _,g in ipairs(queue) do
local z=g.z;local old=counts[z[5]] or 0;local new=old+z[6]/z[8]
local slots=math.ceil(new/z[12])-math.ceil(old/z[12])
if g.j.stop then extras.gridEnd(g,false,"Cancelled",true)
elseif used+slots<=d[buffer].size then
batch[#batch+1]=g;counts[z[5]]=new;used=used+slots
else assert(#batch>0,"Buffer too small for one craft") end
end
if #batch>0 then extras.gridPulse(batch,relay,buffer,rev,grids) end
end)
if not ok then
extras.gridInFlight=nil
if relay then pcall(extras.power,relay,false) end
extras.gridLow=nil
for _,g in ipairs(queue) do extras.gridEnd(g,false,tostring(why),g.clean) end
return
end
local nextRound={}
for _,g in ipairs(batch) do
g.left=g.left-1
if g.left==0 then extras.gridEnd(g,true)
elseif g.j.stop then extras.gridEnd(g,false,"Cancelled",true)
else nextRound[#nextRound+1]=g end
end
local picked={};for _,g in ipairs(batch) do picked[g]=true end
for _,g in ipairs(queue) do if not picked[g] and g.j[10]==nil then extras.gridQ[#extras.gridQ+1]=g end end
for _,g in ipairs(nextRound) do extras.gridQ[#extras.gridQ+1]=g end
if #nextRound==0 and extras.gridInFlight then P.gridClear() end
end
function extras.gridWorker()
while true do
if #extras.gridQ==0 then os.pullEvent("grid_ready") end
if #extras.gridQ>0 then extras.gridRound() end
end
end
function P.dropStage(m)
local b=m.stage
if not b then return end
extras.depotSlots[b.key]=nil
extras.depotReleased[b.key]=ioState.revision or 0
extras.release(b)
m.stage=nil
end
function P.refundStage(m,parent)
local b=m.stage
if not b then return 0 end
if m.uncertain then return 0 end
local total=b.old
local back={}
for _,x in ipairs(b.wait) do
total=total+x[5]
local key=ky(x[1],x[2],x[6])
if not extras.writers[key] and not extras.waiters[key] and not sp[key]
and allow(x[1],x[6],true) then
back[#back+1]={b.n,b.s,x[1],x[2],x[5],x[6],expectNBT=true,nbt=x.nbt}
end
end
if total>0 then
local item=pc(b.n,"getItemDetail",b.s)
local first=b.wait[1]
assert(item and item.name==first[6] and item.nbt==first.nbt and item.count==total,
"Cannot verify staged depot items")
if parent and b.old>m.order[1].sent then
local n=b.old-m.order[1].sent
local receipt=mv({{b.n,b.s,m.v[1],1,n,first[6],expectNBT=true,nbt=first.nbt}},"i")
assert(receipt[1]==n,"Unable to restore leading depot order")
b.old=b.old-n
end
if #back>0 then
local receipt=mv(back,"restore")
assert(not receipt.unknown,"Unconfirmed depot refund")
end
end
return b.old
end
function P.stageSlot(m,x,total)
local key=x[6]
local function free(n,s)
local id=ky(n,s,key)
return not (isBox(n) or ts[n] or lk[n] or n==tn or rs[id] or sp[id]
or extras.writers[id] or extras.waiters[id] or (m.filtered and m.filtered[id])
or keep(m.r,m.v,n,s)) and allow(n,key,true,true)
end
local function take(n,s)
if not free(n,s) then return end
local ok,lim=pcall(pc,n,"getItemLimit",s)
if not ok or not lim or lim<total then return end
local valid,item=pcall(pc,n,"getItemDetail",s)
if not valid or item or not free(n,s) then return end
local b={n=n,s=s,key=ky(n,s,key),old=0,wait={},[7]=os.epoch("utc")}
if not extras.claim(b,{{n,s,n,s,total,key}}) then extras.release(b);return end
extras.depotSlots[b.key]=true
m.stage=b;m.lastCell={n,s}
return b
end
local last=m.lastCell or m.history[1] and {m.history[1][3],m.history[1][4]}
if last then
local b=take(last[1],last[2])
if b then return b end
end
for _,n in ipairs(it) do
if allow(n,key,true,true) then
local q=reads();q.inventory(n)
local d=q.run(true)[n]
if d and d.size and d.list then
for s=1,d.size do
if not d.list[s] and free(n,s) then
local b=take(n,s)
if b then return b end
end
end
end
end
end
m.filtered=nil
end
function P.meteredTransfer(j,h)
local m=j.provider
local limit,fed=m.goal,P.fed(m)
local result,liquids,items={},{},{}
for i,x in ipairs(h) do
if x[2]==0 then
local ids=liquids[x[6]] or {}
liquids[x[6]]=ids;ids[#ids+1]=i
else items[#items+1]=i end
end
local function move(ids)
local batch,index,left={},{},{}
for _,i in ipairs(ids) do
local x=h[i]
local row=m.byName[x[6]]
local needed=left[row] or limit*row.per-row.sent
local n=math.min(needed,x[5])
if n>0 then
left[row]=needed-n
if n<x[5] then x[5]=n end
batch[#batch+1]=x;index[#batch]=i
end
end
if #batch==0 or j.stop then return 0 end
local moved=mv(batch,"i")
local total=0
for i,id in ipairs(index) do
result[id]=moved[i];total=total+(moved[i] or 0)
end
result.error=moved.error;result.unknown=moved.unknown
return total
end
for _,row in ipairs(m.order) do
if fl(row.key) then
local amount=row.sent
if liquids[row.key] then amount=amount+move(liquids[row.key]) end
if result.error or j.stop then return result end
local sets=math.floor(amount/row.per)
if sets==fed and amount>sets*row.per then sets=sets+1 end
limit=math.min(limit,sets)
end
end
move(items)
return result
end
function P.depotTransfer(j,h)
local m=j.provider
local first=h[1]
local name,kind,nbt=first[3],first[6],first.nbt
local result={}
for i=1,#h do result[i]=0 end
if j.stop then return result end
local b,held=m.stage,h.held
if not b and #h==1 and (not held or not m.noMerge) then
local direct=mv(h,"i")
if direct.error or direct[1]~=0 or not held then return direct end
m.noMerge=true
end
local total=(held and held.count or 0)+(b and b.old or 0)
local add,indices={},{}
for i,x in ipairs(h) do
assert(x[4]==1 and x[6]==kind and x.nbt==nbt,"Mixed depot stack")
total=total+x[5]
local needed=x[5]-(h.staged and h.staged[i] or 0)
if needed>0 then indices[i]=#add+1;add[#add+1]={x[1],x[2],false,0,needed,kind,expectNBT=true,nbt=nbt} end
end
b=b or P.stageSlot(m,first,total)
if not b then
if not held and not j.stop then return mv(h,"i") end
return result
end
if j.stop then return result end
for _,x in ipairs(add) do x[3]=b.n;x[4]=b.s end
local fresh=mv(add,"o")
if fresh.error then error(fresh.error,0) end
local parts={}
b.wait={}
for i,x in ipairs(h) do
local staged=(h.staged and h.staged[i] or 0)+(indices[i] and fresh[indices[i]] or 0)
if staged>0 then
local part={table.unpack(x)}
part[5]=staged;part.expectNBT=true;part.nbt=nbt
b.wait[#b.wait+1]=part;parts[#parts+1]=i
end
end
if #b.wait==0 then
m.filtered=m.filtered or {};m.filtered[b.key]=true
P.dropStage(m);m.lastCell=nil
if not held and not j.stop then return mv(h,"i") end
return result
end
if j.stop then return result end
if held then
local lift=mv({{name,1,b.n,b.s,held.count,kind,expectNBT=true,nbt=nbt}},"bus")
if lift.error then error(lift.error,0) end
b.old=b.old+lift[1]
end
if j.stop then return result end
local amount=b.old
for _,x in ipairs(b.wait) do amount=amount+x[5] end
local stack=pc(b.n,"getItemDetail",b.s)
assert(stack and stack.name==kind and stack.nbt==nbt and stack.count==amount,"Depot staging stack changed")
local reload=mv({{b.n,b.s,name,1,amount,kind,expectNBT=true,nbt=nbt,checked=stack}},"i")
if reload.error then error(reload.error,0) end
local n=reload[1]
local old=math.min(b.old,n);b.old=b.old-old;n=n-old
local wait={}
for i,x in ipairs(b.wait) do
local moved=math.min(x[5],n);n=n-moved
result[parts[i]]=moved
if moved<x[5] then
local left={table.unpack(x)}
left[5]=x[5]-moved;left.expectNBT=true;left.nbt=nbt
wait[#wait+1]=left
end
end
b.wait=wait
if #wait==0 then P.dropStage(m) end
return result
end
function extras.dispatch(j)
local z=j.pending
if not extras.claim(j,j[15],z[9]) then
for _,x in ipairs(j[15]) do x.checked=nil end
return false
end
j.pending=nil;j[19]=os.epoch("utc")
if z[1]=="b" then
if j[6].vanilla then
extras.gridQ[#extras.gridQ+1]={j=j,z=z,left=z[8],used={},receipts={}}
if #extras.gridQ==1 then os.queueEvent("grid_ready") end
return true
end
if not z[10] or se[z[2]]~=z[10] then j[10]=0;j[18]="Worker session changed";extras.release(j);return true end
z[11]=j[19]+math.max(1,cf.workerTimeout or 300)*1000
j[20]=z
if cf.profileTransfers then lg("PROFILE dispatch "..j[9].." queue="..(j[19]-(j.queuedAt or j[19])).."ms inputs="..#z[4].." destinations="..#z[9]) end
local ok,e=pcall(m.transmit,1821,1820,z)
if not ok then j[10]=0;j[18]=tostring(e);extras.release(j) end
else
local phase=j[14]
if phase=="i" and j.provider and j.provider.depot then phase="depot" end
if phase=="i" and j[15].meter then phase="meter" end
j[20]=nil;cm[#cm+1]={j[9],j[15],phase,j};if #cm==1 then os.queueEvent("transfer") end
end
return true
end
local function send(o,j,ph,h,n)
sn=sn+1
ce=math.max(ce,os.epoch("utc"))
local id=ce..":"..sn
j[9]=id;j[14]=ph;j[15]=h;j[10]=nil;j[18]=nil;j[16]=n or o[8]
if ph=="o" and j[1][12] then
for _,x in ipairs(h) do x[8].collecting=(x[8].collecting or 0)+x[5] end
end
tx[id]=j
local w={}
for _,x in ipairs(h) do w[#w+1]={x[1],x[2],x[3],x[4],x[5],x[6]};if x.expectNBT then w[#w][7]=x.nbt or false end;tr(w[#w]) end
local z={ph,n or o[8],id,w}
if ph=="b" then
local r=j[1];local l=o[1][j[2]];z[5],z[6],z[7],z[8],z[9]=l[1],l[3],r[5],j[12],j[17][1][4]
z[12]=math.min(64,r[6] or 1)
for _,p in ipairs(z[9]) do tr({z[2],z[7],p[1],p[2],p[3],z[5]}) end
end
if ph=="b" then z[10]=se[z[2]] end
j.pending=z
extras.dispatch(j)
end
local function worker()
while true do
if #cm==0 then os.pullEvent("transfer") end
if #cm>0 then
local jobs,moves,phase={},{},cm[1][3]
repeat
local x=table.remove(cm,1)
x.offset=#moves;x.skip=x[4].stop and phase=="i"
if not x.skip then for _,move in ipairs(x[2]) do moves[#moves+1]=move end end
jobs[#jobs+1]=x
until not cm[1] or cm[1][3]~=phase or #moves+#cm[1][2]>64 or #jobs>=64
if phase=="depot" or phase=="meter" then
local transfer=phase=="depot" and P.depotTransfer or P.meteredTransfer
local calls={}
for _,x in ipairs(jobs) do
calls[#calls+1]=function()
local ok,result=pcall(transfer,x[4],x[2])
extras.release(x[4]);aq[#aq+1]={x[1],ok,result}
if #aq==1 then os.queueEvent("schedule") end
end
end
pj(calls)
else
local ok,result=pcall(mv,moves,phase)
for _,x in ipairs(jobs) do
local receipt={}
if ok and not x.skip then
for i=1,#x[2] do
local at=x.offset+i;receipt[i]=result[at]
if result.errors and result.errors[at] then receipt.error=receipt.error or result.errors[at] end
if result.unknown and result.unknown[at] then receipt.unknown=true end
end
end
extras.release(x[4]);aq[#aq+1]={x[1],ok,ok and receipt or result}
if #aq==1 then os.queueEvent("schedule") end
end
end
end
end
end
function P.remember(m,x,count)
local row=m.byName[x[6]]
row.sent=row.sent+count
x[8][5]=x[8][5]-count
assert(x[8][5]>=0 and row.sent<=m.goal*row.per,"Invalid machine receipt")
rv(x[6],x[7],-count)
local key=ky(x[1],x[2],x[6]).."\0"..x[4]
local entry=m.history[key]
if not entry then
entry={x[3],x[4],x[1],x[2],0,x[6],expectNBT=true,nbt=x.nbt}
m.history[key]=entry;m.history[#m.history+1]=entry
end
entry[5]=entry[5]+count
end
function P.inputReceipt(j,result,nt)
local m=j.provider
for i,x in ipairs(j[15]) do
local amount=result[i]
if amount==nil then
if result.unknown then m.uncertain=true end
elseif amount>0 then
P.remember(m,x,amount);j[7]=nt;j.fed=true
elseif x[4]>0 and not m.depot then
local skip=m.denied[x[6]] or {};m.denied[x[6]]=skip;skip[x[4]]=true
end
end
if j[15].meter then
m.goal=0
for _,row in ipairs(m.order) do m.goal=math.max(m.goal,math.ceil(row.sent/row.per)) end
end
if not m.depot or not m.due then m.due=nt+P.interval() end
end
function P.complete(j)
if not j[1][12] and P.fed(j.provider)<j[12] then return false end
for _,w in ipairs(j[17]) do
for _,p in ipairs(w[4]) do if p[3]>0 then return false end end
end
return true
end
function P.debit(m,x,n)
local data=m.frame
if not data or n==0 then return end
if x[2]==0 then
local key=x[6]:sub(2)
data[4][key]=math.max(0,(data[4][key] or 0)-n)
if m.v[3]==m.v[4] then data[3][key]=data[4][key] end
else
local slot=x[2];local item=data[2][slot]
if item then
item.count=item.count-n
if item.count<=0 then data[2][slot]=nil end
if m.v[1]==m.v[2] then data[1][slot]=data[2][slot] end
end
end
end
function P.outputs(o,j,now)
local m=j.provider
local fed=P.fed(m)
if fed==0 and not m.retry then return {} end
local h,used={},{}
local products,owner=j[17],{}
if m.r[12] then
products={j[17][1]}
for i in pairs(o[7]) do
local peer=o[2][i]
if peer~=j and peer[5]==1 and peer[1][11]==m.r[11] and peer.provider and peer.fed and not peer.stop then
local w=peer[17][1]
products[#products+1]=w;owner[w]=peer
end
end
end
for _,w in ipairs(products) do
local lot,preferred=o[1][w[1]],w[2]
local key,remaining=lot[1],0
for _,p in ipairs(w[4]) do remaining=remaining+p[3] end
local allowed=m.r[12] and remaining or fed*(w.unit or lot[3]/j[12])-(w.credit or 0)-(lot[3]-remaining)
if allowed>0 then
local function collect(slot,amount,item)
local id=ky("output",slot,key)
amount=math.min(allowed,amount-(used[id] or 0))
if amount<=0 then return end
for _,p in ipairs(w[4]) do
local n=math.min(amount,p[3]-(p.collecting or 0)-(used[p] or 0),2147483647)
if n>0 then
local src=slot==0 and m.v[4] or m.v[2]
h[#h+1]={src,slot,p[1],p[2],n,key,w,p,recipient=owner[w],
expectNBT=item~=nil,nbt=item and item.nbt}
used[id]=(used[id] or 0)+n;used[p]=(used[p] or 0)+n
allowed=allowed-n;amount=amount-n
end
if amount==0 then break end
end
end
if preferred==0 then
local name=key:sub(2)
collect(0,(now[4][name] or 0)-(m.base[4][name] or 0))
else
local function inspect(s)
local x=now[2][s]
if x and x.name==key and not keep(m.r,m.v,m.v[2],s) then
collect(s,P.delta(m.base[2][s],x),x)
end
end
inspect(preferred)
if allowed>0 and not (m.v[1]==m.v[2] and m.byName[key]) then
for s in pairs(now[2]) do
if s~=preferred then inspect(s) end
if allowed<=0 then break end
end
end
end
end
end
return h
end
function P.follow(o,j,choices)
if j.carry or j[1][12] then return false end
local id=j[1][11]
if not id or next(j[4]) then return false end
for _,v in ipairs(choices) do
local lead=lk[v[1] or v[3] or v[2] or v[4]]
local a=lead and lead.provider
if a and a.open and a.r[11]==id and not lead.stop and not lead[9]
and not a.tail and not a.head and P.id(lead[6])==P.id(v) then
local parent=qs[a.owner]
if parent and not parent[10] and not parent[14] and P.prepare(j,v,o[1],a.open,lead) then
a.tail=j;a.open=nil
j.provider.head=lead
j.provider.base=a.base
return true
end
end
end
return false
end
function P.handoff(j)
local m=j.provider
local nextJob=m.tail
if not nextJob then return end
m.tail=nil
local nextProvider=nextJob.provider
nextProvider.head=nil;nextProvider.due=0
for _,name in ipairs(j[6]) do if name and lk[name]==j then lk[name]=nextJob end end
end
function P.detach(j)
local m=j.provider
if m.head then
local parent=m.head.provider
parent.tail=nil;m.head=nil
return parent
elseif m.tail then
local other=m.tail
local owner=qs[other.provider.owner]
other.stop=true
if owner then owner[10]=owner[10] or {"execution","Previous order stopped on shared machine"} end
P.handoff(j)
end
end
function P.finishTimed(o,j,frame)
local m=j.provider
if not m.r[12] then return end
if #m.history>0 and (not frame or P.hasFeed(m,frame)) then
pcall(extras.returnUnused,o,j)
end
for _,src in ipairs(m.sources) do
if src[5]>0 then rv(src[6],src[7],-src[5]);src[5]=0 end
end
if m.stage then P.refundStage(m);P.dropStage(m) end
end
function P.optionalFluids(o,j,frame)
local m=j.provider
local product=o[1][j[2]][1]
local fluids={}
local function surplus(key)
if not fl(key) or m.v[3]==m.v[4] and m.byName[key] then return end
local name=key:sub(2)
local excess=(frame[4][name] or 0)-(m.base[4][name] or 0)
if excess>0 then fluids[name]=excess end
end
for _,x in ipairs(m.r[8]) do surplus(x[1]) end
if m.r[13] then
for name in pairs(frame[4]) do if "~"..name~=product then surplus("~"..name) end end
end
if P.complete(j) then surplus(product) end
if next(fluids) then
local ok,why=pcall(extras.importFluids,m.v[4],{source=fluids,mode="blacklist",cleanup=true,refused={},timed=true})
if not ok then lg("Fluid return deferred on "..m.v[4].." "..tostring(why)) end
end
end
function P.hasFeed(m,frame)
for slot,x in pairs(frame[1]) do
if m.byName[x.name] and (m.v[1]~=m.v[2] or P.feedSlot(m.r,m.placed,x.name,slot)) and not keep(m.r,m.v,m.v[1],slot) and P.delta(m.base[1][slot],x)>0 then return true end
end
for name,count in pairs(frame[3]) do
if m.byName["~"..name] and count>(m.base[3][name] or 0) then return true end
end
return false
end
function P.visibleSets(m,frame)
local held={}
for slot,x in pairs(frame[1]) do
if m.byName[x.name] and (m.v[1]~=m.v[2] or P.feedSlot(m.r,m.placed,x.name,slot)) and not keep(m.r,m.v,m.v[1],slot) then
held[x.name]=(held[x.name] or 0)+P.delta(m.base[1][slot],x)
end
end
for name,a in pairs(frame[3]) do held["~"..name]=math.max(0,a-(m.base[3][name] or 0)) end
local busy=0
for key,row in pairs(m.byName) do busy=math.max(busy,math.ceil((held[key] or 0)/row.per)) end
return busy
end
function P.chanceTick(o,j,frame)
local m=j.provider
local fed=P.fed(m)
local busy=P.visibleSets(m,frame)
local left=0
for _,p in ipairs(j[17][1][4]) do left=left+p[3] end
local completed=math.min(fed,math.floor((m.produced or 0)/m.r[2])+(m.failures or 0))
m.expires=nil
if m.r[12]~=true then
local now=os.epoch("utc")
local consumed=math.max(0,fed-busy)
local times=m.times or {};m.times=times
if consumed>(m.taken or 0) then
times[#times+1]={consumed,now+math.ceil(m.r[12]*1000)}
m.taken=consumed
end
local expired=false
while times[1] do
local t=times[1]
if t[1]>completed then
if now<t[2] then
m.expires=t[2];m.due=math.min(m.due,m.expires);break
end
m.failures=(m.failures or 0)+t[1]-completed
completed=t[1];expired=true
end
table.remove(times,1)
end
if expired then P.checkpoint(o,j) end
end
m.processing=busy>0
m.outstanding=fed-completed
m.offerLimit=math.min(m.batches,completed+math.ceil(left/m.r[2]))
if m.goal>fed or m.offerLimit>fed then return true end
if fed==m.batches and completed==fed and busy==0 and not m.stage and #P.outputs(o,j,frame)==0 then m.refill=true end
return false
end
function P.timedTick(o,j,frame)
local m=j.provider
if m.refusedOutput or m.stage or #P.outputs(o,j,frame)>0 then return end
m.processing=P.hasFeed(m,frame)
if m.processing then m.expires=nil;m.short=nil;return end
local now=os.epoch("utc")
m.expires=m.expires or now+math.ceil(m.r[12]*1000)
if now<m.expires then m.due=math.min(m.due,m.expires);return end
m.refill=true
end
function P.limitTimed(o,j,frame)
local m=j.provider
local fed=P.fed(m)
if m.stage or fed<m.goal or fed==m.batches or #m.pendingLots>0 then return end
local count=0
for _,p in ipairs(j[17][1][4]) do count=count+p[3] end
local held={}
for s,x in pairs(frame[1]) do
if m.byName[x.name] and not keep(m.r,m.v,m.v[1],s) then held[x.name]=(held[x.name] or 0)+P.delta(m.base[1][s],x) end
end
for name,a in pairs(frame[3]) do held["~"..name]=math.max(0,a-(m.base[3][name] or 0)) end
local loaded=fed
for key,row in pairs(m.byName) do loaded=math.min(loaded,math.floor((held[key] or 0)/row.per)) end
local batches=fed+math.max(0,math.ceil(count/m.r[2])-loaded)
if batches>=m.batches or batches==0 then return end
for _,row in ipairs(m.order) do
local needed=row.per*batches-row.sent
for _,src in ipairs(row.sources) do
local keep=math.min(src[5],needed)
if keep<src[5] then rv(src[6],src[7],keep-src[5]);src[5]=keep end
needed=needed-keep
end
end
m.batches=batches
P.checkpoint(o,j)
end
function P.refill(o,j,view,index)
local m=j.provider
m.refill=nil
local left=0
for _,p in ipairs(j[17][1][4]) do
if (p.collecting or 0)>0 then return end
left=left+p[3]
end
if left<=0 or o[14] or j.stop or j[9] then return end
local count=math.min(P.estimate(m.r,math.ceil(left/m.r[2])),j[25] or 64,64)
view.refill=m;view.probe=true
local key=o[1][j[2]][1]
local supply,reason=plan(key,count,false,nil,nil,nil,view)
if not supply then
reason=reason or {"recipe",key}
m.short=nil
if reason[1]=="ingredients" then m.short={[reason[2]]=reason[3]}
else m.readError="Waiting for "..tostring(reason[2] or reason[1]).." ("..reason[1]..")" end
return
end
local lots,jobs=supply[1],supply[2]
local take=table.remove(jobs)
m.batches=take[12];m.retry=true;m.goal=0
m.produced=nil;m.failures=nil;m.taken=nil;m.times=nil;m.outstanding=nil;m.offerLimit=nil
m.sources={};j[21]=m.sources
m.history={};m.denied={};m.expires=nil;m.short=nil;m.readError=nil
for _,row in ipairs(m.order) do row.sent=0;row.sources={} end
m.pendingLots=take[3]
if #jobs==0 then
P.bind(m,lots,false)
else
local ids,base={},#o[2]
local release=false
for _,job in ipairs(jobs) do
for _,v in ipairs(cand(job[1])) do
for _,n in ipairs(v) do if n and lk[n]==j then release=true end end
end
end
local function shift(inputs)
for _,x in ipairs(inputs) do x[1]=assert(ids[x[1]]) end
end
for id,lot in ipairs(lots) do
if lot[5]>0 or lot[3]>lot[2] then
if lot[5]>0 then lot[5]=lot[5]+base end
ids[id]=#o[1]+1;o[1][ids[id]]=lot
end
end
for i,job in ipairs(jobs) do
job[2]=ids[job[2]];shift(job[3]);shift(job[17])
local deps,followers={},{}
for id in pairs(job[4]) do deps[id+base]=true end
for _,id in ipairs(job[11] or {}) do
if id<=#jobs then followers[#followers+1]=id+base
elseif release then followers[#followers+1]=index end
end
job[4],job[11]=deps,followers
o[2][base+i]=job
if not next(deps) then o[4][#o[4]+1]=base+i end
end
o[3]=o[3]+#jobs
shift(m.pendingLots);j[3]=m.pendingLots
if release then
for _,n in ipairs(j[6]) do if n and lk[n]==j then lk[n]=nil end end
local ticket=P.tickets[o[17][1]]
if ticket then ticket.ports[j.activePort]=nil;P.saveRequests() end
P.untrack(j.activePort);P.idle[P.id(j[6])]=nil
o[7][index]=nil
j[4]={}
for d in pairs(take[4]) do j[4][base+d]=true end
j[5]=0;j[12]=m.batches
j.provider=nil;j.activePort=nil;j.offered=nil;j.fed=nil;j.carry=nil
j[6],j[7],j[14],j[15],j[21]=nil,nil,nil,nil,nil
return
end
P.bind(m,o[1],false)
end
P.checkpoint(o,j)
m.due=0
end
function P.drive(o,j,nt)
local m=j.provider
if m.head then if o[14] then o[10]=o[14] end;return false end
if not m.frame and P.complete(j) then P.finishTimed(o,j);P.handoff(j);return true end
if not o[14] and not j.stop and not j.read and not m.frame and nt>=(m.due or 0) then
local function online(n,slot)
if not n then return true end
if qt[n] then
m.due=nt+P.interval();m.readError="Quarantined "..n.." - "..(P.reasons[n] or tostring(qt[n]));return false
end
if not peripheral.hasType(n,slot==0 and "fluid_storage" or "inventory") then
m.due=nt+P.interval();m.readError="Waiting for "..n;return false
end
return true
end
m.returnOnly=nil
if not online(m.v[2],1) or not online(m.v[4],0) then return false end
for _,w in ipairs(j[17]) do for _,p in ipairs(w[4]) do
if p[3]>0 and not online(p[1],p[2]) then
if p[2]==0 or nt<(p.nextCheck or 0) then return false end
p.nextCheck=nt+math.max(1000,P.interval())
if not extras.redirectItem(o,w,p,o[1][w[1]][1]) then return false end
m.due=nt
end
end end
local supply=online(m.v[1],1) and online(m.v[3],0) and (not m.stage or online(m.stage.n,m.stage.s))
for _,src in ipairs(m.sources) do
if src[5]>0 and not online(src[1],src[2]) then supply=false;break end
end
if not supply then
if not extras.outputOnly[m.v[2]] then return false end
m.returnOnly={false,m.v[2],false,m.v[4]}
m.due=nt
end
end
if not m.frame then
if not j.read and nt<(m.due or 0) and not o[14] then return false end
local ok,ready,data=pcall(extras.collect,j,function() return P.read(m.returnOnly or m.v) end)
if not ok then
if not o[14] and not j.stop then
if m.readError~=tostring(ready) then lg("Machine observation: "..tostring(ready));m.readError=tostring(ready) end
m.due=os.epoch("utc")+P.interval()
return false
end
error(ready,0)
end
if not ready then return false end
if not m.returnOnly then m.readError=nil end
if P.lower(m.returnOnly and {{},m.base[2],{},m.base[4]} or m.base,data) then P.checkpoint(o,j) end
local frame=P.copy(data)
frame.size,frame.limit,frame.tank,frame.valid=data.size,data.limit,data.tank,data.valid
m.frame=frame
m.due=os.epoch("utc")+P.interval()
local h=P.outputs(o,j,frame)
if #h>0 then send(o,j,"o",h);return false end
m.refusedOutput=nil
end
local frame=m.frame;m.frame=nil
if m.r[12] and m.v[4] then P.optionalFluids(o,j,frame) end
if P.surplus(m,frame,j,o)>0 and not m.returnOnly then
frame=P.read(m.v);if P.lower(m.base,frame) then P.checkpoint(o,j) end
end
if P.complete(j) then P.finishTimed(o,j,frame);P.handoff(j);return true end
if o[14] or j.stop then o[10]=o[14] or {"cancelled"};return false end
if m.returnOnly then return false end
if m.r[12] then
for _,p in ipairs(j[17][1][4]) do if (p.collecting or 0)>0 then return false end end
end
if m.r[12] then
if m.refusedOutput then return false end
if m.r[13] then
if not P.chanceTick(o,j,frame) then return false end
else
P.limitTimed(o,j,frame)
if P.fed(m)==m.batches then P.timedTick(o,j,frame);return false end
end
end
if P.fed(m)==j[12] and not m.r[12] then
local nextJob=m.tail
if not nextJob then m.open=frame
elseif not nextJob[9] and not nextJob.stop then
local tail=nextJob.provider
local owner=qs[tail.owner]
if owner and not owner[10] and not owner[14] then
local h,goal=P.offer(tail,frame)
if h and #h>0 then tail.goal=goal;send(owner,nextJob,"i",h) end
end
end
return false
end
P.bind(m,o[1],false)
local h,goal=P.offer(m,frame)
if h and #h>0 then
m.goal=goal
if P.noteSlots(m,h) then P.checkpoint(o,j) end
send(o,j,"i",h)
end
return false
end
P.active={};P.pending={}
function P.saveActive()
if next(P.active) then wr("active",P.active) end
if fs.exists("active.bak") then fs.delete("active.bak") end
if not next(P.active) and fs.exists("active") then fs.delete("active") end
end
function P.track(v)
local id=assert(v[1] or v[2] or v[3] or v[4])
if P.active[id] then return id end
P.active[id]={v[1],v[2],v[3],v[4]}
local ok,e=pcall(P.saveActive)
if not ok then
P.active[id]=nil
if fs.exists("active.tmp") then pcall(fs.delete,"active.tmp") end
error("Cannot record active machine: "..tostring(e),0)
end
return id
end
function P.releaseActive()
local ok,e=pcall(P.saveActive)
if not ok and not P.retrySave then lg("Cannot update active machines: "..tostring(e)) end
P.retrySave=not ok
end
function P.untrack(id)
if not id or P.awaiting[id] or P.pending[id] or lk[id] or not P.active[id] then return end
P.active[id]=nil
P.releaseActive()
end
local function start(o,j,v)
local r,t=j[1],o[1]
if not v.vanilla then j.activePort=P.track(j.provider and j.provider.v or v) end
P.assigned(o,j)
if not j.provider or not j.provider.head then
for _,n in ipairs(v) do if n then lk[n]=j end end
end
j[5],j[6],j[7]=1,v,os.epoch("utc")
if not v[5] then
local m=j.provider
for p,n in pairs(m.used or {}) do p[3]=p[3]-n end
m.used=nil;m.owner=o[17][1];j[21]=m.sources
P.cursor[table.concat(r[1],"\0")]=P.id(v)
local h=m.first;m.first=nil
if #h>0 then send(o,j,"i",h) else m.due=0;j.fed=true end
return
end
local h,us={},{}
for _,x in ipairs(j[3]) do
local l,a,s=t[x[1]],x[2],x[3]
for _,p in ipairs(l[4]) do
local n=math.min(a,p[3]-(us[p] or 0))
if n>0 then
us[p]=(us[p] or 0)+n
h[#h+1]={p[1],p[2],s==0 and v[3] or v[1],s,n,l[1],p}
h[#h].nbt=p.nbt;h[#h].expectNBT=p.expectNBT
a=a-n
end
if a==0 then break end
end
assert(a==0)
end
for p,n in pairs(us) do p[3]=p[3]-n end
if v[5] then
if v.vanilla then
for _,x in ipairs(h) do x[4]=x[4]-math.floor((x[4]-1)/4) end
else ts[v[5]][1]=false end
send(o,j,"b",h,v[5])
end
end
function extras.expireLocal(j,nt)
if not j[9] or j[10] or j[20] or j.pending or not j[19] then return end
if nt-j[19]<math.max(1,cf.workerTimeout or 300)*1000 then return end
for i,x in ipairs(cm) do
if x[1]==j[9] then
table.remove(cm,i);j.notSent=true;j[10]=0;j[18]="Transfer worker did not start";return
end
end
end
function extras.account(o,j,nt,stopping)
if j[14]=="b" then
for _,x in ipairs(j[15]) do invalidate(x[1]) end
for _,w in ipairs(j[17]) do for _,v in ipairs(w[4]) do invalidate(v[1]) end end
end
extras.release(j)
tx[j[9]]=nil;j[9]=nil;j[20]=nil
if j[14]=="o" and j[1][12] then
for _,x in ipairs(j[15]) do x[8].collecting=x[8].collecting-x[5] end
end
if j[10]~=1 then
if j.provider and not j.notSent then j.provider.uncertain=true end
if j[14]=="b" and j.workerReceipts then
local w=j[17][1];local l=o[1][w[1]]
for i,p in ipairs(w[4]) do
local amount=j.workerReceipts[i]
if pos(amount) and amount<=p[3] then
local delivered={p[1],p[2],amount}
un(l[1],delivered);p[3]=p[3]-amount
l[4][#l[4]+1]=delivered;rv(l[1],delivered,amount)
end
end
j.workerReceipts=nil
end
error(j[18] or "Transfer failed",0)
end
local phase,result=j[14],j[18]
if phase=="i" then
P.inputReceipt(j,result,nt)
P.checkpoint(o,j)
elseif phase=="o" then
local short,changed={},{}
j.provider.refusedOutput=nil
for i,x in ipairs(j[15]) do
local w,p=x[7],x[8];local l=o[1][w[1]];local moved=result[i] or 0
P.debit(j.provider,x,moved)
if moved>0 then
assert(moved<=p[3],"Output moved twice")
if j[1][12] then
if j[1][13] then j.provider.produced=(j.provider.produced or 0)+moved end
j.provider.expires=nil;j.provider.short=nil
if x.recipient then
x.recipient.provider.expires=nil;x.recipient.provider.short=nil
x.recipient.provider.refill=nil;changed[x.recipient]=true
end
end
local q={p[1],p[2],moved,expectNBT=true,nbt=x.nbt};un(l[1],q);p[3]=p[3]-moved
local prev=l[4][#l[4]]
if prev and prev[1]==q[1] and prev[2]==q[2] and prev.nbt==q.nbt then prev[3]=prev[3]+moved
else l[4][#l[4]+1]=q end
rv(l[1],q,moved)
j[7]=nt;p.misses=0
end
if moved<x[5] and not stopping and not result.error then
j.provider.refusedOutput={item=l[1],count=x[5]-moved,destination=p[1]}
if moved==0 and not short[p] then short[p]={w,l[1]};p.misses=(p.misses or 0)+1 end
end
end
for p,entry in pairs(short) do if p[3]>0 and p.misses>=3 then
p.misses=0
if fl(entry[2]) then extras.redirectFluid(o,entry[1],p,entry[2])
elseif nt>=(p.nextCheck or 0) then
p.backoff=math.min(30000,(p.backoff or 1000)*2);p.nextCheck=nt+p.backoff
extras.redirectItem(o,entry[1],p,entry[2])
end
end end
for peer in pairs(changed) do P.checkpoint(o,peer) end
P.checkpoint(o,j)
elseif phase=="b" then
for _,x in ipairs(j[15]) do rv(x[6],x[7],-x[5]) end
for _,w in ipairs(j[17]) do local l=o[1][w[1]]
for _,p in ipairs(w[4]) do un(l[1],p);l[4][#l[4]+1]=p;rv(l[1],p,p[3]) end
w[4]={}
end
j.workerDone=true
end
if type(result)=="table" and result.error then if j.provider and result.unknown then j.provider.uncertain=true end;error(result.error,0) end
end
local function poll(o,j)
local r,v,l=j[1],j[6],o[1][j[2]]
local k,s=l[1],r[5]
local nt=os.epoch("utc")
if j.pending then
if o[14] then return end
if nt-j.queuedAt>math.max(1,cf.workerTimeout or 300)*1000 then error("Transfer queue timeout "..k,0) end
if extras.dispatch(j) and j[20] then j[7]=nt end
return
end
extras.expireLocal(j,nt)
if j[9] and j[10]==nil then
if j[20] and nt-j[7]>math.max(1,cf.workerTimeout or 300)*1000 then
j[10]=0;j[18]="worker timeout "..k.." "..tostring(j[16])
else
if j[20] and not o[14] and nt-j[19]>=2000 then
j[19]=nt;pcall(m.transmit,1821,1820,j[20])
end
return
end
end
if j[9] then extras.account(o,j,nt,o[14]) end
if not v[5] then
if not P.drive(o,j,nt) then return end
j.provider=nil
end
for _,n in ipairs(v) do if n and lk[n]==j then lk[n]=nil end end
if j.activePort then
local t=P.tickets[o[17][1]]
local nextJob=lk[j.activePort]
if t and t.ports[j.activePort] and not (nextJob and nextJob.provider and nextJob.provider.owner==o[17][1]) then
t.ports[j.activePort]=nil
if o[3]>1 then P.saveRequests() end
end
end
P.untrack(j.activePort);j.activePort=nil
if v[5] and ts[v[5]] then ts[v[5]][1]=true;ts[v[5]][2]=nt end
for _,w in ipairs(j[17]) do
local lot=o[1][w[1]]
if (lot.spare or 0)>0 then
for _,p in ipairs(lot[4]) do
local n=math.min(p[3],lot.spare)
if n>0 then rv(lot[1],p,-n);p[3]=p[3]-n;lot.spare=lot.spare-n end
if lot.spare==0 then break end
end
end
end
j[15],j[18],j[21]=nil,nil,nil
j[5]=2;o[3]=o[3]-1
end
local function rebuild()
rs,sp={},{}
for _,o in pairs(qs) do
for _,l in pairs(o[1]) do for _,p in ipairs(l[4]) do rv(l[1],p,p[3]) end end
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
if o[17] and (o[17].credit or 0)>0 then
local key=o[17][2];local q=h[key] or {0,0};h[key]=q
q[1]=q[1]+o[17].credit;q[2]=q[2]+o[17].credit
end
if not o[14] and not o[10] and not next(o[7]) and o[16] then h.awaiting=o[16] end
return h
end
function P.activity(o,j)
local m=j.provider
if j.stop or o[14] or o[10] then return "cancelling" end
if not m then return "crafting" end
if m.readError then return "blocked" end
if j[9] then return j[14]=="o" and "collecting" or "supplying" end
if m.head then return "behind",m.head.provider and m.head.provider.owner end
if m.refusedOutput then return "retry",m.refusedOutput end
if m.short then return "materials",m.short end
if m.retry and #m.pendingLots>0 then
local needs={}
for _,x in ipairs(m.pendingLots) do local key=o[1][x[1]][1];needs[key]=(needs[key] or 0)+x[2] end
return "materials",needs
end
if m.expires then return "timed",math.max(0,m.expires-os.epoch("utc"))/1000 end
if m.processing then return "processing" end
if m.r[12]==true and (m.outstanding or 0)>0 then return "outcome",m.outstanding end
local fed,need=P.fed(m),{}
for _,w in ipairs(j[17]) do
local lot=o[1][w[1]]
local left=0
for _,p in ipairs(w[4]) do left=left+p[3] end
local owed=m.r[12] and left or fed*(w.unit or lot[3]/j[12])-(w.credit or 0)-(lot[3]-left)
if owed>0 then need[lot[1]]=(need[lot[1]] or 0)+owed end
end
if next(need) then return "output",need end
for _,row in ipairs(m.order) do
local missing=(fed+1)*row.per-row.sent
if missing>0 and fed<j[12] then need[row.key]=missing end
end
if next(need) then
for _,x in ipairs(m.pendingLots) do
local k=o[1][x[1]][1]
if need[k] then
local available=0
for _,p in ipairs(m.byName[k].sources) do available=available+p[5] end
if available<need[k] then return "materials",need end
end
end
return "input",need
end
return "finishing"
end
local function task(v,o,s,e,nt,details)
local h=o and stat(o) or stq(v[2],v[3]);local w=h.awaiting;h.awaiting=nil
local x={id=v[1],item=v[2],count=v[3],automatic=v[10],state=s,createdAt=v[6],deadline=v[5],replyChannel=v[4],progress=h,awaiting=w,detail=e}
x.status=({[0]="failed","active","completed","queued","cancelling"})[s]
if s==3 then x.waiting=v.waiting end
if s==0 and type(e)=="table" and e[1]=="cancelled" then x.status="cancelled" end
if s==1 and w then
x.status="awaiting"
for _,i in ipairs(o[4]) do
local j=o[2][i]
local why=P.diagnose(j[1],o[1][j[2]][1])
if details or why[1]=="quarantined" then
local possible=false
for _,v in ipairs(cand(j[1])) do
local ready=true
for _,n in ipairs(v) do if n and (qt[n] or details and P.status(n)) then ready=false end end
if ready then possible=true;break end
end
if not possible then x.waiting=why;break end
end
end
end
x.startedAt=o and o[6] or nil;x.finishedAt=(s==0 or s==2) and nt or nil
x.elapsedMs=o and math.max(0,nt-o[6]) or 0;x.waitMs=math.max(0,(x.startedAt or nt)-v[6]);x.ageMs=math.max(0,nt-v[6])
if o then
x.materials=o[18]
local z=s==0 or s==2
x.jobs={total=#o[2],done=#o[2]-o[3],ready=z and 0 or #o[4],running=0};x.machines={};x.runningItems={}
if not z then for i in pairs(o[7]) do for _,w in ipairs(o[2][i][17]) do local n=o[1][w[1]][1];local left=0;for _,p in ipairs(w[4]) do left=left+p[3] end;x.runningItems[n]=(x.runningItems[n] or 0)+left end end end
if not z then for i in pairs(o[7]) do
local j=o[2][i];local v=j[6] or {}
x.jobs.running=x.jobs.running+1
local machine={item=o[1][j[2]][1],seconds=type(j[1][12])=="number" and j[1][12] or nil,chance=j[1][13],secondary=j[1][12]==true,id=v[5] or v[2] or v[4] or v[1],endpoints=v,phase=j[14],batch=j[12],waiting=j.provider and j.provider.readError}
if details then
machine.activity,machine.needs=P.activity(o,j)
if machine.secondary and j.provider then
machine.supplied=P.fed(j.provider)
machine.successes=math.floor((j.provider.produced or 0)/j[1][2])
machine.failures=j.provider.failures or 0
end
end
x.providers=x.providers or {}
if not (j.provider and j.provider.head) then x.providers[machine.item]=(x.providers[machine.item] or 0)+1 end
x.machines[#x.machines+1]=machine
end end
x.parallel=0
for _ in pairs(x.providers or {}) do x.parallel=x.parallel+1 end
x.jobs[z and "stopped" or "pending"]=x.jobs.total-x.jobs.done-x.jobs.running-x.jobs.ready
end
return x
end
local function hist(id,b,s,h,e,x)
if not ht[id] then hq[#hq+1]=id end
ht[id]={b,s,h,e,x}
while #hq>math.max(0,math.floor(tonumber(cf.statusHistory) or 128)) do ht[table.remove(hq,1)]=nil end
end
function extras.returnUnused(o,j,parent)
local m=j.provider
if not m or j[9] or j.writing then return false end
local parked=P.refundStage(m,parent)
if #m.history==0 then return not m.uncertain and not j.carry end
local now=P.read(m.v)
local completed,consistent=nil,not m.uncertain
for _,w in ipairs(j[17]) do
local total=o[1][w[1]][3];local got=total
for _,p in ipairs(w[4]) do got=got-p[3] end
local count=(got+(w.credit or 0))/(w.unit or total/j[12])
if not m.r[12] and (count%1~=0 or completed and completed~=count) then consistent=false end
completed=math.max(completed or 0,math.ceil(count))
end
local pending,available,back={},{},{}
for name,row in pairs(m.byName) do
pending[name]=m.r[12] and row.sent or math.max(0,row.sent-row.per*(completed or 0))
if m.depot then
if parked>pending[name] then consistent=false end
pending[name]=math.max(0,pending[name]-parked)
end
end
for i=#m.history,1,-1 do
local x=m.history[i];local slot,key=x[2],x[6]
local id=ky(x[1],slot,key)
if not available[id] then
if slot==0 then
local f=key:sub(2)
available[id]=math.max(0,(now[3][f] or 0)-(m.base[3][f] or 0))
else
local item=now[1][slot]
available[id]=item and item.name==key and item.nbt==x.nbt
and P.delta(m.base[1][slot],item) or 0
end
end
local n=math.min(pending[key],x[5],available[id])
local dest=ky(x[3],x[4],key)
if n>0 and not qt[x[1]] and not qt[x[3]] and not extras.writers[dest] then
back[#back+1]={x[1],slot,x[3],x[4],n,key,expectNBT=true,nbt=x.nbt}
pending[key]=pending[key]-n;available[id]=available[id]-n
end
end
for attempt=1,3 do
if #back==0 then break end
local result=mv(back,"restore");local retry={}
for i,x in ipairs(back) do
local n=result[i]
if not n then consistent=false
elseif n<x[5] then x[5]=x[5]-n;retry[#retry+1]=x end
end
back=retry
if #back>0 then sleep(.05) end
end
if #back>0 then consistent=false end
if not m.r[12] then for _,n in pairs(pending) do if n>0 then consistent=false end end end
if consistent then
local check=P.read(m.v)
for _,x in ipairs(m.history) do
local slot=x[2]
local other=available[ky(x[1],slot,x[6])] or 0
if slot==0 then
local key=x[6]:sub(2)
if (check[3][key] or 0)>(m.base[3][key] or 0)+other then return false end
elseif P.delta(m.base[1][slot],check[1][slot])>other then return false end
end
if #P.outputs(o,j,check)>0 then return false end
end
return consistent
end
local function fin(id,o,ok,e)
if ok and o[17].delivery==cf.commandBox and o[17].delivery and P.boxOwner then return end
if not ok then
P.forget(id)
if not o[10] then o[10]=type(e)=="table" and e or {"execution",tostring(e)};lg(id.." "..textutils.serialiseJSON(o[10])) end
local waiting=false
for _,j in ipairs(o[2]) do if j[9] then
j.stop=true
extras.expireLocal(j,os.epoch("utc"))
if j.pending then
j.pending=nil;j[10]=0;j[18]="Not dispatched";j.notSent=true
elseif j[10]==nil and j[20] and os.epoch("utc")-j[7]>=math.max(1,cf.workerTimeout or 300)*1000 then
j[10]=0;j[18]="Worker response unknown"
end
if j[10]==nil then waiting=true
else
local accounted,why=pcall(extras.account,o,j,os.epoch("utc"),true)
if not accounted and not j.notSent then lg(why) end
end
end end
for _,j in ipairs(o[2]) do
local tail=j.provider and j.provider.tail
if tail and tail[9] then
tail.stop=true
local owner=qs[tail.provider.owner]
if owner then
owner[10]=owner[10] or {"execution","Previous job stopped on the shared machine"}
if owner~=o then waiting=true end
end
end
end
if waiting then return end
local ch=false
for _,j in ipairs(o[2]) do
if j[9] then tx[j[9]]=nil end
if j[5]==1 and j.provider then
local parent=P.detach(j)
local checked,recovered=pcall(extras.returnUnused,o,j,parent)
P.dropStage(j.provider)
if not (checked and recovered) then
if parent then
parent.uncertain=true
local other=qs[parent.owner]
if other then other[10]=other[10] or {"execution","Unconfirmed shared input refund"} end
end
for _,name in ipairs(j[6]) do if name and lk[name]~=j and not parent then P.isolate(name,"machine",j.provider);ch=true end end
end
if checked and recovered then j.recovered=true
else lg("Incomplete machine rollback "..tostring(j[6][1] or j[6][3])..": "..tostring(recovered)) end
P.idle[P.id(j[6])]=nil
end
if j[5]==1 then for _,n in ipairs(j[6] or {}) do if n and lk[n]==j then
lk[n]=nil;extras.release(j)
if not j.recovered and not j.workerDone and not (j.notSent and not j.fed) and not (not j.provider and j.stop and j[14]=="i" and not j.fed and j[10]==1 and type(j[18])=="table" and not j[18].error) then
P.isolate(n,j[6][5] and not j[6].vanilla and "turtle" or "machine",j.provider);ch=true
end
end end end
P.untrack(j.activePort)
end
if ch then local saved,why=pcall(ioState.saveHolds,qt);if not saved then ds.recovery=true;rc=true;lg(why) end end
end
P.forget(id)
local h=stat(o);h.awaiting=nil;local e=not ok and o[10] or nil;hist(id,o[5],ok and 2 or 0,h,e,task(o[17],o,ok and 2 or 0,e,os.epoch("utc")))
qs[id]=nil;rebuild();if next(pin) then rg();rf() end
if ok and o[17].delivery then
P.delivering=o[17].delivery
local done,result=pcall(extras.deliver,o)
P.delivering=nil
if not done then result={moved=0,uncertain=true,reason=tostring(result)} end
if ht[id] then ht[id][5].delivery=result end
if result.moved~=o[17][3] then lg("TBOX "..id.." delivered "..result.moved.."/"..o[17][3].." "..tostring(result.reason)) end
end
if o[17][10] then
local k=o[17][2];extras.stockSample=nil
if extras.io.stock[k] then extras.stockTimers[k]=not ok and {retry=os.clock()+5} or nil end
if not ok then extras.stockNotice={id=id,item=k,failed=true} end
elseif o[5]~=0 then pcall(m.transmit,o[5],1818,{id,ok and 2 or 0,not ok and o[10] or nil}) end
end
local function restart(n,v,b)
local z=v[4]
if se[n]~=z then
if se[n] and z<se[n] then return end
se[n]=z;rr[n]={b,z}
for id,o in pairs(qs) do
local hit=false
for _,j in ipairs(o[2]) do if j[9] and j[16]==n and j[10]==nil then j[10]=0;j[18]="restart "..n;hit=true end end
if hit then o[12]=o[12] or {};o[12][n]=true;fin(id,o,false,"restart "..n) end
end
end
if not v[5] then
extras.clients=extras.clients or {};extras.clients[n]=os.epoch("utc")
else
ts[n]={v[3] and not lk[n],os.epoch("utc"),v[3],sample=v[9]==true}
if v[3] and qt[n]=="turtle" and not P.cleanSince[n] then P.nextCheck=0 end
end
end
local function ready()
for n,v in pairs(rr) do
local ok=true
for _,o in pairs(qs) do if o[12] and o[12][n] then ok=false;break end end
if ok and pcall(m.transmit,v[1],1820,{0,n,v[2]}) then rr[n]=nil end
end
end
local nq={}
local pl=false
local function rx()
while true do
local e,n,c,b,v=os.pullEvent()
if e=="peripheral" or e=="peripheral_detach" then
if e=="peripheral" and peripheral.hasType(n,"modem") then pcall(ioState.connect) end
invalidate(n);P.checks[n]=nil;P.cleanSince[n]=nil;P.nextCheck=0;extras.attachment(n,e=="peripheral");ioState.limits[n]=nil;ioState.cool[n]=nil
extras.measuring[n]=nil;extras.itemLimits[n]=nil;extras.refresh=true
elseif e=="modem_message" and (c==1818 or c==1820 or c==1778) and #nq<512 then
nq[#nq+1]={c,b,v};if #nq==1 then os.queueEvent("schedule") end
end
end
end
local function reply(b,id,st,e) if b~=0 then pcall(m.transmit,b,1818,{id,st,e}) end end
local function exp(v)return v and os.epoch("utc")>=v end
local function reject(v,e)
P.forget(v[1])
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
if v[1]=="getRecipes" then m.transmit(b,1818,{id,"recipes",true,textutils.serialiseJSON(db,{allow_repetitions=true})});return end
if op or P.blocked() then m.transmit(b,1818,{id,"recipes",false,{P.blocked() and "recovery" or "training"}});return end
local ok,e=pcall(function()
assert(type(v[3])=="string");local x=assert(textutils.unserialiseJSON(v[3],{parse_empty_array=false}));vd(x);rid(x,true);saveDB(x);db=x
end)
if not ok then lg(type(e)=="table" and textutils.serialiseJSON(e) or e) end
m.transmit(b,1818,{id,"recipes",ok,not ok and (type(e)=="table" and e or {"invalid_or_write"}) or nil})
end
function extras.exportOrder(v,view)
local k=v[2]
local limit=view.seed and v[3] or extras.exportStillNeeded(k,v[3],v[9])
if limit<=0 then return nil,{"cancelled","Export target changed"} end
view.probe=true
local function fits(n)
local s,e=plan(k,n,true,nil,limit,nil,view)
if s and s.ready then return true end
return false,e or (s and s.detail)
end
local ok,why=fits(limit)
local amount=limit
if not ok then
local lo,hi=0,limit-1
if why and (why[1]=="already_requested" or why[1]=="busy" or why[1]=="quarantined") then return nil,why end
if why and why[1]=="plan_changed" then hi=math.min(hi,limit-(why[4] or 0)) end
if hi<1 or not fits(1) then return nil,why end
lo=1
while lo<hi do
local mid=math.floor((lo+hi+1)/2)
if fits(mid) then lo=mid else hi=mid-1 end
end
amount=lo
end
view.probe=nil
v[3]=amount;v[8]=limit
return plan(k,amount,false,nil,limit,nil,view)
end
local function admit(fresh)
if P.boxOwner then return end
for i=#cq,1,-1 do local v=cq[i];if exp(v[5]) then table.remove(cq,i);reject(v,{"cancelled","deadline"}) end end
if #cq==0 then return end
local now=os.epoch("utc")
local function delay(reason)
for i=#cq,1,-1 do
local v=cq[i]
if v.restart then v.waiting=reason;v.retry=now+P.interval()
else table.remove(cq,i);reject(v,reason) end
end
end
local ready=false
for _,v in ipairs(cq) do if not v.retry or now>=v.retry then ready=true;break end end
if not ready then return end
if P.blocked() then return delay({"recovery"}) end
local n=0;for _ in pairs(qs) do n=n+1 end
if not op and not pl and #cq>0 and n<math.max(1,cf.maxQueues or 4) then
local old=textutils.serialiseJSON({bk.full,bk.missing})
local ok,e=pcall(function()local d,c=bk.refresh(false);if d and c then vd(d);db=d end end)
if old~=textutils.serialiseJSON({bk.full,bk.missing}) then os.queueEvent("recipe_storage") end
if not ok then lg(e);return delay({"recipe_storage"}) end
end
if #bk.missing>0 then return delay({"recipe_missing",bk.missing}) end
local view={}
local shares={}
for i=1,math.min(#cq,math.max(1,cf.maxQueues or 4)-n) do
local v=cq[i]
if not v[8] and not v[9] then
local key=v[2].."|"..v[3];shares[key]=(shares[key] or 0)+1
end
end
local remaining=#cq
while remaining>0 and not P.blocked() and not op and not pl and #cq>0 and n<math.max(1,cf.maxQueues or 4) do
remaining=remaining-1
local v=table.remove(cq,1);local id,k,a,b=table.unpack(v)
if v.retry and os.epoch("utc")<v.retry then cq[#cq+1]=v
else
pl=true;local ok,o,e=pcall(function()
if not view.ss or v[8] or v.restart then rg();rf();view={} end
if v.restart then
local reconciled,reason=P.reconcileLegacy(v)
if not reconciled then return nil,reason end
end
if v[9] then
if fresh and fresh.id==id and fresh.revision==ioState.revision then view.seed=fresh.data end
return extras.exportOrder(v,view)
end
view.shares=shares[k.."|"..a]
view.restart=v.restart and v or nil
local order,reason=plan(k,a,false,v[7],v[8],nil,view)
if order then P.admitted(v,order,view.ss) end
return order,reason
end);pl=false
if not ok or v[9] or v.restart then view={} end
if ok and o and exp(v[5]) then rebuild();reject(v,{"cancelled","deadline"})
elseif ok and o then v.waiting=nil;v.retry=nil;v.restart=nil; o[5],o[6],o[15],o[17]=b,os.epoch("utc"),v[5],v;qs[id]=o;n=n+1;reply(b,id,1,#o[2])
else
rebuild()
local z=ok and e or {"planning",tostring(o)}
if v.restart and ok and z and z[1]~="cancelled" and z[1]~="planning_limit" then
v.retry=os.epoch("utc")+P.interval();v.waiting=z;cq[#cq+1]=v
else
if not (v[9] and fresh and fresh.id==id and ok and z and z[1]~="cancelled") then
lg(id.." "..textutils.serialiseJSON(z));reject(v,z)
end
end
end
end
end
end
local function submit(b,v)
sn=sn+1;local id=type(v[3])=="string" and v[3] or os.epoch("utc")..":"..sn
local nt=os.epoch("utc");local o=qs[id]
if o then
if o[5]~=b or o[17][2]~=v[1] or o[17][3]~=v[2] then reply(b,id,0,{"id"});return false,{"id"} end
reply(b,id,o[14] and 4 or 1,o[14] or #o[2]);return true,task(o[17],o,(o[14] or o[10]) and 4 or 1,o[14] or o[10],nt)
end
for i,x in ipairs(cq) do if x[1]==id then
if x[4]~=b or x[2]~=v[1] or x[3]~=v[2] then reply(b,id,0,{"id"});return false,{"id"} end
reply(b,id,3,i);local t=task(x,nil,3,nil,nt);t.position=i;return true,t
end end
local h=ht[id];if h then if h[1]~=b or h[5].item~=v[1] or h[5].count~=v[2] then reply(b,id,0,{"id"});return false,{"id"} end;reply(b,id,h[2],h[4]);return true,h[5] end
local d=type(v[4])=="number" and v[4] or nil
local q={id,v[1],v[2],b,d,nt,v[5],v[6],v[7],delivery=v.delivery}
if exp(d) then return true,reject(q,{"cancelled","deadline"})
elseif P.blocked() then return true,reject(q,{"recovery"})
elseif not pos(v[2]) or v[2]>2147483647 then return true,reject(q,{"count",v[2]})
elseif #bk.missing>0 then return true,reject(q,{"recipe_missing",bk.missing})
elseif #cq>=(cf.maxPending or 128) then return true,reject(q,{"queue_full"}) end
local ok,e=pcall(P.request,q)
if not ok then return true,reject(q,{"execution","Cannot save request: "..tostring(e)}) end
cq[#cq+1]=q
reply(b,id,3,#cq);local t=task(q,nil,3,nil,nt);t.position=#cq;return true,t
end
local function held(n)
local p=n.."\0";for _,g in ipairs({rs,sp,extras.writers,extras.waiters}) do for k in pairs(g) do if k:sub(1,#p)==p then return true end end end
return false
end
function P.checkEndpoint(n,why,probe)
if P.conditions[n] and P.conditions[n].manual then return "manual hold, "..tostring(why) end
if why~="machine" and why~="turtle" and why~="unconfirmed transfer" and why~="interrupted transfer" then
return "manual hold, "..tostring(why)
end
if P.busy(n) or held(n) then return "still in use" end
if st[n] then return "inspect storage and clear its hold manually" end
if not peripheral.isPresent(n) then return "disconnected" end
if why=="turtle" and not extras.workerIdle(n) then return "waiting for a ready turtle heartbeat" end
if n==cf.buffer or extras.vanilla(n) then
if fs.exists("grid-active.json") or extras.gridInFlight or #extras.gridQ>0 then return "waiting for shared grid recovery" end
if not extras.gridConnected(extras.relay,cf.buffer,extras.grids) then return "waiting for crafter, relay and buffer" end
for _,name in ipairs(extras.grids) do if lk[name] or P.scanLocks[name] then return "shared grid in use" end end
for _,method in ipairs(peripheral.getMethods(extras.relay) or {}) do
if method=="getOutput" then
for _,side in ipairs({"top","bottom","left","right","front","back"}) do
if pc(extras.relay,"getOutput",side)~=false then return "relay still powered" end
end
break
end
end
end
local c=P.conditions[n] or {}
local reason
local inv=peripheral.hasType(n,"inventory")
local tank=peripheral.hasType(n,"fluid_storage")
if not inv and not tank or c.inventory and not inv or c.tank and not tank then return "missing peripheral capability" end
if inv and (c.inventory or not c.tank) then
local size=pc(n,"size")
local list=pc(n,"list")
if not pos(size) or type(list)~="table" then return "inventory unreadable" end
for s,x in pairs(list) do
if not pos(s) or s>size or type(x)~="table" or type(x.name)~="string" or not pos(x.count) then return "invalid inventory data" end
local before=c.items and c.items[tostring(s)]
local protected=not (extras.vanilla(n) or n==cf.buffer or why=="turtle") and (keep({}, {}, n,s) or (c.policy and c.policy.skip and c.policy.skip[s]) or (c.protected or {})[tostring(s)])
if not protected and not (before and before[1]==x.name and before[3]==x.nbt and x.count<=before[2]) then
if probe then probe.items=list end
reason=reason or "slot "..s.." contains "..x.count.." "..x.name
end
end
end
if tank and (c.tank or not c.inventory) then
local raw=pc(n,"tanks")
if type(raw)~="table" then return "tanks unreadable" end
local totals={}
for _,x in pairs(raw) do
if type(x)~="table" or type(x.amount)~="number" or x.amount<0 or x.amount>0 and type(x.name)~="string" then return "invalid tank data" end
if x.amount>0 then totals[x.name]=(totals[x.name] or 0)+x.amount end
end
for k,a in pairs(totals) do
if not (c.ignore and c.ignore[k]) and a>((c.fluids or {})[k] or 0) then if probe then probe.fluids=totals;probe.occupied=true end;return "tank contains "..a.." mB "..k end
end
end
if probe and probe.items then probe.occupied=true end
return reason
end
function extras.workerIdle(n)
local t=ts[n]
return t and t[1] and t[3] and not rr[n] and os.epoch("utc")-t[2]<5000
end
P.checks={}
function P.review()
if P.blocked() then return end
local now=os.epoch("utc")
if now<(P.nextCheck or 0) then return end
P.nextCheck=now+math.min(1000,math.max(500,P.interval()))
if fs.exists("grid-active.json") and not extras.gridInFlight and #extras.gridQ==0 and not P.boxOwner then
local active=false
for n in pairs(lk) do if extras.vanilla(n) then active=true end end
if not active then extras.recoverGrid() end
end
if next(P.pending) and not P.boxOwner then P.drain(now) end
if P.retrySave then P.releaseActive() end
if not next(qt) then return end
local clear={}
for n,why in pairs(qt) do if why~="cleanup" then
local probe=P.checks[n]
if not probe then
probe={why=why,at=now}
P.checks[n]=probe
extras.backgroundTask(function()
local ok,reason=pcall(P.checkEndpoint,n,why,probe)
if not ok then reason="cannot verify peripheral" end
probe.reason=reason;probe.done=true
if reason and P.checks[n]==probe then P.reasons[n]=reason end
end)
end
if probe.done then
P.checks[n]=nil
if probe.items or probe.fluids then
local ok,e=pcall(P.clearLeftovers,n,why,probe)
if not ok then P.reasons[n]="Cleanup deferred: "..tostring(e) end
end
if qt[n]~=probe.why or probe.reason or P.busy(n) or held(n) or now-probe.at>3000 then
P.cleanSince[n]=nil;P.reasons[n]=probe.reason
elseif P.cleanSince[n] and probe.at-P.cleanSince[n]>=500 then
clear[n]=why
else
P.cleanSince[n]=probe.at
P.reasons[n]="verifying clean state"
end
end
end end
if not next(clear) then return end
local changed,copy=false,{}
for n,why in pairs(qt) do
if clear[n]==why and not P.busy(n) and not held(n) and peripheral.isPresent(n) then changed=true
else copy[n]=why end
end
if not changed then return end
local ok,err=pcall(ioState.saveHolds,copy)
if not ok then lg("Cannot save quarantine changes: "..tostring(err));return end
for n,why in pairs(clear) do if not copy[n] and qt[n]==why then
qt[n]=nil;P.cleanSince[n]=nil;P.conditions[n]=nil;P.reasons[n]=nil
invalidate(n);lg("Quarantine cleared after verification: "..n)
end end
P.idle={};extras.refresh=true
end
extras.startup={}
function extras.startupRequest(n,v,b)
if P.scanLocks[n] or not v[5] or v[3] or type(v[7])~="table" or not pos(v[8]) or se[n]~=v[4] then return end
local previous=extras.startup[n]
if previous and previous.session==v[4] then
if previous.attempt>v[8] then return end
if previous.attempt==v[8] then
if previous.reply then pcall(m.transmit,b,1820,previous.reply) end
return
end
end
local seen,rows={},{}
if #v[7]<1 or #v[7]>16 then return end
for _,x in ipairs(v[7]) do
if type(x)~="table" or not pos(x[1]) or x[1]>16 or seen[x[1]] or type(x[2])~="string" or not pos(x[3]) or x[3]>64 then return end
seen[x[1]]=true;rows[#rows+1]=x
end
extras.startup[n]={session=v[4],attempt=v[8],channel=b,rows=rows}
end
function extras.startupTick()
if P.boxOwner or op or pl or P.blocked() then return end
for n,s in pairs(extras.startup) do
if se[n]~=s.session then extras.startup[n]=nil
elseif qt[n]~="cleanup" and not s.reply and not P.scanLocks[n] and not lk[n] and not rr[n] and ts[n] and not ts[n][1] then
local ok,e=pcall(function()
local available={}
for _,dest in ipairs(it) do if dest~=n and not lk[dest] and not held(dest) and not isBox(dest) then available[#available+1]=dest end end
local calls={}
for _,x in ipairs(s.rows) do calls[#calls+1]=function()
local left=x[3]
for _,dest in ipairs(available) do if allow(dest,x[2],true) then
local moved=pc(dest,"pullItems",n,x[1],left)
assert(type(moved)=="number" and moved%1==0 and moved>=0 and moved<=left,"Unconfirmed startup transfer")
left=left-moved;if left==0 then break end
end end
end end
pj(calls)
end)
s.reply={2,n,s.session,s.attempt,ok,not ok and tostring(e) or nil}
if not ok then lg("Startup clearing "..n..": "..tostring(e)) end
pcall(m.transmit,s.channel,1820,s.reply)
return
end
end
end
function extras.validateConfig(h)
local sec={itemContainers=true,fluidContainers=true,machines=true,cap=true,stack=true,keep=true,diskDrives=true}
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
elseif k=="trace" or k=="verifyTransfers" then assert(type(z)=="boolean")
elseif k=="maxQueues" or k=="maxPending" or k=="limit" or k=="transferWorkers" then assert(pos(z))
elseif k=="machinePollInterval" then assert(type(z)=="number" and z>=.05 and z<math.huge)
elseif k=="statusHistory" then assert(type(z)=="number" and z>=0 and z%1==0)
elseif k:match("Timeout$") or k=="timeout" then assert(type(z)=="number" and z>=0 and z<math.huge) end
end
end
function extras.needed(name)
if lk[name] then return true end
local seen={}
for _,o in pairs(qs) do for _,job in ipairs(o[2]) do
local recipe=job[1]
if job[5]==0 and not seen[recipe] then
seen[recipe]=true
local hit,other=false,false
for _,v in ipairs(cand(recipe)) do
local found=false
for _,n in ipairs(v) do if n==name then found=true end end
if found then hit=true else other=true end
end
if hit and not other then return true end
end
end end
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
if n and (lk[n] or P.scanLocks[n] or isBox(n)) and (v==true or type(v)=="table" and v.enabled~=false or type(v)=="string") then return false,{"reserved",n} end
end
end
for _,group in pairs(h.machines or {}) do for _,row in ipairs(group) do
for _,n in ipairs(row) do if n and (extras.vanilla(n) or n==h.buffer or n==h.commandBox or n==h.commandFluidBox) then return false,{"reserved",n} end end
end end
for _,g in ipairs({"cap","keep"}) do
local a,b=cf[g] or {},h[g] or {};local z={};for k in pairs(a) do z[k]=true end;for k in pairs(b) do z[k]=true end
for n in pairs(z) do if not eq(a[n],b[n]) and (lk[n] or P.scanLocks[n] or g=="cap" and held(n) and (not b[n] or a[n] and b[n]<a[n])) then return false,{"reserved",n} end end
end
local waiting={}
for _,o in pairs(qs) do for _,j in ipairs(o[2]) do
if j[5]==0 and waiting[j[1]]==nil then waiting[j[1]]=#cand(j[1])>0 end
end end
for _,config in ipairs({cf,h}) do
for k,g in pairs(config.machines or {}) do
if not eq((cf.machines or {})[k],(h.machines or {})[k]) then
for _,v in ipairs(g) do for _,n in ipairs(v) do
if n and (lk[n] or P.scanLocks[n] or held(n)) then return false,{"reserved",n} end
end end
end
end
end
local oc=cf;cf=h;local ok,e=pcall(function()
rg();rf()
for recipe,had in pairs(waiting) do
if had and #cand(recipe)==0 then error("Last machine for active recipe is reserved",0) end
end
wr("network.json",h)
extras.stockSample=nil;extras.stockNext=0;ioState.display={};ioState.pending={}
ioState.revision=(ioState.revision or 0)+1
end)
if not ok then cf=oc;rg();rf();if tostring(e):find("Last machine",1,true) then return false,{"reserved",tostring(e)} end;error(e,0) end
os.queueEvent("recipe_storage");return true
end
local function withdraw(k,count,dest,target,listed,only,checkedOutputs)
if type(k)~="string" or k=="" or fl(k) or k:sub(1,6)=="fluid:" or not pos(count) or count>2147483647 or type(dest)~="string" or dest=="" then return false,{"invalid"} end
if P.blocked() then return false,{"recovery"} end
if op then return false,{"training"} end
rg();rf()
if P.status(dest) and P.delivering~=dest then return false,P.status(dest) end
if extras.reserved(dest) or ts[dest] then return false,{"tbox_reserved",dest} end
if not peripheral.hasType(dest,"inventory") then return false,{"tbox_missing",dest} end
if st[dest] or qt[dest] or lk[dest] or held(dest) or dest==tn or extras.importEndpoint(dest) then return false,{"tbox_reserved",dest} end
if not isBox(dest) then for _,g in pairs(cf.machines or {}) do for _,v in ipairs(g) do for _,n in ipairs(v) do if n==dest then return false,{"tbox_reserved",dest} end end end end end
for name,g in pairs(mn) do for _,v in ipairs(g) do
local found=false;for _,n in ipairs(v) do if n==dest then found=true end end
if found then for _,recipes in pairs(db) do for _,r in ipairs(recipes) do for _,machine in ipairs(r[1]) do if mt(machine,name,v) then return false,{"tbox_reserved",dest} end end end end end
end end
local q=reads()
if not listed then q.add(dest,"list") end
q.add(dest,"size")
local ih=inflight()
for _,n in ipairs(si) do if (not only or only[n]) and n~=dest and not lk[n] and allow(n,k,false) then q.add(n,"list") end end
local data=q.run(true)
local dl,size=listed or data[dest].list,data[dest].size
if type(dl)~="table" or not pos(size) then return false,{"tbox_missing",dest} end
if target then
local have=0;for _,v in pairs(dl) do if v.name==k then have=have+v.count end end
count=math.min(count,math.max(0,target-have))
if count==0 then return true,{requested=0,moved=0} end
end
local slots,sources,busy,variants={},{},false,{}
local stack=tonumber((cf.stack or {})[k]) or 64
if db[k] then for _,r in ipairs(db[k]) do stack=math.min(stack,r[6] or 64) end end
local width=math.min(64,math.ceil(count/stack))
local empty=0
for i=1,size do
local v=dl[i]
if not v or v.name==k then
slots[#slots+1]={slot=i,old=v,count=v and v.count or 0}
if not v then empty=empty+1 end
if v or empty<=width then q.add(dest,"getItemLimit",i) end
if v then q.add(dest,"getItemDetail",i) end
end
end
if #slots==0 then return true,{requested=count,moved=0,reason="tbox_full"} end
for _,n in ipairs(si) do if data[n] and n~=dest then
if not data[n].list then busy=busy or {"offline",n} end
for i,v in pairs(data[n].list or {}) do if v.name==k then
local a=avail(k,n,i,v.count,ih)
if only then a=math.min(a,only[n] and only[n][i] or 0) end
local key=ky(n,i,k);local held=extras.writers[key]
if a>0 and (held and held.dir~="out" or extras.waiters[key]) then busy=held and {"busy",n,"receiving stock"} or {"reserved",n}
elseif a>0 then
local src={name=n,slot=i,left=a,nbt=v.nbt}
sources[#sources+1]=src
local variant=v.nbt or false
if not variants[variant] then
variants[variant]=src;q.add(n,"getItemDetail",i)
end
end
end end
end end
q.run(true)
local open={}
local minimum=stack;local variantsCount=0
for _,sample in pairs(variants) do
local v=data[sample.name]["d"..sample.slot]
minimum=math.min(minimum,v and tonumber(v.maxCount) or 1);variantsCount=variantsCount+1
end
local want=math.max(1,math.ceil(count/math.max(1,minimum))+math.max(0,variantsCount-1))
local room,slotsLeft=0,math.min(count,variantsCount)
for _,d in ipairs(slots) do
if not d.old and (room<count or slotsLeft>0) then
d.limit=q.limit(dest,d.slot,math.min(64,want))
if d.limit<minimum then want=math.max(want,math.ceil((count-room)/math.max(1,d.limit))) end
if d.limit>0 then slotsLeft=slotsLeft-1 end
room=room+math.min(minimum,d.limit)
else d.limit=tonumber(data[dest][d.slot]) or 0 end
if d.old then
local v=data[dest]["d"..d.slot]
if v and v.name==k and v.nbt==d.old.nbt and type(v.maxCount)=="number" then d.limit=math.min(d.limit,v.maxCount)
else d.limit=d.count end
end
if d.limit>d.count then open[#open+1]=d end
end
if #open==0 then return true,{requested=count,moved=0,reason="tbox_full"} end
table.sort(open,function(a,b) if (a.old~=nil)~=(b.old~=nil) then return a.old~=nil end;return a.slot<b.slot end)
local space=0
if target and db[k] then
for _,d in ipairs(open) do space=space+math.max(0,math.min(d.limit,stack)-d.count) end
end
local available=0;for _,src in ipairs(sources) do available=available+src.left end
if available<count and not checkedOutputs and not target and not only and not P.delivering
and dest==cf.commandBox and P.collectOutputs(k)>0 then
return withdraw(k,count,dest,nil,nil,nil,true)
end
if #sources==0 then if busy then return false,busy end;return true,{requested=count,moved=0,reason="not_in_stock",craftShortage=math.min(count,space)},data end
local ranks={};for i,n in ipairs(si) do ranks[n]=i end
table.sort(sources,function(a,b)if a.name==b.name then return a.slot<b.slot end;return ranks[a.name]<ranks[b.name] end)
for _,src in ipairs(sources) do
local sample=variants[src.nbt or false]
local v=data[sample.name]["d"..sample.slot]
src.limit=v and v.name==k and v.nbt==src.nbt and tonumber(v.maxCount) or 0
end
local jobs,remaining={},count
for _,d in ipairs(open) do
for _,src in ipairs(sources) do
if remaining<=0 then break end
if src.left>0 and src.limit>0 and (not d.old and not d.assigned or (d.old or d.assigned).nbt==src.nbt) then
local n=math.min(src.left,remaining,math.max(0,math.min(d.limit,src.limit)-d.count))
if n>0 then
d.assigned=d.assigned or {nbt=src.nbt};d.count=d.count+n;src.left=src.left-n;remaining=remaining-n
jobs[#jobs+1]={src.name,src.slot,dest,d.slot,n,k,expectNBT=true,nbt=src.nbt,checked=data[src.name]["d"..src.slot]}
end
end
if d.count>=d.limit then break end
end
if remaining<=0 then break end
end
local moved,errors=0,0
local results=mv(jobs,"bus")
for i=1,#jobs do
if results[i] then moved=moved+results[i] else errors=errors+1 end
end
local reason
if moved<count then reason=errors>0 and "transfer_error" or (#jobs==0 and "no_compatible_space" or "partial") end
local shortage=not busy and errors==0 and moved==available and math.max(0,math.min(count,space)-moved) or 0
return true,{requested=count,moved=moved,reason=reason,errors=errors,craftShortage=shortage}
end
function extras.fluidDestination()
return cf.commandFluidBox or (cf.commandBox and peripheral.hasType(cf.commandBox,"fluid_storage") and cf.commandBox) or nil
end
function extras.withdrawFluid(k,count,dest,only)
if not fl(k) or not pos(count) or count>2147483647 then return false,{"invalid"} end
if P.blocked() then return false,{"recovery"} end
if op then return false,{"training"} end
rg();rf()
if not dest or not peripheral.hasType(dest,"fluid_storage") then return false,{"tbox_missing","Use peripheral set fluidTBOX <tank>"} end
if P.status(dest) and P.delivering~=dest then return false,P.status(dest) end
if dest~=extras.fluidDestination() or st[dest] or qt[dest] or lk[dest] or held(dest) or dest==tn or ts[dest] or extras.reserved(dest) or extras.ioEndpoint(dest) then return false,{"tbox_reserved",dest} end
local q=reads();q.tank(dest);local ih=inflight();local name=k:sub(2)
for _,n in ipairs(sf) do if n~=dest and (not only or only[n]) and not lk[n] and allow(n,k,false) then q.tank(n) end end
local data=q.run(true);local d=data[dest]
if not d or not d.fluids then return false,{"tbox_missing",dest} end
local cap=extras.capacity(dest,name,d);local have=d.fluids[name] or 0
local other=0;for f,a in pairs(d.fluids) do if f~=name then other=other+a end end
if cap and (d.capacity or (cf.cap or {})[dest]) then cap=cap-other end
local left=math.min(count,cap and math.max(0,cap-have) or count)
local jobs,busy={},false
for _,n in ipairs(sf) do
local row=data[n]
if n~=dest and row then
if not row.fluids then busy=busy or "offline" else
local key=ky(n,0,k);local writer=extras.writers[key]
local a=math.min(left,avail(k,n,0,row.fluids[name] or 0,ih))
if only then a=math.min(a,only[n] and only[n][0] or 0) end
if a>0 then
if extras.waiters[key] or writer and writer.dir~="out" then busy=writer and "busy" or "reserved"
else jobs[#jobs+1]={n,0,dest,0,a,k};left=left-a end
end
end
end
if left==0 then break end
end
local result=mv(jobs,"bus");local moved=0;local errors=0
for i=1,#jobs do if result[i] then moved=moved+result[i] else errors=errors+1 end end
return true,{requested=count,moved=moved,unit="mB",reason=moved<count and (errors>0 and "transfer_error" or busy or "partial_or_no_space") or nil,errors=errors}
end
function extras.deliver(o)
local v=o[17];local only={}
for _,l in pairs(o[1]) do if l[5]>0 and l[1]==v[2] then
for _,p in ipairs(l[4]) do
local slots=only[p[1]] or {};only[p[1]]=slots;slots[p[2]]=(slots[p[2]] or 0)+p[3]
end
end end
if (v.credit or 0)>0 then only=nil end
local ok,r
if fl(v[2]) then ok,r=extras.withdrawFluid(v[2],v[3],v.delivery,only)
else ok,r=withdraw(v[2],v[3],v.delivery,nil,nil,only) end
if not ok then return {requested=v[3],moved=0,reason=r[1]} end
return r
end
function extras.ioSave(data)
extras.rules(data)
local ok,e=pcall(wr,"automation-io.json",data)
if not ok then return false,{"invalid_or_write",tostring(e)} end
extras.io=data;extras.ioDue={};extras.ioNext=0;rf();return true
end
function extras.ioCopy()
return textutils.unserialiseJSON(textutils.serialiseJSON(extras.io),{parse_empty_array=false})
end
function extras.stockAPI(id,x,expected)
local function snapshot()
return true,{revision=extras.io.stockRevision,rules=extras.io.stock}
end
if id==nil then return snapshot() end
if op then return false,{"training"} end
local function valid(k,r)
return type(k)=="string" and #k<=257 and k:match("^~?[%w_.%-]+:[%w_./%-]+$")
and type(r)=="table" and pos(r.amount) and r.amount<=2147483647
and type(r.delay)=="number" and r.delay%1==0 and r.delay>=0 and r.delay<=86400
and (r.limit==nil or pos(r.limit) and r.limit<=2147483647)
end
local function copy(r)return {amount=r.amount,delay=r.delay,limit=r.limit or 2147483647} end
local data=extras.ioCopy();local changed={}
data.stockRemoved=data.stockRemoved or {}
if type(id)=="table" and x==nil then
for k,r in pairs(id) do
if not valid(k,r) then return false,{"invalid",k} end
if not data.stock[k] and not data.stockRemoved[k] then data.stock[k]=copy(r);changed[k]=true end
end
else
if type(id)~="string" or (x~=false and not valid(id,x)) then return false,{"invalid"} end
local old=data.stock[id]
if expected~=nil and not (expected==false and not old or type(expected)=="table" and old
and old.amount==expected.amount and old.delay==expected.delay and old.limit==expected.limit) then
return false,{"stock_changed"}
end
if x==false then
if not old then return snapshot() end
data.stock[id]=nil;data.stockRemoved[id]=true
else
data.stock[id]=copy(x);data.stockRemoved[id]=nil
end
changed[id]=true
end
if next(changed) then
data.stockRevision=math.max(os.epoch("utc"),extras.io.stockRevision+1)
local ok,e=extras.ioSave(data);if not ok then return false,e end
for k in pairs(changed) do extras.stockTimers[k]=nil end
extras.stockSample=nil;extras.stockNext=0
os.queueEvent("autocraft_stock")
end
return snapshot()
end
function extras.stockSampled(items,fluids,complete)
local counts={}
for k in pairs(extras.io.stock) do
counts[k]=(fl(k) and fluids[k:sub(2)] or not fl(k) and items[k]) or 0
end
extras.stockSample=complete and {counts=counts,time=os.clock()} or nil
if not complete then extras.stockTimers={} end
extras.stockNext=os.clock()+1
end
function extras.stockProbe()
if not next(extras.io.stock) or op or P.blocked() or #bk.missing>0 then
extras.stockSample=nil;extras.stockTimers={};return
end
if os.clock()<(extras.stockNext or 0) then return end
local q,policy,revision=reads(true),pol,extras.io.stockRevision
local ih=inflight()
local watchItems,watchFluids=false,false
for k in pairs(extras.io.stock) do if fl(k) then watchFluids=true else watchItems=true end end
for kind,containers in pairs(policy) do
local item=kind=="itemContainers"
for n in pairs(containers) do
if not peripheral.hasType(n,item and "inventory" or "fluid_storage") then
extras.stockSampled({},{},false);return
end
if item and watchItems or not item and watchFluids then q.add(n,item and "list" or "tanks") end
end
end
local d=q.run(true)
if op or P.blocked() or revision~=extras.io.stockRevision or policy~=pol then return end
local items,fluids={},{}
if watchItems then for n in pairs(policy.itemContainers) do
if not d[n].list then extras.stockSampled({},{},false);return end
for s,v in pairs(d[n].list) do if extras.io.stock[v.name] then
items[v.name]=(items[v.name] or 0)+avail(v.name,n,s,v.count,ih)
end end
end end
if watchFluids then for n in pairs(policy.fluidContainers) do
if not d[n].fluids then extras.stockSampled({},{},false);return end
for k,a in pairs(d[n].fluids) do fluids[k]=(fluids[k] or 0)+avail("~"..k,n,0,a,ih) end
end end
extras.stockSampled(items,fluids,true)
end
function extras.stockWorker()
while true do
local ok,e=pcall(extras.stockProbe)
if not ok then extras.stockSampled({},{},false);lg(e) end
if next(extras.io.stock) then
local timer=os.startTimer(.25)
repeat local e,t=os.pullEvent() until e=="autocraft_stock" or e=="timer" and t==timer
os.cancelTimer(timer)
else os.pullEvent("autocraft_stock") end
end
end
function extras.stockTick()
if op or P.blocked() or #bk.missing>0 then extras.stockTimers={};extras.stockSample=nil;return end
local snapshot=extras.stockSample
if not snapshot or pl or P.boxOwner or #cq>0 then return end
local now=os.clock()
if now-snapshot.time>5 then extras.stockTimers={};extras.stockSample=nil;return end
if snapshot.checkAt and now<snapshot.checkAt then return end
snapshot.checkAt=now+.2
local busy,active={},0
for _,o in pairs(qs) do
active=active+1;busy[o[17][2]]=true
for _,j in ipairs(o[2]) do for _,w in ipairs(j[17]) do busy[o[1][w[1]][1]]=true end end
end
local key,due,amount
for k,r in pairs(extras.io.stock) do
local lack=r.amount-(snapshot.counts[k] or 0)
if lack<=0 or busy[k] or not db[k] or #db[k]==0 then extras.stockTimers[k]=nil
else
local t=extras.stockTimers[k] or {};extras.stockTimers[k]=t
t.since=t.since or snapshot.time
local at=math.max(t.since+r.delay,t.retry or 0)
if now>=at and (not due or at<due or at==due and k<key) then key,due,amount=k,at,math.min(lack,r.limit) end
end
end
if not key or active>=math.max(1,cf.maxQueues or 4) then return end
local r=extras.io.stock[key];pl=true
local ok,o,e=pcall(function()
local d,c=bk.refresh(false);if d and c then vd(d);db=d end
if #bk.missing>0 then return nil,{"recipe_missing"} end
rg();rf();return plan(key,amount,false,nil,r.amount,r)
end)
pl=false
if not ok or not o then
rebuild()
if not ok then lg(o) end
if e and e[1]=="plan_changed" then extras.stockSample=nil;extras.stockNext=0;return end
extras.stockTimers[key]={since=os.clock(),retry=os.clock()+5}
extras.stockNotice={id=tostring(os.epoch("utc"))..key,item=key,waiting=true}
return
end
sn=sn+1
local nt=os.epoch("utc")
local id="stock:"..os.getComputerID()..":"..nt..":"..sn
while qs[id] or ht[id] do sn=sn+1;id="stock:"..os.getComputerID()..":"..nt..":"..sn end
o[5],o[6],o[17]=0,nt,{id,key,amount,0,nil,nt,nil,r.amount,nil,true}
qs[id]=o;extras.stockTimers[key]=nil
os.queueEvent("schedule")
end
function extras.ioValid(n,kind)
return type(n)=="string" and not extras.special(n) and n:find(":",1,true) and peripheral.hasType(n,kind=="fluid" and "fluid_storage" or "inventory") and n~=tn and not st[n] and not qt[n] and not P.scanLocks[n] and not lk[n] and not ts[n] and not held(n)
end
function extras.exportRule(v)
if type(v)=="table" then return v.target,v.craft==true end
return v,false
end
function extras.ioAPI(a,id,x,y,z,delay)
if a=="automation.export" then
if type(id)~="string" then return false,{"invalid"} end
if id:sub(1,6)=="fluid:" and id:sub(7):find(":",1,true) then id="~"..id:sub(7) end
if not id:match("^~?[%w_.%-]+:[%w_./%-]+$") then return false,{"invalid"} end
if x==nil or x=="options" and y==nil then
local result={};for n,r in pairs(extras.io.exports) do if r[id] then
local target,craft=extras.exportRule(r[id]);result[n]=x=="options" and {target=target,craft=craft} or target
end end;return true,result
end
if type(x)~="string" or type(y)~="number" or y<0 or y>2147483647 or y%1~=0 or z~=nil and type(z)~="boolean" then return false,{"invalid"} end
if y>0 then
if P.status(x) then return false,P.status(x) end
if not extras.ioValid(x,fl(id) and "fluid" or "item") then return false,{"invalid","Select an external inventory or tank"} end
if extras.importEndpoint(x) then return false,{"invalid","Disable INP first"} end
end
if op then return false,{"training"} end
if y>0 and not extras.exportEndpoint(x) and extras.needed(x) then return false,{"reserved",x} end
local data=extras.ioCopy();local r=data.exports[x] or {};local _,oldCraft=extras.exportRule(r[id]);local craft=z==true or z==nil and oldCraft
delay=delay or type(r[id])=="table" and r[id].delay
r[id]=y>0 and ((craft or delay) and {target=y,craft=craft,delay=delay} or y) or nil;data.exports[x]=next(r) and r or nil
local ok,e=extras.ioSave(data);if not ok then return false,e end;return true,{target=y,dest=x,craft=y>0 and craft or false}
elseif a=="automation.import" then
if type(id)~="string" or not id:find(":",1,true) then return false,{"invalid"} end
local function default() return {enabled=false,mode="whitelist",partition={}} end
local function snapshot()
local result={}
for _,kind in ipairs({"item","fluid"}) do
local old=extras.importPolicy(id,kind)
if old or peripheral.hasType(id,kind=="item" and "inventory" or "fluid_storage") then result[kind]=old or default() end
end
return result
end
if x==nil then return true,extras.importPolicy(id,"item") or default() end
if x=="media" then return true,snapshot() end
if type(x)~="table" or not next(x) then return false,{"invalid"} end
local legacy=x.enabled~=nil;local changes=legacy and {item=x} or x
if op then return false,{"training"} end
local data=extras.ioCopy();local policies=snapshot()
for kind,p in pairs(changes) do
if (kind~="item" and kind~="fluid") or type(p)~="table" or type(p.enabled)~="boolean" or (p.mode~="whitelist" and p.mode~="blacklist") or type(p.partition)~="table" then return false,{"invalid"} end
if p.enabled then
if P.status(id) then return false,P.status(id) end
if not extras.ioValid(id,kind) or extras.exportEndpoint(id) then return false,{"invalid","Select an external inventory or tank without export rules"} end
if id==cf.commandBox then return false,{"invalid","TBOX cannot be an importer"} end
if not extras.importEndpoint(id) and extras.needed(id) then return false,{"reserved",id} end
end
local seen,list={},{};for _,k in ipairs(arr(p.partition)) do if type(k)~="string" or #k>256 or not k:match("^[%w_.%-]+:[%w_./%-]+$") or seen[k] then return false,{"invalid"} end;seen[k]=true;list[#list+1]=k end
local threshold=p.threshold or policies[kind] and policies[kind].threshold
if threshold and (type(threshold)~="number" or threshold%1~=0 or threshold<0 or threshold>2147483647) then return false,{"invalid"} end
policies[kind]={enabled=p.enabled,mode=p.mode,partition=list,threshold=threshold}
end
data.imports[id]=policies
local ok,e=extras.ioSave(data);if not ok then return false,e end;return true,legacy and policies.item or policies
end
return false,{"command"}
end
function extras.importItems(src,policy,recovery)
if not recovery and not extras.ioValid(src) then return 0 end
local listed={};for _,k in ipairs(policy.partition or {}) do listed[k]=true end
local source=policy.source or pc(src,"list");local rows={};for sl,v in pairs(source) do
local blocked=policy.refused and policy.refused[sl]
if not (policy.skip and policy.skip[sl]) and not (blocked and os.clock()<blocked.untilTime and P.same(blocked,v) and blocked.count==v.count) then
if v.count>0 and ((policy.mode=="whitelist" and listed[v.name]) or (policy.mode=="blacklist" and not listed[v.name])) then rows[#rows+1]={slot=sl,name=v.name,count=v.count,nbt=v.nbt} end
end
end
if (policy.threshold or 0)>0 then
local keep={}
for i=#rows,1,-1 do
local v=rows[i];local a=math.min(v.count,keep[v.name] or policy.threshold)
keep[v.name]=(keep[v.name] or policy.threshold)-a;v.count=v.count-a
if v.count==0 then table.remove(rows,i) end
end
end
if #rows==0 then return 0 end
table.sort(rows,function(a,b)
if recovery then return a.slot>b.slot end
return a.slot<b.slot
end)
local q=reads();local ih=inflight();local dests={}
for _,n in ipairs(it) do if n~=src and not lk[n] and not qt[n] and not isBox(n) then
for _,v in ipairs(rows) do if allow(n,v.name,true) then q.inventory(n);dests[#dests+1]=n;break end end
end end
if recovery and #dests>1 and P.rejected[src] then
for i,n in ipairs(dests) do if n==P.rejected[src] then
for j=1,i do table.insert(dests,table.remove(dests,1)) end
break
end end
end
local data=q.data;local jobs={}
for i,v in ipairs(rows) do
if #jobs>=128 then break end
if (i-1)%64==0 then
for j=i,math.min(i+63,#rows) do if src~=tn then q.add(src,"getItemDetail",rows[j].slot) end end
q.run(true)
end
local detail=src==tn and turtle.getItemDetail(v.slot,true) or (data[src] or {})["d"..v.slot]
if detail and detail.name==v.name and detail.nbt==v.nbt and type(detail.maxCount)=="number" then
local left=math.min(v.count,detail.count or v.count)
for _,name in ipairs(dests) do
local d=data[name]
if d.list and d.size and allow(name,v.name,true) then
for pass=1,2 do
for sl=1,d.size do
if left<=0 or #jobs>=128 then break end
local old=d.list[sl];local key=ky(name,sl,v.name)
local planned=sp[key]
local share=policy.surplus and (old or planned and not rs[key]) and (not planned or planned[1]==v.name and not v.nbt)
if (share or not rs[key] and not planned) and not ih[key] and not extras.writers[key] and not extras.waiters[key] and
(not recovery or not (extras.depotSlots[key] or keep({}, {}, name,sl))) and
((pass==1 and old and old.name==v.name and old.nbt==v.nbt and old.count<detail.maxCount) or (pass==2 and not old)) then
local count=old and old.count or 0;local amount=math.min(left,math.min(q.limit(name,sl,#rows),detail.maxCount)-count-(planned and planned[2] or 0))
if amount>0 then
jobs[#jobs+1]={src,v.slot,name,sl,amount,v.name,expectNBT=true,nbt=v.nbt,checked=detail}
invalidate(name);d.list[sl]={name=v.name,nbt=v.nbt,count=count+amount};left=left-amount
end
end
end
if left<=0 or #jobs>=128 then break end
end
end
if left<=0 or #jobs>=128 then break end
end
end
end
local result
if policy.surplus then
local lock={[7]=os.epoch("utc")}
if not extras.claim(lock,jobs) then extras.release(lock);return 0 end
local ok,receipt=pcall(mv,jobs,"o",nil,policy.moved)
extras.release(lock)
if not ok then error(receipt,0) end
result=receipt
else result=mv(jobs,recovery and "o" or "bus") end
local moved=0
local retry=P.rejected[src]
if recovery and #jobs>0 then
P.rejected[src]=nil
for i,x in ipairs(jobs) do if result[i]==0 then P.rejected[src]=x[3];break end end
end
for i=1,#jobs do moved=moved+(result[i] or 0) end
if policy.surplus then
for i,x in ipairs(jobs) do
local k=x[6];policy.surplus[k]=(policy.surplus[k] or 0)+(result[i] or 0)
if policy.moved and result.unknown and result.unknown[i] then
policy.uncertain=policy.uncertain or {};policy.uncertain[x[2]]=true
end
end
end
if policy.cleanup and (#dests<=1 or retry) then
for i,x in ipairs(jobs) do if result[i]==0 then
local item=source[x[2]]
policy.refused[x[2]]={name=item.name,nbt=item.nbt,count=item.count,untilTime=os.clock()+5}
end end
end
if result.error then error(result.error,0) end
return moved
end
function P.canTopUp(n,name)
local prefix=n.."\0".."0\0"
for _,set in ipairs({sp,extras.writers,extras.waiters}) do
for key in pairs(set) do if key:sub(1,#prefix)==prefix then return false end end
end
for key in pairs(rs) do
if key:sub(1,#prefix)==prefix and key~=prefix.."~"..name then return false end
end
return true
end
function extras.importFluids(src,policy)
if not policy.cleanup and not extras.ioValid(src,"fluid") then return 0 end
local listed={};for _,k in ipairs(policy.partition or {}) do listed[k]=true end
local rows,q={},reads()
for name,amount in pairs(policy.source or tm(src)) do
local blocked=policy.refused and policy.refused[name]
if blocked and blocked.amount==amount and os.clock()<blocked.untilTime then amount=0 end
amount=amount-(policy.threshold or 0)
if amount>0 and ((policy.mode=="whitelist" and listed[name]) or (policy.mode=="blacklist" and not listed[name])) then
local row={src=src,name=name,left=amount,targets={}};rows[#rows+1]=row
for _,n in ipairs(ft) do
if n~=src and not lk[n] and (not held(n) or policy.timed and P.canTopUp(n,name)) and not isBox(n) and allow(n,"~"..name,true) then
q.tank(n);row.targets[#row.targets+1]=n
end
end
end
end
table.sort(rows,function(a,b)return a.name<b.name end)
local moved=extras.fillFluids(rows,q.run(true),128)
if policy.cleanup then
for _,r in ipairs(rows) do if r.left==policy.source[r.name] and #r.targets>0 then
policy.refused[r.name]={amount=r.left,untilTime=os.clock()+5}
end end
end
return moved
end
P.rejected={};P.refusedSlots={}
function P.returnItems(n,items,inputs,skip,keepCount,force,slots)
local source={}
for slot,x in pairs(items) do
local left=x.count-(keepCount and keepCount[slot] or 0)
if left>0 and not inputs[x.name] and not skip[slot] then
source[slot]={name=x.name,count=left,nbt=x.nbt}
end
end
if not next(source) then return 0 end
local policy={source=source,mode="blacklist",surplus={},moved=slots,cleanup=true,refused=not force and P.refusedSlots[n] or {}}
local ok,count=pcall(extras.importItems,n,policy,true)
for s,x in pairs(policy.refused) do
if not source[s] or x.untilTime<=os.clock() then policy.refused[s]=nil end
end
P.refusedSlots[n]=next(policy.refused) and policy.refused or nil
if ok then return count,policy.surplus end
if slots and policy.uncertain then
local fresh,live=pcall(pc,n,"list")
if fresh and type(live)=="table" then
for slot in pairs(policy.uncertain) do
local before=items[slot]
local left=P.same(before,live[slot]) and live[slot].count or 0
slots[slot]=math.max(slots[slot] or 0,math.min(source[slot].count,before.count-left))
end
end
end
lg("Output return from "..n.." deferred: "..tostring(count))
return 0
end
function P.surplus(m,frame,j,o,force)
local n=m.v[2]
if not n or not next(frame[2]) then return 0 end
local chance=j and m.r[13]
local inputs=(extras.outputOnly[n] or chance) and {} or m.byName
local skip,needed={},{}
local extra=false
for slot,x in pairs(frame[2]) do
if keep(m.r,m.v,n,slot) then skip[slot]=true
elseif chance and n==m.v[1] and m.byName[x.name] then
if P.feedSlot(m.r,m.placed,x.name,slot) then skip[slot]=true
else
local delta=P.delta(m.base[2][slot],x)
needed[slot]=x.count-delta
if delta>0 then extra=true end
end
elseif not inputs[x.name] then extra=true end
end
if not extra then return 0 end
if j then
for _,x in ipairs(P.outputs(o,j,frame)) do
if x[2]>0 then needed[x[2]]=(needed[x[2]] or 0)+x[5] end
end
local follower=m.tail and qs[m.tail.provider.owner]
if follower then
for _,w in ipairs(m.tail[17]) do
local k=follower[1][w[1]][1]
local left=0
for _,p in ipairs(w[4]) do left=left+p[3] end
for s,x in pairs(frame[2]) do
if left<=0 then break end
if not skip[s] and x.name==k then
local held=needed[s] or 0
local amount=math.min(left,x.count-held)
needed[s]=held+amount;left=left-amount
end
end
end
end
if P.awaiting[j.activePort] or j.carry then
for _,w in ipairs(j[17]) do
local k=o[1][w[1]][1]
local left=0;for _,p in ipairs(w[4]) do left=left+p[3] end
if left>0 or P.awaiting[j.activePort] then for s,x in pairs(frame[2]) do if x.name==k then skip[s]=true end end end
end
end
end
if not j or m.r[12]~=true then return P.returnItems(n,frame[2],inputs,skip,needed,force) end
local slots={}
local moved,byName=P.returnItems(n,frame[2],inputs,skip,needed,force,slots)
local failures=0
local product=o[1][j[2]][1]
for slot,count in pairs(slots) do
local x=frame[2][slot]
if x.name~=product and count>0 then
local before=m.base[2][slot]
failures=failures+math.min(count,P.delta(before,x))
if P.same(before,x) then
before.count=math.min(before.count,x.count-count)
if before.count<=0 then m.base[2][slot]=nil end
end
end
end
if failures>0 then
local fed=P.fed(m)
local accepted=math.min(math.max(0,fed-math.floor((m.produced or 0)/m.r[2])-(m.failures or 0)),failures)
if accepted>0 then m.failures=(m.failures or 0)+accepted;P.checkpoint(o,j) end
end
return moved,byName
end
function P.outputPorts()
local ports,matches={},{}
local function addPort(n)
if ports[n] then return ports[n] end
local old=P.ports and P.ports[n] or {}
local p={inputs={},skip={},due=old.due,read=old.read}
ports[n]=p
for _,s in ipairs((cf.keep or {})[n] or {}) do p.skip[s]=true end
return p
end
local function outputs(selector)
if matches[selector] then return matches[selector] end
local found={}
for name,choices in pairs(mn) do for _,v in ipairs(choices) do
if v[2] and mt(selector,name,v) then found[#found+1]=v end
end end
matches[selector]=found
return found
end
for _,choices in pairs(mn) do for _,v in ipairs(choices) do
if extras.outputOnly[v[2]] then addPort(v[2]) end
end end
for _,g in pairs(db) do for _,r in ipairs(g) do
if r[1][1]~="turtle" then
for _,selector in ipairs(r[1]) do for _,v in ipairs(outputs(selector)) do
local n=v[2]
if not extras.outputOnly[n] then
local port=addPort(n)
for _,x in ipairs(r[3]) do port.inputs[x[1]]=true end
for i=1,2 do if v[i]==n then
for _,s in ipairs((r[9] or {})[i] or {}) do port.skip[s]=true end
end end
end
end end
end
end end
P.ports=ports;P.routes=db;P.rebuildPorts=nil
end
function P.collectOutputs(wanted)
if op or (pl and not wanted) or P.blocked() or P.boxOwner then return 0 end
if P.rebuildPorts or P.routes~=db then P.outputPorts() end
local now,total=os.epoch("utc"),0
local function eligible(n)
if P.scanLocks[n] or qt[n] or ts[n] or st[n] or n==tn or isBox(n) or held(n) or P.reconnecting(n) then return false end
local j=lk[n]
if not j then return true end
local m=j.provider
return extras.outputOnly[n] and m and not j[9] and not j.stop and not j.read and not m.frame
and (wanted or m.readError and not m.returnOnly or not m.v[2]) and qs[m.owner]~=nil
end
local function collect(n,p,items)
if type(items)~="table" or not next(items) or not eligible(n) then return end
if wanted then
local hit=false
for s,x in pairs(items) do if x.name==wanted and not p.skip[s] then hit=true;break end end
if not hit then return end
end
local j=lk[n]
if j and j.provider.v[2]==n then
total=total+P.surplus(j.provider,{{},items,{},{}},j,qs[j.provider.owner],wanted)
else
total=total+P.returnItems(n,items,p.inputs,p.skip,nil,wanted)
end
end
local batch=wanted and reads()
for n,p in pairs(P.ports) do
if wanted or p.read or now>=(p.due or 0) then
if not eligible(n) then
p.read=nil;p.due=now+P.interval()
elseif wanted then
p.read=nil;batch.add(n,"list")
else
if not p.read then
p.due=now+P.interval()
if peripheral.hasType(n,"inventory") then
p.read=extras.backgroundTask(function()return pc(n,"list") end)
end
end
if p.read and p.read.done then
local items=p.read.filter;p.read=nil
collect(n,p,items)
end
end
end
end
if batch then
for n,d in pairs(batch.run(true)) do collect(n,P.ports[n],d.list) end
end
return total
end
function P.clearLeftovers(n,why,probe)
if not (why=="machine" or why=="interrupted transfer" or why=="unconfirmed transfer") then return end
if st[n] or isBox(n) or n==tn or ts[n] or P.busy(n) or held(n) or qt[n]~=why then return end
local c=P.conditions[n] or {}
if c.manual then return end
local policy=c.policy or {mode="blacklist",cleanup=true,refused={}}
c.policy=policy;P.conditions[n]=c
if probe.items then
policy.skip=policy.skip or P.keepSlots({n,n,false,false},n)
policy.source={}
for s,x in pairs(probe.items) do
local k=tostring(s)
local old=c.items and c.items[k]
local left=x.count-(old and x.name==old[1] and x.nbt==old[3] and old[2] or 0)
if left>0 and not (c.protected or {})[k] then policy.source[s]={name=x.name,nbt=x.nbt,count=left} end
end
extras.importItems(n,policy,true)
end
if probe.fluids then
policy.source={}
for k,a in pairs(probe.fluids) do if not (c.ignore and c.ignore[k]) then policy.source[k]=math.max(0,a-((c.fluids or {})[k] or 0)) end end
extras.importFluids(n,policy)
end
policy.source=nil
end
function P.recoverMachines()
if not ds.recovery then return end
local ok,why=pcall(function()
local active=rd("active","{}")
if active.version==1 and type(active.ports)=="table" then
local old=active.ports;active={}
for n in pairs(old) do
local item=peripheral.hasType(n,"inventory") and n or false
local fluid=peripheral.hasType(n,"fluid_storage") and n or false
active[n]={item or not fluid and n,item,fluid,fluid}
end
end
assert(next(active),"Empty active marker")
for id,v in pairs(active) do
assert(type(id)=="string" and type(v)=="table" and #v==4 and id==(v[1] or v[2] or v[3] or v[4]),"Invalid machine marker")
for _,n in ipairs(v) do assert(n==false or type(n)=="string" and n~="","Invalid port") end
end
local changed=false
P.active=active
for id,v in pairs(active) do
if not P.awaiting[id] then P.pending[id]={} end
for _,n in ipairs(v) do if n then
if qt[n]=="machine" or qt[n]=="turtle" or qt[n]=="interrupted transfer" then
changed=true;qt[n]=nil
end
if P.pending[id] and not qt[n] then qt[n]="cleanup" end
end end
end
if changed then ioState.saveHolds(qt) end
ds.recovery=nil;rc=P.blocked()
end)
if not ok then lg("Cannot read active machines. Inspect the marker before startup recover. "..tostring(why)) end
end
function P.keepSlots(v,n)
local skip={}
for _,s in ipairs((cf.keep or {})[n] or {}) do skip[s]=true end
if extras.outputOnly[n] then return skip end
local names={[n]=true}
for k,g in pairs(cf.machines or {}) do for _,ports in ipairs(g) do
if ports[1]==n or ports[2]==n then names[k]=true end
end end
for _,g in pairs(db) do for _,r in ipairs(g) do if r[9] and (next(r[9][1] or {}) or next(r[9][2] or {})) then
for _,selector in ipairs(r[1]) do for k in pairs(names) do
if mt(selector,k,v) then
for i=1,2 do if v[i]==n then
for _,s in ipairs(r[9][i] or {}) do skip[s]=true end
end end
end
end end
end end end
return skip
end
function P.drainPort(n,fluid,policy)
if not qt[n] then qt[n]="cleanup" end
assert(qt[n]=="cleanup" and not st[n] and not isBox(n) and not P.busy(n) and not held(n),"Port reserved or on hold: "..n)
if fluid then
assert(peripheral.hasType(n,"fluid_storage"),"Waiting for tank "..n)
policy.source=tm(n)
if not next(policy.source) then return true end
if extras.importFluids(n,policy)==0 then return false end
return not next(tm(n))
end
local function list()
if n~=tn then
assert(peripheral.hasType(n,"inventory"),"Waiting for inventory "..n)
return pc(n,"list")
end
local t={};for s=1,16 do t[s]=turtle.getItemDetail(s) end;return t
end
local function empty(items)
for s in pairs(items) do if not policy.skip[s] then return false end end
return true
end
policy.source=list()
if empty(policy.source) then return true end
if extras.importItems(n,policy,true)==0 then return false end
return empty(list())
end
function P.drain(now)
local changed=false
for id,state in pairs(P.pending) do
local v,reason,seen=P.active[id]
for _,i in ipairs({2,4,1,3}) do
local n=v[i]
if n and (i%2==0 or v[i+1]~=n) then
local policy=state[i] or {mode="blacklist",cleanup=true,refused={},skip=i<=2 and P.keepSlots(v,n)}
state[i]=policy
local ok,empty=pcall(P.drainPort,n,i>2,policy)
if type(policy.source)=="table" and next(policy.source) then seen=true end
policy.source=nil
if not ok then reason=tostring(empty):gsub("^.-:%d+: ","")
elseif not empty then reason=reason or "Waiting for output or free storage at "..n end
end
end
if reason then state.waiting=true;state.empty=nil
elseif (state.waiting or not seen) and (not state.empty or now-state.empty<500) then
state.empty=state.empty or now;reason="Checking for late output"
end
for _,n in ipairs(v) do if n and qt[n]=="cleanup" then
P.reasons[n]=reason
if not reason then qt[n]=nil;invalidate(n) end
end end
if not reason then
P.pending[id]=nil;P.active[id]=nil;changed=true
end
end
if changed then P.releaseActive();extras.refresh=true end
end
extras.exportRequests={}
function extras.tankRoom(dest,k,target)
local q=reads();q.tank(dest);local d=q.run()[dest]
local key=k:sub(2);local have=d.fluids[key] or 0
local cap=extras.capacity(dest,key,d)
local other=0
for name,a in pairs(d.fluids) do if name~=key then other=other+a end end
if other>0 and have==0 and not cap then return 0 end
if cap and (d.capacity or (cf.cap or {})[dest]) then cap=cap-other end
return math.max(0,math.min(target,cap or target)-have)
end
function extras.exportFluid(k,target,dest,craft)
local need=extras.tankRoom(dest,k,target);if need<=0 then return end
local q=reads();local ih=inflight()
for _,n in ipairs(sf) do if n~=dest and not lk[n] and allow(n,k,false) then q.add(n,"tanks") end end
local data=q.run(true);local jobs={};local busy=false
for _,n in ipairs(sf) do
local d=data[n]
if d and not d.fluids then busy=true
elseif d then
local key=ky(n,0,k);local held=extras.writers[key]
local a=math.min(need,avail(k,n,0,d.fluids[k:sub(2)] or 0,ih))
if a>0 then
if extras.waiters[key] or held and held.dir~="out" then busy=true
else
jobs[#jobs+1]={n,0,dest,0,a,k};need=need-a
if need==0 then break end
end
end
end
end
local result=mv(jobs,"bus")
for i,x in ipairs(jobs) do if result[i]~=x[5] then return end end
if craft and not busy and need>0 then extras.requestExport(k,need,dest,#jobs==0 and data or nil) end
end
function extras.exportStillNeeded(k,amount,dest)
local rules=extras.io.exports[dest];local target,craft=extras.exportRule(rules and rules[k])
if not craft or not target or not extras.ioValid(dest,fl(k) and "fluid" or "item") or not db[k] then return 0 end
if fl(k) then return math.min(amount,extras.tankRoom(dest,k,target)) end
local q=reads();q.inventory(dest);local d=q.run()[dest]
local list=d.list;local count,space=0,0;local stack=64
for _,recipe in ipairs(db[k]) do stack=math.min(stack,recipe[6] or 64) end
for _,v in pairs(list) do if v.name==k then count=count+v.count end end
amount=math.min(amount,target-count)
if amount<=0 then return 0 end
for slot=1,d.size do
local v=list[slot]
if not v or v.name==k and v.count<stack then
local lim=q.limit(dest,slot,math.ceil((amount-space)/stack))
space=space+math.max(0,math.min(lim,stack)-(v and v.count or 0))
if space>=amount then break end
end
end
return math.max(0,math.min(amount,target-count,space))
end
function extras.requestExport(k,amount,dest,seed)
for n in pairs(pol[fl(k) and "fluidContainers" or "itemContainers"]) do
if not peripheral.hasType(n,fl(k) and "fluid_storage" or "inventory") then return end
end
if not pos(amount) or not db[k] or #bk.missing>0 or #cq>=(cf.maxPending or 128) then return end
for _,q in ipairs(cq) do if q[2]==k then return end end
for _,o in pairs(qs) do if o[17][2]==k or stat(o)[k] then return end end
local last=extras.exportRequests[k]
if last then
local history=ht[last.id];if history and history[2]==0 and os.epoch("utc")<(history[5].finishedAt or 0)+5000 then return end
if not history and os.clock()<last.at+5 then return end
end
local id="export:"..os.getComputerID()..":"..os.epoch("utc")..":"..(sn+1)
if seed and extras.cycling and #cq==0 then extras.freshExport={data=seed,id=id,revision=ioState.revision} end
submit(0,{k,amount,id,nil,nil,amount,dest})
extras.exportRequests[k]={id=id,at=os.clock()}
end
function extras.ioTick()
if op or pl or P.boxOwner or P.blocked() or os.clock()<(extras.ioNext or 0) then return end
local now=os.clock();extras.ioNext=now+.5;extras.ioDue=extras.ioDue or {}
for k,last in pairs(extras.exportRequests) do
local rec=ht[last.id]
if rec and os.epoch("utc")>=(rec[5].finishedAt or 0)+5000 or not rec and not qs[last.id] and os.clock()>=last.at+5 then
extras.exportRequests[k]=nil
end
end
local rules={};for n in pairs(extras.io.imports) do for _,kind in ipairs({"item","fluid"}) do
local r=extras.importPolicy(n,kind);if r and r.enabled then rules[#rules+1]={n=n,policy=r,medium=kind,key="i:"..n..":"..kind} end
end end
for n,items in pairs(extras.io.exports) do for k,v in pairs(items) do local target,craft=extras.exportRule(v);rules[#rules+1]={n=n,item=k,medium=fl(k) and "fluid" or "item",target=target,craft=craft,delay=type(v)=="table" and v.delay or 500,key="e:"..n..":"..k} end end
if #rules==0 then return end
table.sort(rules,function(a,b)return a.key<b.key end)
local r
for step=1,#rules do
local i=((extras.ioCursor or 0)+step-1)%#rules+1;local rule=rules[i]
local due=extras.ioDue[rule.key] or 0
if not r and now>=due then
r=rule;extras.ioCursor=i;due=now+math.max(.05,(r.delay or 500)/1000);extras.ioDue[r.key]=due
end
extras.ioNext=math.min(extras.ioNext,due)
end
if not r then return end
if not extras.ioValid(r.n,r.medium) then return end
pl=true
local ok,e=pcall(function()
rg()
if r.policy then
if r.medium=="fluid" then extras.importFluids(r.n,r.policy) else extras.importItems(r.n,r.policy) end
elseif r.medium=="fluid" then extras.exportFluid(r.item,r.target,r.n,r.craft)
else
local count,list=0,pc(r.n,"list");for _,v in pairs(list) do if v.name==r.item then count=count+v.count end end
if count<r.target then
local success,result,seed=withdraw(r.item,r.target-count,r.n,r.target,list)
if r.craft and success and result.craftShortage and result.craftShortage>0 then extras.requestExport(r.item,result.craftShortage,r.n,seed) end
end
end
end)
pl=false
local fresh=extras.freshExport;extras.freshExport=nil
if fresh and ok then admit(fresh) end
if not ok and os.clock()>=(extras.ioLog or 0) then extras.ioLog=os.clock()+30;lg("Automation: "..tostring(e)) end
end
function extras.rules(data)
local rows={}
local function add(kind,n,k,amount,delay,craft)
local key=kind.."|"..(n or "").."|"..(k or "")
rows[#rows+1]={kind=kind,peripheral=n,item=k,threshold=amount,delay=delay,submitRemaining=craft,key=key}
end
for k,r in pairs(data.stock) do add("autostock",nil,k,r.amount,r.delay) end
for n,items in pairs(data.exports) do for k,r in pairs(items) do
local a,c=extras.exportRule(r)
add("export",n,k,a,type(r)=="table" and r.delay or 500,c)
end end
for n,r in pairs(data.imports) do
local i,f=r.item or r,r.fluid
if i.enabled or f and f.enabled then add("import",n,nil,i.enabled and i.threshold or f and f.threshold or 0) end
end
table.sort(rows,function(a,b)return a.key<b.key end)
local ids,old={},data.ruleIds or {}
for _,row in ipairs(rows) do
local id=old[row.key]
if not id then data.ruleSeq=(data.ruleSeq or 0)+1;id=data.ruleSeq end
ids[row.key]=id;row.id=id;row.key=nil
end
data.ruleIds=ids
table.sort(rows,function(a,b)return a.id<b.id end)
return rows
end
function extras.key(name,dest)
if type(name)~="string" then return end
name=name:gsub("^fluid:([%w_.%-]+:)","~%1")
if not name:match("^~?[%w_.%-]+:[%w_./%-]+$") or #name>257 then return end
if not fl(name) and (dest and not peripheral.hasType(dest,"inventory") and peripheral.hasType(dest,"fluid_storage")
or not db[name] and (db["~"..name] or extras.io.stock["~"..name])) then return "~"..name end
return name
end
function extras.shellResource(name,medium,dest,checkOutputs)
if type(name)~="string" or #name>257 then return nil,"Invalid resource ID" end
if name:match("^[%w_.%-]+:[%w_./%-]+$") then return name end
if not name:match("^[%w_./%-]+$") then return nil,"Invalid resource ID" end
local found={}
local function add(k)
if type(k)~="string" then return end
local kind=fl(k) and "fluid" or "item";if fl(k) then k=k:sub(2) end
if (not medium or medium==kind) and k:match("^[%w_.%-]+:[%w_./%-]+$") and k:match("^[^:]+:(.+)$")==name then found[k]=true end
end
for k,g in pairs(db) do add(k);for _,r in ipairs(g) do
for _,x in ipairs(r[3]) do add(x[1]) end
for _,x in ipairs(r[4]) do add("~"..x[1]) end
for _,x in ipairs(r[8] or {}) do add(x[1]) end
end end
for k in pairs(extras.io.stock) do add(k) end
for _,g in pairs(extras.io.exports) do for k in pairs(g) do add(k) end end
local q=reads(true)
for _,n in ipairs(it) do if medium~="fluid" then q.add(n,"list") end end
for _,n in ipairs(ft) do if medium~="item" then q.add(n,"tanks") end end
for _,n in ipairs({cf.commandBox or false,cf.commandFluidBox or false,dest or false}) do
if n and medium~="fluid" and peripheral.hasType(n,"inventory") then q.add(n,"list") end
if n and medium~="item" and peripheral.hasType(n,"fluid_storage") then q.add(n,"tanks") end
end
for _,row in pairs(q.run(true)) do
for _,x in pairs(row.list or {}) do add(x.name) end
for k in pairs(row.fluids or {}) do add("~"..k) end
end
if checkOutputs and medium~="fluid" and not next(found) then
if P.rebuildPorts or P.routes~=db then P.outputPorts() end
local batch=reads()
for n in pairs(P.ports) do
if not qt[n] and not P.scanLocks[n] and not isBox(n) and not st[n] then batch.add(n,"list") end
end
for n,row in pairs(batch.run(true)) do
local port=P.ports[n]
for s,x in pairs(row.list or {}) do
if not port.skip[s] and not port.inputs[x.name] then add(x.name) end
end
end
end
local names={};for k in pairs(found) do names[#names+1]=k end;table.sort(names)
if #names==1 then return names[1] end
if #names>1 then return nil,"Ambiguous resource '"..name.."'; use one of: "..table.concat(names,", ") end
return nil,"Unknown resource '"..name.."'; use its full mod:id (or stock/teach it first)"
end
function extras.shellPeripheral(name,selector)
if type(name)~="string" or name=="" then return nil,"Expected peripheral name" end
local found={}
for _,n in ipairs(peripheral.getNames()) do
local k=selector and not name:match("_%d+$") and n:gsub("_%d+$","") or n
if k==name or not name:find(":",1,true) and k:match("[^:]+$")==name then found[k]=true end
end
if not next(found) then
for n in pairs(qt) do
local k=selector and not name:match("_%d+$") and n:gsub("_%d+$","") or n
if k==name or not name:find(":",1,true) and k:match("[^:]+$")==name then found[k]=true end
end
end
local names={};for k in pairs(found) do names[#names+1]=k end;table.sort(names)
if #names==1 then return names[1] end
if #names>1 then return nil,"Ambiguous peripheral '"..name.."'; use one of: "..table.concat(names,", ") end
return nil,"Unknown peripheral '"..name.."'"
end
function extras.shellFluids(ff)
local result={};local count=0
for name,amount in pairs(ff) do
count=count+1
if count>64 or not pos(amount) or amount>2147483647 then return nil,"Fluid input (positive whole mB, at most 64 fluids)" end
local k,why=extras.shellResource(name,"fluid")
if not k then return nil,why end
if result[k] then return nil,"Duplicate fluid: "..k end
result[k]=amount
end
return result
end
function extras.shellKey(name,dest,checkOutputs)
if type(name)~="string" then return nil,"Expected resource ID" end
local medium
if name:sub(1,5)=="item:" then medium="item";name=name:sub(6)
elseif name:sub(1,6)=="fluid:" then medium="fluid";name=name:sub(7)
elseif fl(name) then medium="fluid";name=name:sub(2) end
local resolved,why=extras.shellResource(name,medium,dest,checkOutputs)
if not resolved then return nil,why end
name=resolved
if medium=="item" then return name elseif medium=="fluid" then return "~"..name end
if dest then
local i,f=peripheral.hasType(dest,"inventory"),peripheral.hasType(dest,"fluid_storage")
if i and not f then return name elseif f and not i then return "~"..name end
end
local i,f=db[name]~=nil or extras.io.stock[name]~=nil,db["~"..name]~=nil or extras.io.stock["~"..name]~=nil
for _,g in pairs(db) do for _,r in ipairs(g) do
for _,x in ipairs(r[3]) do if x[1]==name then i=true end end
for _,x in ipairs(r[4]) do if x[1]==name then f=true end end
for _,x in ipairs(r[8] or {}) do if x[1]==name then i=true end;if x[1]=="~"..name then f=true end end
end end
for _,g in pairs(extras.io.exports) do if g[name] then i=true end;if g["~"..name] then f=true end end
local q=reads(true)
for _,n in ipairs(it) do q.add(n,"list") end
for _,n in ipairs(ft) do q.add(n,"tanks") end
for _,n in ipairs({cf.commandBox or false,cf.commandFluidBox or false,dest or false}) do
if n and peripheral.hasType(n,"inventory") then q.add(n,"list") end
if n and peripheral.hasType(n,"fluid_storage") then q.add(n,"tanks") end
end
for _,row in pairs(q.run(true)) do
for _,x in pairs(row.list or {}) do if x.name==name then i=true end end
if (row.fluids or {})[name] then f=true end
end
if i and f then return nil,"Ambiguous ID; use item:"..name.." or ~"..name end
return f and "~"..name or name
end
function extras.setPeripheral(role,n)
if role=="crafter" then
return true,{role=role,name=tostring(n),automatic=true}
end
local key=({TBOX="commandBox",fluidTBOX="commandFluidBox",buffer="buffer"})[role]
if not key or type(n)~="string" then return false,{"invalid","Unknown peripheral role"} end
if qt[n] then return false,P.status(n) end
if (cf[key] or "")==n then return true,{role=role,name=n} end
if op then return false,{"training"} end
local issue=P.busy(cf[key]) or P.status(n)
if issue then return false,issue end
if key=="commandBox" or key=="commandFluidBox" then
local old=cf[key]
if old then
for _,order in pairs(qs) do if order[17].delivery==old then return false,{"reserved",old,"pending delivery"} end end
for _,order in ipairs(cq) do if order.delivery==old then return false,{"reserved",old,"queued delivery"} end end
for _,ticket in pairs(P.scans) do if ticket.source==old and ticket.state~="confirm" then return false,{"reserved",old,"sample return"} end end
end
elseif fs.exists("grid-active.json") then return false,{"recovering",cf.buffer,"Waiting for the original buffer"} end
if n=="" and key=="commandBox" then
local h=textutils.unserialiseJSON(textutils.serialiseJSON(cf),{parse_empty_array=false});h.commandBox=nil
local ok,e=nc(h);if not ok then return false,e end
return true,{role=role,name=""}
end
if n==tn or not peripheral.isPresent(n) or extras.vanilla(n) or not peripheral.hasType(n,key=="commandFluidBox" and "fluid_storage" or "inventory") then return false,{"invalid",key=="commandFluidBox" and "Expected a wired fluid tank" or "Expected a wired inventory"} end
if extras.crafterTypes[n]==nil then extras.crafterTypes[n]=extras.crafterType(n) end
if extras.vanilla(n) then return false,{"reserved",n} end
if lk[n] or ts[n] or qt[n] or held(n) or extras.special(n) and not (key=="commandFluidBox" and n==cf.commandBox or key=="commandBox" and n==cf.commandFluidBox) or extras.ioEndpoint(n) or extras.needed(n) then return false,{"reserved",n} end
if key=="buffer" then
for grid in pairs(lk) do if extras.vanilla(grid) then return false,{"busy",grid} end end
end
local h=textutils.unserialiseJSON(textutils.serialiseJSON(cf),{parse_empty_array=false})
for _,g in ipairs({"itemContainers","fluidContainers"}) do
local group=h[g] or {};group[n]=nil
for i=#group,1,-1 do if group[i]==n then table.remove(group,i) end end
end
h[key]=n
local ok,e=nc(h);if not ok then return false,e end
return true,{role=role,name=n,relay=key=="buffer" and extras.relay or nil}
end
function extras.command(kind,a,b,id)
if type(a)~="table" then return false,{"invalid"} end
local function int(x,low,max) return type(x)=="number" and x%1==0 and x>=low and x<=(max or 2147483647) end
local function invalid()return false,{"invalid","Check "..tostring(kind).." help"} end
if kind=="register" then
local ports={};local any=false
for i=1,4 do
local name=a[i]
if name==false then ports[i]=false
else
local n,why=extras.shellPeripheral(name);if not n then return false,{"invalid",why} end
if P.status(n) then return false,P.status(n) end
if not peripheral.hasType(n,i<=2 and "inventory" or "fluid_storage") then return false,{"invalid","Wrong endpoint type: "..n} end
if n==tn or st[n] or isBox(n) or qt[n] or ts[n] or extras.ioEndpoint(n) then return false,{"invalid","Reserved endpoint: "..n} end
ports[i]=n;any=true
end
end
if not any then return invalid() end
return true,{ports=ports}
end
if kind=="peripheral" and a[1]=="set" then
if a[2]=="crafter" or a[3]=="" then return extras.setPeripheral(a[2],a[3]) end
local n,why=extras.shellPeripheral(a[3]);if not n then return false,{"invalid",why} end
return extras.setPeripheral(a[2],n)
end
if kind=="submit" or kind=="request" then
if not int(a[2],1) or a[3]~=nil and type(a[3])~=(kind=="request" and "table" or "boolean") then return invalid() end
if op then return false,{"training"} end
local k,why=extras.shellKey(a[1],nil,kind=="request");if not k then return false,{"invalid",why} end
local function destination(key) return fl(key) and extras.fluidDestination() or not fl(key) and cf.commandBox or nil end
if kind=="request" then
local amounts={[k]=a[2]};local keys={k}
local ff,why=extras.shellFluids(a[3] or {});if not ff then return false,{"invalid",why} end
for name,amount in pairs(ff) do
if type(name)~="string" or not name:match("^[%w_.%-]+:[%w_./%-]+$") or not int(amount,1) then return invalid() end
local fluid="~"..name
if amounts[fluid] then return false,{"invalid","Duplicate requested resource: "..name} end
amounts[fluid]=amount;keys[#keys+1]=fluid
end
if #keys>65 then return invalid() end
for _,key in ipairs(keys) do if P.status(destination(key)) then return false,P.status(destination(key)) end end
for _,key in ipairs(keys) do if not destination(key) or not peripheral.hasType(destination(key),fl(key) and "fluid_storage" or "inventory") then return false,{"tbox_missing",fl(key) and "Use peripheral set fluidTBOX" or "Use peripheral set TBOX"} end end
local rows={};pl=true
local ok,e=pcall(function()
for _,key in ipairs(keys) do
local success,r
if fl(key) then success,r=extras.withdrawFluid(key,amounts[key],destination(key)) else success,r=withdraw(key,amounts[key],destination(key)) end
rows[#rows+1]=success and {item=key,requested=r.requested,moved=r.moved,reason=r.reason,unit=fl(key) and "mB" or "items"} or {item=key,requested=amounts[key],moved=0,reason=table.concat(r,": "),unit=fl(key) and "mB" or "items"}
end
end);pl=false
if not ok then return true,{deliveries=rows,error=tostring(e),partial=true} end
return true,{deliveries=rows,requested=rows[1].requested,moved=rows[1].moved,reason=rows[1].reason}
end
local dest=destination(k)
if a[3] and qt[dest] then return false,P.status(dest) end
if a[3] and (not dest or not peripheral.hasType(dest,fl(k) and "fluid_storage" or "inventory")) then return false,{"tbox_missing",fl(k) and "Use peripheral set fluidTBOX" or "Use peripheral set TBOX"} end
if a[4]~=nil and (type(a[4])~="string" or a[4]=="") then return invalid() end
if a[5]~=nil and (type(a[5])~="string" or #a[5]>128 or not a[5]:match("^[%w:_%-]+$") or not a[4]) then return invalid() end
return submit(b,{k,a[2],"shell:"..(a[5] or id),nil,a[4],delivery=a[3] and dest or nil})
end
if kind~="autostock" and kind~="import" and kind~="export" then return invalid() end
local data=extras.ioCopy();local action=a[1]
if action=="list" then
local result={}
for _,r in ipairs(extras.rules(data)) do if r.kind==kind then result[#result+1]=r end end
if not extras.io.ruleIds then local ok,e=extras.ioSave(data);if not ok then return false,e end end
return true,{rules=result}
end
if op then return false,{"training"} end
if action=="reset" or action=="delete" then
if action=="delete" and not int(a[2],1) then return invalid() end
local count=0
for _,r in ipairs(extras.rules(data)) do if r.kind==kind and (action=="reset" or r.id==a[2]) then
count=count+1
if kind=="autostock" then
data.stock[r.item]=nil;data.stockRemoved=data.stockRemoved or {};data.stockRemoved[r.item]=true
elseif kind=="import" then data.imports[r.peripheral]=nil
else
local items=data.exports[r.peripheral];items[r.item]=nil
if not next(items) then data.exports[r.peripheral]=nil end
end
end end
if action=="delete" and count==0 then return false,{"unknown","No such rule"} end
if action=="reset" and kind=="import" then data.imports={} end
if kind=="autostock" then data.stockRevision=math.max(os.epoch("utc"),data.stockRevision+1) end
local ok,e=extras.ioSave(data);if not ok then return false,e end
if kind=="autostock" then
for k in pairs(extras.stockTimers) do if not data.stock[k] then extras.stockTimers[k]=nil end end
extras.stockSample=nil;extras.stockNext=0;os.queueEvent("autocraft_stock")
end
return true,{removed=count}
end
if action~="set" then return invalid() end
local k,n,ok,e
if kind=="autostock" then
local why;k,why=extras.shellKey(a[2]);if not k then return false,{"invalid",why} end
if not int(a[3],1) or not int(a[4] or 0,0,86400) then return invalid() end
ok,e=extras.stockAPI(k,{amount=a[3],delay=a[4] or 0,limit=data.stock[k] and data.stock[k].limit})
elseif kind=="export" then
local why;n,why=extras.shellPeripheral(a[3]);if not n then return false,{"invalid",why} end
k,why=extras.shellKey(a[2],n);if not k then return false,{"invalid",why} end
if a[4]~=nil and not int(a[4],1) or a[5]~=nil and type(a[5])~="boolean" or not int(a[6] or 500,0,86400000) then return invalid() end
ok,e=extras.ioAPI("automation.export",k,n,a[4] or (fl(k) and 1000 or 64),a[5]==true,a[6] or 500)
else
local why;n,why=extras.shellPeripheral(a[2]);if not n then return false,{"invalid",why} end
if not int(a[3] or 0,0) then return invalid() end
local changes={}
for _,medium in ipairs({"item","fluid"}) do
if peripheral.hasType(n,medium=="item" and "inventory" or "fluid_storage") then
local old=extras.importPolicy(n,medium)
changes[medium]={enabled=true,mode=old and old.enabled and old.mode or "blacklist",partition=old and old.enabled and old.partition or {},threshold=a[3] or 0}
end
end
ok,e=extras.ioAPI("automation.import",n,changes)
end
if not ok then return false,e end
for _,r in ipairs(extras.rules(extras.io)) do
if r.kind==kind and r.peripheral==n and r.item==k then return true,r end
end
return true,{saved=true}
end
local function api(v,b,advisory)
local a,id,x,y=v[3],v[4],v[5],v[6]
local nt=os.epoch("utc")
local function one(id)
local o=qs[id];if o then return task(o[17],o,(o[14] or o[10]) and 4 or 1,o[14] or o[10],nt,a=="tasks.get" and x=="details") end
for i,q in ipairs(cq) do if q[1]==id then local t=task(q,nil,3,nil,nt);t.position=i;return t end end
return ht[id] and ht[id][5]
end
if a=="command" then return extras.command(id,x,b,v[2]) end
if type(a)=="string" and a:match("^scan%.") then return extras.scanAPI(a,id,x,y,b,v[2],v[7]) end
if a=="tasks.get" then
if type(id)=="string" then local t=one(id);return t~=nil,t or {"unknown"} end
local h={tasks={},stockRevision=extras.io.stockRevision,stockNotice=extras.stockNotice,active=0,queued=#cq,maxQueues=cf.maxQueues or 4,maxPending=cf.maxPending or 128,recovery=P.blocked(),gridRecovery=extras.gridIssue,training=op or next(P.scans)~=nil,now=nt,recipeStorage={locked=bk.full or #bk.missing>0,full=bk.full,missing=#bk.missing}}
h.parallel=0
for k,o in pairs(qs) do
h.active=h.active+1
local row=one(k)
h.tasks[#h.tasks+1]=row
h.parallel=h.parallel+(row.parallel or 0)
end
table.sort(h.tasks,function(a,b) return a.createdAt==b.createdAt and a.id<b.id or a.createdAt<b.createdAt end)
for _,q in ipairs(cq) do h.tasks[#h.tasks+1]=one(q[1]) end
if id==true then for i=#hq,1,-1 do local t=ht[hq[i]][5];if t then h.tasks[#h.tasks+1]=t end end end
return true,h
elseif a=="tasks.plan" or a=="submit.plan" then
if type(id)~="string" or id=="" or not pos(x) then return false,{"invalid"} end
if P.blocked() then return false,{"recovery"} end
if op then return false,{"training"} end
if pl then advisory=true end
if not advisory then pl=true end
local ok,result,detail=pcall(function()
if not advisory then
local d,c=bk.refresh(false);if d and c then vd(d);db=d end
rg();rf()
end
if #bk.missing>0 then return nil,{"recipe_missing",bk.missing} end
if a=="submit.plan" then
if y~=nil and type(y)~="boolean" then return nil,{"invalid"} end
local k,why=extras.shellKey(id);if not k then return nil,{"invalid",why} end
id=k
if y then
local dest=fl(k) and extras.fluidDestination() or not fl(k) and cf.commandBox or nil
if qt[dest] then return nil,P.status(dest) end
if not dest or not peripheral.hasType(dest,fl(k) and "fluid_storage" or "inventory") then return nil,{"tbox_missing",fl(k) and "Use peripheral set fluidTBOX" or "Use peripheral set TBOX"} end
end
end
return plan(id,x,true)
end)
if not advisory then pl=false end
if not ok then
local e=type(result)=="table" and result or {"planning",tostring(result)}
lg(textutils.serialiseJSON(e));return false,e
end
if not result then return true,{item=id,count=x,ready=false,rows={},detail=detail or {"recipe",id,x}} end
return true,result
elseif a=="tasks.submit" then
if type(id)~="string" or id=="" or not pos(x) or type(y)~="string" or y=="" or v[7]~=nil and not pos(v[7]) or v[8]~=nil and type(v[8])~="string" then return false,{"invalid"} end
if v[9]~=nil and (not pos(v[9]) or v[9]>2147483647) then return false,{"invalid"} end
return submit(b,{id,x,y,v[7],v[8],v[9]})
elseif a=="tasks.cancel" then
if type(id)~="string" then return false,{"invalid"} end
local o=qs[id]
if o then o[14]=o[14] or {"cancelled"};P.forget(id);if not o[17][10] then reply(o[5],id,4,o[14]) end;return true,one(id) end
for i,q in ipairs(cq) do if q[1]==id then table.remove(cq,i);reject(q,{"cancelled"});return true,one(id) or task(q,nil,0,{"cancelled"},nt) end end
local t=one(id);return t~=nil,t or {"unknown"}
end
if a=="automation.stock" then return extras.stockAPI(id,x,y) end
if a=="automation.catalog" then
if type(id)~="string" or not peripheral.isPresent(id) then return false,{"unknown"} end
local h={item={},fluid={}};local seen={item={},fluid={}}
local function add(k)
if type(k)~="string" then return end
local kind=fl(k) and "fluid" or "item";if fl(k) then k=k:sub(2) end
if k:match("^[%w_.%-]+:[%w_./%-]+$") and not seen[kind][k] then seen[kind][k]=true;h[kind][#h[kind]+1]=k end
end
for k,g in pairs(db) do add(k);for _,r in ipairs(g) do
for _,v in ipairs(r[3]) do add(v[1]) end
for _,v in ipairs(r[4]) do add("~"..v[1]) end
for _,v in ipairs(r[8] or {}) do add(v[1]) end
end end
local q=reads(true)
if peripheral.hasType(id,"inventory") then q.add(id,"list") end
if peripheral.hasType(id,"fluid_storage") then q.add(id,"tanks") end
local d=q.run(true)[id] or {}
for _,x in pairs(d.list or {}) do add(x.name) end
for k in pairs(d.fluids or {}) do add("~"..k) end
return true,h
end
if a=="automation.export" or a=="automation.import" then return extras.ioAPI(a,id,x,y,v[7]) end
if a=="storage.withdraw" then
if not cf.commandBox then return false,{"tbox_missing"} end
if y~=nil and y~=cf.commandBox then return false,{"tbox_reserved","TBOX changed; refresh terminal"} end
y=cf.commandBox
if P.status(y) then return false,P.status(y) end
pl=true;local ok,success,result=pcall(withdraw,id,x,y);pl=false
if not ok then error(success,0) end
return success,result
elseif a=="storage.get" then
if P.blocked() then return false,{"recovery"} end
if op then return false,{"training"} end
local observed=ioState.revision
if not advisory then rg() end
local h={items={},fluids={},totalItems={},totalFluids={},storedItems={},storedFluids={},offline={},now=nt,itemUsage={used=0,capacity=0,unknown=0}};local ps={};local ih=inflight();local ti,tf={},{}
for i,g in ipairs({it,ft}) do for _,n in ipairs(g) do ps[#ps+1]=function()
local ok,v=pcall(extras.displayRead,n,i==1 and "list" or "tanks")
if not ok or type(v)~="table" then h.offline[#h.offline+1]=n;if i==1 then h.itemUsage.unknown=h.itemUsage.unknown+1 end;return end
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
if next(extras.io.stock) and observed==ioState.revision then extras.stockSampled(h.storedItems,h.storedFluids,not next(h.offline)) end
for _,t in ipairs({h.items,h.fluids}) do table.sort(t,function(a,b)return a.container==b.container and a.slot<b.slot or a.container<b.container end) end
for i,g in ipairs({ti,tf}) do local t=i==1 and h.totalItems or h.totalFluids;for k,v in pairs(g) do t[#t+1]={name=k,count=v} end;table.sort(t,function(a,b)return a.name<b.name end) end
return true,h
elseif a=="recipes.storage" then
if id==true and not op and not pl and not ch then local d,c=bk.refresh(true);if d and c then vd(d);db=d end;os.queueEvent("recipe_storage") end
return true,bk.info()
elseif a=="network.peripherals" then
extras.observe();local h={};for _,n in ipairs(peripheral.getNames()) do h[#h+1]={id=n,name=nm[n] or n,added=extras.seen[n] or 0,types={peripheral.getType(n)},fixedRole=extras.role(n),storage=not not st[n],itemSupport=peripheral.hasType(n,"inventory"),fluidSupport=peripheral.hasType(n,"fluid_storage"),excluded=isBox(n),importing=extras.importEndpoint(n),exporting=extras.exportEndpoint(n),quarantined=not not qt[n],quarantineReason=P.reasons[n] or qt[n],busy=not not P.busy(n),reserved=held(n),draining=not not pin[n]} end
table.sort(h,function(a,b)return a.added==b.added and a.id<b.id or a.added>b.added end);return true,h
end
if type(a)~="string" then return false,{"invalid"} end
local d,f=a:match("^(%a+)%.(%a+)$")
if d~="recipes" and d~="network" and d~="quarantine" then return false,{"command"} end
local function cp(t)return textutils.unserialiseJSON(textutils.serialiseJSON(t,{allow_repetitions=true}),{parse_empty_array=false}) end
local sec={itemContainers=true,fluidContainers=true,machines=true,cap=true,stack=true,keep=true,diskDrives=true}
local machineLabels={}
local function rec(k,r) return {id=r[11],name=k,machines=r[1],machineNames=extras.machineNames(r[1],machineLabels),output=r[2],seconds=type(r[12])=="number" and r[12] or nil,chance=r[13],secondary=r[12]==true} end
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
if op then return false,{"training"} end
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
if op then return false,{"training"} end
if P.busy(id) then return false,P.busy(id) end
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
if id=="set" then return extras.setPeripheral("TBOX",x) end
return true,{name=cf.commandBox or ""}
end
if a=="network.role" then
if x=="tbox" then
local ok,result=extras.setPeripheral("TBOX",id)
if not ok then return false,result end
return true,{id=id,role=x,tbox=cf.commandBox or ""}
end
if extras.special(id) then return false,{"reserved",id} end
if type(id)~="string" or not id:find(":",1,true) or not peripheral.isPresent(id) or id==tn then return false,{"invalid"} end
if x~="storage" and x~="machine" and x~="tbox" then return false,{"invalid"} end
if extras.ioEndpoint(id) then return false,{"invalid","Disable automation rules first"} end
if P.busy(id) then return false,P.busy(id) end
if op or pl or held(id) and x~="storage" or ts[id] then return false,{"reserved",id} end
if x=="tbox" and not peripheral.hasType(id,"inventory") then return false,{"invalid","TBOX needs inventory support"} end
if (x=="storage" or x=="machine") and not peripheral.hasType(id,"inventory") and not peripheral.hasType(id,"fluid_storage") then return false,{"invalid","No inventory or fluid support"} end
local h=cfg()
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
local called,ok,e=pcall(nc,h)
if not called or not ok then rf();return false,called and e or {"invalid_or_write",tostring(ok)} end
return true,{id=id,role=x,tbox=cf.commandBox or ""}
end
local function parts(id)
if type(id)~="string" then return end
local k,n=id:match("^([^/]+)/(.+)$");if k then if sec[k] then return k,n end else if #id>0 and not id:find("/",1,true) then return id end end
end
if f=="list" then
local h={}
if d=="recipes" then for k,g in pairs(db) do for i,r in ipairs(g) do local v=rec(k,r);v.priority=i;h[#h+1]=v end end;extras.orders(h)
elseif d=="network" then for k,z in pairs(cfg()) do if sec[k] then for n,v in pairs(z) do h[#h+1]=ent(k,n,v) end else h[#h+1]=ent(k,nil,z) end end
else for k,z in pairs(qt) do h[#h+1]={id=k,name=k,reason=z,condition=P.reasons[k],online=peripheral.isPresent(k)} end end
table.sort(h,function(a,b) if a.name~=b.name then return a.name<b.name end;return a.id<b.id end);return true,h
end
if f~="get" and f~="add" and f~="set" and f~="delete" and not (d=="recipes" and (f=="machines" or f=="move" or f=="timed")) then return false,{"command"} end
if f~="get" and op then return false,{"training","Local scanner active"} end
if f~="get" and d=="quarantine" then
if type(id)~="string" then return false,{"invalid"} end
local conflict=P.busy(id)
if qt[id]=="cleanup" then return false,P.status(id) end
if conflict then return false,conflict end
if held(id) then return false,{"reserved",id} end
end
if f~="get" and P.blocked() and d~="network" and not (d=="quarantine" and f=="delete") then return false,{"recovery"} end
if d=="recipes" then
if f~="get" and #bk.missing>0 then return false,{"recipe_missing",bk.missing} end
if (f=="get" or f=="timed") and type(id)=="string" and id:match("^%d+$") then id=tonumber(id) end
local k,i,r
if f~="add" then for n,g in pairs(db) do for j,z in ipairs(g) do if z[11]==id then k,i,r=n,j,z;break end end;if r then break end end
if not r then return false,{"unknown"} end
end
if f=="get" then
local t=rec(k,r)
t.machines={table.unpack(r[1])}
t.recipe=r;t.priority=i
return true,t
end
if r and f~="move" then
for _,o in pairs(qs) do for _,j in ipairs(o[2]) do
if j[5]~=2 and j[1][11]==r[11] then return false,{"reserved","Recipe in use by "..o[17][1]} end
end end
end
if f=="move" then
if x~=-1 and x~=1 then return false,{"invalid"} end
local h=cp(db);local j=i+x;if j>=1 and j<=#h[k] then h[k][i],h[k][j]=h[k][j],h[k][i];saveDB(h);db=h end
return true,{id=id}
end
if f=="timed" then
if x~=false and x~="off" and not timedSeconds(x) then return false,{"invalid","Enter seconds (at least 0.05) or off."} end
if r[1][1]=="turtle" or #r[3]+#r[4]==0 then return false,{"invalid","Timing requires a processing machine with inputs."} end
for order,t in pairs(P.tickets) do for _,port in pairs(t.ports) do
if port.recipe==id then return false,{"reserved","Recipe in use by "..order} end
end end
local h=cp(db)
local z=h[k][i]
z[12]=timedSeconds(x) and x or nil
if not z[12] then z[13]=nil;z[14]=nil end
vd(h);saveDB(h);db=h
return true,rec(k,z)
end
if f=="machines" then local z=cp(r);z[1]=x;x=z;f="set";y=nil end
local h=cp(db)
if f=="delete" then table.remove(h[k],i);if #h[k]==0 then h[k]=nil end
else
if f=="add" then k=id end
if type(k)~="string" or type(x)~="table" then return false,{"invalid"} end
local z=cp(x);if #z>14 then return false,{"invalid"} end
local seconds,chance,liquid=z[12],z[13],z[14]
if seconds==nil and f=="set" then seconds,chance,liquid=r[12],r[13],r[14] end
if seconds==false then seconds,chance,liquid=nil,nil,nil end
if seconds~=nil and not timedSeconds(seconds) and seconds~=true then return false,{"invalid"} end
if seconds==true and not validChance(chance) or chance~=nil and (not validChance(chance) or not seconds) then return false,{"invalid"} end
for idx=11,14 do z[idx]=nil end
arr(z)
if f=="set" then
for j=6,10 do if z[j]==nil then z[j]=false end end;z[11]=r[11]
if y~=nil and y~=k then assert(type(y)=="string" and y~="");table.remove(h[k],i);if #h[k]==0 then h[k]=nil end;k=y;h[k]=h[k] or {};h[k][#h[k]+1]=z else h[k][i]=z end
else h[k]=h[k] or {};h[k][#h[k]+1]=z end
vd(h);rid(h);z[12],z[13],z[14]=seconds,chance,liquid;r=z
end
vd(h);saveDB(h);db=h
return true,f=="delete" and {id=id} or rec(k,r)
elseif d=="network" then
local k,n=parts(id);if not k then return false,{"invalid"} end
if f~="get" and (k=="autoSeen" or k=="firstRelay" or k=="buffer" or k=="crafter" or k=="commandBox" or k=="commandFluidBox") then return false,{"invalid","Use peripheral set"} end
local h=cfg();local g=n and (h[k] or {}) or h;local key=n or k;local old=g[key]
if f=="get" then if old==nil then return false,{"unknown"} end;return true,ent(k,n,old) end
if f=="delete" then if old==nil then return false,{"unknown"} end;g[key]=nil
else
if f=="add" and old~=nil then return false,{"exists"} end
if x==nil then return false,{"invalid"} end
g[key]=cp({x})[1]
end
if n then h[k]=g end
extras.validateConfig(h)
local ok,e=nc(h);if not ok then return false,e end
while #hq>math.max(0,math.floor(tonumber(cf.statusHistory) or 128)) do ht[table.remove(hq,1)]=nil end
return true,f=="delete" and {id=id} or ent(k,n,g[key])
else
if type(id)~="string" or id=="" then return false,{"invalid"} end
local old=qt[id]
if f=="get" then if old==nil then return false,{"unknown"} end;return true,{id=id,name=id,reason=old,condition=P.reasons[id],online=peripheral.isPresent(id)} end
if f=="delete" and old==nil then return false,{"unknown"} end
if f=="add" and old~=nil then return false,{"exists"} end
if f~="delete" and (type(x)~="string" or x=="" or x=="turtle") then return false,{"invalid"} end
if x=="machine" or x=="cleanup" or x=="unconfirmed transfer" or x=="interrupted transfer" then x="manual hold, "..x end
local h=cp(qt);if f=="delete" then h[id]=nil else h[id]=x end
ioState.saveHolds(h);qt[id]=h[id];P.cleanSince[id]=nil;P.reasons[id]=nil;P.checks[id]=nil;P.conditions[id]=h[id] and {manual=true} or nil
P.nextCheck=0;P.idle={};invalidate(id);return true,{id=id,reason=h[id]}
end
end
extras.replies={};extras.replyKeys={}
function extras.uiRequest(b,v,advisory)
local command=v[3]
local change=type(command)=="string" and
(command=="command" or command:match("^scan%.") and command~="scan.info" and command~="scan.status" or command=="automation.stock" and v[4]~=nil or command=="storage.withdraw" or command=="tasks.submit" or command=="tasks.cancel" or
command=="recipes.move" or command=="recipes.timed" or command=="recipes.machines" or command=="network.role" or command=="network.tbox" and v[4]=="set" or
command:match("%.set$") or command:match("%.add$") or command:match("%.delete$") or
(command=="network.partition" and v[5]~=nil or command=="automation.import" and type(v[5])=="table" or command=="automation.export" and v[6]~=nil))
local key=tostring(b).."|"..v[2]
local prev=change and extras.replies[key]
if prev then
if prev.command~=command then return {v[2],"ui",false,{"id"}} end
if prev.stock then
local _,current=extras.stockAPI()
return {v[2],"ui",true,current}
end
return prev.response
end
local ok,a,e=pcall(api,v,b,advisory)
if not ok then
lg(type(a)=="table" and textutils.serialiseJSON(a,{allow_repetitions=true}) or a)
e=type(a)=="table" and a or {"invalid_or_write"};a=false
end
local response={v[2],"ui",a,e}
if change then
if command=="automation.stock" and a then extras.replies[key]={command=command,stock=true}
else extras.replies[key]={command=command,response=response} end
local q=extras.replyKeys;q[#q+1]=key
if #q>128 then extras.replies[table.remove(q,1)]=nil end
end
return response
end
local function req(c,b,v)
if type(v)=="table" then
if c==1818 and v[1]=="ui" and type(v[2])=="string" then
m.transmit(b,1818,extras.uiRequest(b,v))
elseif c==1778 and not op and not pl and not P.blocked() then
local ok,er=pcall(function()
assert(type(v.itemContainers)=="table" or type(v.fluidContainers)=="table","Missing storage configuration")
for _,name in ipairs({"itemContainers","fluidContainers"}) do
local normalized={}
for key,value in pairs(v[name] or {}) do
if type(key)=="number" and type(value)=="string" then normalized[value]=true else normalized[key]=value end
end
v[name]=normalized
end
for _,field in ipairs({"autoSeen","commandBox","commandFluidBox","buffer","firstRelay"}) do v[field]=cf[field] end
extras.validateConfig(v)
local valid,why=nc(v);if not valid then error(why[1],0) end
end)
if not ok then lg(er) end
elseif c==1818 and (v[1]=="getRecipes" or v[1]=="setRecipes") and type(v[2])=="string" then recipe(b,v)
elseif c==1818 and v[1]=="status" and type(v[2])=="string" then status(b,v[2])
elseif c==1818 and v[1]=="cancel" and type(v[2])=="string" then
local id=v[2];local o=qs[id]
if o then
if o[5]~=b then reply(b,id,0,{"unknown"});return end
o[14]=o[14] or {"cancelled"};P.forget(id);reply(b,id,4,o[14]);return
end
for i,x in ipairs(cq) do if x[1]==id and x[4]==b then table.remove(cq,i);reject(x,{"cancelled"});return end end
local h=ht[id];if h and h[1]==b then reply(b,id,h[2],h[4]) else reply(b,id,0,{"unknown"}) end
elseif c==1818 and type(v[1])=="string" and type(v[2])=="number" then
submit(b,{v[1],v[2],v[3],v[4]})
elseif c==1820 then
if v[1]==0 and type(v[2])=="string" and type(v[3])=="boolean" and type(v[4])=="number" and v[4]%1==0 then
restart(v[2],v,b);extras.startupRequest(v[2],v,b);if se[v[2]]==v[4] and not rr[v[2]] and v[6] then m.transmit(b,1820,{0,v[2],v[4]}) end
elseif v[1]==1 and type(v[4])=="boolean" and type(v[6])=="number" and se[v[2]]==v[6] then local j=tx[v[3]];if j and j[16]==v[2] and j[10]==nil then
j[10]=v[4] and 1 or 0;j[18]=v[5]
if cf.profileTransfers then lg("PROFILE worker acknowledgement "..v[3].." "..(os.epoch("utc")-(j[19] or os.epoch("utc"))).."ms") end
if not v[4] and type(v[7])=="table" then j.workerReceipts=v[7] end
extras.release(j)
end end
end
elseif c==1778 and type(v)=="string" then
m.transmit(b,1778,textutils.serialiseJSON(v:find("peripherals",1,true) and nm or cf))
end
end
extras.readers={}
function extras.resumeReader(job,...)
local ok,filter=coroutine.resume(job.thread,...)
if not ok then job.error=filter end
job.filter=filter
if coroutine.status(job.thread)=="dead" then
job.done=true;job.finished=os.epoch("utc");extras.readers[job]=nil
end
end
function extras.backgroundTask(fn)
local job={thread=coroutine.create(fn)}
extras.resumeReader(job)
if not job.done then extras.readers[job]=true end
return job
end
function extras.collect(owner,fn)
local read=owner.read
if not read then
read={thread=coroutine.create(fn)}
local stop=os.clock()+.10
extras.resumeReader(read)
while not read.done and os.clock()<stop do
local e=table.pack(os.pullEvent())
if not read.filter or read.filter==e[1] then extras.resumeReader(read,table.unpack(e,1,e.n)) end
end
if not read.done then owner.read=read;extras.readers[read]=true end
end
if not read.done then return false end
owner.read=nil
if read.error then error(read.error,0) end
return true,read.filter
end
function extras.query(b,v)
local kind=v[3]
if kind=="storage.get" and extras.displayJob and extras.displayJob.revision==ioState.revision then
local list=extras.displayJob.clients
if #list<128 then list[#list+1]={b,v[2]} end
return
end
if (extras.queryCount or 0)>=4 then
extras.queryWait=extras.queryWait or {}
if #extras.queryWait>=512 then pcall(m.transmit,b,1818,{v[2],"ui",false,{"queue_full"}})
else table.insert(extras.queryWait,{b,v}) end
return
end
local batch={clients={{b,v[2]}},revision=ioState.revision}
if kind=="storage.get" then extras.displayJob=batch end
extras.queryCount=(extras.queryCount or 0)+1
extras.backgroundTask(function()
local ok,out=pcall(extras.uiRequest,b,v,true)
extras.queryCount=extras.queryCount-1
if extras.displayJob==batch then extras.displayJob=nil end
if not ok then out={nil,nil,false,{"planning",tostring(out)}} end
for _,client in ipairs(batch.clients) do
pcall(m.transmit,client[1],1818,{client[2],"ui",out[3],out[4]})
end
end)
end
function P.waiting(o)
for _,j in ipairs(o[2]) do
if j[5]~=2 and j[1][1][1]~="turtle" then return true end
end
return false
end
local function loop()
local ti=os.startTimer(.05);local bt=0
while true do
extras.cycling=true
if extras.refresh and not op and not pl then
extras.refresh=false
local ok,err=pcall(function()extras.discover();rg();rf();os.queueEvent("recipe_storage") end)
if not ok then lg(err) end
end
if not pl and not op then P.review() end
while extras.queryWait and #extras.queryWait>0 and (extras.queryCount or 0)<4 do
extras.query(table.unpack(table.remove(extras.queryWait,1)))
end
local h=nq;nq={}
if #h>64 then
for i=65,#h do nq[#nq+1]=h[i];h[i]=nil end
end
for _,request in ipairs(h) do
local c,b,v=table.unpack(request)
local ok,err
if c==1818 and type(v)=="table" and v[1]=="ui" and type(v[2])=="string"
and (v[3]=="storage.get" or v[3]=="tasks.plan" or v[3]=="submit.plan" or v[3]=="automation.catalog") then
ok,err=pcall(extras.query,b,v)
else ok,err=pcall(req,c,b,v) end
if not ok then lg(err) end
end
local a=aq;aq={};for _,x in ipairs(a) do local j=tx[x[1]];if j and not j[10] then j[10]=x[2] and 1 or 0;j[18]=x[3] end end
if not op and os.epoch("utc")>=bt then
local now=os.epoch("utc");bt=now+3000
if m.isOpen then
local ok,open=pcall(m.isOpen,1818)
if not ok or not open then pcall(ioState.connect) end
end
for n,seen in pairs(extras.clients or {}) do
if now-seen>300000 and not ts[n] and not rr[n] then extras.clients[n]=nil;se[n]=nil end
end
for n,v in pairs(ts) do
if not lk[n] and not rr[n] and now-v[2]>300000 and not peripheral.isPresent(n) then
ts[n]=nil;se[n]=nil
end
end
local old=textutils.serialiseJSON({bk.full,bk.missing})
local ok,e=pcall(function()local d,c=bk.refresh(false);if d and c then vd(d);db=d end;if (ch or not bk.info().migrated) and not bk.full then migrate() end end)
if not ok then lg(e) end
if old~=textutils.serialiseJSON({bk.full,bk.missing}) then os.queueEvent("recipe_storage") end
end
ready()
extras.startupTick()
admit()
if not op and not P.blocked() then
local calls,errors={},{}
for id,o in pairs(qs) do
if exp(o[15]) then o[14]=o[14] or {"cancelled","deadline"} end
if o[14] then
o.cancelAt=o.cancelAt or os.epoch("utc")
for i in pairs(o[7]) do
local j=o[2][i];j.stop=true
if j.pending or not j.fed and not j[9] then o[10]=o[14] end
end
if os.epoch("utc")-o.cancelAt>=math.max(0,cf.cancelTimeout or 5)*1000 then o[10]=o[14] end
end
if not o[10] then for i in pairs(o[7]) do
local job=o[2][i];if job.provider then job.provider.open=nil end
calls[#calls+1]=function()
local ok,e=pcall(poll,o,o[2][i])
if not ok then errors[o]=errors[o] or e or "Poll failed" end
end
end end
end
pj(calls)
local refillView={}
for _,o in pairs(qs) do
if not (o[10] or o[14] or errors[o]) then
for i in pairs(o[7]) do
local j=o[2][i]
if j.provider and j.provider.refill then
local ok,e=pcall(P.refill,o,j,refillView,i)
if not ok then errors[o]=e;break end
end
end
end
end
local candidates,snapshots,prepares,scheduled={},{},{},{}
local function available(recipe)
if not candidates[recipe] then candidates[recipe]=cand(recipe) end
return candidates[recipe]
end
local function probe(v)
local id=P.id(v)
if scheduled[id] then return end
for _,n in ipairs(v) do if n and (lk[n] or P.scanLocks[n] or qt[n]) then return end end
local owner=P.idle[id] or {}
P.idle[id]=owner
if owner.read and owner.read.done and owner.read.finished and os.epoch("utc")-owner.read.finished>P.interval() then owner.read=nil end
if not owner.read and os.epoch("utc")<(owner.due or 0) then return end
scheduled[id]=true
prepares[#prepares+1]=function()
local ok,ready,data=pcall(extras.collect,owner,function()
return P.read(v,true)
end)
if not ok then
if owner.last~=tostring(ready) then lg("Machine read: "..tostring(ready));owner.last=tostring(ready) end
owner.due=os.epoch("utc")+P.interval()
elseif ready then
owner.last=nil
owner.due=os.epoch("utc")+P.interval()
snapshots[id]=data
end
end
end
for id,o in pairs(qs) do
if not (o[10] or errors[o]) then
for i in pairs(o[7]) do
local j=o[2][i]
if j[5]==2 then
o[7][i]=nil
for _,d in ipairs(j[11] or {}) do
local x=o[2][d][4];x[i]=nil
if not next(x) and not o[2][d].offered and o[2][d][5]==0 then o[4][#o[4]+1]=d end
end
if j[6] and not j[6][5] then P.idle[P.id(j[6])]=nil end
end
end
if not o[14] then
P.wake(o)
local seen={}
for _,d in ipairs(o[4]) do
local j=o[2][d];local r=j[1]
if r[1][1]~="turtle" and not seen[r] then
seen[r]=true
for _,v in ipairs(available(r)) do probe(v) end
end
end
end
end
end
pj(prepares)
for id,o in pairs(qs) do
if o[10] or errors[o] then fin(id,o,false,o[14] or o[10] or errors[o]) else
local ok,er=pcall(function()
local i,blocked=1,{}
while not o[14] and not exp(o[15]) and i<=#o[4] do
local d=o[4][i];local j=o[2][d]
local blockKey=j.carry and j or j[1]
local blockedSizes=blocked[blockKey]
if not (blockedSizes and blockedSizes[j[12]]) then
for _,v in ipairs(available(j[1])) do
local snapshot=not v[5] and snapshots[P.id(v)] or nil
if clean(j,v,o[1],snapshot) then o[7][d]=true;start(o,j,v);break end
end
end
if j[5]==0 and j[1][1][1]~="turtle" and P.follow(o,j,available(j[1])) then
o[7][d]=true;start(o,j,j.provider.head[6])
end
if j[5]==1 then table.remove(o[4],i)
else
if not blockedSizes then blockedSizes={};blocked[blockKey]=blockedSizes end
blockedSizes[j[12]]=true;i=i+1
end
end
o[16]=nil
if not o[14] and not next(o[7]) and #o[4]>0 then
local h,w={},{};for _,i in ipairs(o[4]) do for _,k in ipairs(o[2][i][1][1]) do if not h[k] then h[k]=true;w[#w+1]=k end end end
table.sort(w);o[16]=w
end
local nt=os.epoch("utc")
if not o[14] and o[3]>0 and not next(o[7]) and #o[4]>0 then
local occupied=false
for _,i in ipairs(o[4]) do
local r=o[2][i][1]
for _,v in ipairs(available(r)) do for _,n in ipairs(v) do if n and lk[n] then occupied=true end end end
if r[1][1]=="turtle" then
for n in pairs(ts) do if lk[n] then occupied=true end end
for _,n in ipairs(extras.grids) do if lk[n] then occupied=true end end
end
if occupied then break end
end
if occupied then o[13]=nil end;o[13]=o[13] or nt;if not P.waiting(o) and nt-o[13]>=(cf.idleTimeout or 10)*1000 then
local j=o[2][o[4][1]];local _,reason=extras.gridCount(j[1])
error(P.diagnose(j[1],o[1][j[2]][1],reason),0)
end
else o[13]=nil end
if o[3]>0 and not next(o[7]) and #o[4]==0 then error({"cycle","No runnable work"},0) end
if P.waiting(o) then o.gridSince=nt end
if not o[14] and (cf.orderTimeout or 3600)>0 and o[3]>0 and nt-(o.gridSince or o[6])>=(cf.orderTimeout or 3600)*1000 then error("Order timed out",0) end
end)
if not ok then fin(id,o,false,o[14] or er)
elseif o[14] and not next(o[7]) then fin(id,o,false,o[14])
elseif o[3]==0 then fin(id,o,true) end
end
end
end
ready()
admit()
local now=os.clock()
if (#nq==0 and #aq==0) or now>=(extras.backgroundDue or 0) then
do local ok,e=pcall(P.collectOutputs);if not ok then lg(e) end end
extras.backgroundDue=now+.5
for _,fn in ipairs({extras.ioTick,extras.stockTick}) do
local ok,e=pcall(fn);if not ok then pl=false;lg(e) end
end
end
extras.cycling=false
os.cancelTimer(ti);ti=os.startTimer(.05)
if #nq==0 and #aq==0 then
local nextTick=os.clock()+.05
repeat local e,x=os.pullEvent() until e=="schedule" or e=="timer" and x==ti or os.clock()>=nextTick
else
os.queueEvent("autocraft_continue");os.pullEvent("autocraft_continue")
end
end
end
local gr={1,2,3,5,6,7,9,10,11}
local dirty=false
P.results={};P.resultOrder={}
function P.oldScanHold(p)
local c=P.conditions[p]
return qt[p]=="machine" and c and c.legacy and not (p==tn or st[p] or ts[p] or isBox(p) or p==cf.buffer or extras.vanilla(p) or extras.outputOnly[p] or P.busy(p) or held(p) or P.reconnecting(p))
end
function P.recheckSample(p)
if not P.oldScanHold(p) then return false end
local probe={}
local ok=pcall(P.checkEndpoint,p,"machine",probe)
return ok and probe.occupied==true and P.oldScanHold(p)
end
function P.guardSample(v,before,ignore)
local guards={}
local needed=false
for i,n in ipairs(v) do if n then
local c=guards[n] or {scan=true,scanning=true}
guards[n]=c
if i<=2 then
c.inventory=true
if next(before[i]) then
c.items={}
for slot,x in pairs(before[i]) do c.items[tostring(slot)]={x.name,x.count,x.nbt} end
end
else
c.tank=true;c.fluids=before[i];c.ignore=next(ignore) and ignore or nil
end
if next(before[i]) or qt[n] then needed=true end
end end
if not needed then return end
for n in pairs(guards) do
assert(not qt[n] or qt[n]=="machine" and (P.conditions[n] or {}).legacy,"Hold changed on "..n)
end
local prev={}
for n,c in pairs(guards) do
prev[n]={P.conditions[n],qt[n]}
P.conditions[n]=c;qt[n]=nil
end
local ok,e=pcall(ioState.saveHolds,qt)
if not ok then
for n,old in pairs(prev) do P.conditions[n]=old[1];qt[n]=old[2] end
error(e,0)
end
for n in pairs(guards) do
P.checks[n]=nil;P.cleanSince[n]=nil;P.reasons[n]=nil;invalidate(n)
end
return guards
end
function P.marker(s,v,before,ignore)
local id=before and P.guardSample(v,before,ignore) or P.track(v)
if s and s.ports then s.dirty=id else dirty=id end
end
function P.unmark(s)
local localScan=not (s and s.ports)
local key
if localScan then key=dirty;dirty=false else key=s.dirty;s.dirty=false end
if type(key)=="table" then
local release=false
for n,c in pairs(key) do
c.scanning=nil
if not qt[n] then P.conditions[n]=nil;release=true end
end
if release then ioState.saveHolds(qt) end
elseif key==true then P.gridClear() else P.untrack(key) end
end
function P.releaseBox(s)
if s and P.boxOwner==s then P.boxOwner=nil end
end
function P.lockBox(s)
if not s then return end
while pl or P.delivering or P.boxOwner and P.boxOwner~=s do sleep(.05) end
P.boxOwner=s
end
function P.stopScan(s)
P.releaseBox(s)
for name in pairs(s.ports) do if P.scanLocks[name]==s then P.scanLocks[name]=nil end end
P.scans[s.id]=nil
if s.state=="error" or s.state=="cancelled" then
P.results[s.id]={id=s.id,owner=s.owner,state=s.state,message=s.message}
P.resultOrder[#P.resultOrder+1]=s.id
if #P.resultOrder>128 then P.results[table.remove(P.resultOrder,1)]=nil end
end
if not op then rg();rf();os.queueEvent("schedule") end
end
function P.emptyScanHold(key)
local v=P.active[key]
if not v then return end
for i,n in ipairs(v) do if n then
local c=P.conditions[n]
if not c or not c.scan then c={scan=true};P.conditions[n]=c end
if i<=2 then c.inventory=true else c.tank=true end
end end
end
function P.learn(s)
local ok,result=pcall(extras.train,s)
if s.dirty then
if s.mode~=3 then P.emptyScanHold(s.dirty) end
for name in pairs(s.ports) do P.isolate(name,ts[name] and "turtle" or "machine") end
local saved,e=pcall(ioState.saveHolds,qt)
if not saved then lg(e);ds.scan=true;rc=true
elseif s.dirty==true then extras.gridInFlight=nil
else P.unmark(s) end
end
P.releaseBox(s)
if not ok or s.cancel or not next(result) then
s.state=ok and "cancelled" or "error"
if not ok then s.message=tostring(result);lg(s.message) end
P.stopScan(s)
else
for n in pairs(s.ports) do if P.scanLocks[n]==s then P.scanLocks[n]=nil end end
s.result=result;s.state="confirm";s.lease=os.clock()+120
end
end
function P.addGroup(n,endpoints)
cf.machines=cf.machines or {};cf.machines[n]=cf.machines[n] or {}
local g=cf.machines[n]
for _,x in ipairs(g) do if textutils.serialiseJSON(x)==textutils.serialiseJSON(endpoints) then return end end
g[#g+1]=endpoints
end
local function scan(md,n,io,ff,stop,remote,device,slots,spareSlots,session)
local tn,turtle,gr=remote or tn,device or turtle,slots or gr
assert(turtle and not P.blocked() and (session or not next(qs) and not next(extras.writers)),"Scanner unavailable during transfers")
local ii,oo,fi,fo=table.unpack(io)
local r={ {},0,{}, {},0,1,1 }
local h,spare={},{}
local function item(k,s,a)
local x
for _,v in ipairs(r[3]) do if v[1]==k then x=v;break end end
if not x then x={k};r[3][#r[3]+1]=x end
x[#x+1]=s;x[#x+1]=a
end
local space,staging=reads(),0
local function dest(k,a,src,sl,lim)
local q={};lim=lim or 64
if src~=tn then for _,i in ipairs(spareSlots or {4,8,12,13,14,15,16}) do
local x=tn.."\0"..i
if not spare[x] and turtle.getItemCount(i)==0 then
local z=math.min(a,lim);spare[x]=true;q[#q+1]={src,sl,tn,i,z,k};a=a-z;if a==0 then return q end
end
end end
for _,n in ipairs(it) do if allow(n,k,true,src==tn) then space.inventory(n) end end
local storage=space.run(true)
for _,n in ipairs(it) do if allow(n,k,true,src==tn) and storage[n].list and storage[n].size then
local l=storage[n].list
for i=1,storage[n].size do
local x=n.."\0"..i
if not l[i] and not spare[x] then
local z=math.min(a,space.limit(n,i,math.max(1,staging,math.ceil(a/lim))),lim)
if z>0 then spare[x]=true;q[#q+1]={src,sl,n,i,z,k};a=a-z end
if a==0 then return q end
end
end
end end
assert(false,"No free item storage slots")
end
local function restore(p,errors)
for attempt=1,4 do
if #p==0 then return end
local results=mv(p,"restore");local retry={}
for i,x in ipairs(p) do
if results[i]==nil then errors[#errors+1]=results.errors[i]
elseif results[i]<x[5] then x[5]=x[5]-results[i];retry[#retry+1]=x end
end
if #retry==0 then return end
p=retry;if attempt<4 then sleep(.05) end
end
for _,x in ipairs(p) do errors[#errors+1]="Could not return "..x[5].." "..x[6] end
end
local out={}
if md==3 then
assert(not next(ff))
r[1]={"turtle"};r[5]=16;r[7]=64
local grid,initial={},{}
local checks={}
for s=1,16 do if turtle.getItemCount(s)>0 then checks[#checks+1]=function()initial[s]=turtle.getItemDetail(s,true) end end end
pj(checks)
for _,s in ipairs(gr) do
grid[s]=true;local x=initial[s]
if x then item(x.name,s,1);r[7]=math.min(r[7],x.maxCount or 1) end
end
assert(#r[3]>0,"Place a recipe in the 3x3 grid")
for s=1,16 do if not grid[s] and initial[s] then staging=staging+1 end end
for s=1,16 do
local x=initial[s]
if not grid[s] and x then
for _,v in ipairs(dest(x.name,x.count,tn,s,x.maxCount)) do
v.nbt=x.nbt;v.expectNBT=true;h[#h+1]=v
end
end
end
if stop() then return {} end
local selected=turtle.getSelectedSlot()
local function same(a,b)
return not a and not b or a and b and a.name==b.name and a.count==b.count and a.nbt==b.nbt
end
local function checkGrid()
if turtle.refresh then turtle.refresh() end
for i=1,16 do
assert(same(turtle.getItemDetail(i),grid[i] and initial[i] or nil),"Grid changed in slot "..i)
end
end
P.marker(nil,{tn,tn,false,false})
local ok,why=pcall(function()
mv(h);checkGrid()
if stop() then return end
turtle.select(16)
local valid,reason=turtle.craft(0)
assert(valid,reason or "No matching recipe. Check the 3x3 grid.")
if stop() then return end
checkGrid()
local made,err=turtle.craft(1);assert(made,err or "Craft failed")
local x=assert(turtle.getItemDetail(16,true),"Missing craft result in slot 16")
r[2]=x.count;r[6]=x.maxCount or 1;out[x.name]={r}
for _,slot in ipairs(gr) do
local before=initial[slot];local after=turtle.getItemDetail(slot)
if before and before.count>1 then
assert(after and after.name==before.name and after.nbt==before.nbt and after.count==before.count-1,
"Unexpected remainder in grid slot "..slot)
else assert(not after,"Recipe leaves an item in grid slot "..slot) end
end
end)
local failures={}
if initial[16] then
local cleared,reason=pcall(function()
local x=turtle.getItemDetail(16,true)
if not x then return end
if not next(out) then return end
turtle.select(16)
for _,s in ipairs(gr) do if turtle.getItemCount(s)==0 then
assert(turtle.transferTo(s,x.count));assert(turtle.getItemCount(16)==0);return
end end
mv(dest(x.name,x.count,tn,16,x.maxCount))
end)
if not cleared then failures[#failures+1]=tostring(reason) end
end
local stage,returns,amount=reads(),{},{}
for _,p in ipairs(h) do stage.add(p[3],"getItemDetail",p[4]) end
local data=stage.run(true)
for _,p in ipairs(h) do
local item=data[p[3]]["d"..p[4]]
if item then
local current=turtle.getItemDetail(p[2])
amount[p[2]]=(amount[p[2]] or 0)+item.count
if item.name~=p[6] or item.nbt~=p.nbt or item.count>p[5]
or current and (current.name~=p[6] or current.nbt~=p.nbt)
or amount[p[2]]+(current and current.count or 0)>initial[p[2]].count then
failures[#failures+1]="Staging changed in "..p[3].." slot "..p[4]
else
returns[#returns+1]={p[3],p[4],tn,p[2],item.count,p[6],expectNBT=true,nbt=p.nbt,checked=item}
end
end
end
restore(returns,failures)
turtle.select(selected)
for s=1,16 do if not grid[s] and (s~=16 or initial[s]) and not same(initial[s],turtle.getItemDetail(s)) then
failures[#failures+1]="Check turtle slot "..s
end end
if #failures>0 then error(table.concat(failures,"; "),0) end
if not (remote and extras.training and extras.training.fromBox) then P.unmark(nil) end
if not ok then error(why,0) end
if stop() then return {} end
return out
end
if md==1 then
assert(n)
ii=peripheral.hasType(n,"inventory") and n or false;oo=ii
local fluid=peripheral.hasType(n,"fluid_storage") and n or false
fi=fi or fluid;fo=fo or fluid
end
if session and session.noFluids then fi=false;fo=false end
n=md==2 and (ii or oo or fi or fo) or n;assert(n)
r[1]={(n:gsub("_%d+$",""))}
local endpoints={ii or false,oo or false,fi or false,fo or false}
for i,x in ipairs(endpoints) do if x then
local adopted=qt[x]=="machine" and (session and session.adopt and session.adopt[x] or not session and (x==ii or x==fi) and P.recheckSample(x))
assert(not st[x] and not isBox(x) and (not qt[x] or adopted),"Machine I/O unavailable: "..x)
assert(peripheral.hasType(x,i<=2 and "inventory" or "fluid_storage"),x)
end end
if md==2 and not (session and session.registered) then assert(ii~=oo or not ii,"Item I/O must be separate") end
local pre=reads()
extras.machineReads(pre,endpoints,nil,true);pre.add(ii,"size")
if next(ff) then
assert(fi,"This machine has no fluid input")
for _,name in ipairs(sf) do
for k in pairs(ff) do if allow(name,"~"..k,false) then pre.add(name,"tanks");break end end
end
end
local grid,calls={},{}
for _,slot in ipairs(gr) do if turtle.getItemCount(slot)>0 then
calls[#calls+1]=function() grid[slot]=assert(turtle.getItemDetail(slot,true),"TBOX changed") end
end end
calls[#calls+1]=function() pre.run(true) end;pj(calls)
local data=pre.data
if ii then assert(data[ii].list and data[ii].size,"Cannot read item input "..ii) end
if oo then assert(data[oo].list,"Cannot read item output "..oo) end
if md==1 and ii and next(grid) and not next(ff) and fi==ii and fo==ii and not data[ii].fluids then
lg("Item-only scan: tanks() unavailable on "..ii)
fi,fo=false,false;endpoints[3],endpoints[4]=false,false
end
if fi then assert(data[fi].fluids,"Cannot read fluid input "..fi) end
if fo then assert(data[fo].fluids,"Cannot read fluid output "..fo) end
local before=P.copy({ii and data[ii].list or {},oo and data[oo].list or {},
fi and data[fi].fluids or {},fo and data[fo].fluids or {}})
local groups,staged={},{}
if next(grid) then
assert(ii,"This machine has no item input")
for i=1,data[ii].size do pre.add(ii,"getItemLimit",i) end
pre.run(true)
local map={}
for _,s in ipairs(gr) do
local x=grid[s]
if x then
local id=x.name.."\0"..(x.nbt or "")
local g=map[id]
if not g then
g={key=x.name,nbt=x.nbt,limit=x.maxCount or 64,left=0,
parts={},slots={},row={preferred={}}}
groups[#groups+1]=g;map[id]=g
end
g.parts[#g.parts+1]={s,x.count};g.left=g.left+x.count
end
end
local model={v=endpoints,r=r,denied={},input={},output={}}
assert(P.pack(model,{before[1],size=data[ii].size,limit=data[ii]},groups),
"No room for the complete machine sample")
for _,g in ipairs(groups) do
local at=1
for _,target in ipairs(g.slots) do
local slot,left=target[1],target[2]
staged[slot]={name=g.key,nbt=g.nbt}
while left>0 do
local src=g.parts[at];local a=math.min(left,src[2])
h[#h+1]={tn,src[1],ii,slot,a,g.key,expectNBT=true,nbt=g.nbt}
src[2]=src[2]-a;left=left-a
if src[2]==0 then at=at+1 end
end
end
end
end
local keys={}
for key in pairs(ff) do keys[#keys+1]=key end;table.sort(keys)
for _,k in ipairs(keys) do
local left=ff[k]
assert(fi and pos(left) and left<=2147483647,"Check fluid input and mB amount")
for _,src in ipairs(sf) do
if allow(src,"~"..k,false) and not held(src) then
local z=math.min(left,(data[src].fluids or {})[k] or 0)
if z>0 then h[#h+1]={src,0,fi,0,z,k};left=left-z end
end
if left==0 then break end
end
assert(left==0,"Insufficient "..k.." in storage")
end
assert(#h>0,"No ingredients")
if stop() then return {} end
local ignore={}
if fi and fi==fo and not next(ff) then
for k in pairs(before[3]) do ignore[k]=true end
end
P.marker(session,endpoints,before,ignore)
local receipts=mv(h,"scan")
local transferred,added={},{}
local issue=receipts.error
for i,x in ipairs(h) do
local a=receipts[i] or 0
if a~=x[5] then issue=issue or "Machine refused part of "..x[6] end
if x[2]==0 then added[x[6]]=(added[x[6]] or 0)+a
else transferred[x[4]]=(transferred[x[4]] or 0)+a end
end
if not issue then P.releaseBox(session) end
local function observe()
local now={extras.snapshot(endpoints)}
local state={now=now,items={},fluids={},results={},used=false}
for s,count in pairs(transferred) do
local x=now[1][s]
local left=P.same(staged[s],x) and math.min(count,P.delta(before[1][s],x)) or 0
state.items[s]=left
if left<count then state.used=true end
end
for k,count in pairs(added) do
local left=math.min(count,math.max(0,(now[3][k] or 0)-(before[3][k] or 0)))
state.fluids[k]=left
if left<count then state.used=true end
end
local products=state.results
local detail=reads()
for s,x in pairs(now[2]) do
local delta=P.delta(before[2][s],x)-(ii==oo and (state.items[s] or 0) or 0)
if delta>0 and not keep(r,endpoints,oo,s) then
detail.add(oo,"getItemDetail",s)
products[#products+1]={x.name,delta,s,1}
end
end
local d=detail.run(true)
for _,p in ipairs(products) do
local x=d[oo]["d"..p[3]]
if x and P.same(now[2][p[3]],x) then p[4]=x.maxCount or 1 end
end
for name,a in pairs(now[4]) do
local delta=a-(before[4][name] or 0)-(fi==fo and (state.fluids[name] or 0) or 0)
if delta>0 and not ignore[name] and not (fi==fo and ff[name]) then products[#products+1]={"~"..name,delta,0,1} end
end
table.sort(products,function(a,b)
if (a[3]==0)~=(b[3]==0) then return b[3]==0 end
return a[3]==b[3] and a[1]<b[1] or a[3]<b[3]
end)
return state
end
local state
local ok,why=pcall(function()
local previous,emptySince
repeat
state=observe()
if stop() or issue then break end
if session and session.seconds and state.used and #state.results==0 then
local finished=true
for _,list in ipairs({state.items,state.fluids}) do for _,a in pairs(list) do if a>0 then finished=false end end end
if finished then
emptySince=emptySince or os.epoch("utc")
if os.epoch("utc")-emptySince>=math.ceil(session.seconds*1000) then issue="Sample produced no output. Retry with a successful sample.";break end
else emptySince=nil end
end
if state.used and #state.results>0 then
local signature=textutils.serialiseJSON(state.results)
if signature==previous then break end
previous=signature
else previous=nil end
local deadline=os.epoch("utc")+P.interval()
repeat sleep(math.min(.2,math.max(.05,(deadline-os.epoch("utc"))/1000)))
until stop() or os.epoch("utc")>=deadline
until false
end)
if not ok then
issue=issue or tostring(why)
state=observe()
end
P.lockBox(session)
local refunds,errors={},{}
local items,fluids={},{}
for s,a in pairs(state.items) do items[s]=a end
for k,a in pairs(state.fluids) do fluids[k]=a end
for i=#h,1,-1 do
local x=h[i];local available=x[2]==0 and fluids or items
local key=x[2]==0 and x[6] or x[4]
local a=math.min(available[key] or 0,receipts[i] or 0)
if a>0 then
refunds[#refunds+1]={x[3],x[4],x[1],x[2],a,x[6],expectNBT=x.expectNBT,nbt=x.nbt}
available[key]=available[key]-a
end
end
restore(refunds,errors)
local transfers,liquids={},{}
local candidates=spareSlots or {4,8,12,13,14,15,16}
local function route(p)
local x=state.now[2][p[3]];local left=p[2]
local function place(name,slots)
local d=space.data[name]
if not d or not d.list or not d.size then return end
for pass=1,2 do
for i=1,slots and #slots or d.size do
local slot=slots and slots[i] or i
local old=d.list[slot]
local key=ky(name,slot,p[1])
if not (rs[key] or sp[key] or extras.writers[key] or extras.waiters[key] or extras.depotSlots[key])
and (pass==1 and P.same(x,old) or pass==2 and not old) then
local capacity=math.min(p[4],space.limit(name,slot,1))
local used=old and old.count or 0
local z=math.min(left,capacity-used)
if z>0 then
transfers[#transfers+1]={oo,p[3],name,slot,z,p[1],expectNBT=true,nbt=x.nbt}
d.list[slot]={name=x.name,count=used+z,nbt=x.nbt}
left=left-z
end
if left==0 then return end
end
end
end
end
place(tn,candidates)
if left>0 then
for _,name in ipairs(it) do if allow(name,x.name,true) then space.inventory(name) end end
space.run(true)
for _,name in ipairs(it) do if allow(name,x.name,true) then
place(name)
if left==0 then break end
end end
end
if left>0 then errors[#errors+1]="No storage for "..left.." "..x.name end
end
local fluidTargets=reads()
if #state.results>0 and state.used then
space.inventory(tn);space.run(true)
if space.data[tn].list then
local shadow={};for i,x in pairs(space.data[tn].list) do shadow[i]=x end
space.data[tn].list=shadow
end
for _,p in ipairs(state.results) do
if p[3]>0 then route(p)
else
local row={src=fo,name=p[1]:sub(2),left=p[2],targets={}}
liquids[#liquids+1]=row
for _,name in ipairs(ft) do if allow(name,p[1],true) and not held(name) then
fluidTargets.tank(name);row.targets[#row.targets+1]=name
end end
end
end
pj({function() restore(transfers,errors) end,function()
extras.fillFluids(liquids,fluidTargets.run(),math.huge)
end})
for _,row in ipairs(liquids) do if row.left>0 then
errors[#errors+1]="No storage for "..row.left.." mB "..row.name
end end
end
if #errors>0 then error(table.concat(errors,"; "),0) end
if receipts.unknown then error("Unconfirmed scan transfer: "..receipts.error,0) end
if state.used and #state.results==0 and issue=="Sample produced no output. Retry with a successful sample." then P.unmark(session);error(issue,0) end
if state.used and #state.results==0 then error("Ingredients consumed before a result was observed. Inspect "..n,0) end
P.unmark(session)
if issue and not stop() then error(issue,0) end
if stop() then return {} end
assert(state.used and #state.results>0,"No recipe detected")
local consumed={}
for slot,a in pairs(transferred) do
local used=a-state.items[slot]
if used>0 then consumed[#consumed+1]=slot end
end
table.sort(consumed)
for _,slot in ipairs(consumed) do item(staged[slot].name,slot,transferred[slot]-state.items[slot]) end
local consumedFluids={}
for k,a in pairs(added) do consumedFluids[k]=a-(state.fluids[k] or 0) end
if md==2 and fi and fi~=fo and not next(ff) then
for k,a in pairs(before[3]) do
local decrease=math.max(0,a-(state.now[3][k] or 0))
if decrease>0 then consumedFluids[k]=decrease end
end
end
for k,a in pairs(consumedFluids) do if a>0 then r[4][#r[4]+1]={k,a} end end
table.sort(r[4],function(a,b)return a[1]<b[1] end)
local ki,ko={},{}
local changed={}
for _,slot in ipairs(consumed) do changed[slot]=true end
for _,p in ipairs(state.results) do if p[3]>0 then changed[p[3]]=true end end
for s in pairs(before[1]) do if not staged[s] and not (ii==oo and changed[s]) then ki[#ki+1]=s end end
if ii==oo then for s in pairs(before[2]) do if not changed[s] then ko[#ko+1]=s end end end
table.sort(ki);table.sort(ko)
for i,x in ipairs(state.results) do
local v={r[1],x[2],r[3],r[4],x[3],x[4],64};local t={}
v[8]=t;v[9]={ki,ko}
if session and session.chance then
v[10]=false;v[11]=false;v[12]=session.secondary or session.seconds;v[13]=session.chance
if fo then v[14]=true end
local g=out[x[1]]
if g then g[1][2]=g[1][2]+x[2] else out[x[1]]={v} end
else
for z,y in ipairs(state.results) do if z~=i then t[#t+1]=y end end
out[x[1]]=out[x[1]] or {};out[x[1]][#out[x[1]]+1]=v
end
end
if md==2 or not n:match("_%d+$") or fi and fi~=ii or fo and fo~=oo then
if session then session.group={n,endpoints} else P.addGroup(n,endpoints) end
end
return out
end
local function scend(n,sel,io,ok)
if dirty then
if not ok then
if n==3 then ds.scan=true;rc=true
else
P.emptyScanHold(dirty)
for i,x in ipairs(io) do if x and (n==2 or i>=3) then qt[x]="machine" end end;if n==1 and sel then qt[sel]="machine" end
local a,b=pcall(ioState.saveHolds,qt);if not a then lg(b);ds.scan=true;rc=true end
end
end
if dirty==true and not ok then extras.gridInFlight=nil;dirty=false
elseif not P.blocked() then P.unmark(nil) end
end
end
local function context()
local get={busy=function()return extras.cycling end,st=function()return st end,ft=function()return ft end,rc=function()return rc end,op=function()return op end,pl=function()return pl end,dirty=function()return dirty end,cf=function()return cf end,qt=function()return qt end,db=function()return db end}
local set={refresh=function(v)extras.refresh=v end,db=function(v)db=v end,op=function(v)op=v end,dirty=function(v)dirty=v end,cf=function(v)cf=v end}
local ctx=setmetatable({canTrain=function()return not next(P.scans) and not next(qs) and #cq==0 and not next(lk) and not next(extras.writers) end,hasSample=function()return extras.hasSample() end,train=function(mode,sel,io,ff,stop)return extras.train({fromBox=true,mode=mode,sel=sel,io=io,ff=ff,id="local:"..os.epoch("utc"),lease=math.huge},stop) end,nm=nm,isBox=isBox,tm=tm,pj=pj,allow=allow,gr=gr,fl=fl,bk=bk,ds=ds,qs=qs,rg=rg,scan=scan,scend=scend,rid=rid,vd=vd,saveDB=saveDB,rf=rf},{__index=function(_,k)return get[k]() end,__newindex=function(_,k,v)set[k](v) end})
return ctx
end
function extras.center(box)
local size=pc(box,"size")
local width=cf.tboxWidth or (size==9 and 3 or size==25 and 5 or size==16 and 4 or 9)
assert(pos(width) and width>=3 and size%width==0 and size>=3*width,"TBOX needs a rectangular grid at least 3x3")
local first=math.floor((size/width-3)/2)*width+math.floor((width-3)/2)+1
local slots,used,spare={},{},{}
for row=0,2 do for col=0,2 do local i=first+row*width+col;slots[#slots+1]=i;used[i]=true end end
for i=1,size do if not used[i] then spare[#spare+1]=i end end
return slots,spare
end
function extras.hasSample()
local ok,result=pcall(function()
local box=cf.commandBox;if not box then return false end
local slots=extras.center(box);local items=pc(box,"list")
for _,slot in ipairs(slots) do if items[slot] then return true end end
return false
end)
return ok and result or false
end
function extras.sampleOutput(source,cells,spare)
for _,slot in ipairs(spare) do if not source[slot] then return slot end end
for _,slot in ipairs(cells) do if not source[slot] then return slot end end
for _,slot in ipairs(cells) do if source[slot].count==1 then return slot end end
end
function extras.sampleDevice()
if turtle and type(turtle.craft)=="function" and not P.status(tn) then
local empty=true;for i=1,16 do if turtle.getItemCount(i)>0 then empty=false;break end end
if empty then return tn,false end
end
local names={}
for n,v in pairs(ts) do if extras.turtleReady(n,v) and not extras.special(n) and v.sample then names[#names+1]=n end end
table.sort(names)
for _,n in ipairs(names) do local ok,items=pcall(pc,n,"list");if ok and type(items)=="table" and not next(items) then return n,false end end
local count,_,grids=extras.gridCount({{"turtle"},1,{}})
if count>0 and not extras.gridInFlight and #extras.gridQ==0 then
for _,g in ipairs(grids) do if lk[g] then return end end
return grids[1],true,grids
end
end
function extras.device(s,n)
local device,selected,cache,rev={},1
local function action(op,a,b)
s.step=(s.step or 0)+1
local id=s.id..":"..s.step
local timer=os.startTimer(6)
m.transmit(1823,1822,{n,id,op,selected,a,b,os.epoch("utc")+5000})
cache=nil;invalidate(n)
while true do
local e,side,c,from,msg=os.pullEvent()
if e=="timer" and side==timer then error("Scanner did not reply. Check "..n.." before retrying.",0) end
if e=="modem_message" and c==1822 and from==1823 and type(msg)=="table" and msg[1]==n and msg[2]==id then
os.cancelTimer(timer);return msg[3],msg[4]
end
end
end
function device.refresh() cache=nil end
function device.getSelectedSlot() return selected end
function device.select(i) selected=i;return true end
function device.getItemDetail(i,full)
if full then return pc(n,"getItemDetail",i) end
if not cache or rev~=ioState.revision then cache=pc(n,"list");rev=ioState.revision end
return cache[i]
end
function device.getItemCount(i) local x=device.getItemDetail(i);return x and x.count or 0 end
function device.craft(count,expected) return action("craft",count,expected or cache) end
function device.transferTo(slot,count) return action("transfer",slot,count) end
return device
end
function extras.sampleGrid(s,box,grid,stop)
local relay,buffer=extras.relay,cf.buffer
local count,reason,grids=extras.gridCount({{"turtle"},1,{}},s)
assert(count>0 and grid,reason or "Connect a relay and configure an empty buffer, or connect an idle crafting turtle")
local cells,spare=extras.center(box)
local function inspect()
local data=extras.gridSnapshot(relay,buffer,grids,box)
for _,n in ipairs(grids) do if n~=grid then assert(not next(data[n].list),"Clear "..n) end end
return data[box].list,data[grid].list,data[buffer].list
end
extras.power(relay,false);sleep(.25)
local source,existing,old=extras.gridSettle(inspect,nil,stop)
assert(not next(existing) and not next(old),"Empty the crafter and shared buffer first")
local stage,pattern,inputs={}, {}, {}
local out,limit=extras.sampleOutput(source,cells,spare),64
for i,slot in ipairs(cells) do
local x=source[slot]
if x then
local v=assert(pc(box,"getItemDetail",slot));limit=math.min(limit,v.maxCount or 1)
local row=pattern[x.name]
if not row then row={x.name};pattern[x.name]=row;inputs[#inputs+1]=row end
row[#row+1]=gr[i];row[#row+1]=1
stage[#stage+1]={box,slot,grid,i,1,x.name,expectNBT=true,nbt=x.nbt}
end
end
assert(#stage>0,"Place ingredients in the middle 3x3 of the TBOX")
assert(out,"Free one TBOX slot for the output")
if stop() then return {} end
P.gridMark(relay,buffer,{grid})
if s and s.ports then s.dirty=true else dirty=true end
local function matches(actual)
local count=0;for _ in pairs(actual) do count=count+1 end
if count~=#stage then return false end
for _,x in ipairs(stage) do
local v=actual[x[4]]
if not v or v.name~=x[6] or v.nbt~=x.nbt or v.count~=1 then return false end
end
return true
end
local staged=mv(stage,"scan")
local actual,products
local ok,e=pcall(function()
assert(not staged.error,staged.error)
for i in ipairs(stage) do assert(staged[i]==1,"Crafter refused a sample ingredient") end
local _,items,before=extras.gridSettle(inspect,function(_,items,bufferItems)
return next(bufferItems) or matches(items)
end,stop)
assert(matches(items) and not next(before) and not stop(),"Grid changed before pulse")
assert(extras.gridConnected(relay,buffer,grids),"Crafter network changed before pulse")
extras.edge(relay)
_,actual,products=extras.gridSettle(inspect,function(_,items,output)
return next(output)~=nil and not next(items)
end,stop)
assert(next(products) or not matches(actual),"No result. Check pattern, slots and wiring.")
end)
if not ok then
local low=pcall(extras.power,relay,false)
local checked,clean=pcall(extras.undoGrid,stage,staged,buffer)
if low and checked and clean then
P.unmark(s)
if stop() then return {} end
end
error(e,0)
end
local slot,item=next(products)
assert(item and not next(products,slot) and not next(actual),"Ambiguous sample. Inspect crafter and buffer before recovery.")
local result=extras.gridSettle(function()
local detail=pc(buffer,"getItemDetail",slot)
assert(type(detail)=="table",buffer.." getItemDetail unavailable")
return detail
end,nil,stop)
assert(result.name==item.name and result.count==item.count and result.nbt==item.nbt,"Changed output")
mv({{buffer,slot,box,out,item.count,item.name,expectNBT=true,nbt=item.nbt,checked=result}})
local remaining=extras.gridSettle(function()return extras.gridList(buffer) end,function(items)return not next(items) end,stop)
assert(not next(remaining),"Inspect shared output buffer")
P.unmark(s)
if stop() then return {} end
return {[item.name]={{{"turtle"},item.count,inputs,{},16,result.maxCount or 1,limit}}}
end
function extras.sampleCraft(s,box,n,stop)
local slots,spare=extras.center(box)
local function inventory()
if n~=tn then return pc(n,"list") end
local items={};for i=1,16 do local v=turtle.getItemDetail(i);if v then items[i]=v end end;return items
end
local source=pc(box,"list")
assert(not next(inventory()),"Empty crafting turtle "..n)
local stage,original,pattern,inputs,limit={},{},{},{},64
for i,slot in ipairs(slots) do
local x=source[slot]
if x then
local v=assert(pc(box,"getItemDetail",slot));assert(v.name==x.name and v.nbt==x.nbt and v.count==x.count,"TBOX changed")
limit=math.min(limit,v.maxCount or 1)
local row=pattern[x.name];if not row then row={x.name};pattern[x.name]=row;inputs[#inputs+1]=row end
row[#row+1]=gr[i];row[#row+1]=1
stage[#stage+1]={box,slot,n,gr[i],1,x.name,expectNBT=true,nbt=x.nbt};original[gr[i]]=stage[#stage]
end
end
assert(#stage>0,"Place ingredients in the middle 3x3 of the TBOX")
local output=assert(extras.sampleOutput(source,slots,spare),"Free one TBOX slot for the craft output")
if stop() then return {} end
local function matches(items)
for slot,x in pairs(items) do local a=original[slot];if not a or x.name~=a[6] or x.nbt~=a.nbt or x.count~=1 then return false end end
for slot in pairs(original) do if not items[slot] then return false end end
return true
end
local function rollback(items)
local back={}
for slot,x in pairs(items) do
local a=assert(original[slot],"Unexpected turtle contents; inspect before recovery")
assert(x.name==a[6] and x.nbt==a.nbt and x.count==1,"Unexpected staged item")
back[#back+1]={n,slot,box,a[2],1,x.name,expectNBT=true,nbt=x.nbt}
end
mv(back);assert(not next(inventory()),"Check crafting turtle before recovery")
P.unmark(s)
end
local function craft(count,expected)
if n==tn then
assert(matches(inventory()),"Grid changed before craft")
local selected=turtle.getSelectedSlot();turtle.select(16)
local ok,a,b=pcall(turtle.craft,count);turtle.select(selected)
if not ok then error(a,0) end;return a,b
end
local device=extras.device(s,n)
device.select(16)
return device.craft(count,expected)
end
P.marker(s,{n,n,false,false})
local receipt=mv(stage,"scan");local actual=inventory()
if receipt.error then
local safe=not receipt.unknown
for slot in pairs(actual) do
local found=false
for i,x in ipairs(stage) do if x[4]==slot and receipt[i]==1 then found=true end end
if not found then safe=false end
end
if safe then rollback(actual) end
error(receipt.error,0)
end
if not matches(actual) or stop() then rollback(actual);if stop() then return {} end;error("Could not stage TBOX grid",0) end
local valid,reason=craft(0,actual)
actual=inventory();assert(matches(actual),"Grid changed during validation")
if not valid or stop() then rollback(actual);if stop() then return {} end;error(reason or "No matching recipe. Check the 3x3 grid.",0) end
local made,why=craft(1,actual);actual=inventory()
if not made and matches(actual) then rollback(actual);error(why or "Craft refused",0) end
assert(made,"Unconfirmed craft; inspect turtle before recovery")
local item=assert(actual[16],"Missing craft output in slot 16")
for slot in pairs(actual) do assert(slot==16,"Recipe leaves additional items; inspect turtle before recovery") end
local detail=assert(n==tn and turtle.getItemDetail(16,true) or pc(n,"getItemDetail",16))
assert(detail.name==item.name and detail.count==item.count and detail.nbt==item.nbt,"Craft output changed")
mv({{n,16,box,output,item.count,item.name,expectNBT=true,nbt=item.nbt}})
assert(not next(inventory()),"Check crafting turtle before recovery")
P.unmark(s)
if stop() then return {} end
return {[item.name]={{{"turtle"},item.count,inputs,{},16,detail.maxCount or 1,limit}}}
end
function extras.train(s,externalStop)
local function stop() return (externalStop and externalStop()) or s.cancel or os.clock()>s.lease end
if stop() then return {} end
if s.fromBox then
local box=assert(cf.commandBox,"Use peripheral set TBOX first")
if s.mode==3 then
local device,vanilla=s.sampleDevice,s.sampleVanilla
if not device then device,vanilla=extras.sampleDevice() end
assert(device,"Connect an idle crafting turtle or a vanilla crafter with relay and buffer")
if vanilla then return extras.sampleGrid(s,box,device,stop) end
return extras.sampleCraft(s,box,device,stop)
end
local slots,spare=extras.center(box)
return scan(s.mode,s.sel,s.io,s.ff,stop,box,extras.device(s,box),slots,spare,s.ports and s)
end
return scan(s.mode,s.sel,s.io,s.ff,stop,s.source,extras.device(s,s.source))
end
function extras.discard(s)
cf=s.saved;op=false;extras.training=nil;rg();rf();os.queueEvent("schedule")
end
function extras.scanStep()
for _,ticket in pairs(P.scans) do
if ticket.state=="pending" then
ticket.state="running"
ticket.worker=extras.backgroundTask(function() P.learn(ticket) end)
end
if ticket.worker and ticket.worker.done and ticket.worker.error then
ticket.state="error";ticket.message=tostring(ticket.worker.error)
lg(ticket.message);ds.scan=true;rc=true;P.stopScan(ticket)
elseif ticket.state=="confirm" and os.clock()>ticket.lease then
ticket.state="cancelled";P.stopScan(ticket)
end
end
local s=extras.training
if not s then return end
if s.state=="pending" then
s.state="running"
local ok,r=pcall(extras.train,s)
local cleaned,why=pcall(scend,s.mode,s.sel,s.io,ok)
if not cleaned then ok=false;r=why;ds.scan=true;rc=true end
if not ok or s.cancel or not next(r) then
s.state=not ok and "error" or "cancelled";s.message=not ok and tostring(r) or nil
if s.message then lg(s.message) end
extras.scanResult=s;extras.discard(s);s.saved=nil
else s.result=r;s.state="confirm";s.lease=os.clock()+120 end
elseif s.state=="confirm" and os.clock()>s.lease then extras.discard(s) end
end
function extras.scanWorker()
while true do
extras.scanStep()
local timer=os.startTimer(1)
repeat local e,id=os.pullEvent() until e=="scan_ready" or e=="timer" and id==timer
os.cancelTimer(timer)
end
end
function extras.scanAPI(cmd,id,x,y,b,request,primary)
if cmd=="scan.info" then
local excluded={};for _,n in ipairs(peripheral.getNames()) do if st[n] or isBox(n) or qt[n] and not P.oldScanHold(n) or ts[n] or P.scanLocks[n] then excluded[n]=true end end
local totals={}
if id==true then
local q=reads();for _,n in ipairs(ft) do q.add(n,"tanks") end;local data=q.run(true)
for _,n in ipairs(ft) do for k,a in pairs(data[n].fluids or {}) do if allow(n,"~"..k,false) then totals[k]=(totals[k] or 0)+a end end end
end
local slots={}
if cf.commandBox then local ok,grid=pcall(extras.center,cf.commandBox);if ok then slots=grid end end
return true,{excluded=excluded,names=nm,fluids=totals,full=bk.full,missing=bk.missing,recovery=rc,tbox=cf.commandBox or "",tboxSlots=slots}
elseif cmd=="scan.rename" then
if op or pl or type(id)~="string" or not peripheral.isPresent(id) or type(x)~="string" or #x>128 then return false,{"invalid"} end
local old=nm[id];nm[id]=x~="" and x or nil
local ok,e=pcall(wr,"peripherals.json",nm)
if not ok then nm[id]=old;return false,{"invalid_or_write",tostring(e)} end
return true,{saved=true}
elseif cmd=="scan.begin" then
if type(id)=="table" then
if id.noFluids~=nil and type(id.noFluids)~="boolean" or id.noFluids and type(id.ff)=="table" and next(id.ff) then return false,{"invalid","Conflicting fluid inputs"} end
if id.chance~=nil or id.secondary~=nil or id.seconds~=nil then
if id.mode==3 or not validChance(id.chance) or type(id.secondary)~="boolean" then return false,{"invalid","Expected a processing machine, a percentage above 0 up to 100, and true or false"} end
if id.secondary and id.seconds~=nil or not id.secondary and not timedSeconds(id.seconds) then return false,{"invalid","Supply seconds only for false mode (minimum 0.05)"} end
end
if id.noFluids and type(id.io)=="table" then id.io={id.io[1] or false,id.io[2] or false,false,false} end
end
if type(id)=="table" and id.shell==true and type(id.ff)=="table" then
local ff,why=extras.shellFluids(id.ff);if not ff then return false,{"invalid",why} end;id.ff=ff
end
if op then return false,{"training","Local scanner is active"} end
if P.blocked() or bk.full or #bk.missing>0 then return false,{"recovery","Check recipe storage or recovery state"} end
if type(id)~="table" or not pos(id.mode) or id.mode>3 or type(id.io)~="table" or type(id.ff)~="table" then return false,{"invalid"} end
local fromBox=true
local n=cf.commandBox
if not n then return false,{"tbox_missing","Set the shared TBOX first"} end
local issue=P.status(n)
if issue then return false,issue end
if not n or not peripheral.hasType(n,"inventory") or tn==n or ts[n] or st[n] or qt[n] or extras.ioEndpoint(n) then return false,{"invalid","Check TBOX or scanner"} end
local selectors,selected
local adopt={}
local function preloaded(p)
if id.mode==3 or not p or qt[p]~="machine" then return false end
if adopt[p]==nil then adopt[p]=P.recheckSample(p) end
return adopt[p]
end
if id.shell==true then
if id.mode==1 and type(id.selectors)=="table" then
if #id.selectors<1 or #id.selectors>64 or not pcall(arr,id.selectors) then return false,{"invalid","Select 1-64 machine names or types"} end
local resolved={}
for _,key in ipairs(id.selectors) do
local k,e=extras.shellPeripheral(key,true);if not k then return false,{"invalid",e} end;resolved[#resolved+1]=k
end
id.selectors=resolved;id.sel=resolved[1]
elseif id.mode==2 then
for i=1,4 do if id.io[i] then
local k,e=extras.shellPeripheral(id.io[i]);if not k then return false,{"invalid",e} end
if P.status(k) and not (adopt[k] or (i==1 or i==3) and preloaded(k)) then return false,P.status(k) end
if not peripheral.hasType(k,i<=2 and "inventory" or "fluid_storage") then return false,{"invalid","Wrong endpoint type: "..k} end
id.io[i]=k
end end
end
end
if id.mode==1 and not id.selectors and type(id.sel)=="string" and not peripheral.isPresent(id.sel) then
id.selectors={id.sel}
end
if fromBox and id.mode==1 and id.selectors~=nil then
if type(id.selectors)~="table" or #id.selectors<1 or #id.selectors>64 then return false,{"invalid","Select 1-64 machine names or types"} end
local ok=pcall(arr,id.selectors);if not ok then return false,{"invalid","Expected an array of machine selectors"} end
rg();selectors={};local seen,unavailable={},{};local names=peripheral.getNames();table.sort(names)
local function eligible(p,retry)
return p~=n and p~=tn and not st[p] and not isBox(p) and (not qt[p] or retry and preloaded(p)) and not ts[p] and not lk[p] and not P.scanLocks[p]
and (peripheral.hasType(p,"inventory") or peripheral.hasType(p,"fluid_storage"))
and (not (id.noFluids or id.secondary) or peripheral.hasType(p,"inventory"))
and (not next(id.ff) or peripheral.hasType(p,"fluid_storage"))
end
for _,key in ipairs(id.selectors) do
if type(key)~="string" or not key:match("^[%w_.:/%-]+$") or key=="turtle" or seen[key] then return false,{"invalid","Invalid or duplicate machine selector"} end
seen[key]=true;selectors[#selectors+1]=key
local found
for pass=1,2 do
for _,p in ipairs(names) do
if mt(key,p,{p}) and eligible(p,pass==2) then
if not selected or (peripheral.hasType(p,"inventory")==peripheral.hasType(selected,"inventory") and (id.noFluids or peripheral.hasType(p,"fluid_storage")==peripheral.hasType(selected,"fluid_storage"))) then found=p;break end
end
end
if found or not next(qt) then break end
end
if not found then
local blocked={}
for _,p in ipairs(names) do if mt(key,p,{p}) then blocked[p]=true end end
for p in pairs(qt) do if mt(key,p,{p}) then blocked[p]=true end end
local issue=P.problem(blocked)
if issue then
for name in pairs(blocked) do unavailable[name]=true end
else
local hint=""
for _,p in ipairs(names) do
if eligible(p) and p:gsub("_%d+$",""):match("[^:]+$")==key:gsub("_%d+$",""):match("[^:]+$") then
hint=". Check the name, for example "..p;break
end
end
return false,{"invalid","No compatible connected machine for "..key..hint}
end
end
selected=selected or found
end
if not selected then return false,P.problem(unavailable) or {"invalid","No compatible machine"} end
id.sel=selected
end
if id.mode==1 and type(id.sel)~="string" then return false,{"invalid","Select a machine"} end
local io={}
for i=1,4 do
local v=id.io[i] or false
if v and qt[v] and not (adopt[v] or (i==1 or i==3) and preloaded(v)) then return false,P.status(v) end
if v and (type(v)~="string" or v==n or v==tn or ts[v]) then return false,{"invalid","Machine endpoint"} end
io[i]=v
end
if id.sel and qt[id.sel] and not preloaded(id.sel) then return false,P.status(id.sel) end
if id.sel and (id.sel==n or id.sel==tn or ts[id.sel] or isBox(id.sel)) then return false,{"invalid","Scanner cannot be the machine"} end
for k,a in pairs(id.ff) do if type(k)~="string" or not k:match("^[%w_.%-]+:[%w_./%-]+$") or not pos(a) or a>2147483647 then return false,{"invalid","Fluid input (positive whole mB)"} end end
local s={owner=b,id=id.ticket or request,source=n,mode=id.mode,sel=id.sel,io=io,ff=id.ff,fromBox=fromBox,selectors=selectors,
state="pending",lease=os.clock()+30,registered=id.shell==true and id.exact==true,
chance=id.chance,secondary=id.secondary,seconds=id.seconds,noFluids=id.noFluids,adopt=adopt}
if s.secondary and not (s.mode==1 and peripheral.hasType(s.sel,"inventory") or s.mode==2 and s.io[2]) then return false,{"invalid","A failure item needs an item output"} end
if type(s.id)~="string" or #s.id>128 then return false,{"invalid"} end
if P.scans[s.id] then return false,{"invalid","Duplicate scan ticket"} end
s.ports={}
if id.mode==3 then
local device,vanilla,grids=extras.sampleDevice()
if not device then
local r={{"turtle"},1,{}}
local _,why=extras.gridCount(r)
return false,P.diagnose(r,"craft",why or "No idle crafting worker")
end
s.sampleDevice=device;s.sampleVanilla=vanilla
s.ports[device]=true
if vanilla then
for _,g in ipairs(grids) do s.ports[g]=true end
s.ports[cf.buffer]=true
end
else
if s.mode==1 then s.ports[s.sel]=true end
for i,x in ipairs(io) do if x and (s.mode==2 or i>=3) then s.ports[x]=true end end
if not next(s.ports) then return false,{"invalid","Select a machine endpoint"} end
for name in pairs(s.ports) do
if st[name] or isBox(name) then return false,{"reserved",name} end
if not qt[name] and not peripheral.isPresent(name) then return false,{"offline",name} end
end
end
local check={}
for name in pairs(s.ports) do
if not adopt[name] then check[name]=true
elseif not P.oldScanHold(name) then return false,P.status(name) or {"reserved",name} end
end
local issue=P.problem(check) or P.status(n)
if issue then return false,issue end
for name in pairs(s.ports) do P.scanLocks[name]=s end
P.scans[s.id]=s;P.boxOwner=s
rg();os.queueEvent("scan_ready")
return true,{id=s.id,machine=s.sel,selectors=selectors}
end
local s=P.scans[id] or extras.training
if not s or s.id~=id or s.owner~=b then
local prev=P.results[id] or extras.scanResult
if prev and prev.id==id and prev.owner==b then return true,{state=prev.state,message=prev.message} end
return false,{"expired","No matching scan session"}
end
if cmd=="scan.status" then
s.lease=os.clock()+(s.state=="confirm" and 120 or 30)
return true,{state=s.state,recipes=s.result}
elseif cmd=="scan.cancel" then
s.cancel=true
if s.state=="confirm" or s.state=="pending" then
s.state="cancelled"
if s.ports then P.stopScan(s) else extras.scanResult=s;extras.discard(s);s.result=nil;s.saved=nil end
end
return true,{state=s.state}
elseif cmd=="scan.finish" and s.state=="confirm" and type(x)=="boolean" then
if x and (s.chance or primary and s.mode~=3) then
local first=next(s.result)
if primary==nil and first and not next(s.result,first) then primary=first end
if type(primary)~="string" or not s.result[primary] then return false,{"invalid","Choose one observed primary output"} end
local chosen=s.result[primary][1]
if not s.chance then
for _,other in ipairs(chosen[8] or {}) do if other[1]==primary then chosen[2]=chosen[2]+other[2] end end
chosen[8]={}
end
s.result={[primary]={chosen}}
end
s.state="saving"
local ex=s.mode==1 and s.sel or s.mode==2 and (s.io[1] or s.io[2] or s.io[3] or s.io[4]) or nil
if s.ports then
local old=textutils.unserialiseJSON(textutils.serialiseJSON(cf),{parse_empty_array=false})
local ok,e=pcall(function()
if x then
if s.group then P.addGroup(table.unpack(s.group)) end
commitScan(context(),s.result,old,s.mode,ex,s.io,y==true,true,s.selectors)
end
end)
if not ok then cf=old;rg();rf() end
P.stopScan(s)
if not ok then return false,{"save",tostring(e)} end
return true,{saved=x}
end
local ok,e=pcall(commitScan,context(),s.result,s.saved,s.mode,ex,s.io,y==true,x,s.selectors)
extras.training=nil;op=false;os.queueEvent("schedule")
if not ok then extras.discard(s);return false,{"save",tostring(e)} end
return true,{saved=x}
end
return false,{"invalid","Scan is not ready"}
end
local function ui()
if turtle and (not term.isColor or term.isColor()) then return scannerUI(context()) end
if print then print("Autocrafting controller online as "..tn) end
while true do os.pullEvent("autocraft_console") end
end
function extras.watchdog()
local untilTime=os.clock()+.25
local timer=os.startTimer(.25)
while true do
local e=table.pack(os.pullEvent())
if e[1]=="timer" and e[2]==timer or os.clock()>=untilTime then
os.cancelTimer(timer);timer=os.startTimer(.25);untilTime=os.clock()+.25
if #cm>0 then os.queueEvent("transfer") end
if #extras.gridQ>0 then os.queueEvent("grid_ready") end
if #nq>0 or #aq>0 then os.queueEvent("schedule") end
end
for job in pairs(extras.readers) do
if not job.filter or job.filter==e[1] then extras.resumeReader(job,table.unpack(e,1,e.n)) end
end
end
end
function extras.capacityWorker()
while true do
local now=os.clock()
for n,v in pairs(extras.itemLimits) do if now-v.at>180 then extras.itemLimits[n]=nil end end
for n,v in pairs(ioState.limits) do if now>=v.untilTime then ioState.limits[n]=nil end end
for n,v in pairs(ioState.cool) do if now>=v then ioState.cool[n]=nil end end
for n,d in pairs(ioState.display) do
if now-math.max(d.list and d.list.at or 0,d.tanks and d.tanks.at or 0)>=.5 then invalidate(n) end
end
if not next(qs) or now>=(extras.capacityDue or 0) then
extras.capacityDue=now+5
local requests=extras.capacityRequests;extras.capacityRequests={}
if next(requests) then
local ok,e=pcall(extras.itemCapacity,requests);if not ok then lg(e) end
end
end
sleep(0.5)
end
end
function extras.recoverGrid()
if not fs.exists("grid-active.json") then return end
if P.blocked() or extras.gridInFlight then return end
local ok,why=pcall(function()
local j=textutils.unserialiseJSON(readBytes("grid-active.json"),{parse_empty_array=false})
assert(type(j)=="table" and type(j.grids)=="table" and #j.grids>0,"Unreadable grid marker")
local relay,buffer,grids=j.relay,j.buffer,j.grids
if relay and extras.relay~=relay and peripheral.isPresent(relay) then
extras.discover()
for i,n in ipairs(extras.relayOrder) do if n==relay then
table.insert(extras.relayOrder,1,table.remove(extras.relayOrder,i))
extras.relay=n;extras.gridLow=nil;extras.gridRevision=extras.gridRevision+1
cf.firstRelay=n;wr("network.json",cf);break
end end
end
assert(relay and extras.relay==relay and peripheral.isPresent(relay),"Recovery relay changed or disconnected")
extras.power(relay,false)
sleep(.25)
local function low()
for _,method in ipairs(peripheral.getMethods(relay) or {}) do
if method=="getOutput" then
for _,side in ipairs({"top","bottom","left","right","front","back"}) do assert(pc(relay,"getOutput",side)==false,"Recovery relay still powered") end
break
end
end
end
low()
local function snapshot()
assert(buffer and buffer==cf.buffer and peripheral.hasType(buffer,"inventory"),"Reconnect the original shared buffer")
local d={[buffer]={list=extras.gridList(buffer)}}
for _,n in ipairs(grids) do
assert(extras.vanilla(n) and peripheral.hasType(n,"inventory"),"Reconnect "..n)
d[n]={list=extras.gridList(n)}
end
return d
end
local d=snapshot()
local sources={buffer};for _,n in ipairs(grids) do sources[#sources+1]=n end
for _,n in ipairs(sources) do
assert(not (P.conditions[n] and P.conditions[n].manual),"Manual hold on "..n)
assert(not qt[n] or qt[n]=="machine" or qt[n]=="interrupted transfer","Inspect quarantine on "..n)
end
for _,n in ipairs(sources) do
while next(d[n].list) do
local moved=extras.importItems(n,{mode="blacklist",partition={}},true)
d=snapshot()
assert(moved>0 or not next(d[n].list),"No eligible storage space for recovery from "..n)
end
end
sleep(.25);low();d=snapshot()
for _,n in ipairs(sources) do assert(not next(d[n].list),"Recovery inventory still occupied: "..n) end
local clean={};for n,reason in pairs(qt) do clean[n]=reason end
for _,n in ipairs(sources) do
if not (P.conditions[n] and P.conditions[n].manual) and (qt[n]=="machine" or qt[n]=="interrupted transfer") then
clean[n]=nil;P.conditions[n]=nil
end
end
ioState.saveHolds(clean)
for _,n in ipairs(sources) do qt[n]=clean[n];invalidate(n) end
fs.delete("grid-active.json")
ds.gridRecovery=nil;extras.gridIssue=nil;extras.refresh=true;rc=P.blocked()
lg("Interrupted vanilla craft recovered to storage.")
end)
if not ok then
ds.gridRecovery=true
if extras.gridIssue~=tostring(why) then lg("Grid recovery waiting: "..tostring(why)) end
extras.gridIssue=tostring(why)
end
end
P.loadRequests()
P.recoverMachines()
P.review()
for n in pairs(P.awaiting) do if not P.active[n] then P.awaiting[n]=nil end end
local h={rx,loop,ui,extras.capacityWorker};h[#h+1]=extras.scanWorker;h[#h+1]=extras.gridWorker;h[#h+1]=extras.stockWorker;h[#h+1]=extras.watchdog;for i=1,math.min(32,math.max(1,cf.transferWorkers or 16)) do h[#h+1]=worker end
parallel.waitForAny(table.unpack(h))
end
local ok,e=pcall(run,...)
if powered then
local calls={}
for _,face in ipairs({"top","bottom","left","right","front","back"}) do
calls[#calls+1]=function()pcall(peripheral.call,powered,"setOutput",face,false) end
end
pcall(parallel.waitForAll,table.unpack(calls))
end
if not ok then lg(e) end
