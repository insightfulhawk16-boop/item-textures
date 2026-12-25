-- Run with Lua 5.2+ from the extracted project root.
-- The controller runs with an in-memory CC environment and a simulated
-- clock. Capture its closures at the normal main loop entry point. No
-- test hooks or additional modules are installed on the computer.
local file=assert(io.open("controller/startup.lua"))
local code=file:read("*a");file:close()
local count
code,count=code:gsub('parallel%.waitForAny%(table%.unpack%(h%)%)',[[capture{
    extra=extras,provider=P,network=cf,plan=plan,submit=submit,
    tick=loop,transfer=worker,req=req,history=ht,queue=qs,locked=lk,
    quarantine=qt,ds=ds,ts=ts,session=se,tx=tx,scan=scan,scend=scend,
    reservations=function()return rs,sp end,
    db=function()return db end
}]])
assert(count==1)
local function copy(x)
    if type(x)~="table" then return x end
    local y={};for k,v in pairs(x) do y[k]=copy(v) end;return y
end
local function repr(x)
    if type(x)=="number" then return string.format("%.15g",x) end
    if type(x)=="string" then return string.format("%q",x) end
    if type(x)~="table" then return tostring(x) end
    local keys={};for k in pairs(x) do keys[#keys+1]=k end
    table.sort(keys,function(a,b)return tostring(a)<tostring(b) end)
    local rows={}
    for _,k in ipairs(keys) do rows[#rows+1]="["..repr(k).."]="..repr(x[k]) end
    return "{"..table.concat(rows,",").."}"
end
local function eq(a,b,where)
    assert(repr(a)==repr(b),(where or "mismatch").." expected "..repr(b)..", got "..repr(a))
end
local function item(name,n,nbt,limit)
    return {name=name,count=n,nbt=nbt,maxCount=limit or 64}
end
local function box(size,items,tanks)
    return {size=size,items=items or {},fluids=tanks,limits={},calls={}}
end
local function sum(inv,name)
    local total=0
    for _,x in pairs(inv.items) do if x.name==name then total=total+x.count end end
    return total
end
local function move(a,b,s,n,z)
    local x=a.items[s];if not x then return 0 end
    assert(z and z>=1 and z<=b.size,"bad destination slot")
    local y=b.items[z]
    if y and (y.name~=x.name or y.nbt~=x.nbt) then return 0 end
    local limit=math.min(x.maxCount,b.limits[z] or 64)
    n=math.min(n,x.count,limit-(y and y.count or 0))
    if n<=0 then return 0 end
    if b.reject and b.reject(x,s,z,n) then return 0 end
    if b.shorten then n=math.min(n,b.shorten(x,s,z,n)) end
    if n==0 then return 0 end
    if not y then y=copy(x);y.count=0;b.items[z]=y end
    x.count=x.count-n;y.count=y.count+n
    if x.count==0 then a.items[s]=nil end
    return n
end
local function boot(devices,recipes,config)
    local cfg={machines={},itemContainers={vault=true},fluidContainers={},stack={},cap={},keep={},
        commandBox="tbox",diskDrives={},maxQueues=4,maxPending=128,orderTimeout=3600,limit=4096,scanTimeout=1}
    for k,v in pairs(config or {}) do cfg[k]=v end
    devices.tbox=devices.tbox or box(27)
    devices.vault=devices.vault or box(32)
    local mock={t=100000,log={},packets={},clockTicks=0,devices=devices}
    local fsdata={}
    local objects={}
    local function serialise(x)
        local s=repr(x);objects[s]=copy(x);return s
    end
    local function decode(s)
        if s=="{}" then return {} end
        if s=='{"n":0}' then return {n=0} end
        if s=='{"imports":{},"exports":{}}' then return {imports={},exports={}} end
        return copy(objects[s])
    end
    fsdata["network.json"]=serialise(cfg)
    fsdata["recipes.json"]=serialise(recipes or {})
    mock.fs=fsdata
    local fs={}
    function fs.exists(k)return fsdata[k]~=nil end
    function fs.delete(k)fsdata[k]=nil end
    function fs.getSize(k)return #fsdata[k] end
    function fs.move(a,b)fsdata[b]=assert(fsdata[a]);fsdata[a]=nil end
    function fs.open(k,mode)
        if mode=="w" then fsdata[k]="" end
        return {readAll=function()return fsdata[k] end,write=function(s)fsdata[k]=s end,
            writeLine=function(s)mock.log[#mock.log+1]=s end,close=function()end}
    end
    local os={}
    function os.getComputerID()return 17 end
    function os.clock()return mock.t/1000 end
    function os.epoch()return mock.t end
    function os.queueEvent()end
    function os.startTimer()mock.clockTicks=mock.clockTicks+1;return mock.clockTicks end
    function os.cancelTimer()end
    function os.pullEvent(filter)return coroutine.yield(filter) end
    local function sleep(s)
        mock.t=mock.t+math.max(50,math.floor(s*1000+.5))
        if mock.onsleep then mock.onsleep(mock,s) end
        assert(mock.t<10000000,"hung sample")
    end
    local modem={getNameLocal=function()return "controller" end,isWireless=function()return false end,
        open=function()end,transmit=function(c,b,v)mock.packets[#mock.packets+1]={c,b,copy(v)} end}
    local per={}
    function per.find(_,fn)if fn("modem",modem) then return modem end end
    function per.getNames()
        local t={};for n in pairs(devices) do t[#t+1]=n end;table.sort(t);return t
    end
    function per.getType(n)return n and (n:gsub("_%d+$","")) end
    function per.hasType(n,k)
        local d=devices[n]
        return not not (d and (k=="inventory" and d.size or k=="fluid_storage" and d.fluids or per.getType(n)==k))
    end
    function per.isPresent(n)return devices[n]~=nil end
    function per.getMethods(n)
        return devices[n].relay and {"getOutput","setOutput"} or {}
    end
    function per.call(n,method,...)
        local inv=assert(devices[n],"missing peripheral "..tostring(n))
        inv.calls[method]=(inv.calls[method] or 0)+1
        if inv.hook then inv.hook(method,...) end
        local a,b,c,d=...
        if method=="list" then
            if inv.yieldList then coroutine.yield("inventory") end
            return copy(inv.items)
        end
        if method=="size" then return inv.size end
        if method=="getItemLimit" then assert(a<=inv.size);return inv.limits[a] or 64 end
        if method=="getItemDetail" then return copy(inv.items[a]) end
        if method=="pushItems" then return move(inv,devices[a],b,c,d) end
        if method=="pullItems" then return move(devices[a],inv,b,c,d) end
        if method=="tanks" then
            if inv.badTank then error("Unsupported") end
            local t={}
            for k,v in pairs(inv.fluids) do if v>0 then t[#t+1]={name=k,amount=v} end end
            return t
        end
        if method=="pushFluid" then
            local dst=devices[a]
            local amt=math.min(b,inv.fluids[c] or 0,dst.fluidStep or math.huge)
            if dst.fluidCapacity then amt=math.min(amt,dst.fluidCapacity-(dst.fluids[c] or 0)) end
            inv.fluids[c]=(inv.fluids[c] or 0)-amt
            dst.fluids[c]=(dst.fluids[c] or 0)+amt
            return amt
        end
        if method=="setOutput" then
            if inv.failed and b then return end
            if b and not inv.relay[a] and a=="top" then
                inv.edges=(inv.edges or 0)+1
                if inv.onpulse then inv.onpulse() end
            end
            inv.relay[a]=b;return
        end
        if method=="getOutput" then return inv.relay[a] or false end
        error("Unexpected peripheral method "..method)
    end
    local function resume(co,...)
        local ok,e=coroutine.resume(co,...)
        if not ok then error(debug.traceback(co,tostring(e)),0) end
        return e
    end
    local parallel={}
    function parallel.waitForAll(...)
        local pending={}
        for _,fn in ipairs({...}) do
            local co=coroutine.create(fn)
            local filter=resume(co)
            if coroutine.status(co)~="dead" then pending[co]=filter or false end
        end
        while next(pending) do
            local event=table.pack(coroutine.yield())
            for co,filter in pairs(pending) do
                if not filter or filter==event[1] then
                    local nextFilter=resume(co,table.unpack(event,1,event.n))
                    if coroutine.status(co)=="dead" then pending[co]=nil else pending[co]=nextFilter or false end
                end
            end
        end
    end
    local env=setmetatable({capture=function(x)mock.c=x end,peripheral=per,
        os=os,fs=fs,parallel=parallel,sleep=sleep,textutils={serialiseJSON=serialise,unserialiseJSON=decode}},{__index=_G})
    -- Only disk chunking is stubbed, leaving plan validation and commit intact.
    local startup=code:gsub('local bk=bank%(function%(%)return cf end%)',[[local bk={
        refresh=function()end,missing={},info=function()return {migrated=true}end,
        save=function()return true end
    }]])
    assert(load(startup,"@controller/startup.lua","t",env))()
    local c=assert(mock.c,table.concat(mock.log,"\n"))
    local main=coroutine.create(c.tick)
    local transfer=coroutine.create(c.transfer)
    local nextEvent
    function mock.step(ms,event)
        mock.t=mock.t+(ms or 50)
        nextEvent=resume(main,event or nextEvent or "timer",mock.clockTicks)
        resume(transfer,"transfer")
    end
    function mock.order(k,n,id,deadline)
        assert(c.submit(50,{k,n,id or "test",deadline}))
        mock.step()
        if c.history[id or "test"] then error(repr(c.history[id or "test"])) end
        return assert(c.queue[id or "test"])
    end
    function mock.cancel(id)c.req(1818,50,{"cancel",id or "test"}) end
    function mock.done(id,status)
        local t=c.history[id or "test"]
        assert(t,"task unfinished "..repr(mock.log))
        eq(t[2],status or 2,"finish "..repr(t[4]))
        if not next(c.queue) then
            local a,b=c.reservations()
            assert(not next(a) and not next(b) and not next(c.locked) and not next(c.tx))
            assert(not next(c.extra.writers) and not next(c.extra.waiters))
            assert(not fsdata.active)
        end
        return t
    end
    function mock.sample(name,ff,stop,io)
        local s={id="sample",mode=io and 2 or 1,fromBox=true,sel=name,io=io or {},ff=ff or {},lease=math.huge}
        return c.extra.train(s,stop)
    end
    return mock
end
local passed=0
local function test(label,fn)
    local ok,e=xpcall(fn,debug.traceback)
    if not ok then error(label.."\n"..tostring(e),0) end
    passed=passed+1;print("ok",passed,label)
end
local function pattern(name,slots,out,amount,extras,fluids)
    return {{name},amount or 1,slots,fluids or {},out,64,64,extras or {},{{},{}}}
end
local function oven(name)
    return pattern(name or "mi:oven",{{"coal",1,1}},2)
end

test("3:2:5, four input stacks, separate output and before-state stock",function()
    local inv=box(4);local out=box(4,{item("product",7)})
    local vault=box(32,{item("a",64),item("a",64),item("b",64),item("c",64),item("c",64),item("c",64)})
    local r=pattern("line",{{"a",1,3},{"b",2,2},{"c",3,5}},1)
    local m=boot({vault=vault,feed=inv,out=out},{product={r}},{machines={line={{"feed","out",false,false}}}})
    m.order("product",30)
    eq({sum(inv,"a"),sum(inv,"b"),sum(inv,"c")},{63,42,105})
    m.step();m.step(900)
    eq(inv.calls.list,1);eq(out.calls.list,1)
    inv.items={};out.items[1].count=28
    m.step(100);m.step()
    eq(sum(out,"product"),7);eq(sum(vault,"product"),21)
    eq({sum(inv,"a"),sum(inv,"b"),sum(inv,"c")},{27,18,45})
    m.step();inv.items={};out.items[1].count=16
    m.step(1000);m.step();m.done()
    eq(sum(out,"product"),7);eq(sum(vault,"product"),30)
end)
test("existing stack, reduced slot capacity, ignore old output and unrelated stock",function()
    local inv=box(3,{item("coal",12),item("coke",3),item("tool",1)})
    inv.limits[1]=16
    local m=boot({["mi:oven_1"]=inv,vault=box(6,{item("coal",20)})},{coke={oven()}})
    m.order("coke",10);m.step()
    eq(sum(inv,"coal"),16)
    inv.items[1].count=12;inv.items[2].count=7
    m.step(1000);m.step();m.step()
    eq(sum(inv,"coal"),16);eq(sum(inv,"tool"),1);eq(sum(inv,"coke"),3)
    m.cancel();m.step();m.step(5100);m.done(nil,0)
    eq(sum(inv,"coal"),12);eq(sum(m.devices.vault,"coal"),16)
    assert(not next(m.c.quarantine))
end)
test("two separately scanned ovens run together and respect distinct quotas",function()
    local a,b=box(2),box(2)
    local m=boot({["mi:oven_1"]=a,["mi:oven_2"]=b,vault=box(10,{item("coal",15)})},
        {coke={oven("mi:oven_1"),oven("mi:oven_2")}})
    m.order("coke",15);m.step()
    eq({sum(a,"coal"),sum(b,"coal")},{8,7})
    b.items={[2]=item("coke",7)}
    m.step(1000);m.step()
    eq(sum(m.devices.vault,"coke"),7)
    a.items={[2]=item("coke",8)}
    m.step(1000);m.step();m.done()
    eq(sum(m.devices.vault,"coke"),15)
end)
test("machine can wait past legacy timeouts and cancel back to original source",function()
    local inv=box(2)
    local m=boot({["mi:oven_1"]=inv,vault=box(6,{item("coal",11)})},{coke={oven()}},
        {machineTimeout=1,idleTimeout=1,orderTimeout=1})
    m.order("coke",5);m.step();m.step(4000000)
    assert(m.c.queue.test and not next(m.c.quarantine))
    m.cancel();m.step();m.step();m.done(nil,0)
    eq(sum(m.devices.vault,"coal"),11);eq(sum(inv,"coal"),0)
    assert(not next(m.c.quarantine))
end)
test("scan stacked coke, pre-existing product, non-empty hybrid tank",function()
    local inv=box(2,{[2]=item("coke",6)},{water=500})
    local tbox=box(27,{[1]=item("coke",1),[4]=item("coal",1)})
    local m=boot({tbox=tbox,["mi:oven_1"]=inv})
    m.onsleep=function()if inv.items[1] then inv.items[1]=nil;inv.items[2].count=7 end end
    local r=m.sample("mi:oven_1").coke[1]
    eq(r[2],1);eq(r[3],{{"coal",1,1}});eq(r[4],{});eq(r[9],{{},{}})
    eq(sum(inv,"coke"),6);eq(inv.fluids.water,500)
    eq(tbox.items[1].count,2);assert(not tbox.items[2])
end)
test("scan detects a new item after several unchanged polls and ignores a partial old tank",function()
    local inv=box(3,{[3]=item("old",4)},{coolant=450})
    local tbox=box(27,{[1]=item("coke",63),[2]=item("coke",22,"variant"),[4]=item("coal",2)})
    local m=boot({tbox=tbox,["mi:oven_1"]=inv},{},{machinePollInterval=.5})
    m.onsleep=function()
        if m.t>=104000 and inv.items[1] then
            inv.items[1]=nil;inv.items[2]=item("coke",3)
        end
    end
    local result=m.sample("mi:oven_1")
    eq(result.coke[1][2],3);assert(not result.old)
    eq(tbox.items[1].count,64);eq(tbox.items[2].count,22);eq(tbox.items[3].count,2)
    eq(inv.items[3].count,4);eq(inv.fluids.coolant,450)
    assert(m.t>=104000 and m.t<=105000)
end)
test("type selector, sample save, mixer baseline changes and per-fluid output",function()
    local inv=box(3,{}, {["minecraft:water"]=1600,lubricant=500,syrup=250})
    local tank=box(nil,{}, {["minecraft:water"]=1000})
    local dst=box(nil,{}, {})
    local m=boot({["modern_industrialization:steel_mixer_7"]=inv,
                  tbox=box(27,{[4]=item("dust",2)}),tank=tank,dst=dst},{},{fluidContainers={tank=true,dst=true}})
    local ex=m.c.extra
    local ok,s=ex.scanAPI("scan.begin",{mode=1,sel="modern_industrialization:steel_mixer",ticket="abc",io={},ff={["minecraft:water"]=1000}},nil,nil,15)
    assert(ok,repr(s));eq(s.machine,"modern_industrialization:steel_mixer_7")
    m.onsleep=function()
        if inv.items[1] then
            inv.items[1]=nil;inv.items[2]=item("mix",1)
            inv.fluids["minecraft:water"]=1800;inv.fluids.syrup=400
        end
    end
    ex.scanStep()
    local ok,status=ex.scanAPI("scan.status","abc",nil,nil,15)
    assert(ok,repr(status));eq(status.state,"confirm",status.message)
    eq(status.recipes.mix[1][4],{{"minecraft:water",800}})
    eq(status.recipes["~syrup"][1][2],150)
    eq(tank.fluids["minecraft:water"],200);eq(inv.fluids["minecraft:water"],1600);eq(inv.fluids.lubricant,500)
    eq(inv.fluids.syrup,250);eq(dst.fluids.syrup,150)
    assert(ex.scanAPI("scan.finish","abc",true,false,15))
    eq(m.c.db().mix[1][1],{"modern_industrialization:steel_mixer"})
    assert(not m.fs.active)
end)
test("automatic item-only scan tolerates unusable optional tank",function()
    local v=box(2,{},{});v.badTank=true
    local m=boot({["mi:mixer_1"]=v,tbox=box(27,{[4]=item("powder",1)})})
    m.onsleep=function()v.items={[2]=item("mix",1)} end
    eq(m.sample("mi:mixer_1").mix[1][4],{})
end)
test("cancel scan restores exact source slots and pre-existing fluid",function()
    local t=box(27,{[4]=item("a",2),[5]=item("a",1)})
    local v=box(2,{item("a",20)},{water=900})
    local tank=box(nil,{}, {water=250})
    local m=boot({tbox=t,["mi:mixer_2"]=v,tank=tank},{},{fluidContainers={tank=true}})
    local out=m.sample("mi:mixer_2",{water=250},function()return m.t>102000 end)
    eq(out,{});eq(t.items[4].count,2);eq(t.items[5].count,1);eq(sum(v,"a"),20)
    eq(v.fluids.water,900);eq(tank.fluids.water,250);assert(not m.fs.active)
end)
test("partial scan refusal recovers all confirmed inputs",function()
    local t=box(27,{[4]=item("a",2),[5]=item("b",1)})
    local v=box(3);v.reject=function(x)return x.name=="b" end
    local m=boot({tbox=t,["mi:mixer_2"]=v})
    local ok,err=pcall(m.sample,"mi:mixer_2")
    assert(not ok and tostring(err):find("refused"),tostring(err))
    eq(t.items[4].count,2);eq(t.items[5].count,1);assert(not next(v.items) and not m.fs.active)
end)
test("incomplete input transfer only retries the missing part",function()
    local v=box(3);local cut=true
    v.shorten=function(x,slot,z,n)
        if cut and x.name=="b" then cut=false;return 1 end
        return n
    end
    local m=boot({["mi:mix_1"]=v,vault=box(12,{item("a",6),item("b",4)})},
        {mix={pattern("mi:mix",{{"a",1,3},{"b",2,2}},3)}})
    m.order("mix",2);m.step()
    eq(sum(v,"a"),6);eq(sum(v,"b"),1)
    m.step(1000);m.step()
    eq(sum(v,"a"),6);eq(sum(v,"b"),4);eq(m.devices.vault.calls.pushItems,3)
    v.items={[3]=item("mix",2)}
    m.step(1000);m.step();m.done()
end)
test("fluid and solid top-ups use one common integer multiplier",function()
    local v=box(2,{}, {water=250})
    local tank=box(nil,{}, {water=2000})
    local r=pattern("mi:mixer",{{"ore",1,2}},2,1,nil,{{"water",250}})
    local m=boot({["mi:mixer_1"]=v,vault=box(10,{item("ore",12)}),tank=tank},{mix={r}},
                 {fluidContainers={tank=true},cap={["mi:mixer_1"]=1000}})
    m.order("mix",6);m.step()
    eq(sum(v,"ore"),6);eq(v.fluids.water,1000)
    v.items[1].count=4;v.items[2]=item("mix",1);v.fluids.water=750
    m.step(1000);m.step();m.step()
    eq(sum(v,"ore"),6);eq(v.fluids.water,1000);eq(sum(m.devices.vault,"mix"),1)
    m.cancel();m.step();m.step();m.done(nil,0)
    eq(v.fluids.water,250);eq(tank.fluids.water,1750);assert(not next(m.c.quarantine))
end)
test("fluid only provider, partial output and non-empty baseline",function()
    local v=box(nil,{}, {water=100,juice=500})
    local source=box(nil,{}, {water=800})
    local dest=box(nil,{}, {juice=50})
    local r=pattern("mi:press",{},0,200,nil,{{"water",100}})
    local m=boot({["mi:press_1"]=v,source=source,dest=dest},{["~juice"]={r}},
        {fluidContainers={source=true,dest=true},cap={["mi:press_1"]=1200,source=1000,dest=2000}})
    m.order("~juice",600);m.step()
    eq(v.fluids.water,400)
    v.fluids.water=300;v.fluids.juice=700
    m.step(1000);m.step()
    eq(dest.fluids.juice,250);eq(v.fluids.juice,500)
    v.fluids.water=100;v.fluids.juice=900
    m.step(1000);m.step();m.done()
    eq(dest.fluids.juice,650);eq(v.fluids.juice,500)
end)
test("fully blocked machine waits and does not erase unrelated contents",function()
    local v=box(2,{item("blocker",64)})
    local m=boot({["mi:oven_1"]=v,vault=box(6,{item("coal",2)})},{coke={oven()}})
    m.order("coke",2);m.step(3700000)
    eq(sum(v,"blocker"),64);eq(sum(m.devices.vault,"coal"),2);assert(m.c.queue.test)
    v.items={};m.step(1000);m.step()
    eq(sum(v,"coal"),2)
    v.items={[2]=item("coke",2)};m.step(1000);m.step();m.done()
end)
test("one provider can finish while another remains stalled",function()
    local a,b=box(2),box(2)
    local m=boot({["mi:oven_1"]=a,["mi:mill_1"]=b,vault=box(10,{item("coal",3),item("stone",2)})},
        {coke={oven()},dust={pattern("mi:mill",{{"stone",1,1}},2)}})
    m.order("coke",3);m.step();m.order("dust",2,"other");m.step()
    b.items={[2]=item("dust",2)}
    m.step(1000);m.step();m.done("other")
    assert(m.c.queue.test);m.cancel();m.step();m.step();m.done(nil,0)
end)
test("two-stage plan waits for actual intermediate receipts",function()
    local a,b=box(2),box(2)
    local m=boot({["mi:oven_1"]=a,["mi:mill_1"]=b,vault=box(10,{item("coal",4)})},
        {coke={oven()},dust={pattern("mi:mill",{{"coke",1,2}},2)}})
    m.order("dust",2);m.step();eq(sum(a,"coal"),4);eq(sum(b,"coke"),0)
    a.items={[2]=item("coke",4)}
    m.step(1000);m.step();m.step()
    eq(sum(b,"coke"),4)
    b.items={[2]=item("dust",2)};m.step(1000);m.step();m.done()
end)
local function gridSetup()
    local v=box(9);local relay=box(nil);relay.relay={}
    local buffer=box(8);local tbox=box(27,{[4]=item("log",2)})
    local m=boot({["minecraft:crafter_1"]=v,redstone_relay_1=relay,buffer=buffer,tbox=tbox,
        vault=box(20,{item("log",5)})},{plank={{{"turtle"},4,{{"log",1,1}},{},16,64,64}}},{buffer="buffer"})
    return m,v,relay,buffer,tbox
end
test("vanilla recipe training produces exactly one edge and one output",function()
    local m,v,relay,buffer,t=gridSetup()
    relay.onpulse=function()v.items={};buffer.items={item("plank",4)} end
    local r=m.c.extra.train({fromBox=true,mode=3,id="test",lease=math.huge})
    eq(relay.edges,1);eq(sum(t,"plank"),4);eq(sum(t,"log"),1)
    eq(r.plank[1],{{"turtle"},4,{{"log",1,1}},{},16,64,64})
    for _,high in pairs(relay.relay) do assert(not high) end
end)
test("failed sample pulse returns every staged cell to the TBOX",function()
    local m,v,relay,buffer,t=gridSetup()
    relay.failed=true
    local ok,err=pcall(m.c.extra.train,{fromBox=true,mode=3,id="test",lease=math.huge})
    assert(not ok and tostring(err):find("did not go high"),tostring(err))
    eq(sum(t,"log"),2);eq(sum(v,"log"),0);assert(not m.fs.active)
end)
test("vanilla order runs one pulse per craft and drains the shared buffer",function()
    local m,v,relay,buffer=gridSetup()
    relay.onpulse=function()v.items={};buffer.items={item("plank",4)} end
    m.order("plank",8)
    m.c.extra.gridRound();m.step()
    m.c.extra.gridRound();m.step();m.done()
    eq(relay.edges,2);eq(sum(m.devices.vault,"plank"),8);eq(sum(m.devices.vault,"log"),3)
end)
test("no-result vanilla order rolls back without replaying a pulse",function()
    local m,v,relay,buffer=gridSetup()
    m.order("plank",4);m.c.extra.gridRound();m.step();m.done(nil,0)
    eq(relay.edges,1);eq(sum(m.devices.vault,"log"),5)
    assert(not next(v.items) and not next(m.c.quarantine))
end)
test("downstream work starts after a whole ratio arrives, before upstream finishes",function()
    local a,b=box(2),box(2)
    local m=boot({["mi:oven_1"]=a,["mi:mill_1"]=b,vault=box(10,{item("coal",8)})},
        {coke={oven()},dust={pattern("mi:mill",{{"coke",1,2}},2)}})
    m.order("dust",4);m.step()
    a.items={item("coal",5),item("coke",3)}
    m.step(1000);m.step();m.step()
    eq(sum(b,"coke"),2);eq(sum(a,"coal"),5);eq(sum(m.devices.vault,"coke"),1)
    a.items={[2]=item("coke",5)}
    b.items={[2]=item("dust",1)}
    m.step(1000);m.step();m.step();m.step(1000);m.step()
    eq(sum(b,"coke"),6);eq(sum(m.devices.vault,"coke"),0)
    b.items={[2]=item("dust",3)};m.step(1000);m.step();m.done()
    eq(sum(m.devices.vault,"dust"),4)
end)
test("overlapping scans own disjoint machines, share the TBOX and commit out of order",function()
    local a,b=box(2),box(2);local box1=box(27,{[4]=item("coal",1)})
    local m=boot({["mi:oven_1"]=a,["mi:oven_2"]=b,tbox=box1})
    local ex,p=m.c.extra,m.c.provider
    local function begin(id)
        local ok,r=ex.scanAPI("scan.begin",{mode=1,sel="mi:oven",selectors={"mi:oven"},ticket=id,io={},ff={}},nil,nil,10)
        assert(ok,repr(r));ex.scanStep()
        return r.machine
    end
    m.onsleep=function()coroutine.yield("tick")end
    eq(begin("A"),"mi:oven_1");eq(sum(a,"coal"),1);eq(sum(box1,"coal"),0)
    box1.items[4]=item("coal",1)
    eq(begin("B"),"mi:oven_2");eq(sum(b,"coal"),1);assert(m.fs.active)
    local function complete(inv,id)
        inv.items={[2]=item("coke",1)}
        local ticket=assert(p.scans[id])
        for i=1,15 do
            if ticket.worker.done then break end
            m.t=m.t+200;ex.resumeReader(ticket.worker,"tick")
        end
        eq(ticket.state,"confirm",ticket.message or ticket.worker.error)
        assert(ex.scanAPI("scan.finish",id,true,false,10))
    end
    complete(b,"B");assert(m.fs.active)
    eq(#m.c.db().coke,1);eq(box1.items[1].count,1)
    complete(a,"A");assert(not m.fs.active)
    eq(#m.c.db().coke,2);eq(box1.items[1].count,2);assert(not box1.items[2])
    assert(not next(p.scans) and not next(p.scanLocks))
end)
test("round-robin for single-batch orders",function()
    local a,b=box(2),box(2)
    local m=boot({["mi:oven_1"]=a,["mi:oven_2"]=b,vault=box(10,{item("coal",3)})},{coke={oven()}})
    m.order("coke",1);m.step();eq(sum(a,"coal"),1)
    a.items={[2]=item("coke",1)};m.step(1000);m.step();m.done()
    m.order("coke",1,"two");m.step()
    eq(sum(a,"coal"),0);eq(sum(b,"coal"),1)
    b.items={[2]=item("coke",1)};m.step(1000);m.step();m.done("two")
end)
test("NBT, protected and low-limit slots stay separate",function()
    local v=box(5,{item("a",3,"old"),item("tool",1)})
    v.limits[3]=3;v.limits[4]=4
    local m=boot({["mi:mix_1"]=v,vault=box(12,{item("a",10,"fresh",16)})},
        {mix={pattern("mi:mix",{{"a",3,2}},5)}},{keep={["mi:mix_1"]={2}}})
    m.order("mix",5);m.step()
    eq(sum(v,"a"),9);eq(v.items[1].nbt,"old");eq(v.items[3].nbt,"fresh");eq(v.items[4].nbt,"fresh")
    eq(sum(v,"tool"),1);assert(v.items[3].count<=3 and v.items[4].count<=4)
    m.cancel();m.step();m.step();m.done(nil,0);eq(sum(m.devices.vault,"a"),10)
end)
test("unknown fluid capacity and short pours do not cause duplicate solid inputs",function()
    local v=box(2,{},{});v.fluidStep=100
    local src=box(nil,{}, {water=500})
    local m=boot({["mi:mix_1"]=v,vault=box(5,{item("a",2)}),src=src},
        {mix={pattern("mi:mix",{{"a",1,1}},2,1,nil,{{"water",250}})}},{fluidContainers={src=true}})
    m.order("mix",2);m.step()
    eq(sum(v,"a"),1);eq(v.fluids.water,100)
    m.step(1000);m.step();m.step(1000);m.step()
    eq(sum(v,"a"),1);eq(v.fluids.water,250)
    m.step(1000);m.step()
    eq(sum(v,"a"),2);eq(v.fluids.water,350)
    m.cancel();m.step();m.step();m.done(nil,0);eq(src.fluids.water,500)
end)
test("co-products in alternative slots are limited by the order",function()
    local v=box(5,{[3]=item("slag",4)})
    local m=boot({["mi:mix_1"]=v,vault=box(10,{item("a",2)})},
        {mix={pattern("mi:mix",{{"a",1,1}},2,2,{{"slag",1,3,64}})}})
    m.order("mix",4);m.step()
    v.items={[3]=item("slag",6),[4]=item("mix",2),[5]=item("mix",3)}
    m.step(1000);m.step();m.done()
    eq(sum(v,"slag"),4);eq(sum(v,"mix"),1)
    eq(sum(m.devices.vault,"slag"),2);eq(sum(m.devices.vault,"mix"),4)
end)
test("explicit deadline still cancels a waiting provider",function()
    local v=box(2)
    local m=boot({["mi:oven_1"]=v,vault=box(10,{item("coal",5)})},{coke={oven()}})
    m.order("coke",5,"test",m.t+300);m.step()
    m.step(1000);m.step();local t=m.done(nil,0)
    eq(t[4],{"cancelled","deadline"});eq(sum(m.devices.vault,"coal"),5)
end)
test("shared relay sends one edge for two independent grids",function()
    local a,b=box(9),box(9);local relay=box(nil);relay.relay={}
    local buffer=box(4)
    local m=boot({["minecraft:crafter_1"]=a,["minecraft:crafter_2"]=b,redstone_relay_1=relay,buffer=buffer,
        vault=box(20,{item("log",5)})},{plank={{{"turtle"},4,{{"log",1,1}},{},16,64,64}}},{buffer="buffer"})
    relay.onpulse=function()
        eq(sum(a,"log"),1);eq(sum(b,"log"),1)
        a.items={};b.items={};buffer.items={item("plank",8)}
    end
    m.order("plank",8);m.c.extra.gridRound();m.step();m.done()
    eq(relay.edges,1);eq(sum(m.devices.vault,"plank"),8)
end)
test("turtle retains the original grid, batch size, output slot, worker protocol and priority",function()
    local m,v,relay,buffer=gridSetup()
    m.devices["minecraft:crafter_1"]=nil;m.c.extra.discover()
    m.devices.turtle_1=box(16)
    m.c.ts.turtle_1={true,m.t};m.c.session.turtle_1=35
    m.order("plank",8)
    local z
    for _,p in ipairs(m.packets) do if p[1]==1821 then z=p[3] end end
    assert(z);eq({z[1],z[2],z[5],z[6],z[7],z[8],z[10],z[12]},{"b","turtle_1","plank",8,16,2,35,64})
    eq(z[4][1],{"vault",1,"turtle_1",1,2,"log",false})
    eq(#m.c.extra.gridQ,0);assert(not relay.edges)
    m.c.req(1820,1821,{1,"turtle_1",z[3],true,nil,35})
    m.step();m.done()
end)
test("subsequent order fills a busy oven without stealing earlier receipts",function()
    local v=box(2,{[2]=item("coke",2)})
    local m=boot({["mi:oven_1"]=v,vault=box(10,{item("coal",10)})},{coke={oven()}})
    m.order("coke",3);m.step()
    m.order("coke",4,"second");m.step(1000);m.step()
    eq(sum(v,"coal"),7)
    v.items={[2]=item("coke",9)}
    m.step(1000);m.step();m.step()
    m.done();m.step(1000);m.step();m.done("second")
    eq(sum(v,"coke"),2);eq(sum(m.devices.vault,"coke"),7)
    eq(m.c.history.test[3].coke,{3,3});eq(m.c.history.second[3].coke,{4,4})
end)
test("cancelling a second order reverses just its supply",function()
    local v=box(2)
    local m=boot({["mi:oven_1"]=v,vault=box(10,{item("coal",10)})},{coke={oven()}})
    m.order("coke",3);m.step();m.order("coke",4,"second");m.step(1000);m.step()
    eq(sum(v,"coal"),7)
    m.cancel("second");m.step();m.step(5100);m.done("second",0)
    eq(sum(v,"coal"),3);eq(sum(m.devices.vault,"coal"),7)
    v.items={[2]=item("coke",3)};m.step(1000);m.step();m.done()
    assert(not next(m.c.quarantine))
end)
test("shared machine abort safely refunds both jobs without duplicate moves",function()
    local v=box(2)
    local m=boot({["mi:oven_1"]=v,vault=box(10,{item("coal",10)})},{coke={oven()}})
    m.order("coke",3);m.step();m.order("coke",4,"second");m.step(1000);m.step()
    m.cancel();m.step();m.step();m.step(5100);m.done(nil,0);m.done("second",0)
    eq(sum(v,"coal"),0);eq(sum(m.devices.vault,"coal"),10)
    assert(not next(m.c.quarantine))
end)
test("a temporary failed machine read does not repeat inputs",function()
    local v=box(2)
    local m=boot({["mi:oven_1"]=v,vault=box(10,{item("coal",10)})},{coke={oven()}})
    m.order("coke",3);m.step()
    v.hook=function(key)if key=="list" then error("Read interrupted") end end
    m.step(1000);m.step()
    eq(sum(v,"coal"),3);assert(m.c.queue.test)
    v.hook=nil;v.items={[2]=item("coke",3)};m.step(1000);m.step();m.done()
    eq(sum(m.devices.vault,"coal"),7)
end)
test("failed extraction isolates only the machine that retained inputs",function()
    local v=box(2);local other=box(2)
    local m=boot({["mi:oven_1"]=v,["mi:oven_2"]=other,vault=box(10,{item("coal",10)})},{coke={oven("mi:oven_1")}})
    m.order("coke",3);m.step()
    m.devices.vault.reject=function()return true end
    m.cancel();m.step();m.step();m.done(nil,0)
    eq(sum(v,"coal"),3);eq(sum(m.devices.vault,"coal"),7)
    assert(m.c.quarantine["mi:oven_1"] and not m.c.quarantine["mi:oven_2"] and not next(m.c.ds))
end)
test("a changed input before dispatch refunds siblings with verified receipts",function()
    local v=box(3);local vault=box(10,{item("a",2),item("b",2)})
    local m=boot({vault=vault,["mi:mix_1"]=v},{mix={pattern("mi:mix",{{"a",1,1},{"b",2,1}},3)}})
    v.hook=function(method) if method=="list" then vault.items[2]=item("new",5) end end
    m.order("mix",2);m.step();m.done(nil,0)
    eq(sum(vault,"a"),2);eq(sum(vault,"new"),5)
    assert(not next(v.items) and not next(m.c.quarantine))
end)
test("a rejected slot reroutes only the outstanding ingredient",function()
    local v=box(4);local vault=box(10,{item("a",2),item("b",2)})
    v.reject=function(x,s,z)return z==1 end
    local m=boot({vault=vault,["mi:mix_1"]=v},{mix={pattern("mi:mix",{{"a",1,1},{"b",2,1}},4)}})
    m.order("mix",2);m.step();eq(sum(v,"b"),2);eq(sum(v,"a"),0)
    m.step(1000);m.step();eq(v.items[3].name,"a");eq(v.items[3].count,2)
    v.items={[4]=item("mix",2)};m.step(1000);m.step();m.done()
    eq(sum(vault,"mix"),2)
end)
test("an output refusal is retried without counting it twice",function()
    local v=box(2);local vault=box(10,{item("coal",3)})
    local m=boot({vault=vault,["mi:oven_1"]=v},{coke={oven()}})
    m.order("coke",3);m.step()
    vault.reject=function()return true end;v.items={[2]=item("coke",3)}
    m.step(1000);m.step();eq(sum(vault,"coke"),0);assert(m.c.queue.test)
    vault.reject=nil;m.step(1000);m.step();m.done();eq(sum(vault,"coke"),3)
end)
test("bare type selection with a misspelled namespace suggests the actual wired name",function()
    local m=boot({["modern_industrialization:steel_mixer_7"]=box(4,{},{})})
    local ok,e=m.c.extra.scanAPI("scan.begin",{mode=1,sel="modern_industrialiation:steel_mixer",ticket="abc",io={},ff={}},nil,nil,15)
    assert(not ok and e[2]:find("modern_industrialization:steel_mixer_7",1,true))
end)
test("machine poll interval config and sparse slot limits",function()
    local v=box(2);local vault=box(10,{item("coal",5)})
    local m=boot({vault=vault,["mi:oven_1"]=v},{coke={oven()}})
    eq(m.c.provider.interval(),1000)
    local result=m.c.extra.uiRequest(55,{"ui","s1","network.set","machinePollInterval",2.5})
    assert(result[3],repr(result));eq(m.c.provider.interval(),2500)
    m.order("coke",3);m.step()
    m.step(2450);eq(v.calls.list,1)
    m.step(50);eq(v.calls.list,2)
    m.cancel();m.step();m.step();m.done(nil,0)
end)
test("separate item ports, legitimate pre-existing residual, changed fluid volume",function()
    local input=box(4,{[2]=item("tool",1)})
    local output=box(4,{[3]=item("mix",10)})
    local v=box(nil,{}, {water=900})
    local t=box(27,{[4]=item("dust",4)})
    local m=boot({["mi:feed_1"]=input,["mi:drain_1"]=output,["mi:tank_1"]=v,tbox=t})
    m.onsleep=function()
        if sum(input,"dust")>0 then
            input.items[1]=nil;output.items[3].count=13;v.fluids.water=600
        end
    end
    local r=m.sample(nil,nil,nil,{"mi:feed_1","mi:drain_1","mi:tank_1",false}).mix[1]
    eq(r[3],{{"dust",1,4}});eq(r[4],{{"water",300}});eq(r[9],{{2},{}})
    eq(sum(output,"mix"),10);eq(sum(t,"mix"),3)
    eq(m.c.network.machines["mi:feed_1"][1],{"mi:feed_1","mi:drain_1","mi:tank_1",false})
end)
test("same-slot input transformation and full TBOX storage fallback",function()
    local v=box(1);local t=box(27,{[4]=item("coal",1)})
    local vault=box(8,{[3]=item("coke",11)})
    for i=1,27 do if (i-1)%9<3 or (i-1)%9>=6 then t.items[i]=item("other",64) end end
    local m=boot({vault=vault,tbox=t,["mi:oven_1"]=v})
    m.onsleep=function()if sum(v,"coal")>0 then v.items={item("coke",1)} end end
    local r=m.sample("mi:oven_1").coke[1]
    eq(r[5],1);eq(vault.items[3].count,12);eq(sum(t,"coke"),0);assert(not next(v.items))
end)
test("uniform and uneven packing match an independent exhaustive search",function()
    local m=boot({});local P=m.c.provider
    local seed=22541
    local function random(n)seed=(seed*16807)%2147483647;return seed%n+1 end
    for trial=1,400 do
        local width=random(5);local count=random(3)
        local caps={};local now={{},limit=caps,size=width}
        local limits,need,groups={},{},{}
        local model={r={},v={"mi:pack_1","other"},input={},output={},denied={}}
        for i=1,count do
            limits[i]=random(8);need[i]=random(11)
            groups[i]={left=need[i],key="k"..i,slots={},limit=limits[i],row={preferred={[i]=true}}}
        end
        for s=1,width do
            caps[s]=trial%2==0 and 6 or random(8)
            if random(4)==1 then
                local i=random(count)
                now[1][s]=item("k"..i,random(math.min(limits[i],caps[s])))
            end
        end
        local function possible(s)
            if s>width then
                for i=1,count do if need[i]>0 then return false end end
                return true
            end
            for i=1,count do
                local x=now[1][s]
                if not x or x.name=="k"..i then
                    local offered=math.min(caps[s],limits[i])-(x and x.count or 0)
                    need[i]=need[i]-offered;local okay=possible(s+1);need[i]=need[i]+offered
                    if okay then return true end
                end
            end
            return false
        end
        local expected=possible(1)
        local got=P.pack(model,now,groups)
        eq(got,expected,"case "..trial)
        if got then
            local seen={}
            for i,g in ipairs(groups) do
                local n=0
                for _,pair in ipairs(g.slots) do
                    local s,amount=table.unpack(pair)
                    assert(not seen[s]);seen[s]=true
                    local x=now[1][s]
                    assert(not x or x.name==g.key)
                    assert(amount+(x and x.count or 0)<=math.min(caps[s],limits[i]))
                    n=n+amount
                end
                eq(n,need[i])
            end
        end
    end
end)
test("both live machine reads start before either peripheral replies",function()
    local a,b=box(2),box(2)
    a.yieldList=true;b.yieldList=true
    local m=boot({["mi:oven_1"]=a,["mi:oven_2"]=b,vault=box(10,{item("coal",4)})},{coke={oven()}})
    m.order("coke",4)
    eq(a.calls.list,1);eq(b.calls.list,1)
    eq(sum(a,"coal"),0);eq(sum(b,"coal"),0)
    m.step(10,"inventory");m.step()
    eq(sum(a,"coal"),2);eq(sum(b,"coal"),2)
    a.items={[2]=item("coke",2)};b.items={[2]=item("coke",2)}
    m.step(1000)
    eq(a.calls.list,2);eq(b.calls.list,2)
    m.step(10,"inventory");m.step();m.done()
end)
test("verified transfers still stage and drain a vanilla grid",function()
    local m,v,relay,buffer=gridSetup();m.c.network.verifyTransfers=true
    relay.onpulse=function()v.items={};buffer.items={item("plank",4)} end
    m.order("plank",4);m.c.extra.gridRound();m.step();m.done()
    eq(relay.edges,1);eq(sum(m.devices.vault,"plank"),4)
end)
test("refused vanilla ingredient returns staged cells before a pulse",function()
    local v=box(9);local relay=box(nil);relay.relay={}
    local vault=box(10,{item("log",1),item("wood",1)})
    v.reject=function(x)return x.name=="wood" end
    local m=boot({["minecraft:crafter_1"]=v,redstone_relay_1=relay,buffer=box(3),vault=vault},
        {plank={{{"turtle"},1,{{"log",1,1},{"wood",5,1}},{},16,64,64}}},{buffer="buffer"})
    m.order("plank",1);m.c.extra.gridRound();m.step();m.done(nil,0)
    eq(sum(vault,"log"),1);eq(sum(vault,"wood"),1)
    assert(not relay.edges and not next(v.items) and not next(m.c.quarantine))
end)
test("old recipe cap limits live input while the machine has not consumed it",function()
    local v=box(2);local r=oven();r[10]=2
    local m=boot({["mi:oven_1"]=v,vault=box(10,{item("coal",10)})},{coke={r}})
    m.order("coke",10);m.step()
    for i=1,5 do m.step(1000);m.step() end
    eq(sum(v,"coal"),2)
    v.items={item("coal",1),item("coke",1)}
    m.step(1000);m.step();m.step()
    eq(sum(v,"coal"),2)
    m.cancel();m.step();m.step();m.done(nil,0);eq(sum(m.devices.vault,"coal"),9)
end)
test("an uncertain write is isolated and never replayed",function()
    local v=box(2);local vault=box(10,{item("coal",4)})
    local m=boot({["mi:oven_1"]=v,vault=vault},{coke={oven()}})
    vault.hook=function(method,_,slot,n,z)
        if method=="pushItems" then move(vault,v,slot,n,z);error("receipt lost") end
    end
    m.order("coke",4);m.step();m.done(nil,0)
    eq(vault.calls.pushItems,1);eq(sum(v,"coal"),4);assert(m.c.quarantine["mi:oven_1"])
end)
test("large uniform inventory supports more than one stack per ingredient",function()
    local m=boot({});local P=m.c.provider
    local d={{},limit={},size=512}
    for i=1,512 do d.limit[i]=64 end
    local g={key="ore",left=64*512,slots={},limit=64,row={preferred={}}}
    assert(P.pack({r={},v={"feed","out"},input={},output={},denied={}},d,{g}))
    eq(#g.slots,512);eq(g.left,0)
end)
test("reviewed plan delivers exactly the requested output to the TBOX",function()
    local v=box(2)
    local vault=box(12,{item("coal",4),[4]=item("coke",10)})
    local m=boot({["mi:oven_1"]=v,vault=vault},{coke={pattern("mi:oven",{{"coal",1,1}},2,2)}})
    local preview=assert(m.c.plan("coke",3,true));assert(preview.ready and preview.token)
    assert(m.c.submit(50,{"coke",3,"test",nil,preview.token,delivery="tbox"}))
    m.step();m.step();eq(sum(v,"coal"),2)
    v.items={[2]=item("coke",4)};m.step(1000);m.step()
    local result=m.done()
    eq(result[5].delivery.moved,3);eq(sum(m.devices.tbox,"coke"),3)
    eq(sum(vault,"coke"),11);eq(vault.items[4].count,11)
end)
test("an unsuffixed wired name can be taught and used for an order",function()
    local v=box(2);local t=box(27,{[4]=item("coal",1)})
    local m=boot({["mi:oven"]=v,tbox=t,vault=box(6,{item("coal",3)})})
    local ex=m.c.extra
    assert(ex.scanAPI("scan.begin",{mode=1,sel="mi:oven",ticket="abc",io={},ff={}},nil,nil,15))
    m.onsleep=function()v.items={[2]=item("coke",1)} end
    ex.scanStep();assert(ex.scanAPI("scan.finish","abc",true,false,15))
    m.onsleep=nil;m.order("coke",3);m.step();eq(sum(v,"coal"),3)
    v.items={[2]=item("coke",3)};m.step(1000);m.step();m.done()
    eq(sum(m.devices.vault,"coke"),3)
end)
print(passed.." tests passed")
