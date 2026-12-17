
local api = require("api")
local tasks, storage, recipes = api.tasks, api.storage, api.recipes
local TBOX = ""
local textureSize = 24
local TEXTURE_URL = "https://raw.githubusercontent.com/insightfulhawk16-boop/item-textures/main/"
local TEXTURE_CACHE = "icons"
local LOCAL_TEXTURES = "icons-rebuilt"
local mouseBase = 0
local MAX_AMOUNT = 2147483647

local settingsFile="terminal-settings.json"
local app={tab="Stock",rules={},legacyStock={},peripherals={},config={},jobs={},active=0,commands={},netScroll=0,cfgScroll=0}
local function readSettings(path)
    local f=assert(fs.open(path,"r"))
    local ok,s=pcall(f.readAll);f.close();assert(ok and s)
    local v=textutils.unserialiseJSON(s,{parse_empty_array=false})
    assert(type(v)=="table")
    return v
end
local function saveSettings()
    local ok,e=pcall(function()
        local tmp,bak=settingsFile..".tmp",settingsFile..".bak"
        local s=textutils.serialiseJSON({TBOX=TBOX,MAX_AMOUNT=MAX_AMOUNT,autoStock=next(app.legacyStock) and app.legacyStock or nil})
        local f=assert(fs.open(tmp,"w"));local written,why=pcall(f.write,s);f.close();assert(written,why)
        readSettings(tmp)
        if fs.exists(settingsFile) then
            if fs.exists(bak) then fs.delete(bak) end
            fs.move(settingsFile,bak)
        end
        local done,err=pcall(fs.move,tmp,settingsFile)
        if not done then
            if fs.exists(bak) and not fs.exists(settingsFile) then pcall(fs.move,bak,settingsFile) end
            error(err,0)
        end
    end)
    return ok,e
end
do
    local ok,v
    for _,path in ipairs({settingsFile,settingsFile..".bak",settingsFile..".tmp"}) do
        if fs.exists(path) then
            ok,v=pcall(readSettings,path)
            if ok then
                if path~=settingsFile then
                    if fs.exists(settingsFile) then fs.delete(settingsFile) end
                    fs.move(path,settingsFile)
                end
                break
            end
        end
    end
    if ok and type(v)=="table" then
        if type(v.TBOX)=="string" then TBOX=v.TBOX end
        if type(v.MAX_AMOUNT)=="number" and v.MAX_AMOUNT>=1 and v.MAX_AMOUNT<=2147483647 and v.MAX_AMOUNT%1==0 then MAX_AMOUNT=v.MAX_AMOUNT end
        if type(v.autoStock)=="table" then for id,q in pairs(v.autoStock) do
            if type(id)=="string" and type(q)=="table" and type(q.amount)=="number" and q.amount>=1 and q.amount<=2147483647 and q.amount%1==0 and type(q.delay)=="number" and q.delay>=0 and q.delay<=86400 and q.delay%1==0 then app.legacyStock[id]={amount=q.amount,delay=q.delay,limit=MAX_AMOUNT} end
        end end
    end
end
local TEXTURE_BACKGROUND = 15
local textures, usedReserved = {}, {}
local floor, min, max = math.floor, math.min, math.max
local unpack = table.unpack or unpack
local draw = term.drawPixels
assert(type(draw)=="function" and type(term.setGraphicsMode)=="function","This terminal needs the graphics-mode extension (term.drawPixels / term.setGraphicsMode).")
term.setGraphicsMode(2)


