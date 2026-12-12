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
screen.draw()
local d=G(k.file,k.bytes)
a(z(d))
sleep(0)
screen.addText(0,i*8-8,"DONE")
screen.draw()
end
setmetatable(textures,{__index=function(t,k)if type(k)=="string" and not k:find(":",1,true) then return rawget(t,"minecraft:"..k) end end})
screen.clear()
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

local popup = screen.addFrame({
    x = 50,
    y = 50,
    width = 100,
    height = 80,
    value = 0,
    background = 8,
    visible = false,
})

local function xxx()
    popup.visible = false
end

local cancel = popup.addButton({
    x = 0,
    y = 0,
    width = 50,
    height = 30,
    text = "Cancel",
    visible = true,
    active = true,
}):onClick(function() popup.visible = false end)

local function openPopup()
    popup.visible = true
    repeat sleep(0.5); screen.draw()
    until popup.visible == false
end

local sortMode,sortDescending,searchTerm="count",true,""
local rendering,searching=true,true
local mouseBase=0
local A,B,C,D={},{},{{},{}},{}
local E,F,G,H,I,J=1,1,-1,0,-1,0
local K,L,M,N={},{},1,{}
local O,P,X
local Q,R,S,T,U,V=term.drawPixels,math.max,math.abs,os.clock,os.queueEvent,os.pullEvent
blank[25],blank[26]=k,k
local function setRendering(w)
if rendering==w then return end
if not w then
X=term.getPixels(1,8,50,20,true)
end
rendering=w
if w then
if X then Q(1,8,X);X=nil end
K,L,G={},{},-1
U("ir")
end
end
local function onItemClick(type,id)
if type=="middle_click" then
    setRendering(false)
    openPopup(type, id)
    setRendering(true)
end
end
local function aa(w)
return (w:lower():gsub("[_%s]+"," "):gsub("^%s+",""):gsub("%s+$",""))
end
local function ab()
return R(1,c((#B+7)/8-1)*26+1)
end
local function ac()
J=J+1
U("iv")
end
local function ad(w)
local x,y,z={{},{}},{},false
local l,m=sortMode,sortDescending
local n=l~=O or m~=P
local o,p=T()+.025,0
for q,r in ipairs({w.totalItems or {},w.totalFluids or {}}) do
for _,h in pairs(r) do
local s,t=h.name,h.count
local v=textures[s]
if v then
local w=C[q][s]
local A1=w
if not w or w[2]~=t or w[3]~=v then
n=true
z=z or not w
A1={s,t,v,w and w[4] or aa(s:match("^[^:]+:(.*)$") or s)}
A1[8]=q
if w and w[3]==v then
A1[5],A1[6]=w[5],w[6]
end
end
x[q][s]=A1
y[#y+1]=A1
end
p=p+1
if p%128==0 and T()>=o then
sleep(0)
o=T()+.025
end
end
end
if #y~=#A then z,n=true,true end
if not n then return end
if not z then
for i=1,#A do
local v=A[i]
y[i]=x[v[8]][v[1]]
end
end
local function w(x,y)
if l=="count" and x[2]~=y[2] then
if m then return x[2]>y[2] end
return x[2]<y[2]
end
if x[1]==y[1] then return x[8]<y[8] end
if l=="count" or not m then return x[1]<y[1] end
return x[1]>y[1]
end
for i=2,#y do
if w(y[i],y[i-1]) then
table.sort(y,w)
break
end
end
A,C,O,P=y,x,l,m
ac()
end
local function ae()
local y,z=-1
while true do
if y==J then V("iv") end
while y~=J do
local w,x,j=A,searchTerm,J
local v,t=aa(x),w
if v~="" then
t={}
local o=T()+.025
for i=1,#w do
if w[i][4]:find(v,1,true) then
t[#t+1]=w[i]
end
if i%128==0 and T()>=o then
sleep(0)
if j~=J then break end
o=T()+.025
end
end
end
if j==J then
B,H,y=t,H+1,j
if z~=x then
E,F=1,1
else
local w=ab()
E,F=a(E,w),a(F,w)
end
z=x
U("ir")
end
end
end
end
local function af(w)
if not w[7] then
local x=r(w[2])
if not w[6] or w[5]~=x then
w[5],w[6]=x,u(w[3],x)
end
w[7]=true
end
return w[6]
end
local function ag(w,x)
local y=(w-1)*8
if y>=#B then return blank end
local z=D[w]
if z and z[1]==H then
x[w]=z
return z[3]
end
local l,m={},z~=nil
for i=1,8 do
local v=B[y+i]
l[i]=v and af(v)
if m and z[2][i]~=l[i] then m=false end
end
local n
if m then
n=z[3]
else
n={}
local o={}
for i=1,24 do
for j=1,8 do
local v=l[j]
o[j]=v and v[i] or j
if not v then o[j]=blank[1]:sub(1,24) end
end
n[i]=b(o)
end
n[25],n[26]=k,k
end
x[w]={H,l,n}
return n
end
local function ah(w)
local x,y=c((w-1)/26)+1,(w-1)%26
local z,l,m={}, {},1
local n,o
while m<=234 do
local p=ag(x,l)
local q=a(26,y+235-m)
for i=y+1,q do
local v=p[i]
z[m]=v
if v~=K[m] then
n=n or m
o=m
end
m=m+1
end
x,y=x+1,0
end
if n then
Q(0,31+n,{unpack(z,n,o)})
end
D,K,L,M=l,z,B,w
end
local function ai()
while true do
if rendering then
local w=F-E
E=S(w)<.01 and F or E+w*.2
local x=c(E)
if x~=G or I~=H then
ah(x)
G,I=x,H
end
end
if rendering and E~=F then
sleep(0)
else
V("ir")
end
end
end
local function aj()
while true do
local w,x,y,z=V()
if (w=="key" or w=="key_up") and (x==keys.leftShift or x==keys.rightShift) then
N[x]=w=="key"
elseif rendering then
if w=="mouse_scroll" then
F=R(1,a(F+x*20,ab()))
U("ir")
elseif w=="mouse_click" then
y,z=y-mouseBase,z-mouseBase
if y>=0 and y<192 and z>=32 and z<266 then
local v=z+M-33
if v%26<24 then
local t=L[c(v/26)*8+c(y/24)+1]
if t then
    local q=x==1 and ((N[keys.leftShift] or N[keys.rightShift]) and "shift_click" or "left_click") or x==2 and "right_click" or x==3 and "middle_click"
    if q then U("ic",q,t[1]) end
end
end
end
elseif w=="key" and searching then
local v=keys.getName(x)
if x==keys.backspace then
if #searchTerm>0 then
searchTerm=d(searchTerm,1,-2)
screen.subText(3,18,1,searchBG)
ac()
end
elseif x==keys.space or v and v:match("^[a-z]$") then
v=x==keys.space and " " or v
searchTerm=searchTerm..v
screen.addText(3,18,v,searchBG)
ac()
end
end
end
end
end
local function ak()
while true do
ad(s)
sleep(1)
s=storage.get()
end
end
local function al()
while true do
local _,w,x=V("ic")
if rendering then onItemClick(w,x) end
end
end
Q(0,16,246,191,12)
local sw, sh = term.getSize(2)
local w, h = 150, 90

local x = math.floor((sw - w) / 2)
local y = math.floor((sh - h) / 2)

term.drawPixels(x, y, 0, w, h)

local function faa()
    while true do
        screen.draw()
        sleep(0.05)
    end
end

parallel.waitForAll(ak,ae,ai,aj,al,faa)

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
