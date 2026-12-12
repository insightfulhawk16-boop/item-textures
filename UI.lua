local a=[=[3!!!!!!!!1"""""!"!3&&!!!!!!5++@+@++!5%?"/10%!52*)%#32!5%+%7.*7!1""!!!!!!3%#"""#%!3"#%%%#"!3&#&!!!!!5!%%@%%!!1!!!!!!""5!!!@!!!!1!!!!!!"!51))%##"!5/2:642/!5%'%%%%@!5/21-#2@!5/21-12/!59532@11!5@"0112/!5-#"022/!5@21)%%%!5/22/22/!5/22?1)'!1!!"!!!"!1!!"!!!""4)%#"#%)!5!!@!!@!!4"#%)%#"!5/21)%!%!6!?BNF^"?5/2@2222!50202220!5/2"""2/!50222220!5@"("""@!5@"(""""!5?":222/!522@2222!3(#####(!5111112/!52*(*222!5""""""@!52<62222!5246:222!5/22222/!5020""""!5/2222*7!50202222!5?"/112/!5@%%%%%%!5222222/!52222++%!522226<2!52+%+222!52+%%%%%!5@1)%#"@!3("""""(!5"##%))1!3(%%%%%(!5%+2!!!!!5!!!!!!!@2"#!!!!!!5!!/1?2?!5"".4220!5!!/2"2/!5117:22?!5!!/2@"?!4-#0####!5!!?22?105"".4222!1"!"""""!51!11122/4""*&$&*!2""""""#!5!!,6622!5!!02222!5!!/222/!5!!.420""5!!7:2?115!!.4"""!5!!?"/10!3##(###%!5!!2222?!5!!222+%!5!!2266?!5!!2+%+2!5!!222?105!!@)%#@!3%##"##%!1"""""""!3"##%##"!6G:!!!!!!]=]
local u,t={},term.native()
t.setGraphicsMode(2)
local d,c,b,j,h=t.drawPixels,string.char,string.byte,table.concat,math.floor
local f,l,p={},nil,nil
local s=setmetatable({},{__mode="k"})
local mn,mx=math.min,math.max
local sp=peripheral.find("speaker")
local function k(x,y) return x..":"..y end

function u.addFormat(x,y)
    local i=x+y*256
    if f[i] then return i end
    local p,q=c(x),c(y)
    local z={}
    for n=32,126 do
        local o=(n-32)*9+1
        local w=b(a,o)-48
        local r={w=w+1}
        local v={}
        for l=1,8 do
            local e=b(a,o+l)-33
            for g=1,w do
                v[g]=e%2==0 and p or q
                e=h(e/2)
            end
            v[w+1]=p
            r[l]=j(v,"",1,w+1)
        end
        z[n]=r
    end
    f[i]=z
    return i
end

function u.getTextWidth(v,i)
    local z=f[i]
    local w=0
    for n=1,#v do
        local q=b(v,n)
        if z then
            w=w+(z[q] or z[63]).w
        else
            if q<32 or q>126 then q=63 end
            w=w+b(a,(q-32)*9+1)-47
        end
    end
    return w
end

local function i0(v,i)
    local z=f[i]
    if not z then return nil end
    local g,r={},{}
    local w=0
    for n=1,#v do
        local q=z[b(v,n)] or z[63]
        g[n]=q
        w=w+q.w
    end
    for n=1,8 do
        local q={}
        for m=1,#g do q[m]=g[m][n] end
        r[n]=j(q)
    end
    return r,w
end

-- Half-open clipping rectangles: x1,y1,x2,y2.
local function i1(q,x,y,w,h)
    return {mx(q[1],x),mx(q[2],y),mn(q[3],x+w),mn(q[4],y+h)}
end

local function i2(q,x,y,v,w,h)
    local r=i1(q,x,y,w,h)
    local a,b,c,e=r[1],r[2],r[3],r[4]
    if a>=c or b>=e then return end
    if type(v)=="number" then
        d(a,b,v,c-a,e-b)
    elseif a==x and b==y and c==x+w and e==y+h then
        d(x,y,v)
    else
        local z={}
        for n=b-y+1,e-y do
            z[#z+1]=v[n]:sub(a-x+1,c-x)
        end
        d(a,b,z)
    end
end

local function i3()
    local w,h=t.getSize(2)
    return {0,0,w,h}
end

local function i4(q,x,y)
    return x>=q[1] and y>=q[2] and x<q[3] and y<q[4]
end

local function i5()
    if l then return end
    local z={
        [240]=0x413F54,[241]=0x6A6B8C,
        [242]=0xADB3C5,[243]=0x999FB4,
        [244]=0xF2F2F2,[245]=0x9CD3FF,
        [246]=0xDAFFFF,[247]=0x708CBA,
        [248]=0x858899,[249]=0xBBBBBB
    }
    for n,v in pairs(z) do t.setPaletteColor(n,v) end
    l={
        {241,242,243,u.addFormat(243,244)},
        {247,246,245,u.addFormat(245,244)},
        {241,242,248,u.addFormat(248,249)}
    }
end

-- Automatic button size is recalculated when text changes.
local function i6(q)
    return q.width,q.height
end

-- Get current absolute position, effective visibility, activity and clip.
local function i7(q)
    if q==u then return 0,0,i3(),true end
    local z=s[q]
    if not z or not z.p or not q.visible then return end
    local x,y,r,e=i7(z.p)
    if not r then return end
    x,y=x+q.x,y+q.y
    local w,h=i6(q)
    return x,y,i1(r,x,y,w,h),e and q.active~=false
end

local function i8(q)
    local v=p
    while v do
        if v==q then p=nil return end
        local z=s[v]
        v=z and z.p
    end
end

local function i9(q,x,y,r,e)
    local z=s[q]
    if z.k==1 then
        if q.background~=nil and q.background~=false then
            i2(r,x,y,q.background,q.width,q.height)
        end
    elseif z.k==2 then
        local w,hg=i6(q)
        local v=l[not e and 3 or p==q and z.d and 2 or 1]
        i2(r,x,y,240,w,hg)
        i2(r,x+1,y+1,v[1],w-2,hg-2)
        i2(r,x+1,y+1,v[2],w-2,hg-3)
        i2(r,x+2,y+2,v[3],w-4,hg-5)
        local a=z.r and z.v==q.text and z.i==v[4]
        if not a then
            z.r,z.w=i0(q.text,v[4])
            z.v,z.i=q.text,v[4]
        end
        if z.w>0 then
            local a=i1(r,x+2,y+2,w-4,hg-5)
            i2(a,x+h((w-z.w)/2),y+2+h((hg-13)/2),z.r,z.w,8)
        end
    elseif z.k==3 then
        if z.c and z.c>z.o then
            i2(r,x+z.o,y,z.i%256,z.c-z.o,8)
        end
        for n=1,#z.r do
            local v=z.r[n]
            i2(r,x+v.o,y,v.r,v.w,8)
        end
    end
end

local function ia(q,x,y,r,e)
    if not r or r[1]>=r[3] or r[2]>=r[4] then return end
    i9(q,x,y,r,e)
    local z=s[q]
    if not z.a then return end
    for n=1,#z.a do
        local v=z.a[n]
        if v.visible then
            local w,h=i6(v)
            local a,b=x+v.x,y+v.y
            ia(v,a,b,i1(r,a,b,w,h),e and v.active~=false)
        end
    end
end

local function ib(q)
    local x,y,r,e=i7(q)
    if r then ia(q,x,y,r,e) end
end

-- Rebuild cached text rows only when text changes; no per-pixel rendering loop.
local function ic(q)
    local z=s[q]
    z.r={}
    local g=z.g
    local n=1
    while n<=#g do
        local o=g[n].o
        local w=0
        local r={}
        for l=1,8 do r[l]={} end
        local m=0
        repeat
            local v=g[n].r
            m=m+1
            for l=1,8 do r[l][m]=v[l] end
            w=w+v.w
            n=n+1
        until not g[n] or g[n].o~=o+w
        for l=1,8 do r[l]=j(r[l]) end
        z.r[#z.r+1]={o=o,w=w,r=r}
    end
    local w=mx(z.o,z.c or 0)
    for n=1,#z.r do w=mx(w,z.r[n].o+z.r[n].w) end
    q.width=w
end

local id
local function ie(q,v,n)
    if v.x==nil or v.y==nil then error("x and y required",3) end
    local r={x=v.x,y=v.y}
    local z={k=n,p=q,visible=v.visible~=false,active=v.active~=false}
    s[r]=z
    if n==1 then
        assert(v.width and v.height,"frame width and height required")
        r.width,r.height,r.background=v.width,v.height,v.background
    elseif n==2 then
        i5()
        assert(type(v.text)=="string","button text required")
        r.text=v.text
        r.width,r.height=v.width,v.height
        z.cb={}
        function r:onClick(v)
            assert(type(v)=="function","callback must be a function")
            z.cb[#z.cb+1]=v
            return self
        end
    elseif n==3 then
        r.width,r.height=0,8
    end
    setmetatable(r,{
        __index=function(q,k)
            if k=="visible" or k=="active" then return z[k] end
            if n==2 then
                if k=="width" then return mx(8,u.getTextWidth(q.text)+8) end
                if k=="height" then return 13 end
            end
        end,
        __newindex=function(q,k,v)
            if k=="visible" or k=="active" then
                z[k]=v~=false and v~=nil
                if not z[k] then i8(q) end
            else
                rawset(q,k,v)
            end
        end
    })
    local a=s[q].a
    a[#a+1]=r
    function r.draw() ib(r) return r end
    function r.getAbsolutePosition()
        local x,y=r.x,r.y
        local q=s[r].p
        while q and q~=u do
            x,y=x+q.x,y+q.y
            q=s[q].p
        end
        return x,y
    end
    function r.remove()
        local q=z.p
        if not q then return r end
        local a=s[q].a
        for n=#a,1,-1 do
            if a[n]==r then table.remove(a,n) break end
        end
        if z.k==3 then
            local m=s[q].m
            if m[z.key]==r then m[z.key]=nil end
        end
        z.p=nil
        r.visible=false
        if p and not i7(p) then p=nil end
        return r
    end
    if n==1 then id(r) end
    return r
end

-- Each container has its own children and text-coordinate map.
id=function(q)
    local z=s[q]
    z.a,z.m={},{}
    function q.addFrame(v) return ie(q,v,1) end
    function q.addButton(v) return ie(q,v,2) end
    q.addFormat=u.addFormat
    q.getTextWidth=u.getTextWidth
    function q.setText(x,y,v,i,o)
        local g=f[i]
        if not g or #v==0 then return end
        local key=k(x,y)
        local r=z.m[key]
        if not r then
            r=ie(q,{x=x,y=y},3)
            z.m[key]=r
            s[r].key=key
        end
        local e=s[r]
        if o==nil or not e.g then
            e.g,e.o,e.i,e.c={},0,i,nil
        end
        local a=o or 0
        for n=1,#v do
            local w=g[b(v,n)] or g[63]
            e.g[#e.g+1]={o=a,r=w}
            a=a+w.w
        end
        e.o=a
        ic(r)
        return r
    end
    function q.renderText(x,y,v,i)
        if type(v)~="string" or #v~=1 then v="?" end
        return q.setText(x,y,v,i)
    end
    function q.addText(x,y,v,i)
        local r=z.m[k(x,y)]
        if r then
            local e=s[r]
            return q.setText(x,y,v,i or e.i,e.o)
        elseif i then
            return q.setText(x,y,v,i)
        end
    end
    function q.subText(x,y,n)
        local r=z.m[k(x,y)]
        if not r then return end
        local e=s[r]
        n=mn(n or 1,#e.g)
        if n<=0 then return r end
        local o=e.o
        for l=1,n do e.g[#e.g]=nil end
        local a=e.g[#e.g]
        e.o=a and a.o+a.r.w or 0
        e.c=mx(e.c or 0,o)
        ic(r)
        return r
    end
    function q.clear()
        for n=#z.a,1,-1 do z.a[n].remove() end
        return q
    end
end

s[u]={k=0}
id(u)
function u.draw() ib(u) end

-- Reverse drawing order for hit detection. Frames with a background block
-- clicks through empty space; transparent frames do not.
local function ig(q,x,y,r,e,a,b)
    if not i4(r,a,b) then return nil end
    local z=s[q]
    if z.a then
        for n=#z.a,1,-1 do
            local v=z.a[n]
            if v.visible then
                local w,h=i6(v)
                local x,y=x+v.x,y+v.y
                local q,e=ig(v,x,y,i1(r,x,y,w,h),e and v.active~=false,a,b)
                if q then return q,e end
            end
        end
    end
    if z.k==2 or z.k==1 and q.background~=nil and q.background~=false then
        return q,e
    end
end

-- Set to 1 if your graphics mod emits one-based pixel mouse coordinates.
local mo=0
function u.setMouseOffset(n) mo=n end
function u.handleEvent(e,n,x,y)
    if e~="mouse_click" and e~="mouse_drag" and e~="mouse_up" then return false end
    if n~=1 or type(x)~="number" or type(y)~="number" then return false end
    x,y=x-mo,y-mo
    if p then
        local a,b,r,e=i7(p)
        if not r or not e then p=nil end
    end
    if e=="mouse_click" then
        p=nil
        local q,e=ig(u,0,0,i3(),true,x,y)
        if not q then return false end
        if e and s[q].k==2 then
            p=q
            s[q].d=true
        end
        return true
    elseif p then
        local q=p
        local z=s[q]
        local a,b,r,v=i7(q)
        local top=ig(u,0,0,i3(),true,x,y)
        v=v and i4(r,x,y) and top==q
        z.d=v
        if e=="mouse_up" then
            p=nil
            z.d=false
            if v then
                if sp then
                    pcall(sp.playSound,"minecraft:ui.button.click",0.5,1)
                end
                for n=1,#z.cb do z.cb[n](q,x-a,y-b) end
            end
        end
        return true
    end
    return false
end

u.buttonEvent=u.handleEvent
return u