local fontData=[=[3!!!!!!!!1"""""!"!3&&!!!!!!5++@+@++!5%?"/10%!52*)%#32!5%+%7.*7!1""!!!!!!3%#"""#%!3"#%%%#"!3&#&!!!!!5!%%@%%!!1!!!!!!""5!!!@!!!!1!!!!!!"!51))%##"!5/2:642/!5%'%%%%@!5/21-#2@!5/21-12/!59532@11!5@"0112/!5-#"022/!5@21)%%%!5/22/22/!5/22?1)'!1!!"!!!"!1!!"!!!""4)%#"#%)!5!!@!!@!!4"#%)%#"!5/21)%!%!6!?BNF^"?5/2@2222!50202220!5/2"""2/!50222220!5@"("""@!5@"(""""!5?":222/!522@2222!3(#####(!5111112/!52*(*222!5""""""@!52<62222!5246:222!5/22222/!5020""""!5/2222*7!50202222!5?"/112/!5@%%%%%%!5222222/!52222++%!522226<2!52+%+222!52+%%%%%!5@1)%#"@!3("""""(!5"##%))1!3(%%%%%(!5%+2!!!!!5!!!!!!!@2"#!!!!!!5!!/1?2?!5"".4220!5!!/2"2/!5117:22?!5!!/2@"?!4-#0####!5!!?22?105"".4222!1"!"""""!51!11122/4""*&$&*!2""""""#!5!!,6622!5!!02222!5!!/222/!5!!.420""5!!7:2?115!!.4"""!5!!?"/10!3##(###%!5!!2222?!5!!222+%!5!!2266?!5!!2+%+2!5!!222?105!!@)%#@!3%##"##%!1"""""""!3"##%##"!6G:!!!!!!]=]
local fontCache = {}
local function textWidth(value)
    local width = 0
    for i = 1, #value do
        local code = value:byte(i)
        if code < 32 or code > 126 then code = 63 end
        width = width + fontData:byte((code-32)*9+1)-47
    end
    return width
end
local function glyph(code, bg, fg)
    if code < 32 or code > 126 then code = 63 end
    local key = bg*256+fg
    local format = fontCache[key]
    if not format then format = {}; fontCache[key] = format end
    if format[code] then return format[code] end
    local offset = (code-32)*9+1
    local width = fontData:byte(offset)-48
    local rows = {}
    for y = 1,8 do
        local bits, row = fontData:byte(offset+y)-33, {}
        for x = 1,width do
            row[x] = string.char(bits%2 == 0 and bg or fg)
            bits = floor(bits/2)
        end
        row[width+1] = string.char(bg)
        rows[y] = table.concat(row)
    end
    format[code] = rows
    return rows
end
local function fill(x,y,w,h,color)
    local sw,sh = app.frameW,app.frameH
    if not sw then sw,sh=term.getSize(2) end
    local a,b,c,d = max(0,x),max(0,y),min(sw,x+w),min(sh,y+h)
    if a<c and b<d then draw(a,b,color,c-a,d-b) end
end
local function pixels(x,y,rows,limit)
    if #rows == 0 or #rows[1] == 0 then return end
    local sw,sh = app.frameW,app.frameH
    if not sw then sw,sh=term.getSize(2) end
    local a,b = max(0,x),max(0,y)
    local c,d = min(sw,x+#rows[1],limit or sw),min(sh,y+#rows)
    if a>=c or b>=d then return end
    if a==x and b==y and c==x+#rows[1] and d==y+#rows then
        draw(x,y,rows)
    else
        local clipped = {}
        for i=b-y+1,d-y do clipped[#clipped+1]=rows[i]:sub(a-x+1,c-x) end
        draw(a,b,clipped)
    end
end
local function text(x,y,value,bg,fg,width)
    if #value==0 then return end
    local parts,rows = {},{}
    local advance=0
    for i=1,#value do
        if width and advance>=width then break end
        local g=glyph(value:byte(i),bg,fg);parts[#parts+1]=g;advance=advance+#g[1]
    end
    if #parts==0 then return end
    for j=1,8 do
        local row={}
        for i=1,#parts do row[i]=parts[i][j] end
        rows[j]=table.concat(row)
    end
    pixels(x,y,rows,width and x+width)
end

local function centered(x,y,w,h,value,bg,fg)
    local left,right,top,bottom,offset=nil,nil,nil,nil,0
    for i=1,#value do
        local code=value:byte(i); if code<32 or code>126 then code=63 end
        local p=(code-32)*9+1; local gw=fontData:byte(p)-48
        for yy=0,7 do
            local bits=fontData:byte(p+yy+1)-33
            for xx=0,gw-1 do
                if floor(bits/2^xx)%2==1 then
                    left=min(left or offset+xx,offset+xx); right=max(right or offset+xx,offset+xx)
                    top=min(top or yy,yy); bottom=max(bottom or yy,yy)
                end
            end
        end
        offset=offset+gw+1
    end
    if left then
        text(x+floor((w-(right-left+1))/2)-left,y+floor((h-(bottom-top+1))/2)-top,value,bg,fg)
    end
end


local function loadTextures(...)
assert(textureSize==16 or textureSize==24 or textureSize==32,"Invalid textureSize")
local b,s,c,f,m=string.byte,string.sub,string.char,math.floor,math.min
local function u(d,p)local a,h=b(d,p,p+1) assert(h,"Truncated u16") return a+h*256 end
local function v(d,p)local a,h,i,j=b(d,p,p+3) assert(j,"Truncated u32") return a+h*256+i*65536+j*16777216 end
local t=os.clock()
local function y()if os.clock()-t>=0.1 then sleep(0) t=os.clock() end end
local function z(d)
assert(s(d,1,4)=="CCL1","Invalid CCL1")
local e,p,n,k,q,r=v(d,5),9,0,4096,{},""
assert(e<=16777216,"Texture chunk too large")
local function a(w)
n=n+#w assert(n<=e,"LZ4 overflow")
local i=1 while i<=#w do local l=m(k-#r,#w-i+1) r=r..s(w,i,i+l-1) i=i+l if #r==k then q[#q+1]=r r="" end end
end
local function h(i,l)
local w={} while l>0 do local j=i%k local x=m(l,k-j) w[#w+1]=s(q[f(i/k)+1] or r,j+1,j+x) i,l=i+x,l-x end return table.concat(w)
end
local function g(l)if l==15 then local x repeat x=assert(b(d,p),"Truncated LZ4") p=p+1 l=l+x until x~=255 end return l end
while p<=#d do
local x=b(d,p) p=p+1 local l=g(f(x/16)) assert(p+l-1<=#d,"Truncated literals") a(s(d,p,p+l-1)) p=p+l if p>#d then break end
local o=u(d,p) p=p+2 assert(o>0 and o<=n,"Invalid LZ4 offset") l=g(x%16)+4 assert(n+l<=e,"LZ4 overflow")
local w=h(n-o,m(o,l)) local j=f(l/#w) local i=l%#w local k2=math.max(1,f(k/#w))
while j>0 do local x2=m(j,k2) a(w:rep(x2)) j=j-x2 y() end
if i>0 then a(s(w,1,i)) end y()
end
assert(n==e,"Invalid LZ4 size") q[#q+1]=r return table.concat(q)
end
local force=(...)=="redownload"
local U=TEXTURE_URL..textureSize.."/"
local D,E={},{}
local F=TEXTURE_CACHE.."/"..textureSize
for _,n in ipairs(peripheral.getNames()) do
if peripheral.hasType(n,"drive") then
local p=disk.getMountPath(n)
local l=disk.getLabel(n)
if p and not fs.isReadOnly(p) then
if not l then
for _,k in ipairs(fs.list(p)) do
if k:match("^icons%-%d+%.cci$") then
disk.setLabel(n,"cc-icons-"..n)
l=disk.getLabel(n)
break
end
end
end
if l and l:match("^cc%-icons%-") then
D[#D+1]=p
elseif not l and #fs.list(p)==0 then
E[#E+1]={n,p}
end
end
end
end
local memoryOnly=#D==0 and #E==0
local function R(p)
local h=assert(fs.open(p,"rb"))
local ok,d=pcall(h.readAll)
h.close();assert(ok,d)
return d
end
local localRoot=fs.combine(LOCAL_TEXTURES,tostring(textureSize))
local useLocal=false
local function C(n,k)
if useLocal then
local a=fs.combine(localRoot,n)
if fs.exists(a) and not fs.isDir(a) and (not k or fs.getSize(a)==k) then return a end
return nil
end
for _,p in ipairs(D) do
local a=fs.combine(fs.combine(p,F),n)
if fs.exists(a) and not fs.isDir(a) and (not k or fs.getSize(a)==k) then return a end
end
end
local function Q(p)
local n=fs.getFreeSpace(p)
return n=="unlimited" and math.huge or n
end
local function W(n,d)
if memoryOnly then return end

for _,p in ipairs(D) do
local a=fs.combine(p,F)
if fs.exists(a) then
for _,file in ipairs(fs.list(a)) do
if (file==n or (file:sub(1,#n+5)==n..".part" and file:sub(#n+6):match("^%d+$"))) and not fs.isDir(fs.combine(a,file)) then
fs.delete(fs.combine(a,file))
end
end
end
end
local o,j=1,1
while o<=#d do
local p,q
for _,a in ipairs(D) do
local k=Q(a)
if k>1024 and (not q or k>q) then p,q=a,k end
end
if not p then
for i=#E,1,-1 do
local a=E[i]
if Q(a[2])>1024 then
disk.setLabel(a[1],"cc-icons-"..a[1])
D[#D+1]=a[2]
table.remove(E,i)
p,q=a[2],Q(a[2])
break
end
end
end
assert(p,"Insufficient total disk space: "..n)
local k=m(q-1024,#d-o+1)
local a=fs.combine(p,F)
fs.makeDir(a)
local filename=(o==1 and k==#d) and n or n..".part"..j
local h=assert(fs.open(fs.combine(a,filename),"wb"))
local ok,err=pcall(h.write,s(d,o,o+k-1))
h.close();assert(ok,err)
o,j=o+k,j+1
sleep(0)
end
end
local function J(n,k)
local p=C(n,k)
if p then return R(p) end
local a,j,l={},1,0
while true do
local p=C(n..".part"..j)
if not p then break end
local d=R(p)
a[j]=d
l=l+#d
j=j+1
end
if l>0 and (not k or l==k) then return table.concat(a) end
end
local function remote(n,k)
local h,e,failed=http.get(U..n,nil,true)
if not h and failed and failed.close then pcall(failed.close) end
assert(h,n..": "..tostring(e))
local ok,d=pcall(h.readAll)
h.close();assert(ok and type(d)=="string","Could not read "..n)
assert(not k or #d==k,"Incomplete download: "..n)
return d
end
local function V(M)
if type(M)~="table" or M.format~="CCI2" or M.size~=textureSize or type(M.chunks)~="table" or #M.chunks==0 or type(M.palette)~="table" or #M.palette~=240 then return false end
for _,p in ipairs(M.palette) do if type(p)~="number" or p%1~=0 or p<0 or p>16777215 then return false end end
local seen={}
for _,k in ipairs(M.chunks) do
if type(k)~="table" or type(k.file)~="string" or not k.file:match("^icons%-%d+%.cci$") or seen[k.file] or type(k.bytes)~="number" or k.bytes>16777216 or k.bytes<9 or k.bytes%1~=0 then return false end
if k.adler32~=nil and (type(k.adler32)~="number" or k.adler32<0 or k.adler32>4294967295 or k.adler32%1~=0) then return false end
seen[k.file]=true
end
return true
end
local function parse(d)
if not d then return nil end
local ok,M=pcall(textutils.unserializeJSON,d)
if ok and V(M) then return M end
end
local function cacheFiles(fn)
for _,p in ipairs(D) do
local root=fs.combine(p,F)
if fs.exists(root) and fs.isDir(root) then
for _,n in ipairs(fs.list(root)) do
local path=fs.combine(root,n)
if not fs.isDir(path) and (n=="manifest.json" or n:match("^manifest%.json%.part%d+$") or n:match("^icons%-%d+%.cci$") or n:match("^icons%-%d+%.cci%.part%d+$")) then fn(p,path) end
end
end
end
end
local function validChunk(d,k)
if not d or #d~=k.bytes then return false end
if not k.adler32 then return true end
local a,h=1,0
for i=1,#d do
 a=(a+b(d,i))%65521;h=(h+a)%65521
 if i%8192==0 then y() end
end
return h*65536+a==k.adler32
end
local M,manifestData,refresh
if not force and (...)~="localtextures" then local ok,d=pcall(J,"manifest.json");if ok then M=parse(d) end end
if not M and not force and fs.exists(fs.combine(localRoot,"manifest.json")) then
useLocal=true
local ok,d=pcall(J,"manifest.json");if ok then M=parse(d) end
if not M then useLocal=false end
end
if (...)=="localtextures" then assert(useLocal and M,"Local texture pack not found") end
if not M then
manifestData=remote("manifest.json")
M=assert(parse(manifestData),"Invalid remote texture manifest")
local required=#manifestData
for _,k in ipairs(M.chunks) do required=required+k.bytes end
-- A cache write is optional. Leave valid cached files alone on a failed download.
local fits=0
for _,p in ipairs(D) do fits=fits+math.max(0,Q(p)-1024) end
for _,p in ipairs(E) do fits=fits+math.max(0,Q(p[2])-1024) end
if fits<required then
 local reclaim=0;cacheFiles(function(_,path)reclaim=reclaim+fs.getSize(path)end)
 if fits+reclaim<required then memoryOnly=true end
end
refresh=true
end
app.texturePalette=M.palette
for i=1,#M.palette do term.setPaletteColor(i+15,M.palette[i]) end
local function a(d)
assert(s(d,1,4)=="CCI2","Invalid CCI2")
local S=b(d,5)
assert(S==textureSize,"Invalid size")
local n=v(d,6)
local p=10+n*S*S
local k=v(d,p)
p=p+4
local q,keys={},{}
for i=1,k do
local l=u(d,p)
p=p+2
assert(p+l+3<=#d,"Truncated CCI2")
local h=s(d,p,p+l-1)
p=p+l
local j=v(d,p)
p=p+4
assert(j<n,"Invalid texture index")
if not q[j] then
local r={}
local o=10+j*S*S
for i=1,S do
r[i]=s(d,o,o+S-1) o=o+S

for col=1,S do local pixel=b(r[i],col) if pixel<16 then usedReserved[pixel]=true end end
end
q[j]=r
end
keys[h]=q[j]
y()
end
assert(p==#d+1,"Invalid CCI2 size")
for name,icon in pairs(keys) do textures[name]=icon end
end
local P=#M.chunks
for i=1,P do
local k=M.chunks[i]
local ok,err=pcall(function()
 local cached,d=pcall(J,k.file,k.bytes)
 cached=cached and validChunk(d,k)
 local sw,sh=term.getSize(2)
 local yy=((i-1)%math.max(1,math.floor(sh/9)))*9
 if yy==0 then term.clear() end
 local msg="["..i.."/"..P.."] "..(cached and not force and "Loading textures... " or memoryOnly and "Downloading to RAM... " or "Downloading textures... ")
 text(0,yy,msg,15,0,sw)
 local loaded=false
 if cached and not force then loaded=pcall(function()a(z(d))end) end
 if not loaded then
  assert(not useLocal,"Invalid local texture chunk")
  local got,bytes=pcall(remote,k.file,k.bytes)
  if not got and bytes=="Terminated" then error(bytes,0) end
  if got and validChunk(bytes,k) then
   a(z(bytes))
   if not pcall(W,k.file,bytes) then app.textureCacheError=true end
  elseif cached then a(z(d))
  else error("Missing texture chunk "..k.file,0) end
 end
 text(textWidth(msg),yy,"DONE",15,0)
end)
if not ok then
 if err=="Terminated" then error(err,0) end
 app.textureFailures=(app.textureFailures or 0)+1
end
sleep(0)
end
if refresh and not app.textureFailures and not app.textureCacheError then pcall(W,"manifest.json",manifestData) end
setmetatable(textures,{__index=function(t,k)if type(k)=="string" and not k:find(":",1,true) then return rawget(t,"minecraft:"..k) end end})
term.clear()
end
do
    local ok,err=pcall(loadTextures,...)
    if not ok then
        if err=="Terminated" then error(err,0) end
        app.textureFailures=(app.textureFailures or 0)+1
        term.clear()
    end
end




local freeColors = {}
for i=1,14 do if not usedReserved[i] then freeColors[#freeColors+1]=i end end
local function uiColor(rgb,fallback)
    local i=table.remove(freeColors,1)
    if not i then return fallback end
    term.setPaletteColor(i,rgb)
    return i
end
local C={white=0,black=15}
C.panel=uiColor(0xC6C6C6,8)
C.light=uiColor(0xEEEEEE,0)
C.dark=uiColor(0x363636,7)
C.button=uiColor(0x777777,7)
C.buttonLight=uiColor(0xAAAAAA,8)
C.buttonDark=uiColor(0x4A4A4A,15)
C.input=uiColor(0x969696,8)
C.selection=uiColor(0x403BD3,11)
C.search=uiColor(0xD4D9DE,8)
C.pressed=uiColor(0x626262,7)
C.missing=uiColor(0xDEC0C0,14)
C.scheduled=uiColor(0xE5DFC6,C.search)
C.remove=uiColor(0xB65D5D,C.missing)
C.running=uiColor(0xBBDAB7,C.search)
app.meterPalette={}
for i,rgb in ipairs(app.texturePalette or {}) do
    app.meterPalette[#app.meterPalette+1]={i+15,floor(rgb/65536)%256,floor(rgb/256)%256,rgb%256}
end
app.texturePalette=nil
app.meterColors={}
app.meterColor=function(p)
    local stops={{0,75,215,90},{0.33,155,205,55},{0.50,235,215,55},{0.66,240,170,65},{0.80,235,110,70},{1,240,65,65}}
    p=max(0,min(1,p));local key=floor(p*100+0.5);if app.meterColors[key] then return app.meterColors[key] end;p=key/100;local a,b=stops[1],stops[2]
    for i=2,#stops do if p<=stops[i][1] then a,b=stops[i-1],stops[i];break end end
    local f=(p-a[1])/(b[1]-a[1]);local r,g,z=a[2]+(b[2]-a[2])*f,a[3]+(b[3]-a[3])*f,a[4]+(b[4]-a[4])*f
    local best,dist=p<0.33 and C.running or p<0.66 and C.scheduled or C.remove,math.huge
    for _,v in ipairs(app.meterPalette) do local d=(v[2]-r)^2+(v[3]-g)^2+(v[4]-z)^2;if d<dist then best,dist=v[1],d end end
    app.meterColors[key]=best;return best
end


local digits={
    ["0"]={7,5,5,5,7},["1"]={2,6,2,2,7},["2"]={7,1,7,4,7},
    ["3"]={7,1,7,1,7},["4"]={5,5,7,1,1},["5"]={7,4,7,1,7},
    ["6"]={7,4,7,5,7},["7"]={7,1,1,1,1},["8"]={7,5,7,5,7},
    ["9"]={7,5,7,1,7},K={5,5,6,5,5},M={5,7,7,5,5},
    G={7,4,5,5,7},T={7,2,2,2,2},P={7,5,7,4,4},E={7,4,6,4,7},["."]={0,0,0,0,1}
}
local units={"","K","M","G","T","P","E"}
local function compact(n)
    n=max(0,floor(n))
    if n<1000 then return tostring(n) end
    local i=1
    while n>=1000 and i<#units do n=n/1000; i=i+1 end
    if n<10 then return string.format("%.1f",floor(n*10)/10)..units[i] end
    return tostring(min(999,floor(n)))..units[i]
end
local function countedIcon(item)
    local label=item.count==0 and item.craftable and "+" or compact(item.count)
    local cacheLabel=label
    if item.countLabel==label then return item.countIcon end
    local rows={unpack(item.icon)}

    if label=="+" then
        local start=textureSize-5
        for y=1,5 do
            local row=rows[start+y]
            local parts={row:sub(1,start)}
            for x=1,5 do
                parts[#parts+1]=(x==3 or y==3) and string.char(C.white) or row:sub(start+x,start+x)
            end
            rows[start+y]=table.concat(parts)
        end
        item.countLabel,item.countIcon=label,rows
        return rows
    end
    local width=#label*4-1
    if width>textureSize then label=label:gsub("%.%d", ""); width=#label*4-1 end
    if width<=textureSize then
        local start=textureSize-width
        for y=1,5 do
            local row=rows[textureSize-5+y]
            local parts={row:sub(1,start)}
            for x=1,width do
                local offset=(x-1)%4
                local digit=digits[label:sub(floor((x-1)/4)+1,floor((x-1)/4)+1)]
                local on=offset<3 and floor(digit[y]/2^(2-offset))%2==1
                parts[#parts+1]=on and string.char(C.white) or row:sub(start+x,start+x)
            end
            rows[textureSize-5+y]=table.concat(parts)
        end
    end
    item.countLabel,item.countIcon=cacheLabel,rows
    return rows
end


local function newEditor(value)
    return {value=value or "",cursor=#(value or ""),selected=false,offset=0}
end
local function edit(ed,event,key,ctrl,accept,maxLength)
    local v,p=ed.value,ed.cursor
    if event=="char" or event=="paste" then
        local input=accept(tostring(key))
        if #input==0 then return false end
        if ed.selected then v,p="",0 end
        input=input:sub(1,max(0,maxLength-#v))
        ed.value=v:sub(1,p)..input..v:sub(p+1)
        ed.cursor=p+#input
        ed.selected=false
    elseif event=="key" then
        if ctrl and key==keys.a then ed.selected=true; ed.cursor=#v
        elseif key==keys.backspace or key==keys.delete then
            if ed.selected then ed.value,ed.cursor="",0
            elseif key==keys.backspace and p>0 then ed.value=v:sub(1,p-1)..v:sub(p+1); ed.cursor=p-1
            elseif key==keys.delete then ed.value=v:sub(1,p)..v:sub(p+2) end
            ed.selected=false
        elseif key==keys.left then ed.cursor=ed.selected and 0 or max(0,p-1); ed.selected=false
        elseif key==keys.right then ed.cursor=ed.selected and #v or min(#v,p+1); ed.selected=false
        elseif key==keys.home then ed.cursor=0; ed.selected=false
        elseif key==keys["end"] then ed.cursor=#v; ed.selected=false
        else return false end
    else return false end
    return true
end
local cursorWidth=textWidth("_")-1
local function visibleEditor(ed,width)
    local v=ed.value;local offset=min(ed.offset or 0,ed.cursor);local cursor=0
    local function charW(i) local b=v:byte(i);if not b or b<32 or b>126 then b=63 end;return fontData:byte((b-32)*9+1)-47 end
    for i=offset+1,ed.cursor do cursor=cursor+charW(i) end
    while offset<ed.cursor and cursor+cursorWidth>width do offset=offset+1;cursor=cursor-charW(offset) end
    while offset>0 and cursor+charW(offset)+cursorWidth<=width do cursor=cursor+charW(offset);offset=offset-1 end
    ed.offset=offset
    local last,total=offset,0
    while last<#v and total+charW(last+1)<=width do last=last+1;total=total+charW(last) end
    return v:sub(offset+1,last),cursor
end
local function drawEditor(ed,x,y,w,bg,fg,blink)
    fill(x,y,w,10,bg)
    local value,cursor=visibleEditor(ed,w)
    if ed.selected and #value>0 then
        fill(x,y,min(w,textWidth(value)),8,C.selection)
        text(x,y,value,C.selection,C.white,w)
    else text(x,y,value,bg,fg,w) end
    if blink then fill(x+min(max(0,w-cursorWidth),cursor),y+8,min(cursorWidth,w),1,fg) end
end
local function clickEditor(ed,x)
    local p=ed.offset or 0
    while p<#ed.value do
        local w=textWidth(ed.value:sub(p+1,p+1))
        if x<w/2 then break end
        x=x-w; p=p+1
    end
    ed.cursor,ed.selected=p,false
end


local search=newEditor("")
local sortMode,sortDescending="count",true
app.maxQueues=nil
local all,filtered,byName={},{},{}
local sortHoldTimer
local sw,sh,columns,gridHeight,gridWidth
local gridTop=48
local pitch=textureSize+2
local scroll,target,shownScroll=0,0,0
local gridDirty,headerDirty=true,true
local rowCache,lastRows={},{}
local shownItems={}
local blink=true
local status=""
app.pageNotices={};app.pageNoticeTimers={}
app.pageNotice=function(message,page)
    page=page or app.commandPage or app.tab
    local previous=app.pageNotices[page]
    if previous then os.cancelTimer(previous.timer);app.pageNoticeTimers[previous.timer]=nil end
    local timer=os.startTimer(2)
    app.pageNotices[page]={text=message,timer=timer}
    app.pageNoticeTimers[timer]=page
    headerDirty=true;os.queueEvent("inventory_redraw")
end
app.pageNoticeText=function(page)
    local notice=app.pageNotices[page]
    return notice and notice.text or nil
end
app.expirePageNotice=function(timer)
    local page=app.pageNoticeTimers[timer]
    if not page then return end
    app.pageNoticeTimers[timer]=nil
    if app.pageNotices[page] and app.pageNotices[page].timer==timer then app.pageNotices[page]=nil;headerDirty=true end
end
local storageStatus,recipeStatus="",""
local modal
local drawPage, drawTabs, drawStatus, pageEvent, statusEvent
app.netSearch=newEditor("")
local function normalize(s)
    return (s:lower():gsub("[_%s]+"," "):gsub("^%s+",""):gsub("%s+$",""))
end
-- One normalized, literal search for Stock and both filter pickers.
app.searchKey=function(id)
    local name=normalize(id:match("^[^:]+:(.*)$") or id)
    return name.." "..normalize(id),name
end
app.searchMatches=function(entry,query)
    return query=="" or entry.search:find(query,1,true)~=nil
end
app.searchInput=function(s) return (s:gsub("[^%w_ :%-%./]","")) end

local function maxScroll()
    return max(0,math.ceil(#filtered/columns)*pitch-gridHeight)
end
local function resetGrid()
    rowCache,lastRows={},{}
    gridDirty=true
end
local function layout()
    sw,sh=term.getSize(2)
    app.stockRailWidth=min(16,max(0,sw-textureSize))
    local remainder=sw%textureSize
    if remainder>=12 then app.stockRailWidth=min(app.stockRailWidth,remainder) end
    app.stockPressed=nil;app.stockOver=false
    columns=max(1,floor((sw-app.stockRailWidth)/textureSize))
    gridWidth=min(sw-app.stockRailWidth,columns*textureSize)
    gridHeight=max(0,sh-gridTop)
    target=min(target,maxScroll()); scroll=min(scroll,maxScroll())
    headerDirty=true; resetGrid()
end
local function refilter(reset)
    local query=normalize(search.value)
    local result={}
    for _,item in ipairs(all) do
        if app.searchMatches(item,query) then result[#result+1]=item end
    end
    filtered=result
    if reset then scroll,target=0,0 else target=min(target,maxScroll()); scroll=min(scroll,maxScroll()) end
    resetGrid(); headerDirty=true
end


-- Registry IDs are never rewritten for storage, recipes or filter commands.
-- The CCI archive also contains names such as create:wrench/item. These
-- identify alternate renders of an item, not an additional registry item.
app.assetIdentity=function(key)
    if key:sub(1,1)=="~" or key:match("^fluid:") then return nil end
    local category,body=key:match("^(model)/(.+)$")
    if not category then category,body=key:match("^(texture)/(.+)$") end
    if not category then body=key end
    local ns,path=body:match("^([^:/]+):(.+)$")
    if not ns and category then ns,path=body:match("^([^:/]+)/(.+)$") end
    if not ns then return nil end
    local name,suffix=path:match("^(.+)/([^/]+)$")
    if suffix=="item" or suffix=="block" then
        return ns..":"..name,category=="texture" and "texture" or "model",suffix
    end
    local folder,rest=path:match("^([^/]+)/(.+)$")
    if folder=="item" or folder=="items" then return ns..":"..rest,category or "asset","item" end
    if folder=="block" or folder=="blocks" then return ns..":"..rest,category or "asset","block" end
    if folder=="fluid" or folder=="fluids" then return ns..":"..rest,category or "asset","fluid" end
    if folder=="entity" or folder=="models" or folder=="gui" then return nil end
    if category=="model" then return ns..":"..path,category,"item" end
    if not category then return ns..":"..path,"registry","item" end
end
-- Only exact, same-namespace candidates. Do not guess from another mod's basename.
app.iconCandidates=function(id,kind)
    local assetId=id:find(":",1,true) and id or "minecraft:"..id
    local ns,path=assetId:match("^([^:]+):(.+)$")
    if not ns then return {id} end
    local keys,seen={},{}
    local function add(k) if not seen[k] then seen[k]=true;keys[#keys+1]=k end end
    local function model(medium)
        add(assetId.."/"..medium)
        add("model/"..assetId.."/"..medium)
        for _,folder in ipairs({medium,medium.."s"}) do
            add("model/"..ns..":"..folder.."/"..path)
            add("model/"..ns.."/"..folder.."/"..path)
        end
    end
    if kind==2 then
        add("~"..assetId);add("fluid:"..assetId)
        add("texture/"..ns..":fluid/"..path.."_still")
        add("texture/"..ns..":block/"..path.."_still")
        add("texture/"..ns..":fluid/"..path)
        add(assetId);add(id)
    else
        -- The explicit inventory render wins. Prefer the canonical archive
        -- image to a block-state model unless the canonical image is absent.
        model("item")
        add(assetId);add(id)
        model("block")
        add("model/"..assetId);add("model/"..ns.."/"..path)
        for _,folder in ipairs({"item","block","items","blocks"}) do
            add("texture/"..ns..":"..folder.."/"..path)
            add("texture/"..ns.."/"..folder.."/"..path)
            add(ns..":"..folder.."/"..path)
        end
    end
    return keys
end
app.resolveIcon=function(id,kind)
    local keys=app.iconCandidates(id,kind)
    -- A chest is an entity-rendered block, not a plank cube. The generator
    -- can fall back to its particle texture. Reject that known bad image if
    -- it is byte-identical to an oak-plank icon, even across archive chunks.
    local reject
    if kind~=2 and (id=="minecraft:chest" or id=="minecraft:trapped_chest" or id=="chest" or id=="trapped_chest") then
        reject={}
        for _,key in ipairs(app.iconCandidates("minecraft:oak_planks",1)) do
            local icon=rawget(textures,key)
            if icon then reject[table.concat(icon)]=true end
        end
    end
    for _,key in ipairs(keys) do
        local icon=rawget(textures,key)
        if icon and not (reject and reject[table.concat(icon)]) then return icon,key end
    end
end
local fallbackIcons=setmetatable({},{__mode="v"})
local function findIcon(id,kind)
    kind=kind or 1
    if kind==2 then id=id:gsub("^~","") end
    local key=kind..":"..id
    -- Archive data is immutable after startup. Cache the selected asset key,
    -- including misses, to avoid allocating candidate lists on every refresh.
    app.resolvedIconKeys=app.resolvedIconKeys or {}
    local resolved=app.resolvedIconKeys[key]
    if resolved==nil then
        local _,assetKey=app.resolveIcon(id,kind)
        resolved=assetKey or false;app.resolvedIconKeys[key]=resolved
    end
    if resolved then return rawget(textures,resolved) end
    if fallbackIcons[key] then return fallbackIcons[key] end
    local rows={}
    for y=1,textureSize do rows[y]=string.rep(string.char(C.black),textureSize) end
    local name=id:match("^[^:]+:(.+)$") or id
    local at=1
    for line=1,max(1,floor((textureSize-5)/8)) do
        local part=""
        while at<=#name and textWidth(part..name:sub(at,at))<=textureSize do
            part=part..name:sub(at,at);at=at+1
        end
        if part~="" then
            local parts={}
            for i=1,#part do parts[i]=glyph(part:byte(i),C.black,C.white) end
            for y=1,8 do
                local row={}
                for i=1,#parts do row[i]=parts[i][y] end
                local ink=table.concat(row)
                rows[(line-1)*8+y]=ink..string.rep(string.char(C.black),textureSize-#ink)
            end
        end
    end
    fallbackIcons[key]=rows
    return rows
end
-- Optional local diagnostic: terminal iconreport minecraft:chest create:wrench
-- The report records actual archive keys and pixel bytes for offline inspection.
if (...)=="iconreport" then
    local args={...}
    local f=assert(fs.open("icon-report.txt","w"))
    local function line(v) f.writeLine(v) end
    line("CCI icon report; size="..textureSize.."; load failures="..tostring(app.textureFailures or 0))
    if #args==1 then args={"iconreport","minecraft:chest","minecraft:trapped_chest","minecraft:oak_planks","create:wrench"} end
    for i=2,#args do
        local id=args[i]
        local _,selected=app.resolveIcon(id,1)
        line("\nID "..id.." selected="..tostring(selected or "<text fallback>"))
        local keys,seen=app.iconCandidates(id,1),{}
        for _,key in ipairs(keys) do seen[key]=true end
        -- Also include unrecognised variants, without using them for rendering.
        local extra={}
        local ns,path=id:match("^([^:]+):(.+)$")
        if ns then
            for key in pairs(textures) do
                if not seen[key] and key:find(ns,1,true) and key:find(path,1,true) then extra[#extra+1]=key end
            end
        end
        table.sort(extra)
        for _,key in ipairs(extra) do keys[#keys+1]=key end
        for _,key in ipairs(keys) do
            local icon=rawget(textures,key)
            if icon then
                line((key==selected and "* " or "  ")..key)
                local rows={}
                for y,row in ipairs(icon) do rows[y]=(row:gsub(".",function(c) return string.format("%02x",c:byte()) end)) end
                line(table.concat(rows,"/"))
            end
        end
    end
    f.close()
    term.setGraphicsMode(0);term.clear();term.setCursorPos(1,1)
    print("Wrote icon-report.txt")
    return
end
local function updateInventory(snapshot,recipeList,forceSort)
    local nextItems,nextMap={},{}
    local changed=false
    local idsChanged=false
    local craftable={}
    for _,r in pairs(recipeList or {}) do
        if type(r)=="table" and type(r.name)=="string" then craftable[r.name]=true end
    end
    local function add(id,count,kind)
        if type(id)~="string" or type(count)~="number" then return end
        local taskId=kind==2 and ("~"..id) or id
        local key=kind..":"..id
        if nextMap[key] then return end
        local icon=findIcon(id,kind)
        local canCraft=craftable[taskId]==true
        local old=byName[key]
        if not old then idsChanged=true end
        local item=old
        if not old or old.count~=count or old.icon~=icon or old.craftable~=canCraft then
            local searchKey,sortName=app.searchKey(id)
            item={id=id,taskId=taskId,count=count,icon=icon,kind=kind,craftable=canCraft,
                search=searchKey,sortName=sortName}
            changed=true
        end
        nextMap[key]=item; nextItems[#nextItems+1]=item
    end
    for kind,list in ipairs({snapshot.totalItems or {},snapshot.totalFluids or {}}) do
        for _,entry in pairs(list) do add(entry.name,entry.count,kind) end
    end
    for id in pairs(craftable) do
        local fluid=id:sub(1,1)=="~"
        add(fluid and id:sub(2) or id,0,fluid and 2 or 1)
    end
    if not forceSort and not changed and #nextItems==#all then return end
    if idsChanged or (not sortHoldTimer and #nextItems~=#all) then
        app.catalogRevision=(app.catalogRevision or 0)+1
    end
    if sortHoldTimer then


        local ordered,seen={},{}
        for _,old in ipairs(all) do
            local key=old.kind..":"..old.id
            local item=nextMap[key]
            if not item then
                item={id=old.id,taskId=old.taskId,count=0,icon=old.icon,kind=old.kind,craftable=false,search=old.search,sortName=old.sortName}
                nextMap[key]=item
            end
            ordered[#ordered+1]=item;seen[key]=true
        end
        for _,item in ipairs(nextItems) do
            if not seen[item.kind..":"..item.id] then ordered[#ordered+1]=item end
        end
        all,byName=ordered,nextMap;refilter(false);return
    end
    table.sort(nextItems,function(a,b)
        if sortMode=="count" and a.count~=b.count then
            if sortDescending then return a.count>b.count else return a.count<b.count end
        end
        if a.sortName~=b.sortName then
            if sortMode=="name" and sortDescending then return a.sortName>b.sortName end
            return a.sortName<b.sortName
        end
        if a.id==b.id then return a.kind<b.kind end
        if sortMode=="name" and sortDescending then return a.id>b.id end
        return a.id<b.id
    end)
    all,byName=nextItems,nextMap
    refilter(false)
end
local function drawHeader()
    fill(0,0,sw,min(gridTop,sh),C.black)
    local message=storageStatus~="" and storageStatus or recipeStatus~="" and recipeStatus or app.pageNoticeText("Stock") or status~="" and status or "Search items"
    drawTabs()
    text(2,19,message,C.black,C.white,max(0,sw-4))
    fill(0,32,sw,12,C.panel)
    drawEditor(search,3,33,max(0,sw-6),C.panel,C.black,blink)
    app.drawStockControls()
    headerDirty=false
end
local function rowStrip(row)
    if rowCache[row] then return rowCache[row] end
    local icons,rows={},{}
    for col=1,columns do
        local item=filtered[(row-1)*columns+col]
        if item then icons[col]=countedIcon(item) end
    end
    local empty=string.rep(string.char(C.black),textureSize)
    for y=1,textureSize do
        local parts={}
        for col=1,columns do parts[col]=icons[col] and icons[col][y] or empty end
        rows[y]=table.concat(parts)
    end
    rows[textureSize+1]=string.rep(string.char(C.black),columns*textureSize)
    rows[textureSize+2]=rows[textureSize+1]
    rowCache[row]=rows
    return rows
end
local function drawGrid()
    local position=floor(scroll)
    local nextRows,activeCache={},{}
    local first,last
    for y=1,gridHeight do
        local absolute=position+y-1
        local row=floor(absolute/pitch)+1
        local strip=rowStrip(row)
        activeCache[row]=strip
        local line=strip[absolute%pitch+1]
        nextRows[y]=line
        if line~=lastRows[y] then first=first or y; last=y end
    end
    if first then
        local changed={}
        for y=first,last do changed[#changed+1]=nextRows[y] end
        pixels(0,gridTop+first-1,changed)
    end
    if gridWidth<sw-app.stockRailWidth then fill(gridWidth,gridTop,sw-app.stockRailWidth-gridWidth,gridHeight,C.black) end
    lastRows,rowCache,shownItems,shownScroll=nextRows,activeCache,filtered,position
    gridDirty=false
end
local function redrawMain()
    headerDirty=true; resetGrid()
    if not modal then drawPage() end
end



local function dialogLayout(m)


    local w,h=min(174,sw-4),min(m.delayEditor and 124 or 105,sh-4)
    if w<145 or h<84 then return false end
    m.x,m.y,m.w,m.h=floor((sw-w)/2),floor((sh-h)/2),w,h
    local widths={22,28,32,38}
    local gap=min(6,floor((w-120-8)/3))
    local total=120+3*gap
    local left=m.x+floor((w-total)/2)
    local bh=min(20,floor((h-30-(m.delayEditor and 18 or 0))/3))
    local top=m.y+min(29,h-3*bh-10-(m.delayEditor and 18 or 0))
    local middle=top+bh+2
    local bottom=middle+bh+2
    m.buttons={}
    local function button(x,y,bw,bh,label,action)
        m.buttons[#m.buttons+1]={x=x,y=y,w=bw,h=bh,label=label,action=action}
    end
    local xs={left}
    for i=2,4 do xs[i]=xs[i-1]+widths[i-1]+gap end
    for i,step in ipairs({1,10,100,1000}) do
        button(xs[i],top,widths[i],bh,"+"..step,step)
        button(xs[i],bottom,widths[i],bh,"-"..step,-step)
    end
    m.icon=m.iconRows and {x=left+floor((widths[1]-bh)/2),y=middle,w=bh,h=bh} or nil
    local fieldX=m.icon and xs[2] or left
    m.field={x=fieldX,y=middle+floor((bh-12)/2),w=xs[3]+widths[3]-fieldX,h=12}
    button(xs[4],middle,widths[4],bh,m.confirmLabel or "Set","set")
    button(m.x+w-21,m.y+2,19,19,"X","cancel")
    m.footerY=bottom+bh+2
    if m.delayEditor then
        if h<108 then return false end
        m.delayField={x=m.x+w-60,y=m.footerY,w=52,h=12}
        m.footerY=m.footerY+14
    end
    return true
end
local function inside(r,x,y)
    return x>=r.x and x<r.x+r.w and y>=r.y and y<r.y+r.h
end
local function frame(x,y,w,h,bg)
    fill(x,y,w,h,C.black)
    fill(x+1,y+1,w-2,h-2,C.dark)
    fill(x+1,y+1,w-2,h-3,C.light)
    fill(x+2,y+2,w-4,h-4,bg)
end
local function drawButton(b,pressed)
    local x,y,w,h=b.x,b.y,b.w,b.h
    fill(x,y,w,h,C.black)
    fill(x+1,y+1,w-2,h-2,pressed and C.buttonLight or C.buttonDark)
    fill(x+1,y+1,w-2,h-3,pressed and C.buttonDark or C.buttonLight)
    local bg=pressed and C.pressed or C.button
    fill(x+2,y+2,w-4,h-4,bg)
    if b.label=="^" or b.label=="v" then
        local arrow={"  #  "," ### ","# # #","  #  ","  #  ","  #  "}
        local ox,oy=x+floor((w-5)/2),y+floor((h-6)/2)+(pressed and 1 or 0)
        for i=1,6 do local row=arrow[b.label=="^" and i or 7-i];for j=1,5 do if row:sub(j,j)=="#" then fill(ox+j-1,oy+i-1,1,1,C.white) end end end
    else centered(x+2,y+2+(pressed and 1 or 0),w-4,h-4,b.label,bg,C.white) end
end
app.drawStockControls=function()
    local width=app.stockRailWidth
    app.stockControls={}
    local x=sw-width
    fill(x,gridTop,width,gridHeight,C.black)
    if width<12 then return end
    local function control(y,label,action)
        local b={x=x+1,y=y,w=width-2,h=16,label=label,action=action}
        if y+b.h>sh then return end
        app.stockControls[#app.stockControls+1]=b
        local pressed=app.stockPressed==action and app.stockOver==true
        if action~="queues" or textWidth(label)<=b.w-4 then drawButton(b,pressed);return end
        local inner=b.w-4
        local value=label
        local perLine=max(1,floor(inner/3))
        if #value>perLine*2 then value=compact(app.maxQueues):gsub("%.%d","") end
        drawButton({x=b.x,y=b.y,w=b.w,h=b.h,label=""},pressed)
        local lines={value:sub(1,perLine)}
        if #value>perLine then lines[2]=value:sub(perLine+1) end
        local oy=b.y+floor((b.h-(#lines*6-1))/2)
        for i,line in ipairs(lines) do
            local stride=#line*4-1<=inner and 4 or 3
            local ox=b.x+floor((b.w-((#line-1)*stride+3))/2)
            for j=1,#line do
                local glyph=digits[line:sub(j,j)]
                if glyph then for yy=1,5 do for xx=0,2 do
                    if floor(glyph[yy]/2^(2-xx))%2==1 then fill(ox+(j-1)*stride+xx,oy+(i-1)*6+yy-1,1,1,C.white) end
                end end end
            end
        end
    end
    control(gridTop,sortDescending and "v" or "^","direction")
    control(gridTop+18,sortMode=="count" and "C" or "N","mode")
    local label=app.maxQueues and tostring(app.maxQueues) or "?"
    control(gridTop+36,label,"queues")
end
local function drawDialog()
    local m=modal
    if not m then return end
    fill(m.x+2,m.y+2,m.w,m.h,C.black)
    frame(m.x,m.y,m.w,m.h,C.panel)
    text(m.x+7,m.y+5,m.title,C.panel,C.black,m.w-29)
    for _,b in ipairs(m.buttons) do drawButton(b,m.pressed==b and m.over) end
    local r=m.icon
    if r and m.iconRows then
        fill(r.x,r.y,r.w,r.h,C.dark)
        fill(r.x+1,r.y+1,r.w-2,r.h-2,C.light)
        fill(r.x+2,r.y+2,r.w-4,r.h-4,C.input)

        local size=min(#m.iconRows,r.w-4,r.h-4)
        local small={}
        for y=1,size do
            local source=m.iconRows[floor((y-1)*#m.iconRows/size)+1]
            local row={}
            for x=1,size do
                local j=floor((x-1)*#source/size)+1
                local pixel=source:byte(j)
                row[x]=string.char(pixel==TEXTURE_BACKGROUND and C.input or pixel)
            end
            small[y]=table.concat(row)
        end
        pixels(r.x+floor((r.w-size)/2),r.y+floor((r.h-size)/2),small)
    end
    r=m.field
    fill(r.x,r.y,r.w,r.h,C.dark)
    fill(r.x+1,r.y+1,r.w-2,r.h-2,C.light)
    fill(r.x+2,r.y+2,r.w-4,r.h-4,C.input)
    drawEditor(m.editor,r.x+2,r.y+1,r.w-4,C.input,C.white,blink and not m.delayFocus)
    if m.delayEditor then
        local d=m.delayField
        text(m.x+7,d.y+2,"Delay (seconds):",C.panel,C.black,d.x-m.x-9)
        fill(d.x,d.y,d.w,d.h,C.dark);fill(d.x+1,d.y+1,d.w-2,d.h-2,C.input)
        drawEditor(m.delayEditor,d.x+2,d.y+1,d.w-4,C.input,C.white,blink and m.delayFocus)
    end
    if m.footerY+8<=m.y+m.h-2 then
        if m.error then text(m.x+7,m.footerY,m.error,C.panel,C.black,m.w-14) end
    end
end
local function openAmountDialog(options,onConfirm)
    assert(type(onConfirm)=="function","amount dialog needs a callback")
    if modal then return false end
    options=options or {}
    local low=options.minimum or (options.delay~=nil and 0 or 1);local high=options.maximum or MAX_AMOUNT
    local initial=max(low,min(high,floor(tonumber(options.initial) or 1)))
    local m={kind="amount",title=options.title or "Select Amount",iconRows=options.icon,
        editor=newEditor(tostring(initial)),onConfirm=onConfirm,confirmLabel=options.confirmLabel,minimum=low,maximum=high,onCancel=options.onCancel}
    if options.delay~=nil then m.delayEditor=newEditor(tostring(options.delay));m.delayFocus=false end
    m.editor.selected=true
    if not dialogLayout(m) then status="Screen too small for amount menu"; headerDirty=true; return false end
    modal=m; blink=true; drawDialog()
    return true
end
local function closeAmountDialog(confirm)
    local m=modal
    if not m then return end
    local amount=tonumber(m.editor.value)
    local delay=m.delayEditor and tonumber(m.delayEditor.value)
    if confirm and (not amount or amount<m.minimum or amount>m.maximum or amount~=floor(amount)) then
        m.error="Invalid amount"; drawDialog(); return
    end
    if confirm and m.delayEditor and (not delay or delay<0 or delay>86400 or delay~=floor(delay)) then m.error="Delay: 0-86400";drawDialog();return end
    modal=nil; blink=true; redrawMain()
    if confirm then m.onConfirm(amount,delay) elseif m.onCancel then m.onCancel() end
end
local speaker=peripheral.find("speaker")
app.clickSound=function()
    if not speaker then speaker=peripheral.find("speaker") end
    if speaker then local ok=pcall(speaker.playSound,"minecraft:ui.button.click",0.5,1);if not ok then speaker=nil end end
end
local function activate(b)
    app.clickSound()
    if b.action=="set" then closeAmountDialog(true)
    elseif b.action=="cancel" then closeAmountDialog(false)
    else
        local m=modal
        local amount=max(m.minimum,min(m.maximum,(tonumber(m.editor.value) or 0)+b.action))
        m.editor=newEditor(tostring(amount)); m.delayFocus=false; m.error=nil; blink=true; drawDialog()
    end
end
local function dialogEvent(event,a,b,c,ctrl)
    local m=modal
    if event=="key" and a==keys.escape then closeAmountDialog(false)
    elseif event=="key" and not b and (a==keys.enter or a==keys.numPadEnter) then closeAmountDialog(true)
    elseif event=="mouse_click" and a==1 then
        m.pressed=nil; m.over=false
        for _,button in ipairs(m.buttons) do
            if inside(button,b,c) then m.pressed=button; m.over=true; break end
        end
        if inside(m.field,b,c) then m.delayFocus=false;clickEditor(m.editor,b-m.field.x-2); blink=true end
        if m.delayField and inside(m.delayField,b,c) then m.delayFocus=true;clickEditor(m.delayEditor,b-m.delayField.x-2);blink=true end
        drawDialog()
    elseif event=="mouse_drag" and a==1 and m.pressed then
        m.over=inside(m.pressed,b,c); drawDialog()
    elseif event=="mouse_up" and a==1 then
        local button=m.pressed
        m.pressed=nil; m.over=false
        if button and inside(button,b,c) then activate(button) else drawDialog() end
    elseif event=="key" and a==keys.tab and m.delayEditor then m.delayFocus=not m.delayFocus;drawDialog()
    elseif edit(m.delayFocus and m.delayEditor or m.editor,event,a,ctrl,function(s) return (s:gsub(m.minimum<0 and not m.delayFocus and "[^%d%-]" or "%D","")) end,11) then
        m.error=nil; blink=true; drawDialog()
    end
end


local failures={}
local function describe(value)
    local lines,seen={},{}
    local function visit(v,prefix,depth)
        if type(v)~="table" then
            lines[#lines+1]=prefix..tostring(v)
        elseif seen[v] then lines[#lines+1]=prefix.."<cycle>"
        elseif depth>32 then lines[#lines+1]=prefix.."<depth limit>"
        else
            seen[v]=true
            lines[#lines+1]=prefix.."{"
            local keys={}; for k in pairs(v) do keys[#keys+1]=k end
            table.sort(keys,function(a,b)
                if type(a)=="number" and type(b)=="number" then return a<b end
                if type(a)~=type(b) then return type(a)<type(b) end
                return tostring(a)<tostring(b)
            end)
            for _,k in ipairs(keys) do visit(v[k],string.rep("  ",depth+1)..tostring(k)..": ",depth+1) end
            lines[#lines+1]=string.rep("  ",depth).."}"
            seen[v]=nil
        end
    end
    visit(value,"",0)
    return lines
end
local function itemName(id)
    if type(id)~="string" then return tostring(id or "Unknown item") end
    local n=id:gsub("^~",""):gsub("^fluid:",""):gsub("^[^:]+:",""):gsub("_"," ")
    return (n:gsub("%a[%w']*",function(w) return w:sub(1,1):upper()..w:sub(2) end))
end
local function readableFailure(value)
    local item,count,detail
    if type(value)=="table" and (value.detail~=nil or value.item~=nil) then
        item,count,detail=value.item,value.count,value.detail or value
    else detail=value end
    local lines={}
    if item then lines[#lines+1]="Requested: "..tostring(count or "?").." x "..itemName(item);lines[#lines+1]="" end
    local code=type(detail)=="table" and (detail[1] or detail.code) or detail
    local name=type(detail)=="table" and detail[2] or nil
    local extra=type(detail)=="table" and detail[3] or nil
    local function add(v) lines[#lines+1]=v end
    if code=="machines" then
        local names={};if type(extra)=="table" then for _,n in ipairs(extra) do names[#names+1]=tostring(n) end end
        if #names==1 and names[1]=="turtle" then
            add("No crafting turtle available.")
            add("Needed to craft: "..itemName(name))
            add("Check that a crafting turtle is online, connected, and not quarantined.")
        else
            add("No suitable crafting machine available.")
            add("Needed to craft: "..itemName(name))
            if #names>0 then add("Required machine: "..table.concat(names, " or ")) end
            add("Check machine connections and quarantine status.")
        end
    elseif code=="ingredients" or code=="recipe" then
        add("Missing ingredients or recipe.")
        add("Missing: "..tostring(extra or "?").." x "..itemName(name))
        add("Add the missing materials or register a recipe for this item.")
    elseif code=="fluid_capacity_unknown" then
        add("Fluid tank capacity is unknown for "..itemName(name)..".")
        if type(extra)=="table" then for _,n in ipairs(extra) do add(n) end end
        add("Provide an empty compatible storage tank, or optionally configure its capacity.")
    elseif code=="machine_capacity" then
        add("No matching machine can hold one batch of "..itemName(name)..".")
        add("Check encoded input/output slots and machine tank capacity.")
    elseif code=="fluid_storage_capacity" then
        add("Insufficient compatible fluid storage for "..itemName(name)..".")
        add("Additional capacity needed: "..tostring(extra).." mB.")
        if detail[4]=="both" then add("Intermediate fluid requires bidirectional storage.") end
    elseif code=="storage_capacity" then
        add("Insufficient item storage for "..itemName(name)..".")
        add("Additional space needed: "..tostring(extra).." items.")
    elseif code=="fluid_allocation_limit" then add("Fluid storage allocation search limit reached.")
    elseif code=="capacity" then
        add("Not enough storage or machine capacity for "..itemName(name)..".")
        if extra then add("Amount affected: "..tostring(extra)) end
    elseif code=="training" then add("Recipe training is active. Save or cancel it on the server, then try again.")
    elseif code=="recovery" then add("The crafting server requires recovery before it can accept tasks.")
    elseif code=="recipe_missing" then add("One or more recipe disks are missing. Reconnect them and try again.")
    elseif code=="recipe_storage" then add("The server could not read recipe storage.")
    elseif code=="queue_full" then add("The crafting queue is full. Wait for another task to finish.")
    elseif code=="plan_changed" then add("The materials or crafting outputs changed after confirmation. Open a new crafting plan to review the updated costs.")
    elseif code=="cycle" then add("Circular recipe dependency: "..itemName(name)..".")
    elseif code=="dependency_depth" or code=="planning_limit" then add("The recipe chain is too complex for the server's planning limit.")
    elseif code=="timeout" then add("The crafting server did not respond. Check the wired network and server.")
    elseif code=="busy" then add("The crafting server is busy. Try again.")
    elseif code=="cancelled" then add(name=="deadline" and "The task expired before completion." or "The task was cancelled.")
    elseif code=="invalid" then add("The crafting server rejected the request as invalid.")
    elseif code=="command" or code=="unknown" then add("Crafting preview is not available or the request was not found. Check that the server and API are updated.")
    elseif code=="execution" or code=="planning" then add(code=="execution" and "Crafting stopped during execution." or "The server could not build a crafting plan.");if name then add(tostring(name)) end
    else
        add("The server could not complete this request.")
        for _,line in ipairs(describe(detail)) do add(line) end
    end
    return lines
end
local function wrapLines(lines,width)
    local result={}
    for _,line in ipairs(lines) do
        for part in (line.."\n"):gmatch("(.-)\n") do
            if #part==0 then result[#result+1]="" end
            while #part>0 do
                local n=1
                while n<#part and textWidth(part:sub(1,n+1))<=width do n=n+1 end
                if n<#part then
                    local cut=part:sub(1,n):match("^.*()%s+")
                    if cut and cut>1 then n=cut-1 end
                end
                result[#result+1]=part:sub(1,n); part=part:sub(n+1):gsub("^ +","")
            end
        end
    end
    return result
end
local function failureLayout(m)
    local w,h=min(220,sw-4),min(146,sh-4)
    if w<36 or h<32 then return false end
    m.x,m.y,m.w,m.h=floor((sw-w)/2),floor((sh-h)/2),w,h
    m.lines=wrapLines(m.raw,w-17)
    m.visible=max(1,floor((h-24)/9))
    m.close={x=m.x+w-18,y=m.y+2,w=16,h=13,label="X",action="close"}
    m.scroll=max(0,min(m.scroll or 0,#m.lines-m.visible))
    return true
end
local function drawFailure(m)
    fill(m.x+2,m.y+2,m.w,m.h,C.black)
    frame(m.x,m.y,m.w,m.h,C.panel)
    text(m.x+5,m.y+5,"Task Failed",C.panel,C.black,m.w-26)
    drawButton(m.close,false)
    local x,y,w,h=m.x+5,m.y+18,m.w-10,m.h-22
    fill(x,y,w,h,C.black)
    for i=1,m.visible do
        local line=m.lines[m.scroll+i]
        if line then text(x+2,y+(i-1)*9,line,C.black,C.white,w-7) end
    end
    if #m.lines>m.visible then
        local thumb=max(2,floor(h*m.visible/#m.lines))
        fill(x+w-3,y,2,h,C.dark)
        fill(x+w-3,y+floor((h-thumb)*m.scroll/(#m.lines-m.visible)),2,thumb,C.buttonLight)
    end
end
local function showNextFailure()
    if #failures==0 or (modal and modal.kind~="failure") then return end
    local m=modal or {kind="failure",raw={},scroll=0}
    for _,lines in ipairs(failures) do
        if #m.raw>0 then m.raw[#m.raw+1]="" end
        for _,line in ipairs(lines) do m.raw[#m.raw+1]=line end
    end
    if failureLayout(m) then failures={};modal=m;drawFailure(m) end
end
local function failureEvent(event,a,b,c)
    local m=modal
    if (event=="key" and (a==keys.escape or a==keys.enter or a==keys.numPadEnter))
        or (event=="mouse_click" and a==1 and inside(m.close,b,c)) then

        if event=="mouse_click" then app.clickSound() end
        failures={};modal=nil;redrawMain();return
    end
    local delta
    if event=="mouse_scroll" then delta=a*3
    elseif event=="key" then
        if a==keys.up then delta=-1 elseif a==keys.down then delta=1
        elseif a==keys.pageUp then delta=-m.visible elseif a==keys.pageDown then delta=m.visible
        elseif a==keys.home then delta=-#m.lines elseif a==keys["end"] then delta=#m.lines end
    end
    if delta then m.scroll=max(0,min(m.scroll+delta,#m.lines-m.visible));drawFailure(m) end
end
local function reportFailure(value)
    if #failures>=64 then table.remove(failures,1) end
    failures[#failures+1]=readableFailure(value)
    status="Task Failed";headerDirty=true;os.queueEvent("inventory_failure")
end


local function planLines(entry)
    local lines={}
    if (entry.available or 0)>0 then lines[#lines+1]="Available: "..tostring(entry.available) end
    if (entry.craft or 0)>0 then lines[#lines+1]="To Craft: "..tostring(entry.craft) end
    if (entry.missing or 0)>0 then lines[#lines+1]="Missing: "..tostring(entry.missing) end
    return lines
end
local function planLayout(m)
    m.pressed=nil
    local w,h=sw-4,sh-4
    if w<100 or h<100 then return false end
    m.x,m.y,m.w,m.h=2,2,w,h
    m.rows=m.result and m.result.rows or {}
    m.hasGrid=m.result and #m.rows>0
    m.info=nil;m.infoVisible=0;m.warning=nil
    local detail=m.result and m.result.detail
    local code=type(detail)=="table" and detail[1] or detail


    if m.hasGrid and not m.result.ready then
        if m.result.diagnosticLimited then m.warning="Recipe expansion incomplete."
        elseif code=="machines" and type(detail[3])=="table" and #detail[3]==1 and detail[3][1]=="turtle" then m.warning="No crafting turtle available."
        elseif code=="machines" then m.warning="No suitable crafting machine."
        elseif code=="fluid_capacity_unknown" then m.warning="No known space - try an empty compatible tank."
        elseif code=="machine_capacity" then m.warning="Machine batch too large: "..itemName(detail[2])
        elseif code=="fluid_storage_capacity" then m.warning="Need "..tostring(detail[3]).." mB space: "..itemName(detail[2])
        elseif code=="storage_capacity" then m.warning="Need "..tostring(detail[3]).." item space: "..itemName(detail[2])
        elseif code=="fluid_allocation_limit" then m.warning="Fluid allocation search limit reached."
        elseif code=="capacity" then m.warning="Not enough machine/storage capacity: "..itemName(detail[2])
        elseif code=="cycle" or code=="dependency_depth" or code=="planning_limit" or m.result.diagnosticLimited then m.warning="Recipe expansion incomplete."
        elseif code~="ingredients" and code~="recipe" then m.warning="Cannot start this crafting plan."
        else
            local missing=false
            for _,r in ipairs(m.rows) do if (r.missing or 0)>0 then missing=true;break end end
            if not missing then m.warning="No executable recipe plan found." end
        end
    end
    m.warningLines=m.warning and wrapLines({m.warning},w-10) or {}
    local top=15+#m.warningLines*10
    m.grid={x=m.x+5,y=m.y+top,w=w-10,h=h-top-26}
    m.cols=max(1,min(3,floor((m.grid.w-5)/88)))
    m.cellW=floor((m.grid.w-5)/m.cols)
    m.cellH=max(textureSize+6,30)
    if m.hasGrid then
        for _,entry in ipairs(m.rows) do
            local lines=planLines(entry)
            local tw=m.cellW-textureSize-8
            local short=true
            for _,line in ipairs(lines) do if textWidth(line)>tw then short=false;break end end
            if short then m.cellH=max(m.cellH,#lines*9+4)
            else m.cellH=max(m.cellH,textureSize+7+#wrapLines(lines,m.cellW-6)*9) end
        end
    end
    if m.cellH>m.grid.h-2 then return false end
    m.visible=max(1,floor((m.grid.h-2)/m.cellH))
    m.cancel={x=m.x+5,y=m.y+h-19,w=42,h=15,label="Cancel"}
    m.start={x=m.x+w-47,y=m.y+h-19,w=42,h=15,label="Start"}
    if m.hasGrid then
        m.maxScroll=max(0,math.ceil(#m.rows/m.cols)-m.visible)
    else
        if m.result then m.info=wrapLines(readableFailure({detail=m.result.detail or {"planning","Invalid plan response"}}),m.grid.w-12)
        else m.info={"Calculating materials..."} end
        m.infoVisible=max(1,floor((m.grid.h-5)/9))
        m.maxScroll=max(0,#m.info-m.infoVisible)
    end
    m.scroll=max(0,min(m.scroll or 0,m.maxScroll))
    return true
end
local function planIcon(id,bg)
    local kind=id:sub(1,1)=="~" and 2 or 1
    local rows=findIcon(kind==2 and id:sub(2) or id,kind)
    local out={}
    for i,row in ipairs(rows) do out[i]=row:gsub(string.char(TEXTURE_BACKGROUND),string.char(bg)) end
    return out
end
local function drawPlan(m)
    fill(m.x+1,m.y+1,m.w,m.h,C.black)
    frame(m.x,m.y,m.w,m.h,C.panel)
    text(m.x+5,m.y+4,"Crafting Plan",C.panel,C.black,m.w-10)
    for i,line in ipairs(m.warningLines or {}) do text(m.x+5,m.y+14+(i-1)*10,line,C.panel,C.black,m.w-10) end
    local g=m.grid
    fill(g.x,g.y,g.w,g.h,C.dark)
    fill(g.x+1,g.y+1,g.w-2,g.h-2,C.light)
    fill(g.x+2,g.y+2,g.w-4,g.h-4,C.search)
    local ready=m.result and m.result.ready==true
    if m.hasGrid then
        for r=0,m.visible-1 do
            for c=0,m.cols-1 do
                local x,y=g.x+1+c*m.cellW,g.y+1+r*m.cellH
                local entry=m.rows[(m.scroll+r)*m.cols+c+1]
                local bg=entry and (entry.missing or 0)>0 and C.missing or C.search
                fill(x,y,m.cellW,m.cellH,C.buttonLight)
                fill(x+1,y+1,m.cellW-1,m.cellH-1,bg)
                if entry then
                    local ix=x+m.cellW-textureSize-3
                    local tw=ix-x-5
                    local lines=planLines(entry)
                    local short=true
                    for _,line in ipairs(lines) do if textWidth(line)>tw then short=false;break end end
                    if short then
                        pixels(ix,y+floor((m.cellH-textureSize)/2),planIcon(entry.name,bg))
                        for i,line in ipairs(lines) do text(x+3,y+floor((m.cellH-#lines*9)/2)+(i-1)*9,line,bg,C.black,tw) end
                    else
                        pixels(ix,y+2,planIcon(entry.name,bg))
                        local wrapped=wrapLines(lines,m.cellW-6)
                        for i,line in ipairs(wrapped) do text(x+3,y+textureSize+3+(i-1)*9,line,bg,C.black,m.cellW-6) end
                    end
                end
            end
        end
    else
        for i=1,m.infoVisible do
            local line=m.info[m.scroll+i]
            if line then text(g.x+4,g.y+3+(i-1)*9,line,C.search,C.black,g.w-10) end
        end
    end
    if m.maxScroll>0 then
        local visible=m.hasGrid and m.visible or m.infoVisible
        local h=g.h-4;local thumb=max(3,floor(h*visible/(visible+m.maxScroll)))
        fill(g.x+g.w-4,g.y+2,2,h,C.dark)
        fill(g.x+g.w-4,g.y+2+floor((h-thumb)*m.scroll/m.maxScroll),2,thumb,C.buttonLight)
    end
    drawButton(m.cancel,m.pressed==m.cancel)
    if ready then drawButton(m.start,m.pressed==m.start)
    else
        fill(m.start.x,m.start.y,m.start.w,m.start.h,C.black)
        fill(m.start.x+1,m.start.y+1,m.start.w-2,m.start.h-2,C.buttonDark)
        centered(m.start.x,m.start.y,m.start.w,m.start.h,"Start",C.buttonDark,C.buttonLight)
    end
end
local function closePlan(start)
    local m=modal
    if start and not (m.result and m.result.ready and type(m.result.token)=="string") then return end
    modal=nil;redrawMain()
    if start then m.onStart(m.result.token) end
end
local function planEvent(event,a,b,c)
    local m=modal
    if event=="key" and a==keys.escape then closePlan(false);return end
    if event=="key" and not b and (a==keys.enter or a==keys.numPadEnter) then closePlan(true);return end
    if event=="mouse_click" and a==1 then
        m.pressed=inside(m.cancel,b,c) and m.cancel or (m.result and m.result.ready and inside(m.start,b,c) and m.start or nil)
        drawPlan(m)
    elseif event=="mouse_up" and a==1 then
        local p=m.pressed;m.pressed=nil
        if p and inside(p,b,c) then app.clickSound();closePlan(p==m.start);return end
        drawPlan(m)
    else
        local delta
        if event=="mouse_scroll" then delta=a
        elseif event=="key" then
            if a==keys.up then delta=-1 elseif a==keys.down then delta=1
            elseif a==keys.pageUp then delta=-(m.hasGrid and m.visible or m.infoVisible)
            elseif a==keys.pageDown then delta=m.hasGrid and m.visible or m.infoVisible end
        end
        if delta then m.scroll=max(0,min(m.maxScroll,m.scroll+delta));drawPlan(m) end
    end
end

local submissions,tracked,previews,withdrawals={},{},{},{}
local refreshRequested=false
local sequence=0
local function queueSubmission(id,count,token)
    sequence=sequence+1
    local taskId=tostring(os.getComputerID())..":"..tostring(os.epoch("utc"))..":"..sequence
    submissions[#submissions+1]={id=id,count=count,taskId=taskId,token=token}
    status="Submitting "..count.."..."; headerDirty=true
    os.queueEvent("inventory_submit")
    return taskId
end
local function openCraftingPlan(id,count)
    local m={kind="plan",id=id,count=count,scroll=0,onStart=function(token) queueSubmission(id,count,token) end}
    if not planLayout(m) then status="Screen too small for crafting plan";headerDirty=true;return end
    modal=m;drawPlan(m)
    previews[#previews+1]=m;os.queueEvent("inventory_submit")
end
local function queueWithdrawal(item,amount)
    if item.kind~=1 then status="Only items can be sent to TBOX";headerDirty=true;return end
    if TBOX=="" then status="Set TBOX in Network or Config";headerDirty=true;return end
    if app.boxError then status="TBOX not registered: "..tostring(app.boxError);headerDirty=true;return end
    withdrawals[#withdrawals+1]={id=item.taskId,count=amount,dest=TBOX}
    status="Requesting "..amount.." x "..itemName(item.taskId);headerDirty=true
    os.queueEvent("inventory_submit")
    return true
end
local function onItemClick(button,item,shift)
    if button==1 or button==2 or button==3 then app.clickSound() end
    if shift and button==1 then
        if queueWithdrawal(item,64) then
            if sortHoldTimer then os.cancelTimer(sortHoldTimer) end
            sortHoldTimer=os.startTimer(1)
        end
    elseif button==1 then
        if item.kind~=1 then status="Only items can be sent to TBOX";headerDirty=true;return end
        openAmountDialog({initial=1,icon=item.icon,confirmLabel="req"},function(amount) queueWithdrawal(item,amount) end)
    elseif button==2 then
        app.openItemMenu(item)
    elseif button==3 then
        openAmountDialog({initial=1,icon=item.icon},function(amount)
            openCraftingPlan(item.taskId,amount)
        end)
    end
end

local function apiResult(fn,...)
    local ok,a,b=pcall(fn,...)
    if not ok then return false,a end
    if a==false then return false,b or a end
    if a==nil then return false,b or "No response" end
    if a==true then return true,b end
    return true,a
end
local function failedTask(v)
    return type(v)=="table" and (v.state==0 or v.status=="failed" or v.status=="cancelled")
end
local function completedTask(v)
    return type(v)=="table" and (v.state==2 or v.status=="completed")
end
local function finishTask(id,state,detail)
    local request=tracked[id]
    if not request then return end
    tracked[id]=nil
    refreshRequested=true
    if state==0 and not (type(detail)=="table" and detail[1]=="cancelled") then
        reportFailure({item=request.id,count=request.count,detail=detail or "No details returned"})
    elseif state==2 then

        status="";headerDirty=true;os.queueEvent("inventory_redraw")
    end
end
local function taskResult(id,v)
    if type(v)=="table" and v.id~=nil and v.id~=id then return false end
    if failedTask(v) then finishTask(id,0,v.detail or v);return true end
    if completedTask(v) then finishTask(id,2);return true end
    if type(v)=="table" and (v.state==1 or v.state==3 or v.state==4) then
        local request=tracked[id]
        if request then request.confirmed=true;request.misses=0 end
        return true
    end
    return false
end
local function errorCode(v)
    return type(v)=="table" and (v[1] or v.code) or v
end
local latestSnapshot,latestRecipes={},{}
local function refreshStorage()
    local ok,result=apiResult(storage.get)
    if ok and type(result)=="table" and type(result.totalItems)=="table" and type(result.totalFluids)=="table" then
        local wasTraining=storageStatus=="Recipe training - waiting"
        storageStatus="";latestSnapshot=result;app.itemUsage=result.itemUsage;app.stockAt=os.clock();app.incomplete=result.offline and next(result.offline)~=nil;os.queueEvent("inventory_storage")
        headerDirty=true
        return wasTraining
    else
        local code=errorCode(result)
        if code=="training" then storageStatus="Recipe training - waiting"
        else storageStatus="Storage: "..tostring(type(code)=="table" and "invalid response" or code or "invalid response") end
        headerDirty=true;os.queueEvent("inventory_redraw")
    end
end
local function refreshRecipes()
    local ok,result=apiResult(recipes.list)
    local valid=ok and type(result)=="table"
    if valid then
        for _,record in pairs(result) do
            if type(record)~="table" or type(record.name)~="string" then valid=false;break end
        end
    end
    if valid then
        latestRecipes=result;app.recipesAt=os.clock();recipeStatus="";os.queueEvent("inventory_storage")
    else
        local code=errorCode(result)
        app.recipesAt=nil;recipeStatus="Recipes: "..tostring(type(code)=="string" and code or "refresh failed")
        os.queueEvent("inventory_redraw")
    end
    headerDirty=true
end

local function command(name,args,after)
    app.commands[#app.commands+1]={name=name,args=args,after=after,page=app.commandPage or app.tab};os.queueEvent("inventory_submit")
end
local function resultStatus(ok,v)
    app.pageNotice(ok and "Configuration saved" or "Request failed: "..tostring(errorCode(v)))
end
app.stockControlActivate=function(action)
        local b={action=action}
        if b.action=="queues" then
            if app.queueSaving then return true end
            if not app.maxQueues then status="Waiting for queue limit";headerDirty=true;return true end
            openAmountDialog({title="Max Queues",initial=app.maxQueues,minimum=1,maximum=2147483647},function(n)
                app.queueSaving=true
                command("network.set",{"maxQueues",n},function(ok,v)
                    app.queueSaving=false
                    if ok then app.maxQueues=n;app.config.maxQueues=n end
                    resultStatus(ok,v)
                end)
            end)
        else
            if b.action=="direction" then sortDescending=not sortDescending
            elseif b.action=="mode" then sortMode=sortMode=="count" and "name" or "count" end
            if sortHoldTimer then os.cancelTimer(sortHoldTimer);sortHoldTimer=nil end
            updateInventory(latestSnapshot,latestRecipes,true)
            headerDirty=true
        end
        return true
end
app.stockControlEvent=function(event,x,y)
    local hit
    for _,b in ipairs(app.stockControls or {}) do if inside(b,x,y) then hit=b.action;break end end
    if event=="mouse_click" then
        app.stockPressed=hit;app.stockOver=hit~=nil
        if hit then app.drawStockControls();return true end
    elseif app.stockPressed then
        local action=app.stockPressed
        if event=="mouse_drag" then
            app.stockOver=hit==action;app.drawStockControls();return true
        elseif event=="mouse_up" then
            app.stockPressed=nil;app.stockOver=false;app.drawStockControls()
            if hit==action then
                app.clickSound()
                app.stockControlActivate(action)
            end
            return true
        end
    end
    return false
end
local function role(n,value)
    command("network.role",{n,value},function(ok,v)
        if ok and type(v)=="table" then
            TBOX=v.tbox or "";app.boxError=nil;app.pageNotice(saveSettings() and "Configuration saved" or "Could not save terminal settings")
            refreshRequested=true
        else resultStatus(ok,v) end
    end)
end
local function scrollbar(x,y,h,visible,total,offset)
    if h<1 or total<=visible then return end
    fill(x,y,3,h,C.buttonDark)
    local thumb=max(3,floor(h*visible/total))
    fill(x,y+floor((h-thumb)*offset/max(1,total-visible)),3,thumb,C.buttonLight)
end
drawTabs=function()
    app.tabs={};local x=1
    for _,name in ipairs({"Stock","Network","Config"}) do
        local w=textWidth(name)+8
        local b={x=x,y=1,w=w,h=15,label=name};app.tabs[#app.tabs+1]=b
        drawButton(b,app.tab==name);x=x+w+2
    end
    local b={x=sw-34,y=1,w=33,h=15,label=""};app.taskButton=b
    drawButton(b,false)
    local meter=app.itemUsage;local mw=b.x-x-3
    if meter and mw>=16 then
        local valid=(meter.unknown or 0)==0 and (meter.capacity or 0)>0
        local ratio=valid and min(1,meter.used/meter.capacity) or 0
        local label=tostring(meter.used).."/"..(valid and tostring(meter.capacity) or "?")
        if textWidth(label)>mw then label=compact(meter.used).."/"..(valid and compact(meter.capacity) or "?") end
        if textWidth(label)>mw and valid then label=tostring(floor(ratio*100)).."%" end
        if textWidth(label)<=mw then
            centered(x,1,mw,11,label,C.black,valid and app.meterColor(ratio) or C.white)
            fill(x,13,mw,2,C.dark)
            if valid then local row={};for i=1,floor(mw*ratio) do row[i]=string.char(app.meterColor((i-0.5)/mw)) end;local line=table.concat(row);if #line>0 then pixels(x,13,{line,line},x+mw) end end
        end
    end
    local hammer={"  ###  "," ####  ","#####  "," ###   ","  ##   "," ##    ","##     "}
    for y,line in ipairs(hammer) do for i=1,#line do if line:sub(i,i)=="#" then fill(b.x+3+i,b.y+3+y,1,1,C.white) end end end
    text(b.x+14,b.y+4,tostring(app.active),C.button,C.white,b.w-16)
end
local function showPageMessage()
    text(2,19,app.pageNoticeText(app.tab) or (app.tab=="Network" and "Configure peripherals" or "Configure settings"),C.black,C.white,sw-4)
end
local function filteredNetwork()
    local a={};local q=app.netSearch.value:lower()
    for _,n in ipairs(app.peripherals) do
        if type(n.id)=="string" and n.id:find(":",1,true) and (n.id:lower():find(q,1,true) or tostring(n.name):lower():find(q,1,true)) then a[#a+1]=n end
    end
    table.sort(a,function(x,y)local i,j=x.added or 0,y.added or 0;if i~=j then return i>j end;return x.id<y.id end)
    return a
end
local function configRows()
    local a={{key="MAX_AMOUNT",value=MAX_AMOUNT,localValue=true},{key="TBOX",value=TBOX,localValue=true}}
    local defaults={timeout=300,machineTimeout=300,workerTimeout=300,scanTimeout=300,orderTimeout=3600,idleTimeout=10,maxQueues=4,maxPending=128,limit=4096,transferWorkers=16,statusHistory=128,trace=false,itemContainers={},fluidContainers={},machines={},cap={},stack={},keep={},diskDrives={}}
    local values={};for k,v in pairs(defaults) do values[k]=v end;for k,v in pairs(app.config) do values[k]=v end
    local ks={};for k in pairs(values) do ks[#ks+1]=k end;table.sort(ks)
    for _,k in ipairs(ks) do a[#a+1]={key=k,value=values[k]} end
    return a
end
local function drawNetwork()
    fill(0,0,sw,sh,C.black);drawTabs();showPageMessage()
    fill(0,32,sw,12,C.panel);drawEditor(app.netSearch,3,33,sw-6,C.panel,C.black,blink)
    local rows=filteredNetwork();local widest=textWidth("Storage")+textWidth("Machine")+textWidth("TBOX")+textWidth("Partition")+textWidth("Import")+34;local height=sw<widest+76 and 26 or 16;local visible=max(1,floor((sh-gridTop)/height))
    app.netScroll=max(0,min(app.netScroll,#rows-visible));app.netHits={};app.netRows={}
    for i=1,visible do
        local n=rows[app.netScroll+i];local y=gridTop+(i-1)*height
        if n then
            local bg=i%2==0 and C.dark or C.black
            fill(0,y,sw-4,height,bg);app.netRows[#app.netRows+1]={x=0,y=y,w=sw-4,h=height,record=n}
            local storage=n.storage and TBOX~=n.id
            local buttons={{"Storage","storage"},{"Machine","machine"},{"TBOX","tbox"}}
            if storage then buttons[#buttons+1]={"Partition","partition"} elseif n.itemSupport or n.fluidSupport then buttons[#buttons+1]={"Import","import"} end
            local total=-1
            for _,v in ipairs(buttons) do v[3]=textWidth(v[1])+6;total=total+v[3]+1 end
            local x=max(1,sw-4-total)
            local narrow=height>16
            text(2,y+(narrow and 1 or 4),(n.quarantined and "! " or "")..(not n.storage and not n.excluded and TBOX~=n.id and (n.name~=n.id and n.name or itemName(n.id)) or n.id),bg,C.white,max(0,narrow and sw-8 or x-4))
            for _,v in ipairs(buttons) do
                local b={x=x,y=y+(narrow and 11 or 1),w=v[3],h=14,label=v[1],id=n.id,role=v[2]}
                local active=v[2]=="import" and n.importing or v[2]=="tbox" and TBOX==n.id or v[2]=="storage" and storage or v[2]=="machine" and not n.storage and not n.excluded and TBOX~=n.id
                drawButton(b,active);app.netHits[#app.netHits+1]=b;x=x+v[3]+1
            end
        end
    end
    scrollbar(sw-3,gridTop,max(1,sh-gridTop),visible,#rows,app.netScroll)
end
local function drawConfig()
    fill(0,0,sw,sh,C.black);drawTabs();showPageMessage()
    text(2,32,"Terminal / server configuration",C.black,C.white,sw-4)
    local rows=configRows();local visible=max(1,floor((sh-gridTop)/16));app.cfgScroll=max(0,min(app.cfgScroll,#rows-visible));app.cfgHits={}
    for i=1,visible do
        local row=rows[app.cfgScroll+i];local y=gridTop+(i-1)*16
        if row then
            local bg=i%2==0 and C.dark or C.black;fill(0,y,sw-4,16,bg)
            local value=type(row.value)=="table" and "[JSON]" or tostring(row.value)
            text(2,y+4,row.key..": "..value,bg,C.white,sw-43)
            local b={x=sw-38,y=y+1,w=32,h=14,label="Edit",row=row};drawButton(b,false);app.cfgHits[#app.cfgHits+1]=b
        end
    end
    scrollbar(sw-3,gridTop,max(1,sh-gridTop),visible,#rows,app.cfgScroll)
end
drawPage=function()
    if app.tab=="Stock" then drawHeader();drawGrid() elseif app.tab=="Network" then drawNetwork() else drawConfig() end
    headerDirty=false
end
app.drawSetting=function()
    local m=modal;local w,h=min(sw-4,240),min(sh-4,88)
    m.x,m.y,m.w,m.h=floor((sw-w)/2),floor((sh-h)/2),w,h
    frame(m.x,m.y,w,h,C.panel)
    text(m.x+5,m.y+5,"Edit "..m.row.key,C.panel,C.black,w-10)
    text(m.x+5,m.y+17,m.row.localValue and "Terminal setting" or "Server setting (JSON value)",C.panel,C.black,w-10)
    m.field={x=m.x+5,y=m.y+30,w=w-10,h=12};local f=m.field
    fill(f.x,f.y,f.w,f.h,C.input);drawEditor(m.editor,f.x+2,f.y+1,f.w-4,C.input,C.white,blink)
    if m.error then text(m.x+5,m.y+45,m.error,C.panel,C.black,w-10) end
    m.cancel={x=m.x+5,y=m.y+h-18,w=40,h=14,label="Cancel"};m.save={x=m.x+w-45,y=m.y+h-18,w=40,h=14,label="Save"}
    drawButton(m.cancel,false);drawButton(m.save,false)
end
local function openSetting(row)
    local value=row.localValue and tostring(row.value) or textutils.serialiseJSON(row.value)
    modal={kind="setting",row=row,editor=newEditor(value)};modal.editor.selected=true;app.drawSetting()
end
local function closeSetting(save)
    local m=modal
    if save then
        local k,v=m.row.key,m.editor.value
        if m.row.localValue and k=="MAX_AMOUNT" then
            local n=tonumber(v);if not n or n<1 or n>2147483647 or n%1~=0 then m.error="Enter 1-2147483647";app.drawSetting();return end
            local old=MAX_AMOUNT;MAX_AMOUNT=n;local ok=saveSettings();if not ok then MAX_AMOUNT=old end;resultStatus(ok,"local settings")
        elseif m.row.localValue and k=="TBOX" then
            if v=="" then command("network.tbox",{""},function(ok,r) if ok then TBOX="";app.boxError=nil;ok=saveSettings();if not ok then r="local settings" end end;resultStatus(ok,r) end)
            else role(v,"tbox") end
        else
            local ok,value=pcall(textutils.unserialiseJSON,v,{parse_empty_array=false})
            if not ok or value==nil then m.error="Invalid JSON value";app.drawSetting();return end
            command("network.set",{k,value},resultStatus)
        end
    end
    modal=nil;redrawMain()
end
app.settingEvent=function(e,a,b,c,ctrl)
    local m=modal
    if e=="key" and a==keys.escape then closeSetting(false)
    elseif e=="key" and not b and (a==keys.enter or a==keys.numPadEnter) then closeSetting(true)
    elseif e=="mouse_click" and a==1 then
        if inside(m.cancel,b,c) then app.clickSound();closeSetting(false) elseif inside(m.save,b,c) then app.clickSound();closeSetting(true)
        elseif inside(m.field,b,c) then clickEditor(m.editor,b-m.field.x-2);app.drawSetting() end
    elseif edit(m.editor,e,a,ctrl,function(s)return (s:gsub("[\r\n]","")) end,65536) then m.error=nil;app.drawSetting() end
end
do
    local function close()
        modal=nil;redrawMain()
    end
    local function button(x,y,w,label)
        local b={x=x,y=y,w=w,h=14,label=label};drawButton(b,false);return b
    end
    local function selected(m)
        return m.data and m.data[m.medium]
    end
    local function message(m,s)
        m.note=s;app.drawPartition()
    end
    -- Index texture IDs once. Search cached normalized names, not texture keys.
    local function nameOrder(a,b)
        if a.sortName~=b.sortName then return a.sortName<b.sortName end
        return a.id<b.id
    end
    local function catalog()
        if app.filterCatalog then return app.filterCatalog end
        local result={item={},fluid={}}
        local function add(kind,id)
            if id and id:match("^[%w_.%-]+:[%w_./%-]+$") then result[kind][id]=true end
        end
        for key in pairs(textures) do
            local fluid=key:match("^~(.+)$") or key:match("^fluid:(.+:.+)$")
            if fluid then add("fluid",fluid)
            else
                local id,category,medium=app.assetIdentity(key)
                if id and medium=="fluid" then
                    add("fluid",(id:gsub("_still$",""):gsub("_flowing$",""):gsub("_flow$","")))
                elseif id and medium=="block" and category=="texture" and id:match("_still$") then
                    add("fluid",(id:gsub("_still$","")))
                elseif id and (category=="registry" or category=="model" and (medium=="item" or medium=="block")) then
                    add("item",id)
                end
            end
        end
        local indexed={item={},fluid={}}
        for _,medium in ipairs({"item","fluid"}) do
            local entries={}
            for id in pairs(result[medium]) do
                local key,name=app.searchKey(id)
                entries[#entries+1]={id=id,search=key,sortName=name}
            end
            table.sort(entries,nameOrder)
            indexed[medium]={entries=entries,ids=result[medium]}
        end
        app.filterCatalog=indexed;return indexed
    end
    app.prepareFilterCatalog=catalog
    local function source(m)
        local revision=app.catalogRevision or 0
        m.sources=m.sources or {}
        local cached=m.sources[m.medium]
        if cached and cached.revision==revision and cached.known==m.known then return cached end
        local entries,seen={},{}
        local static=catalog()[m.medium]
        local function add(id,entry)
            if type(id)~="string" then return end
            if m.medium=="fluid" then id=id:gsub("^~","") end
            if seen[id] or static.ids[id] or not id:match("^[%w_.%-]+:[%w_./%-]+$") then return end
            seen[id]=true
            if entry and entry.id==id then entries[#entries+1]=entry
            else
                local key,name=app.searchKey(id)
                entries[#entries+1]={id=id,search=key,sortName=name}
            end
        end
        for _,v in ipairs(all) do if (v.kind==2)==(m.medium=="fluid") then add(v.id,v) end end
        for _,id in ipairs(m.known and m.known[m.medium] or {}) do add(id) end
        table.sort(entries,nameOrder)
        local merged,i,j={},1,1
        local base=static.entries
        while i<=#base and j<=#entries do
            if nameOrder(entries[j],base[i]) then merged[#merged+1]=entries[j];j=j+1
            else merged[#merged+1]=base[i];i=i+1 end
        end
        while i<=#base do merged[#merged+1]=base[i];i=i+1 end
        while j<=#entries do merged[#merged+1]=entries[j];j=j+1 end
        cached={entries=merged,revision=revision,known=m.known}
        m.sources[m.medium]=cached
        return cached
    end
    local function suggestions(m,p)
        local q=normalize(m.editor.value)
        if q=="" then return nil end
        local src=source(m)
        if m.matches and m.matchQuery==q and m.matchSource==src then return m.matches end
        local candidates=src.entries
        -- Extending a query can only narrow literal substring matches.
        if src.query and q:sub(1,#src.query)==src.query then candidates=src.candidates end
        local found,matched,excluded={},{},{}
        for _,id in ipairs(p.partition) do excluded[id]=true end
        for _,entry in ipairs(candidates) do
            if app.searchMatches(entry,q) then
                matched[#matched+1]=entry
                if not excluded[entry.id] then found[#found+1]=entry end
            end
        end
        src.query,src.candidates=q,matched
        m.matches,m.matchQuery,m.matchSource=found,q,src
        return found
    end
    app.drawPartitionEditor=function()
        local m=modal
        if not m or m.kind~="partition" or m.small or not m.field or m.context then return end
        local f=m.field
        fill(f.x,f.y,f.w,f.h,C.input)
        drawEditor(m.editor,f.x+2,f.y+1,f.w-4,C.input,C.white,blink and not m.saving)
        if m.editor.value=="" then
            text(f.x+3,f.y+1,"Search "..(m.medium=="fluid" and "fluids" or "items").."...",C.input,C.black,f.w-6)
        end
    end
    app.drawPartition=function()
        local m=modal
        if not m or m.kind~="partition" then return end
        if sw<174 or sh<((m.data and m.data.item and m.data.fluid) and 137 or 121)+textureSize+4 then
            m.small=true;fill(0,0,sw,sh,C.panel);text(3,3,"Screen too small - Esc",C.panel,C.black,sw-6);return
        end
        m.small=false
        local x,y,w,h=2,2,sw-4,sh-4
        frame(x,y,w,h,C.panel)
        text(x+5,y+5,m.import and "Import Filters" or "Storage Partition"..(m.data and not (m.data.item and m.data.fluid) and (m.medium=="item" and " - Items" or " - Fluids") or ""),C.panel,C.black,w-10)
        text(x+5,y+16,m.id,C.panel,C.black,w-10)
        m.cancel=button(x+5,y+h-19,40,"Cancel")
        m.save=nil;m.hits={};m.modes={};m.media={};m.field=nil;m.add=nil;m.reset=nil;m.menu=nil;m.priority=nil;m.toggle=nil
        if m.loading or not m.data then
            text(x+5,y+34,m.note or "Loading policies...",C.panel,C.black,w-10)
            return
        end
        local p=selected(m)
        local ty=y+27
        if m.data.item and m.data.fluid then
            for i,k in ipairs({"item","fluid"}) do
                local b={x=x+5+(i-1)*43,y=ty,w=41,h=14,label=k=="item" and "Items" or "Fluids",medium=k}
                drawButton(b,m.medium==k);m.media[#m.media+1]=b
            end
            ty=ty+16
        end
        if m.import then
            local bw=floor((w-13)/2)
            m.toggle=button(x+5,ty,bw,p.enabled and "Import: ON" or "Import: OFF")
            local b=button(x+6+bw,ty,bw,p.mode=="whitelist" and "Whitelist" or "Blacklist");b.mode=p.mode=="whitelist" and "blacklist" or "whitelist";m.modes[#m.modes+1]=b
            ty=ty+17
            text(x+5,ty+3,p.mode=="whitelist" and "Only listed "..(m.medium=="fluid" and "fluids" or "items") or "All except listed "..(m.medium=="fluid" and "fluids" or "items"),C.panel,C.black,w-10);ty=ty+16
        else
        local mw=floor((w-12)/3)
        for i,v in ipairs({{"Both","both"},{"Import","input"},{"Export","export"}}) do
            local b={x=x+5+(i-1)*(mw+1),y=ty,w=mw,h=14,label=v[1],mode=v[2]}
            drawButton(b,p.mode==v[2]);m.modes[#m.modes+1]=b
        end
        ty=ty+17
        text(x+5,ty+3,"Priority: "..tostring(p.priority or 0),C.panel,C.black,w-55)
        m.priority=button(x+w-46,ty,40,"Edit");ty=ty+16
        end
        m.field={x=x+5,y=ty,w=w-43,h=12}
        -- Draw the field before the context menu; blinking must not paint over it.
        local context=m.context;m.context=nil;app.drawPartitionEditor();m.context=context
        m.add=button(x+w-35,ty-1,30,"Add")
        ty=ty+15
        local cell=textureSize+4
        local gx,gy=x+5,ty
        local gw=w-10
        local gh=max(0,y+h-40-gy)
        local matches=suggestions(m,p)
        if matches then
            local cell,pitch=textureSize,textureSize+2
            local cols=max(1,floor((gw-4)/cell))
            local rows=max(1,floor(gh/pitch))
            local totalRows=math.ceil(#matches/cols)
            m.maxScroll=max(0,totalRows-rows);m.scroll=max(0,min(m.scroll or 0,m.maxScroll))
            m.grid={x=gx,y=gy,w=gw,h=gh}
            fill(gx,gy,gw,gh,C.black)
            for r=0,rows-1 do for col=0,cols-1 do
                local v=matches[(m.scroll+r)*cols+col+1]
                if v then
                    local xx,yy=gx+col*cell,gy+r*pitch
                    local icon=findIcon(v.id,m.medium=="fluid" and 2 or 1)
                    local visible=min(cell,gh-r*pitch)
                    if visible>0 then
                        if visible<cell then local clipped={};for i=1,visible do clipped[i]=icon[i] end;icon=clipped end
                        pixels(xx,yy,icon,gx+gw-4)
                        m.hits[#m.hits+1]={x=xx,y=yy,w=cell,h=visible,id=v.id,suggestion=true}
                    end
                end
            end end
            scrollbar(gx+gw-3,gy,gh,rows,totalRows,m.scroll)
            if #matches==0 then text(gx+3,gy+3,"No matches - full ID still works",C.black,C.white,gw-6) end
        else
        local cols=max(1,floor((gw-5)/cell));local rows=floor(gh/cell)
        m.cols,m.rows=cols,rows
        m.maxScroll=max(0,math.ceil(#p.partition/cols)-rows)
        m.scroll=max(0,min(m.scroll or 0,m.maxScroll))
        fill(gx,gy,gw,gh,C.search)
        m.grid={x=gx,y=gy,w=gw,h=gh}
        if #p.partition==0 and gh>=10 then text(gx+3,gy+3,m.import and (p.mode=="whitelist" and "None allowed" or "All allowed") or "All allowed (no filter)",C.search,C.black,gw-6) end
        for r=0,rows-1 do for c=0,cols-1 do
            local index=(m.scroll+r)*cols+c+1;local id=p.partition[index]
            if id then
                local bx,by=gx+c*cell,gy+r*cell
                local bg=m.chosen==id and C.buttonLight or C.search
                fill(bx,by,cell,cell,C.buttonLight);fill(bx+1,by+1,cell-2,cell-2,bg)
                pixels(bx+2,by+2,planIcon(m.medium=="fluid" and "~"..id or id,bg))
                m.hits[#m.hits+1]={x=bx,y=by,w=cell,h=cell,id=id}
            end
        end end
        if rows>0 then scrollbar(gx+gw-3,gy,gh,rows,math.ceil(#p.partition/cols),m.scroll) end
        end
        text(x+5,y+h-38,matches and (m.preview or (#matches.." matches - L:add R:ID")) or m.chosen or (#p.partition.." filters - right-click to remove"),C.panel,C.black,w-10)
        text(x+5,y+h-29,m.saving and "Saving..." or m.note or (m.import and (p.enabled and "Import enabled" or "Import disabled") or p.mode=="input" and "Into storage only" or p.mode=="export" and "Out of storage only" or "Import and export"),C.panel,C.black,w-10)
        m.reset=button(x+48,y+h-19,40,"Reset")
        m.save=button(x+w-45,y+h-19,40,"Save")
        if m.context then
            local cx=max(x+2,min(m.context.x,x+w-58));local cy=max(y+2,min(m.context.y,y+h-20))
            local b={x=cx,y=cy,w=56,h=17};m.menu=b
            frame(b.x,b.y,b.w,b.h,C.remove);centered(b.x+2,b.y+2,b.w-4,b.h-4,"Remove",C.remove,C.black)
        end
    end
    app.openPartition=function(id,import)
        local m={kind="partition",id=id,import=import,loading=true,editor=newEditor(""),scroll=0,dirty={}}
        modal=m;app.drawPartition()
        command(import and "automation.import" or "network.partition",import and {id,"media"} or {id},function(ok,v)
            if modal~=m then return end
            m.loading=false
            if ok and type(v)=="table" and (v.item or v.fluid) then
                m.data=v;m.medium=v.item and "item" or "fluid"
            else m.note="Load failed: "..tostring(errorCode(v)) end
            os.queueEvent("inventory_page")
        end)
        command("automation.catalog",{id},function(ok,v)
            if modal==m and ok and type(v)=="table" then m.known=v;m.matches=nil;os.queueEvent("inventory_page") end
        end)
    end
    local function add(m,id)
        id=id or m.editor.value:match("^%s*(.-)%s*$")
        if not id:match("^[%w_.%-]+:[%w_./%-]+$") then
            local found=suggestions(m,selected(m));if found and #found==1 then id=found[1].id else message(m,"Click a match or enter full ID");return end
        end
        local p=selected(m)
        for _,v in ipairs(p.partition) do if v==id then message(m,"Already in partition");return end end
        p.partition[#p.partition+1]=id;m.dirty[m.medium]=true;m.editor=newEditor("");m.matches=nil;m.preview=nil;m.chosen=id;m.scroll=math.huge;m.note=nil;app.drawPartition()
    end
    app.partitionEvent=function(e,a,b,c,ctrl)
        local m=modal
        if m.saving then return end
        if m.small then if e=="key" and a==keys.escape then close() end;return end
        if m.context then
            if e=="mouse_click" then
                local id=m.context.id;local remove=a==1 and m.menu and inside(m.menu,b,c)
                m.context=nil
                if remove then
                    app.clickSound()
                    local p=selected(m)
                    for i,v in ipairs(p.partition) do if v==id then table.remove(p.partition,i);break end end
                    m.chosen=nil;m.note=nil;m.matches=nil;m.dirty[m.medium]=true
                end
                app.drawPartition();return
            elseif e=="key" and a==keys.escape or e=="mouse_scroll" then m.context=nil;app.drawPartition();return end
            return
        end
        if e=="key" and a==keys.escape then close();return end
        if e=="mouse_click" and a==1 and inside(m.cancel,b,c) then app.clickSound();close();return end
        if not m.data then return end
        if e=="mouse_scroll" then m.scroll=max(0,min(m.maxScroll,m.scroll+a));app.drawPartition();return end
        if e=="mouse_click" then
            if a==1 then
                if inside(m.save,b,c) then
                    app.clickSound()
                    local changes={}
                    for k in pairs(m.dirty) do changes[k]=m.data[k] end
                    if not next(changes) then close();return end
                    m.saving=true;app.drawPartition()
                    command(m.import and "automation.import" or "network.partition",{m.id,changes},function(ok,v)
                        if modal~=m then return end
                        m.saving=false
                        if ok then m.saved=true;app.pageNotice(m.import and "Import settings saved" or "Partition saved","Network");refreshRequested=true
                        else m.note="Save failed: "..tostring(type(v)=="table" and type(v[2])=="string" and v[2] or errorCode(v)) end
                        os.queueEvent("inventory_page")
                    end);return
                elseif m.toggle and inside(m.toggle,b,c) then
                    app.clickSound();local p=selected(m);p.enabled=not p.enabled;m.dirty[m.medium]=true;app.drawPartition();return
                elseif m.priority and inside(m.priority,b,c) then
                    app.clickSound()
                    local p=selected(m);modal=nil;local function restore() modal=m;app.drawPartition() end
                    if not openAmountDialog({title="Storage Priority",initial=p.priority or 0,minimum=-2147483647,maximum=2147483647,onCancel=restore},function(v)p.priority=v;m.dirty[m.medium]=true;restore() end) then restore() end;return
                elseif inside(m.reset,b,c) then
                    app.clickSound()
                    local p=selected(m);p.mode=m.import and "whitelist" or "both";p.partition={};m.matches=nil;if m.import then p.enabled=false else p.priority=0 end;m.dirty[m.medium]=true;m.scroll=0;m.chosen=nil;m.editor=newEditor("");message(m,"Reset - Save to apply");return
                elseif inside(m.add,b,c) then app.clickSound();add(m);return
                elseif inside(m.field,b,c) then clickEditor(m.editor,b-m.field.x-2);app.drawPartition();return end
                for _,hit in ipairs(m.modes) do if inside(hit,b,c) then app.clickSound();selected(m).mode=hit.mode;m.dirty[m.medium]=true;m.note=nil;app.drawPartition();return end end
                for _,hit in ipairs(m.media) do if inside(hit,b,c) then app.clickSound();m.medium=hit.medium;m.scroll=0;m.chosen=nil;m.preview=nil;m.matches=nil;m.editor=newEditor("");m.note=nil;app.drawPartition();return end end
            end
            for _,hit in ipairs(m.hits) do
                if inside(hit,b,c) then
                    if hit.suggestion then
                        if a==1 then app.clickSound();add(m,hit.id)
                        elseif a==2 then m.preview=hit.id;app.drawPartition() end
                        return
                    end
                    m.chosen=hit.id
                    if a==2 then m.context={id=hit.id,x=b,y=c} end
                    app.drawPartition();return
                end
            end
        elseif e=="key" and (a==keys.enter or a==keys.numPadEnter) then add(m)
        else
            local before=m.editor.value
            if edit(m.editor,e,a,ctrl,app.searchInput,128) then
                if m.editor.value~=before then m.note=nil;m.preview=nil;m.scroll=0;m.matches=nil end
                blink=true;app.drawPartition()
            end
        end
    end
    app.partitionRefresh=function()
        if modal and modal.kind=="partition" then
            if modal.saved then close() else app.drawPartition() end
        end
    end
end
pageEvent=function(e,a,b,c,ctrl)
    if app.tab=="Network" then
        if e=="mouse_click" and a==2 then for _,r in ipairs(app.netRows or {}) do if inside(r,b,c) and r.record.quarantined then app.clickSound();app.openQuarantine(r.record);return end end end
        if e=="mouse_scroll" then app.netScroll=max(0,app.netScroll+a);headerDirty=true
        elseif e=="mouse_click" and a==1 then
            if c>=32 and c<44 then clickEditor(app.netSearch,b-3);headerDirty=true
            else for _,h in ipairs(app.netHits or {}) do if inside(h,b,c) then app.clickSound();if h.role=="partition" then app.openPartition(h.id) elseif h.role=="import" then app.openPartition(h.id,true) else role(h.id,h.role) end;break end end end
        elseif edit(app.netSearch,e,a,ctrl,function(s)return (s:gsub("[\r\n]","")) end,128) then app.netScroll=0;headerDirty=true end
    else
        if e=="mouse_scroll" then app.cfgScroll=max(0,app.cfgScroll+a);headerDirty=true
        elseif e=="mouse_click" and a==1 then for _,h in ipairs(app.cfgHits or {}) do if inside(h,b,c) then app.clickSound();openSetting(h.row);break end end end
    end
end
local function jobRows(job)
    local rows,by={},{}
    local function row(n) if not by[n] then by[n]={name=n};rows[#rows+1]=by[n] end;return by[n] end
    for _,v in ipairs(job.materials or {}) do local r=row(v.name);r.available=v.available end
    for n,v in pairs(job.progress or {}) do if type(v)=="table" then local r=row(n);r.done=v[1] or 0;r.total=v[2] or 0 end end
    for _,v in ipairs(rows) do v.running=(job.runningItems or {})[v.name] or 0;v.waiting=max(0,(v.total or 0)-(v.done or 0)-v.running) end
    table.sort(rows,function(a,b) local function rank(v)return v.running>0 and 1 or v.waiting>0 and 2 or 3 end;local x,y=rank(a),rank(b);if x~=y then return x<y end;return a.name<b.name end)
    return rows
end
drawStatus=function()
    local m=modal;local w,h=sw-4,sh-4
    if w<100 or h<100 then modal=nil;redrawMain();return end
    frame(2,2,w,h,C.panel);text(7,6,"Crafting Status",C.panel,C.black,w-26)
    m.close={x=sw-23,y=4,w=18,h=15,label="X"};drawButton(m.close,false)
    local left=min(65,max(42,floor(w*0.24)));local gx=left+9;local gy=24;local gh=h-43;local gw=sw-gx-8
    fill(7,gy,left-2,gh,C.buttonLight);fill(gx,gy,gw,gh,C.buttonLight)
    local vis=max(1,floor(gh/32));m.jobScroll=max(0,min(m.jobScroll or 0,#app.jobs-vis));m.jobHits={}
    local job
    for _,v in ipairs(app.jobs) do if v.id==m.selected then job=v;break end end
    if not job and not m.selected then job=app.jobs[1];m.selected=job and job.id;m.rowScroll=0 end
    for i=1,vis do
        local v=app.jobs[m.jobScroll+i];local y=gy+(i-1)*32
        if v then
            local bg=v.id==m.selected and C.selection or C.search;local fg=v.id==m.selected and C.white or C.black
            fill(8,y+1,left-7,31,bg)
            local icon=planIcon(v.item,bg);pixels(10,y+4,icon,min(10+textureSize,left+1))
            local tx=10+textureSize+2;local tw=max(0,left+1-tx)
            local title="Task "..(m.jobScroll+i);if textWidth(title)>tw then title="#"..(m.jobScroll+i) end
            local count=tostring(v.count or 0);if textWidth(count)>tw then count=compact(v.count or 0) end
            local state=v.status or "";if textWidth(state)>tw then state=state:sub(1,1):upper() end
            text(tx,y+3,title,bg,fg,tw);text(tx,y+13,count,bg,fg,tw);text(tx,y+22,state,bg,fg,tw)
            m.jobHits[#m.jobHits+1]={x=8,y=y+1,w=left-7,h=31,id=v.id}
        end
    end
    scrollbar(left+3,gy,gh,vis,#app.jobs,m.jobScroll)
    m.job=job;m.grid={x=gx,y=gy,w=gw,h=gh};m.cancel={x=sw-51,y=sh-22,w=44,h=15,label="Cancel"}
    if job then
        local ms=job.elapsedMs or 0;local sec=floor(ms/1000)
        text(gx,15,string.format("%02d:%02d:%02d  %s",floor(sec/3600),floor(sec/60)%60,sec%60,itemName(job.item)),C.panel,C.black,gw)
        local rows=jobRows(job);local cols=max(1,min(3,floor((gw-5)/60)));local cw=floor((gw-5)/cols)
        local maxLines=1
        for _,v in ipairs(rows) do
            local n=((v.available or 0)>0 and 1 or 0)+(v.running>0 and 1 or 0)+(v.waiting>0 and 1 or 0)+((v.done or 0)>0 and 1 or 0)
            maxLines=max(maxLines,n)
        end
        local ch=min(gh,max(textureSize+5,maxLines*8+4))
        local visible=max(1,floor(gh/ch));local total=math.ceil(#rows/cols);m.rowMax=max(0,total-visible);m.rowScroll=max(0,min(m.rowScroll or 0,m.rowMax))
        m.cols,m.visibleRows,m.cellW,m.cellH=cols,visible,cw,ch
        for y=0,visible-1 do for x=0,cols-1 do
            local v=rows[(m.rowScroll+y)*cols+x+1];local px,py=gx+x*cw,gy+y*ch
            local bg=v and (v.running>0 and C.running or v.waiting>0 and C.scheduled) or C.search;fill(px+1,py+1,cw-1,ch-1,bg)
            if v then
                local ix=px+cw-textureSize-2;pixels(ix,py+floor((ch-textureSize)/2),planIcon(v.name,bg),px+cw-1)
                local lines={};local tw=max(1,ix-px-5)
                local function addLine(full,short,letter,n)
                    if not n or n<=0 then return end
                    local value=tostring(n);local label=full..": "..value
                    if textWidth(label)>tw then label=short..": "..value end
                    if textWidth(label)>tw then label=letter..":"..value end
                    if textWidth(label)>tw then label=letter..":"..compact(n) end
                    lines[#lines+1]=label
                end
                addLine("Available","Avail","A",v.available)
                addLine("Crafting","Craft","C",v.running)
                addLine("Waiting","Wait","W",v.waiting)
                addLine("Crafted","Done","D",v.done)
                local ty=py+max(2,floor((ch-#lines*8)/2))
                for i,line in ipairs(lines) do text(px+3,ty+(i-1)*8,line,bg,C.black,tw) end
            end
        end end
        scrollbar(gx+gw-3,gy,gh,visible,total,m.rowScroll)
        drawButton(m.cancel,false)
    else text(gx+4,gy+5,next(app.jobs) and "Select a task" or "No active or queued tasks",C.buttonLight,C.black,gw-8);m.rowMax=0 end
end
statusEvent=function(e,a,b,c)
    local m=modal
    if e=="key" and a==keys.escape or e=="mouse_click" and a==1 and inside(m.close,b,c) then if e=="mouse_click" then app.clickSound() end;modal=nil;redrawMain();return end
    if e=="mouse_scroll" then
        if b and b<m.grid.x then m.jobScroll=max(0,(m.jobScroll or 0)+a) else m.rowScroll=max(0,min(m.rowMax or 0,(m.rowScroll or 0)+a)) end;drawStatus()
    elseif e=="mouse_click" and a==1 then
        for _,hit in ipairs(m.jobHits) do if inside(hit,b,c) then app.clickSound();m.selected=hit.id;m.rowScroll=0;drawStatus();return end end
        if m.job and not m.cancelling and m.job.state~=4 and inside(m.cancel,b,c) then
            local id=m.job.id;m.cancelling=id;app.clickSound()
            command("tasks.cancel",{id},function(ok,v) m.cancelling=nil;if not ok then resultStatus(ok,v) end end)
        end
    end
end
app.tabClick=function(x,y)
    if inside(app.taskButton,x,y) then app.clickSound();modal={kind="jobs",jobScroll=0,rowScroll=0};drawStatus();return end
    for _,b in ipairs(app.tabs) do if inside(b,x,y) then app.clickSound();app.tab=b.label;redrawMain();os.queueEvent("inventory_submit");return end end
end
-- Stock is controller-owned. This terminal only migrates, displays and edits
-- rules. A failed or lost acknowledgement leaves the old local copy intact.
function app.acceptStock(v)
    if type(v)~="table" or type(v.rules)~="table" or type(v.revision)~="number" then return false end
    app.rules=v.rules;app.stockRevision=v.revision
    if modal and modal.kind=="extra" then os.queueEvent("inventory_page") end
    return true
end
function app.syncStock(revision)
    if revision==nil or revision==app.stockRevision and not next(app.legacyStock) then return end
    local legacy=next(app.legacyStock) and app.legacyStock or nil
    local ok,v=apiResult(api.call,"automation.stock",legacy)
    if not ok or not app.acceptStock(v) then
        status="Auto stock sync failed";headerDirty=true;return
    end
    if legacy then
        app.legacyStock={}
        if not saveSettings() then
            app.legacyStock=legacy;status="Could not save terminal settings";headerDirty=true
        end
    end
end

do
    local function close() app.extraDrawn=nil;modal=nil;redrawMain() end
    local function button(m,x,y,w,label,action,pressed)
        local b={x=x,y=y,w=w,h=15,label=label,action=action};m.hits[#m.hits+1]=b;drawButton(b,pressed);return b
    end
    local function ellipsis(v,w)
        if textWidth(v)<=w then return v end
        while #v>0 and textWidth(v.."...")>w do v=v:sub(1,-2) end
        return v.."..."
    end
    local function getRecipes(m)
        m.loading=true;m.note=nil
        command("recipes.list",{},function(ok,v)
            if modal~=m then return end
            m.loading=false;m.rows={}
            if ok and type(v)=="table" then
                for _,r in ipairs(v) do if r.name==m.item.taskId then m.rows[#m.rows+1]=r end end
                table.sort(m.rows,function(a,b)return (a.priority or a.id)<(b.priority or b.id) end)
            else m.note="Load failed: "..tostring(errorCode(v)) end
            os.queueEvent("inventory_page")
        end)
    end
    local function change(m,cmd,args)
        m.loading=true
        command(cmd,args,function(ok,v)
            if modal~=m then return end
            m.loading=false
            if ok then refreshRequested=true;getRecipes(m) else m.note="Request failed: "..tostring(errorCode(v)) end
            os.queueEvent("inventory_page")
        end)
    end
    local function ruleSave(m,stop)
        local amount,delay=m.amount,m.editor and tonumber(m.editor.value)
        if not stop and (not delay or delay<0 or delay>86400 or delay%1~=0 or amount<1) then m.note="Use delay 0-86400 and amount > 0";app.drawExtra();return end
        if m.loading then return end
        local k=m.item.taskId
        local expected=m.expected
        if expected==nil then expected=app.rules[k] or false end
        local change=not stop and {amount=amount,delay=delay,limit=MAX_AMOUNT} or false
        m.loading=true;m.note="Saving...";app.drawExtra()
        command("automation.stock",{k,change,expected},function(ok,v)
            m.loading=false
            if ok and app.acceptStock(v) then
                status=stop and "Auto stock disabled" or "Auto stock saved"
                if modal==m then app.extraDrawn=nil;modal=nil;headerDirty=true;resetGrid();os.queueEvent("inventory_redraw") end
            else
                app.stockRevision=nil
                m.note=errorCode(v)=="stock_changed" and "Rule changed. Reopen to edit." or "Auto stock save failed"
                if modal==m then os.queueEvent("inventory_page") end
            end
        end)
    end
    local function openAuto(item)
        local r=app.rules[item.taskId]
        modal={kind="extra",mode="auto",item=item,expected=r or false,amount=r and r.amount or 1,editor=newEditor(tostring(r and r.delay or 5))};app.drawExtra()
    end
    local function openRecipes(item)
        local m={kind="extra",mode="recipes",item=item,rows={},scroll=0};modal=m;getRecipes(m);app.drawExtra()
    end
    app.openQuarantine=function(record) modal={kind="extra",mode="quarantine",item={taskId=record.id},record=record};app.drawExtra() end
    local function loadExport(m)
        if m.loading then return end
        m.loading=true;m.note=nil;m.peripheralError=nil;m.targetError=nil;m.rows={}
        command("network.peripherals",{},function(ok,v)
            if modal~=m then return end
            if ok and type(v)=="table" then
                for _,r in ipairs(v) do if type(r)=="table" and type(r.id)=="string" then m.rows[#m.rows+1]=r end end
                app.peripherals=v
            else m.peripheralError="Peripherals: "..tostring(errorCode(v) or "Invalid response") end
            os.queueEvent("inventory_page")
        end)
        command("automation.export",{m.item.taskId,"options"},function(ok,v)
            if modal~=m then return end
            m.loading=false
            if ok and type(v)=="table" then
                m.targets={};for n,r in pairs(v) do
                    if type(r)=="table" and type(r.target)=="number" then m.targets[n]={target=r.target,craft=r.craft==true}
                    elseif type(r)=="number" then m.targets[n]={target=r,craft=false} end
                end
            else m.targetError="Export rules: "..tostring(errorCode(v) or "Invalid response") end
            m.note=m.peripheralError or m.targetError
            os.queueEvent("inventory_page")
        end)
    end
    local function openExport(item,parent)
        local m={kind="extra",mode="export",item=item,parent=parent,editor=newEditor(""),rows={},targets={},scroll=0};modal=m
        loadExport(m);app.drawExtra()
    end
    local function saveExport(m,target)
        if m.loading or not m.dest then return end;m.loading=true;m.note=nil;app.drawExtra()
        command("automation.export",{m.item.taskId,m.dest,target,m.craft==true},function(ok,v)
            if modal~=m then return end;m.loading=false
            if ok then m.parent.targets[m.dest]=target>0 and {target=target,craft=m.craft==true} or nil;modal=m.parent;modal.note=target>0 and "Export saved" or "Export stopped" else m.note="Save failed: "..tostring(type(v)=="table" and type(v[2])=="string" and v[2] or errorCode(v)) end
            os.queueEvent("inventory_page")
        end)
    end
    app.openItemMenu=function(item)
        modal={kind="extra",mode="item",item=item};app.drawExtra()
    end
    local function viewRows(record)
        local r=record.recipe;local rows={}
        for _,v in ipairs(r[3] or {}) do for i=2,#v,2 do rows[#rows+1]={name=v[1],count=v[i+1],slot=v[i],side="Input"} end end
        for _,v in ipairs(r[4] or {}) do rows[#rows+1]={name="~"..v[1],count=v[2],side="Input"} end
        rows[#rows+1]={name=record.name,count=r[2],slot=r[5],side="Output"}
        for _,v in ipairs(r[8] or {}) do rows[#rows+1]={name=v[1],count=v[2],slot=v[3],side="Output"} end
        return rows
    end
    app.drawExtra=function()
        local m=modal;if not m or m.kind~="extra" then return end
        m.hits={};m.field=nil
        local x,y,w,h=2,2,sw-4,sh-4
        if m.mode=="item" or m.mode=="auto" or m.mode=="delete" or m.mode=="machines" or m.mode=="quarantine" or m.mode=="exportTarget" then w=min(w,190);h=min(h,m.mode=="item" and 100 or 108);x=floor((sw-w)/2);y=floor((sh-h)/2) end
        if app.extraDrawn~=m or not m.box or m.box.x~=x or m.box.y~=y or m.box.w~=w or m.box.h~=h then
            resetGrid();drawPage();app.extraDrawn=m
        end
        frame(x,y,w,h,C.panel);m.box={x=x,y=y,w=w,h=h}
        local titles={export=m.item.taskId:sub(1,1)=="~" and "Export - Select Tank" or "Export - Select Inventory",exportTarget=m.item.taskId:sub(1,1)=="~" and "Export Target (mB)" or "Export Target",item="Item Options",auto="Auto Stock",recipes="Recipes",view="Recipe Inputs / Outputs",delete="Delete Recipe?",machines="Recipe Machines",quarantine="Clear Quarantine?"}
        text(x+5,y+5,titles[m.mode],C.panel,C.black,w-10)
        text(x+5,y+16,ellipsis(itemName(m.item.taskId),w-10),C.panel,C.black,w-10)
        button(m,x+5,y+h-19,42,m.parent and "Back" or "Cancel","back")
        if m.mode=="item" then
            local active=app.rules[m.item.taskId]
            button(m,x+5,y+29,min(85,w-10),active and "Edit Auto Stock" or "Auto Stock","auto")
            button(m,x+w-66,y+29,61,"Recipes","recipes")
            button(m,x+5,y+49,min(85,w-10),"Export","export")
            if active then button(m,x+w-66,y+h-19,61,"Stop Auto","stop") end
        elseif m.mode=="export" then
            m.field={x=x+5,y=y+28,w=w-10,h=13};fill(m.field.x,m.field.y,m.field.w,m.field.h,C.input);drawEditor(m.editor,m.field.x+2,m.field.y+2,m.field.w-4,C.input,C.white,blink)
            local rows,seen={},{};local query=m.editor.value:lower()
            for _,v in ipairs(m.rows) do if v.id:find(":",1,true) then seen[v.id]=true;if v.id:lower():find(query,1,true) or tostring(v.name):lower():find(query,1,true) then rows[#rows+1]=v end end end
            for n in pairs(m.targets) do if not seen[n] and n:lower():find(query,1,true) then rows[#rows+1]={id=n,name=n,offline=true} end end
            table.sort(rows,function(a,b)local x,y=m.targets[a.id]~=nil,m.targets[b.id]~=nil;if x~=y then return x end;return a.id<b.id end)
            local top=y+44;local rh=17;local vis=max(1,floor((h-74)/rh));m.maxScroll=max(0,#rows-vis);m.scroll=max(0,min(m.scroll,m.maxScroll))
            for i=1,vis do local v=rows[m.scroll+i];if v then
                local yy=top+(i-1)*rh;local bg=i%2==0 and C.search or C.buttonLight;fill(x+4,yy,w-11,rh-1,bg)
                local target=m.targets[v.id];local fluid=m.item.taskId:sub(1,1)=="~";local eligible=(fluid and v.fluidSupport or not fluid and v.itemSupport) and not v.storage and not v.importing and not v.quarantined
                text(x+6,yy+4,ellipsis(v.id,w-71),bg,C.black,w-71)
                if not m.loading and not m.targetError and (target or eligible) then local b=button(m,x+w-61,yy,52,target and ((target.craft and "C " or "")..compact(target.target)) or "Select","destination");b.record=v
                else text(x+w-61,yy+4,v.offline and "Offline" or "N/A",bg,C.black,52) end
            end end
            scrollbar(x+w-5,top,vis*rh,vis,#rows,m.scroll)
            if m.loading and #rows==0 then text(x+6,top,"Loading peripherals...",C.panel,C.black,w-12)
            elseif #rows==0 and not m.peripheralError then text(x+6,top,query=="" and "No namespaced peripherals found" or "No matching peripherals",C.panel,C.black,w-12) end
            if not m.loading then button(m,x+w-62,y+h-19,57,"Refresh","exportRefresh") end
        elseif m.mode=="exportTarget" then
            text(x+5,y+30,ellipsis(m.dest,w-10),C.panel,C.black,w-10)
            text(x+5,y+49,"Target: "..m.amount,C.panel,C.black,w-51);button(m,x+w-43,y+44,38,"Edit","exportAmount")
            button(m,x+5,y+61,w-10,m.craft and "Craft max: ON" or "Craft max: OFF","exportCraft")
            button(m,x+w-43,y+h-19,38,"Save","exportSave")
            if m.parent.targets[m.dest] then button(m,x+52,y+h-19,38,"Stop","exportStop") end
        elseif m.mode=="auto" then
            text(x+5,y+34,"Quantity: "..m.amount,C.panel,C.black,w-51);button(m,x+w-43,y+29,38,"Edit","amount")
            text(x+5,y+55,"Delay (s):",C.panel,C.black,w-70);m.field={x=x+w-65,y=y+51,w=60,h=13};fill(m.field.x,m.field.y,m.field.w,m.field.h,C.input);drawEditor(m.editor,m.field.x+2,m.field.y+2,m.field.w-4,C.input,C.white,blink)
            button(m,x+w-43,y+h-19,38,"Save","save")
            if app.rules[m.item.taskId] then button(m,x+52,y+h-19,38,"Stop","stop") end
        elseif m.mode=="recipes" then
            local rh=sw<260 and 30 or 19;local top=y+29;local visible=max(1,floor((h-53)/rh));m.scroll=max(0,min(m.scroll or 0,#m.rows-visible));m.maxScroll=max(0,#m.rows-visible)
            for i=1,visible do local v=m.rows[m.scroll+i];if v then
                local yy=top+(i-1)*rh;local bg=i%2==0 and C.search or C.buttonLight;fill(x+3,yy,w-10,rh-1,bg)
                local narrow=rh==30;local bx=x+w-124;local label="#"..tostring(v.createdOrder or m.scroll+i).." "..table.concat(v.machineNames or v.machines or {},", ")
                text(x+5,yy+3,ellipsis(label,narrow and w-14 or bx-x-8),bg,C.black,narrow and w-14 or bx-x-8)
                local by=yy+(narrow and 13 or 1)
                for _,z in ipairs({{"View",28,"view"},{"Edit",27,"machines"},{"Del",23,"delete"},{"^",17,"up"},{"v",17,"down"}}) do local b=button(m,bx,by,z[2],z[1],z[3]);b.record=v;bx=bx+z[2]+1 end
            end end
            scrollbar(x+w-5,top,visible*rh,visible,#m.rows,m.scroll)
            if m.loading or #m.rows==0 then text(x+5,top,m.loading and "Loading..." or "No recipes",C.panel,C.black,w-10) end
        elseif m.mode=="view" then
            local top=y+29;local cell=min(textureSize+4,max(12,floor((w-28)/5)),max(12,floor((h-54)/3)))
            local inputs,outputs={},{}
            for _,v in ipairs(m.rows) do if v.side=="Input" then inputs[#inputs+1]=v else outputs[#outputs+1]=v end end
            local function slot(xx,yy,v)
                fill(xx,yy,cell,cell,C.buttonLight);fill(xx+1,yy+1,cell-2,cell-2,C.input)
                fill(xx,yy,cell,1,C.dark);fill(xx,yy,1,cell,C.dark);fill(xx+1,yy+cell-1,cell-1,1,C.light);fill(xx+cell-1,yy+1,1,cell-1,C.light)
                if v then
                    local icon=planIcon(v.name,C.input);local n=min(textureSize,cell-2);local scaled={}
                    for iy=1,n do local source=icon[floor((iy-1)*textureSize/n)+1];local row={};for ix=1,n do local p=floor((ix-1)*textureSize/n)+1;row[ix]=source:sub(p,p) end;scaled[iy]=table.concat(row) end
                    pixels(xx+floor((cell-n)/2),yy+floor((cell-n)/2),scaled)
                    if v.count~=1 then local label=tostring(v.count);if textWidth(label)>cell-2 then label=compact(v.count) end;local tw=min(cell-2,textWidth(label));text(xx+cell-1-tw,yy+cell-9,label,C.dark,C.white,tw) end
                    m.slots[#m.slots+1]={x=xx,y=yy,w=cell,h=cell,value=v}
                end
            end
            m.slots={};m.maxScroll=nil
            local turtleRecipe=m.record and m.record.recipe[1][1]=="turtle"
            local function arrow(xx,yy)
                local shape={"    #  ","    ## ","#######","    ## ","    #  "}
                for i,row in ipairs(shape) do for j=1,#row do if row:sub(j,j)=="#" then fill(xx+(j-1)*2,yy+(i-1)*2,2,2,C.dark) end end end
            end
            if turtleRecipe then
                local gx=x+floor((w-(cell*4+26))/2);local gy=top+max(0,floor((h-54-cell*3)/2));local map={}
                for _,v in ipairs(inputs) do if v.slot then map[v.slot]=v end end
                for row=0,2 do for col=0,2 do slot(gx+col*cell,gy+row*cell,map[row*4+col+1]) end end
                arrow(gx+3*cell+6,gy+floor((3*cell-10)/2));slot(gx+3*cell+26,gy+cell,outputs[1])
            else
                local cols=max(1,floor((w-38)/(cell*2)));local left=x+floor((w-(2*cols*cell+24))/2);local right=left+cols*cell+24
                text(left,top,"Inputs",C.panel,C.black,cols*cell);text(right,top,"Outputs",C.panel,C.black,cols*cell)
                local vis=max(1,floor((h-65)/cell));local total=max(math.ceil(#inputs/cols),math.ceil(#outputs/cols));m.maxScroll=max(0,total-vis);m.scroll=max(0,min(m.scroll or 0,m.maxScroll))
                for row=0,vis-1 do for col=0,cols-1 do local i=(m.scroll+row)*cols+col+1;slot(left+col*cell,top+10+row*cell,inputs[i]);slot(right+col*cell,top+10+row*cell,outputs[i]) end end
                arrow(left+cols*cell+5,top+10+floor((vis*cell-10)/2));scrollbar(x+w-5,top+10,vis*cell,vis,total,m.scroll)
            end
            if m.selected then local v=m.selected;text(x+53,y+h-15,ellipsis(itemName(v.name).." x "..v.count,w-58),C.panel,C.black,w-58) end
        elseif m.mode=="quarantine" then
            text(x+5,y+36,"Empty and check the machine first.",C.panel,C.black,w-10);text(x+5,y+48,"Clear only after manual cleanup.",C.panel,C.black,w-10);button(m,x+w-48,y+h-19,43,"Clear","clearQuarantine")
        elseif m.mode=="delete" then
            text(x+5,y+36,"Permanently delete this recipe?",C.panel,C.black,w-10);button(m,x+w-48,y+h-19,43,"Delete","confirmDelete")
        elseif m.mode=="machines" then
            text(x+5,y+33,"Comma separated machine IDs",C.panel,C.black,w-10);m.field={x=x+5,y=y+47,w=w-10,h=13};fill(m.field.x,m.field.y,m.field.w,m.field.h,C.input);drawEditor(m.editor,m.field.x+2,m.field.y+2,m.field.w-4,C.input,C.white,blink);button(m,x+w-43,y+h-19,38,"Save","saveMachines")
        end
        if m.note then text(x+5,y+h-29,ellipsis(m.note,w-10),C.panel,C.black,w-10) end
    end
    app.extraEvent=function(e,a,b,c,ctrl)
        local m=modal
        if (m.mode=="exportTarget" or m.mode=="auto" or m.mode=="item") and m.loading then return end
        local function back() if m.parent then modal=m.parent;app.drawExtra() else close() end end
        if e=="key" and a==keys.escape then back();return end
        if e=="key" and a==keys.f5 and m.mode=="export" then loadExport(m);app.drawExtra();return end
        if e=="mouse_scroll" and m.maxScroll then m.scroll=max(0,min(m.maxScroll,(m.scroll or 0)+a));app.drawExtra();return end
        if e=="mouse_click" and a==1 then
            if m.mode=="view" then for _,slot in ipairs(m.slots or {}) do if inside(slot,b,c) then m.selected=slot.value;app.drawExtra();return end end end
            if m.field and inside(m.field,b,c) then clickEditor(m.editor,b-m.field.x-2);app.drawExtra();return end
            for _,hit in ipairs(m.hits) do if inside(hit,b,c) then
                app.clickSound();local act=hit.action;local v=hit.record
                if act=="back" then back()
                elseif act=="auto" then openAuto(m.item)
                elseif act=="export" then openExport(m.item,m)
                elseif act=="exportRefresh" then loadExport(m);app.drawExtra()
                elseif act=="destination" and not m.loading and not m.targetError then modal={kind="extra",mode="exportTarget",parent=m,item=m.item,dest=v.id,amount=m.targets[v.id] and m.targets[v.id].target or (m.item.taskId:sub(1,1)=="~" and 1000 or 64),craft=m.targets[v.id] and m.targets[v.id].craft or false};app.drawExtra()
                elseif act=="exportAmount" and not m.loading then modal=nil;local function restore() modal=m;app.drawExtra() end;if not openAmountDialog({title=m.item.taskId:sub(1,1)=="~" and "Export Amount (mB)" or "Export Amount",initial=m.amount,minimum=1,onCancel=restore},function(n)m.amount=n;restore() end) then restore() end
                elseif act=="exportCraft" then m.craft=not m.craft;app.drawExtra()
                elseif act=="exportSave" then saveExport(m,m.amount)
                elseif act=="exportStop" then saveExport(m,0)
                elseif act=="recipes" then openRecipes(m.item)
                elseif act=="stop" then ruleSave(m,true)
                elseif act=="save" then ruleSave(m,false)
                elseif act=="clearQuarantine" then local id=m.record.id;close();command("quarantine.delete",{id},function(ok,v)resultStatus(ok,v);refreshRequested=true end)
                elseif act=="amount" then modal=nil;local function restore() modal=m;app.drawExtra() end;if not openAmountDialog({title="Stock Quantity",initial=m.amount,icon=findIcon(m.item.id or m.item.taskId,m.item.kind),onCancel=restore},function(n)m.amount=n;restore() end) then restore() end
                elseif not m.loading then
                    if act=="up" or act=="down" then change(m,"recipes.move",{v.id,act=="up" and -1 or 1})
                    elseif act=="delete" then modal={kind="extra",mode="delete",parent=m,item=m.item,record=v};app.drawExtra()
                    elseif act=="confirmDelete" then modal=m.parent;change(modal,"recipes.delete",{m.record.id});app.drawExtra()
                    elseif act=="machines" then modal={kind="extra",mode="machines",parent=m,item=m.item,record=v,editor=newEditor(table.concat(v.machines or {},", "))};app.drawExtra()
                    elseif act=="saveMachines" then local a,seen={},{};for n in m.editor.value:gmatch("[^,%s]+") do if not seen[n] then seen[n]=true;a[#a+1]=n end end;if #a==0 then m.note="Enter at least one machine";app.drawExtra() else modal=m.parent;change(modal,"recipes.machines",{m.record.id,a});app.drawExtra() end
                    elseif act=="view" then m.loading=true;command("recipes.get",{v.id},function(ok,r) if modal~=m then return end;m.loading=false;if ok and type(r)=="table" and type(r.recipe)=="table" then modal={kind="extra",mode="view",parent=m,item=m.item,record=r,rows=viewRows(r),scroll=0} else m.note="Recipe unavailable" end;os.queueEvent("inventory_page") end);app.drawExtra()
                    end
                end
                return
            end end
        elseif m.editor and edit(m.editor,e,a,ctrl,function(v) return m.mode=="auto" and (v:gsub("%D","")) or (v:gsub("[\r\n]","")) end,512) then if m.mode=="export" then m.scroll=0 end;app.drawExtra() end
    end
end

local function networkWorker()
    local nextStorage,nextRecipes,nextTasks,nextNetwork,nextBox=0,0,0,0,0
    while true do
        if os.clock()>=nextBox then
            local ok,result=apiResult(api.call,"network.tbox",TBOX)
            nextBox=os.clock()+5
            if not ok and TBOX~="" then app.boxError=errorCode(result) else app.boxError=nil end
        end
        if #app.commands>0 then
            local cmd=table.remove(app.commands,1)
            local ok,result=apiResult(api.call,cmd.name,unpack(cmd.args))
            if cmd.after then app.commandPage=cmd.page;cmd.after(ok,result);app.commandPage=nil end
            nextNetwork=0;nextBox=0;nextTasks=0;headerDirty=true;os.queueEvent("inventory_page")
        end
        if #previews>0 then
            local request=table.remove(previews,1)
            if modal==request then
                local ok,result=apiResult(tasks.plan or function(...) return api.call("tasks.plan",...) end,request.id,request.count)
                if ok and type(result)=="table" and type(result.ready)=="boolean" then
                    local valid=type(result.rows)=="table" and result.count==request.count and result.item==request.id
                        and (not result.ready or type(result.token)=="string")
                    if valid then for _,row in ipairs(result.rows) do
                        if type(row)~="table" or type(row.name)~="string" or type(row.available)~="number" or type(row.craft)~="number"
                            or (row.missing~=nil and (type(row.missing)~="number" or row.missing<0 or result.ready and row.missing>0)) then valid=false;break end
                    end end
                    if not valid then result={ready=false,rows={},detail={"planning","Invalid plan response"}} end
                else
                    result={ready=false,rows={},detail=result or {"planning","No response"}}
                end
                if modal==request then request.reply=result;os.queueEvent("inventory_plan") end
            end
        end
        if #withdrawals>0 then
            local req=table.remove(withdrawals,1)
            local ok,result
            if req.dest~=TBOX or app.boxError then ok,result=false,{"tbox_reserved"}
            else ok,result=apiResult(storage.withdraw or function(...) return api.call("storage.withdraw",...) end,req.id,req.count,req.dest) end
            if ok and type(result)=="table" and type(result.moved)=="number" then
                local labels={tbox_full="TBOX full",not_in_stock="Not in stock",no_compatible_space="No compatible TBOX space",partial="Stock/space limited",transfer_error="Transfer error"}
                status="Moved "..result.moved.."/"..req.count
                if result.reason then status=status.." - "..(labels[result.reason] or tostring(result.reason)) end
            else
                local code=errorCode(result)
                local labels={tbox_missing="TBOX not connected",tbox_reserved="TBOX is managed or busy",training="Recipe training active",busy="Server busy; try again",recovery="Server needs recovery",timeout="Transfer result unknown; check TBOX",command="Update server for TBOX",invalid="Invalid TBOX request"}
                status=labels[code] or "TBOX request failed: "..tostring(code)
            end
            headerDirty=true;refreshRequested=true;os.queueEvent("inventory_redraw")
        end
        if #submissions>0 then
            local request=table.remove(submissions,1)
            local id=request.taskId
            request.misses=0;request.confirmed=false
            tracked[id]=request
            local ok,result=apiResult(tasks.submit,request.id,request.count,id,nil,request.token)
            if tracked[id] then
                if not ok and type(result)=="table" and (errorCode(result)=="invalid" or errorCode(result)=="id") then
                    finishTask(id,0,result)
                elseif ok and taskResult(id,result) then
                    if tracked[id] then
                        status="Submitted "..request.count.." x "..itemName(request.id)
                        if app.noticeTimer then os.cancelTimer(app.noticeTimer) end
                        app.noticeText=status;app.noticeTimer=os.startTimer(2)
                    end
                else

                    request.submitError=not ok and result or nil
                    status="Checking task "..request.id
                end
                headerDirty=true;os.queueEvent("inventory_redraw")
            end
            nextTasks=0
        end
        if refreshRequested then refreshRequested=false;nextStorage=0;nextRecipes=0 end
        local now=os.clock()
        if now>=nextTasks then
            local seenJobs={}
            local ok,result=apiResult(tasks.get)
            if ok and type(result)=="table" and type(result.tasks)=="table" then
                app.jobs=result.tasks;app.active=result.active or 0;app.tasksAt=os.clock();app.training=result.training;app.recovery=result.recovery
                app.syncStock(result.stockRevision)
                local notice=result.stockNotice
                if notice and notice.id~=app.lastStockNotice then
                    if app.lastStockNotice~=nil then
                        status=(notice.failed and "Auto stock failed: " or "Auto stock waiting: ")..itemName(notice.item)
                    end
                    app.lastStockNotice=notice.id
                elseif not notice then app.lastStockNotice=false end
                if type(result.maxQueues)=="number" then app.maxQueues=result.maxQueues end
                headerDirty=true;os.queueEvent("inventory_jobs")
                for _,v in ipairs(app.jobs) do seenJobs[v.id]=true;if tracked[v.id] then taskResult(v.id,v) end end
            else app.tasksAt=nil end
            for id,request in pairs(tracked) do if not seenJobs[id] then
                local ok,result=apiResult(tasks.get,id)
                if tracked[id]==request then
                    if ok and taskResult(id,result) then
                        request.misses=0
                    else
                        request.misses=request.misses+1
                        if request.misses>=12 or request.misses>=3 and (not request.confirmed or errorCode(result)=="unknown") then
                            finishTask(id,0,{"Task status unavailable",request.submitError or result or "No response"})
                        end
                    end
                end
            end end
            nextTasks=os.clock()+1
        end
        if #submissions==0 and os.clock()>=nextStorage then
            if refreshStorage() then nextRecipes=0 end
            nextStorage=os.clock()+1
        end
        if #submissions==0 and os.clock()>=nextRecipes then
            refreshRecipes();nextRecipes=os.clock()+2
        end
        if app.tab~="Stock" and os.clock()>=nextNetwork then
            local ok,v=apiResult(api.call,"network.peripherals");if ok and type(v)=="table" then app.peripherals=v end
            local ok,v=apiResult(api.call,"network.config");if ok and type(v)=="table" then app.config=v end
            nextNetwork=os.clock()+3;headerDirty=true;os.queueEvent("inventory_page")
        end

        if #submissions==0 and #previews==0 and #withdrawals==0 and #app.commands==0 then
            local timer=os.startTimer(0.2)
            repeat local e,a=os.pullEvent() until e=="inventory_submit" or (e=="timer" and a==timer)
            os.cancelTimer(timer)
        end
    end
end

-- Compose a whole event in RAM, then send one changed rectangle to the terminal.
-- This prevents a visible clear / background-only / partially drawn button frame.
do
    local nativeDraw=draw
    local rows,shown,dirty={}, {}, {}
    local width,height=0,0
    app.beginFrame=function()
        local w,h=term.getSize(2)
        app.frameW,app.frameH=w,h
        if w~=width or h~=height then
            width,height=w,h;rows,shown,dirty={},{},{}
            local empty=string.rep(string.char(C.black),w)
            for y=1,h do rows[y]=empty;dirty[y]=true end
        end
    end
    draw=function(x,y,data,w,h)
        local solid=type(data)=="number"
        if solid then data=string.rep(string.char(data),w) else h=#data;w=#data[1] end
        if w<=0 or h<=0 then return end
        for i=1,h do
            local yy=y+i
            local old=rows[yy]
            if old then
                local line=solid and data or data[i]
                local nextRow=old:sub(1,x)..line..old:sub(x+w+1)
                if nextRow~=old then rows[yy]=nextRow;dirty[yy]=true end
            end
        end
    end
    app.presentFrame=function()
        local left,right,top,bottom=width,0,nil,nil
        for y in pairs(dirty) do
            local old,new=shown[y],rows[y]
            if old~=new then
                local a,b=1,width
                if old then
                    while a<=b and old:byte(a)==new:byte(a) do a=a+1 end
                    while b>a and old:byte(b)==new:byte(b) do b=b-1 end
                end
                left=min(left,a-1);right=max(right,b)
                top=min(top or y,y);bottom=max(bottom or y,y)
            end
        end
        if top then
            local patch={}
            for y=top,bottom do patch[#patch+1]=rows[y]:sub(left+1,right);shown[y]=rows[y] end
            nativeDraw(left,top-1,patch)
        end
        dirty={}
    end
end

local function eventLoop()
    app.beginFrame();layout(); redrawMain();app.presentFrame()
    local held={}
    local blinkTimer=os.startTimer(0.5)
    local scrollTimer
    local function animate()
        if not scrollTimer and not modal and app.tab=="Stock" and scroll~=target then scrollTimer=os.startTimer(0.05) end
    end
    while true do
        local event,a,b,c,message=os.pullEvent()
        app.beginFrame()
        if event=="mouse_click" or event=="mouse_drag" or event=="mouse_up" then
            b,c=b-mouseBase,c-mouseBase
        end
        if event=="key" then held[a]=true elseif event=="key_up" then held[a]=nil end
        local ctrl=held[keys.leftCtrl] or held[keys.rightCtrl]
        if event=="modem_message" and b==20000+os.getComputerID()%40000 and c==1818 and type(message)=="table" and tracked[message[1]] then

            if message[2]==0 or message[2]==2 then finishTask(message[1],message[2],message[3]) end
        elseif event=="timer" and a==blinkTimer then
            blink=not blink; blinkTimer=os.startTimer(0.5)
            if modal then if modal.kind=="amount" then drawDialog() elseif modal.kind=="setting" then app.drawSetting() elseif modal.kind=="partition" then app.drawPartitionEditor() elseif modal.kind=="extra" then app.drawExtra() end else headerDirty=true end
        elseif event=="timer" and app.pageNoticeTimers[a] then
            app.expirePageNotice(a)
        elseif event=="timer" and a==app.noticeTimer then
            if status==app.noticeText then status="";headerDirty=true end
            app.noticeTimer,app.noticeText=nil,nil
        elseif event=="timer" and a==sortHoldTimer then
            sortHoldTimer=nil
            updateInventory(latestSnapshot,latestRecipes,true)
        elseif event=="timer" and a==scrollTimer then
            scrollTimer=nil
            if not modal and app.tab=="Stock" then
                local distance=target-scroll
                scroll=math.abs(distance)<1 and target or scroll+distance*0.35
                gridDirty=true
            end
        elseif event=="term_resize" then
            layout();if modal then modal.pressed=nil;drawPage() end
            if modal and modal.kind=="extra" then
                app.drawExtra()
            elseif modal and modal.kind=="partition" then
                app.drawPartition()
            elseif modal and (modal.kind=="jobs" or modal.kind=="setting") then
                if modal.kind=="jobs" then drawStatus() else app.drawSetting() end
            elseif modal then
                local m=modal
                local ok=m.kind=="failure" and failureLayout(m) or m.kind=="amount" and dialogLayout(m) or m.kind=="plan" and planLayout(m)
                if ok then
                    if m.kind=="failure" then drawFailure(m) elseif m.kind=="plan" then drawPlan(m) else drawDialog() end
                elseif m.kind=="failure" then table.insert(failures,1,m.raw);modal=nil;redrawMain()
                elseif m.kind=="plan" then closePlan(false) else closeAmountDialog(false) end
            else redrawMain() end
        elseif event=="inventory_storage" then
            local revision=app.catalogRevision
            updateInventory(latestSnapshot,latestRecipes)
            if revision~=app.catalogRevision and modal and modal.kind=="partition" and modal.editor.value~="" and not modal.context then app.drawPartition() end
        elseif event=="inventory_plan" then
            if modal and modal.kind=="plan" and modal.reply then
                modal.result=modal.reply;modal.reply=nil
                if planLayout(modal) then drawPlan(modal)
                else modal.result={ready=false,rows={},detail={"planning","Screen too small to display the complete plan"}};if planLayout(modal) then drawPlan(modal) else closePlan(false) end end
            end
        elseif event=="inventory_jobs" then
            if modal and modal.kind=="jobs" then drawStatus() end
        elseif event=="inventory_page" then
            if modal and modal.kind=="extra" then app.drawExtra() elseif modal and modal.kind=="partition" then app.partitionRefresh() elseif not modal then headerDirty=true end
        elseif event=="inventory_failure" then
            showNextFailure()
        elseif modal then
            if modal.kind=="failure" then failureEvent(event,a,b,c) elseif modal.kind=="plan" then planEvent(event,a,b,c) elseif modal.kind=="jobs" then statusEvent(event,a,b,c) elseif modal.kind=="setting" then app.settingEvent(event,a,b,c,ctrl) elseif modal.kind=="partition" then app.partitionEvent(event,a,b,c,ctrl) elseif modal.kind=="extra" then app.extraEvent(event,a,b,c,ctrl) else dialogEvent(event,a,b,c,ctrl) end
        elseif event=="key" and a==keys.f5 then
            refreshRequested=true;os.queueEvent("inventory_submit")
        elseif app.tab=="Stock" and a==1 and (event=="mouse_click" or event=="mouse_drag" or event=="mouse_up") and app.stockControlEvent(event,b,c) then
        elseif event=="mouse_click" and a==1 and c<16 then
            app.tabClick(b,c)
        elseif app.tab~="Stock" then
            pageEvent(event,a,b,c,ctrl)
        elseif event=="mouse_scroll" then
            target=max(0,min(maxScroll(),target+a*20)); animate()
        elseif event=="mouse_click" then
            if a==1 and c>=32 and c<44 then clickEditor(search,b-3); blink=true; headerDirty=true
            elseif b>=0 and b<gridWidth and c>=gridTop and c<sh then
                local absolute=c-gridTop+shownScroll
                if absolute%pitch<textureSize then
                    local item=shownItems[floor(absolute/pitch)*columns+floor(b/textureSize)+1]
                    if item and byName[item.kind..":"..item.id] then onItemClick(a,item,held[keys.leftShift] or held[keys.rightShift]) end
                end
            end
        else
            local before=search.value
            if edit(search,event,a,ctrl,app.searchInput,128) then
                if search.value~=before then status=""; refilter(true) end
                blink=true; headerDirty=true
            end
        end
        if not modal then showNextFailure() end
        if modal then app.stockPressed=nil;app.stockOver=false end
        if not modal then
            if app.tab=="Stock" then
                if headerDirty then drawHeader() end
                if gridDirty then drawGrid() end
            elseif headerDirty then drawPage() end
            animate()
        end
        app.presentFrame()
    end
end

app.prepareFilterCatalog()
parallel.waitForAll(eventLoop,networkWorker)
