local api = require("api")

local quarantine = api.quarantine
local network = api.network
local recipes = api.recipes
local tasks = api.tasks
local storage = api.storage

local screen = require("UI")

local white = screen.addFormat(15, 0)

local format = white

local searchBG = screen.addFormat(246, 0)

local function printTable(tbl, x, y)
    x, y = x or 0, y or 0

    if type(tbl) ~= "table" then
        screen.setText(x, y, tostring(tbl), format)
        return y + 9
    end

    for key, value in pairs(tbl) do
        if type(value) == "table" then
            screen.setText(x, y, tostring(key) .. ":", format)
            y = printTable(value, x + 8, y + 9)
        else
            screen.setText(x, y,
                tostring(key) .. ": " .. tostring(value), format)
            y = y + 9
        end
    end

    return y
end

local textureSize=24
local textures={}
do
assert(textureSize==16 or textureSize==24 or textureSize==32,"Invalid textureSize")
local b,s,c,f,m=string.byte,string.sub,string.char,math.floor,math.min
local function u(d,p)local a,h=b(d,p,p+1) assert(h,"Truncated u16") return a+h*256 end
local function v(d,p)local a,h,i,j=b(d,p,p+3) assert(j,"Truncated u32") return a+h*256+i*65536+j*16777216 end
local t=os.clock()
local function y()if os.clock()-t>=0.1 then sleep(0) t=os.clock() end end
local function z(d)
assert(s(d,1,4)=="CCL1","Invalid CCL1")
local e,p,n,k,q,r=v(d,5),9,0,4096,{},""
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
term.setGraphicsMode(2)
local U="https://raw.githubusercontent.com/insightfulhawk16-boop/item-textures/main/"..textureSize.."/"
local D,E={},{}
local F="icons/"..textureSize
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
local function R(p)
local h=assert(fs.open(p,"rb"))
local d=h.readAll()
h.close()
return d
end
local function C(n,k)
for _,p in ipairs(D) do
local a=fs.combine(fs.combine(p,F),n)
if fs.exists(a) and not fs.isDir(a) then
if not k or fs.getSize(a)==k then return a end
end
end
end
local function Q(p)
local n=fs.getFreeSpace(p)
return n=="unlimited" and math.huge or n
end
local function W(n,d)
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
local h=assert(fs.open(fs.combine(a,n..".part"..j),"wb"))
h.write(s(d,o,o+k-1))
h.close()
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
if k and l==k then return table.concat(a) end
end
local function G(n,k)
local d=J(n,k)
if d then return d,true end
local h,e=http.get(U..n,nil,true)
assert(h,n..": "..tostring(e))
d=h.readAll()
h.close()
assert(not k or #d==k,"Incomplete download: "..n)
W(n,d)
return d,false
end
local function V(M)
return M and M.format=="CCI2" and M.size==textureSize and type(M.chunks)=="table" and #M.chunks>0 and type(M.palette)=="table" and #M.palette==240
end
local M
do
local p=C("manifest.json")
if p then
M=textutils.unserializeJSON(R(p))
end
if not V(M) then
local h,e=http.get(U.."manifest.json",nil,true)
assert(h,e)
local d=h.readAll()
h.close()
M=textutils.unserializeJSON(d)
assert(V(M),"Invalid manifest")
W("manifest.json",d)
end
end
for i=1,#M.palette do term.setPaletteColor(i+15,M.palette[i]) end
local function a(d)
assert(s(d,1,4)=="CCI2","Invalid CCI2")
local S=b(d,5)
assert(S==textureSize,"Invalid size")
local n=v(d,6)
local p=10+n*S*S
local k=v(d,p)
p=p+4
local q={}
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
for i=1,S do r[i]=s(d,o,o+S-1) o=o+S end
q[j]=r
end
textures[h]=q[j]
y()
end
assert(p==#d+1,"Invalid CCI2 size")
end
local P=#M.chunks
for i=1,P do
local k=M.chunks[i]
local p=C(k.file,k.bytes)
screen.setText(0,i*8-8,"["..i.."/"..P.."] "..(p and "Loading textures... " or "Downloading textures... "),white)
local d=G(k.file,k.bytes)
a(z(d))
sleep(0)
screen.addText(0,i*8-8,"DONE")
end
setmetatable(textures,{__index=function(t,k)if type(k)=="string" and not k:find(":",1,true) then return rawget(t,"minecraft:"..k) end end})
term.clear()
end

local s=storage.get()
local a,b,c=math.min,table.concat,math.floor
local d,e,f=string.sub,string.rep,bit32.band
local g,h,i=8,24,24
local j=e("\15",h)
local k=e("\15",g*h)
local blank={}
for l=1,i do blank[l]=k end

local function m(n)
    local o,p,q={},{},#n
    for r=1,q,g do
        local t={}
        for u=1,i do
            for v=1,g do local w=n[r+v-1];p[v]=w and w[u] or j end
            t[u]=b(p)
        end
        o[#o+1]=t
    end
    return o
end

local n={
    ["0"]={7,5,5,5,7},["1"]={2,6,2,2,7},["2"]={7,1,7,4,7},["3"]={7,1,7,1,7},
    ["4"]={5,5,7,1,1},["5"]={7,4,7,1,7},["6"]={7,4,7,5,7},["7"]={7,1,1,1,1},
    ["8"]={7,5,7,5,7},["9"]={7,5,7,1,7},K={5,5,6,5,5},M={5,7,7,5,5},
    G={7,4,5,5,7},T={7,2,2,2,2},P={7,5,7,4,4},E={7,4,6,4,7},["."]={0,0,0,0,1}
}

local o={"","K","M","G","T","P","E"}
local p,q={},{}

local function r(t)
    t=c(t)
    if t<1000 then return tostring(t) end
    local u=1
    while t>=1000 and u<#o do t=t/1000;u=u+1 end
    if t<10 then return string.format("%.1f",c(t*10)/10)..o[u] end
    return tostring(a(999,c(t)))..o[u]
end

local function t(u)
    if p[u] then return p[u] end
    local v,w={},#u*4-1
    for x=1,5 do
        local y,z={},{}
        for A=1,w do
            local B=(A-1)%4
            y[A]=B~=3 and f(n[d(u,c((A-1)/4)+1,c((A-1)/4)+1)][x],2^(2-B))~=0
        end
        local A=1
        while A<=w do
            local B=A+1
            while B<=w and y[B]==y[A] do B=B+1 end
            z[#z+1]={A,B-1,y[A] and e("\0",B-A) or false};A=B
        end
        v[x]=z
    end
    p[u]=v
    return v
end

local function u(v,w)
    local x,y,z=t(w),#v,#v[1]-(#w*4-1)
    local A,B={},{}
    for C=1,y-5 do A[C]=v[C] end
    for C=1,5 do
        local D,E=v[y-5+C],x[C]
        B[1]=d(D,1,z)
        for F=1,#E do local G=E[F];B[F+1]=G[3] or d(D,z+G[1],z+G[2]) end
        A[y-5+C]=b(B,"",1,#E+1)
    end
    return A
end

local sortMode="count"
local sortDescending=true
local searchTerm=""

local function v(w)
    return (w:lower():gsub("[_%s]+"," "):gsub("^%s+",""):gsub("%s+$",""))
end

local function prepareInventory(w,x)
    local y,z,A,B,C={},{},{},{},{}
    local D,E=os.clock(),v(x or "")
    for _,F in ipairs({w.items or {},w.fluids or {}}) do
        for G,H in pairs(F) do
            local I=textures[G]
            if I and (E=="" or v(G:match("^[^:]+:(.*)$") or G):find(E,1,true)) then
                B[#B+1]={G,H,I}
            end
            if os.clock()-D>=0.025 then sleep(0);D=os.clock() end
        end
    end
    local F,G=sortMode,sortDescending
    table.sort(B,function(H,I)
        if F=="count" then
            if H[2]~=I[2] then
                if G then return H[2]>I[2] else return H[2]<I[2] end
            end
            return H[1]<I[1]
        end
        if G then return H[1]>I[1] else return H[1]<I[1] end
    end)
    for H,I in ipairs(B) do
        local J,K,L=I[1],I[2],I[3]
        local M,N=r(K),q[J]
        if not N or N[1]~=M or N[3]~=L then N={M,u(L,M),L} end
        C[J]=N;y[H]=N[2];z[H]=J;A[H]=K
        if os.clock()-D>=0.025 then sleep(0);D=os.clock() end
    end
    q=C
    return m(y),z,A
end

local rows,ids,counts=prepareInventory(s,searchTerm)
local rowPos=1

for i=rowPos, rowPos+8 do
    if rows[i] then
        term.drawPixels(0, (i-rowPos)*26+32, rows[i])
    end
end


local function updateScroll()
    while true do
        local event, delta = os.pullEvent("mouse_scroll")

        if event == "mouse_scroll" then
            if delta > 0 then
                rowPos = rowPos + 1
            else
                rowPos = rowPos - 1
            end

            screen.setText(100,150, tostring(rowPos), white)

            if rowPos < 1 then rowPos = 1 end
        end
    end
end

local searching = true

local function updateSearch()
    term.drawPixels(1,8,246,50,20)

    while true do
        if searching then
            local event, key, isHeld = os.pullEvent("key")
            local name = keys.getName(key)
            local changed = false

            if key == keys.backspace then
                if #searchTerm > 0 then
                    searchTerm = searchTerm:sub(1,-2)
                    screen.subText(1,18,1,searchBG)
                    changed = true
                end
            elseif name and name:match("^[a-z]$") then
                searchTerm = searchTerm .. name
                screen.addText(1,18,name,searchBG)
                changed = true
            elseif key == keys.space then
                searchTerm = searchTerm .. " "
                screen.addText(1,18," ",searchBG)
                changed = true
            end

            if changed then
                rowPos = 1
                rows,ids,counts = prepareInventory(s,searchTerm)
            end
        else
            sleep(0.1)
        end
    end
end

local function fixedScroll()
    while true do
        local currentRows = rows
        local first = rowPos

        for i = 0, 8 do
            term.drawPixels(0,i+32+rowPos, currentRows[tonumber(first/26 + i)] or blank)
        end

        sleep(0.1)
    end
end

local function storageRefresh()
    while true do
        s = storage.get()
        rows,ids,counts=prepareInventory(s, searchTerm)

        sleep(1)
    end
end

parallel.waitForAll(updateScroll, fixedScroll, storageRefresh, updateSearch)
-- os.pullEvent("key")

-- quarantine.list()
-- quarantine.get(name)
-- quarantine.add(name, reason)
-- quarantine.set(name, reason)
-- quarantine.delete(name)

-- network.list()
-- network.get(id)
-- network.add(id, value)
-- network.set(id, value)
-- network.delete(id)
-- network.peripherals()

-- recipes.list()
-- recipes.get(id)
-- recipes.add(item, recipe)
-- recipes.set(id, recipe, newItemName)
-- recipes.storage(refresh)-- recipes.delete(id)
-- recipes.machines(id, machines)


-- tasks.get()
-- tasks.get(includeHistory)
-- tasks.get(id)
-- tasks.submit(item, count, id, deadline)
-- tasks.cancel(id)

-- storage.get()

-- api.id()
-- api.call(command, ...)
-- api.timeout = 10
