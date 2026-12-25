-- Standalone command installer; refuses to overwrite different files.
local files={
 ["api.lua"]=[====[local api = {}

local function wired(_, m)
    return not m.isWireless()
end
local modem = assert(peripheral.find("modem", wired), "Wired modem not found")

local SERVER = 1818
local CHANNEL = 20000 + os.getComputerID() % 40000
local sequence = 0

api.timeout = 10

modem.open(CHANNEL)

function api.id()
    sequence = sequence + 1
    return os.getComputerID() .. ":" ..
           os.epoch("utc") .. ":" .. sequence
end
function api.call(command, ...)
    if modem.isOpen then
        local ok,open=pcall(modem.isOpen, CHANNEL)
        if not ok or not open then
            local replacement=peripheral.find("modem",wired)
            if not replacement or not pcall(replacement.open, CHANNEL) then
                return nil, {"network", "Wired modem unavailable"}
            end
            modem=replacement
        end
    end
    local id = api.id()
    local timer = os.startTimer(api.timeout)
    local sent,err=pcall(modem.transmit,SERVER, CHANNEL, {
        "ui", id, command, ...
    })
    if not sent then
        os.cancelTimer(timer)
        return nil, {"network", tostring(err)}
    end

    while true do
        local event, side, channel, sender, msg =
            os.pullEvent()

        if event == "timer" and side == timer then
            return nil, {"timeout"}
        end
        if event == "modem_message"
            and channel == CHANNEL
            and sender == SERVER
            and type(msg) == "table"
            and msg[1] == id
            and msg[2] == "ui" then

            os.cancelTimer(timer)

            if msg[3] then
                return msg[4]
            end

            return nil, msg[4]
        end
    end
end

local function namespace(name, methods)
    local t = {}
    for _, method in ipairs(methods) do
        local command = name .. "." .. method

        t[method] = function(...)
            return api.call(command, ...)
        end
    end

    return t
end
api.automation = namespace("automation", {"export","import","catalog","stock"})
api.quarantine = namespace("quarantine", {"list","get","add","set","delete"})
api.network = namespace("network", {"list","get","add","set","delete","peripherals","config","role","tbox","partition"})
api.recipes = namespace("recipes",{"list","get","add","set","delete","machines","storage","move"})
api.tasks = namespace("tasks",{"get","plan","submit","cancel"})
api.storage=namespace("storage",{"get","withdraw"})
function api.close() if modem.close then pcall(modem.close,CHANNEL) end end
return api
]====],
 ["autostock.lua"]=[====[return require("cli")("autostock", ...)
]====],
 ["cli.lua"]=[====[-- Standalone CC:Tweaked commands. All transfers and orders remain controller-owned.
local help={
 craft="craft\nTest the middle 3x3 of the shared item TBOX using an idle crafting turtle first. Confirm with y/N.",
 scan='scan {"machine_type","machine_name",...} [fluidTable]\nscan endpoints {"item_in","item_out","fluid_in","fluid_out"} [fluidTable]\nUse false for unused endpoints. A list of only names selects interchangeable machines; a list containing false uses endpoint mode. Fluid table: {["minecraft:water"]=1000}.',
 submit="submit status <order-id>\nsubmit <mod:id> <count> [autoRequest]\nDefault false. Fluid counts are mB; true delivers to the appropriate TBOX after production.",
 request='request <mod:id> <count> [fluidTable]\nMove available resources to the item/fluid TBOX. Fluid table: {["minecraft:water"]=1000}.',
 peripheral="peripheral set TBOX <inventory>\nperipheral set fluidTBOX <tank>\nperipheral set buffer <inventory>",
 autostock="autostock set <mod:id> <threshold> [delaySeconds]\nDefault delay 0 seconds.",
 export="export set <mod:id> <peripheral> [threshold] [submitRemaining] [delayMs]\nDefaults 64 items or 1000 mB, false, 500 ms.",
 import="import set <peripheral> [threshold]\nLeave this many of each resource (items or mB). Default 0."
}
local rules={autostock=true,export=true,import=true}
local function usage(c)
 print(help[c] or "Unknown command")
 if rules[c] then for _,suffix in ipairs({" list"," delete <id>"," reset"}) do print(c..suffix) end end
 if c=="autostock" or c=="export" or c=="submit" or c=="request" then
  print("Plain IDs are detected from recipes/storage. Use ~mod:id or fluid:mod:id for fluids, item:mod:id for items. Fluid counts are mB.")
 end
 print(c.." help")
end
local function integer(s,least)
 assert(type(s)=="string" and s:match("^%d+$") and tonumber(s)>=(least or 1) and tonumber(s)<=2147483647,"Invalid integer")
 return tonumber(s)
end
local function boolean(s)
 assert(s=="true" or s=="false","Expected true or false")
 return s=="true"
end
local function trim(s)return s:match("^%s*(.-)%s*$") end
local function unquote(s)return trim(s):gsub('^"(.-)"$',"%1"):gsub("^'(.-)'$","%1") end
local function entries(s,fn)
 local body=s:match("^%s*{(.-)}%s*$")
 assert(body,"Expected a table in braces")
 body=trim(body)
 if body=="" then return end
 if body:sub(-1)=="," then body=trim(body:sub(1,-2)) end
 for token in (body..","):gmatch("(.-),") do fn(trim(token)) end
end
local function endpoints(s)
 local t={};local hasFalse=false
 entries(s,function(token)
  token=unquote(token)
  assert(token:match("^[%w_.:/%-]+$") and #t<64,"Invalid scan selector")
  if token=="false" then t[#t+1]=false;hasFalse=true else t[#t+1]=token end
 end)
 assert(#t>0,"Select a machine")
 return t,hasFalse
end
local function fluids(s)
 local t={};local n=0
 entries(s,function(token)
  local k,a=token:match("^%s*%[(.-)%]%s*=%s*(%d+)%s*$")
  assert(k and a,"Expected [mod:fluid]=mB")
  k=unquote(k)
  assert(k:match("^[%w_.%-]+:[%w_./%-]+$") and not t[k] and n<64,"Invalid or duplicate fluid ID")
  t[k]=integer(a);n=n+1
 end)
 return t
end
local function parse(c,a)
 local n=#a
 if c=="submit" and a[1]=="status" then assert(n==2 and a[2]~="","Expected an order ID");return a end
 if c=="craft" then assert(n==0,"Too many arguments");return {mode=3,io={},ff={},fromBox=true} end
 if c=="scan" then
  local explicit=a[1]=="endpoints"
  local arg=table.concat(a," ",explicit and 2 or 1)
  local first,rest=arg:match("^%s*({.-})%s*(.-)%s*$")
  assert(first,"Expected a table of machine selectors")
  local t,hasFalse=endpoints(first)
  local ff=rest=="" and {} or fluids(rest)
  if explicit or hasFalse then
   assert(#t<=4,"Expected at most four endpoints")
   local any=false;for _,v in ipairs(t) do if v then any=true end end;assert(any,"Select at least one endpoint")
   return {mode=2,io=t,ff=ff,fromBox=true}
  end
  return {mode=1,sel=t[1],selectors=t,io={},ff=ff,fromBox=true}
 end
 if c=="request" then
  assert(n>=2,"Expected ID and count")
  local t={a[1],integer(a[2])}
  if n>2 then t[3]=fluids(table.concat(a," ",3)) end
  return t
 elseif c=="submit" then
  assert(n==2 or n==3,"Expected ID, count and optional autoRequest")
  a[2]=integer(a[2]);if a[3] then a[3]=boolean(a[3]) end
 elseif c=="peripheral" then
  assert(n==3 and a[1]=="set" and (a[2]=="TBOX" or a[2]=="fluidTBOX" or a[2]=="crafter" or a[2]=="buffer"),"Invalid peripheral role")
 elseif not rules[c] then error("Unknown command",0)
 elseif a[1]=="delete" and n==2 then a[2]=integer(a[2])
 elseif (a[1]=="list" or a[1]=="reset") and n==1 then return a
 elseif a[1]=="set" then
  if c=="autostock" then
   assert(n==3 or n==4,"Expected ID, threshold and optional delay")
   a[3]=integer(a[3]);if a[4] then a[4]=integer(a[4],0) end
  elseif c=="import" then
   assert(n==2 or n==3,"Expected peripheral and optional threshold")
   if a[3] then a[3]=integer(a[3],0) end
  else
   assert(n>=3 and n<=6,"Expected ID, peripheral and optional settings")
   if a[4] then a[4]=integer(a[4]) end
   if a[5] then a[5]=boolean(a[5]) end
   if a[6] then a[6]=integer(a[6],0) end
  end
 else error("Invalid action",0) end
 return a
end
local function rule(r)
 local row={"#"..r.id}
 if r.item then row[#row+1]=r.item end
 if r.peripheral then row[#row+1]=r.peripheral end
 row[#row+1]="threshold="..r.threshold..(r.item and r.item:sub(1,1)=="~" and "mB" or "")
 if r.submitRemaining~=nil then row[#row+1]="submitRemaining="..tostring(r.submitRemaining) end
 if r.delay then row[#row+1]="delay="..r.delay..(r.kind=="export" and "ms" or "s") end
 print(table.concat(row," "))
end
-- These are the same controller plan rows shown by the graphical terminal.
local function resource(n,q)
 return tostring(q)..(n:sub(1,1)=="~" and " mB " or " x ")..n:gsub("^~","")
end
local function failure(d)
 if type(d)~="table" then return tostring(d or "No failure details returned") end
 local k,n,q=d[1],d[2],d[3]
 if (k=="ingredients" or k=="recipe") and type(n)=="string" then
  return "Missing "..resource(n,q or "?").."; add stock or register a recipe."
 elseif k=="machines" then
  return "No suitable crafting device for "..tostring(n).." ("..(type(q)=="table" and table.concat(q,", ") or tostring(q)).."). Check turtles, crafters, buffer, relay and quarantine."
 elseif k=="plan_changed" then return "Ingredients or recipes changed since confirmation. Run submit again to review a fresh plan."
 elseif k=="storage_capacity" or k=="fluid_storage_capacity" then return "Insufficient output storage for "..tostring(n).." (additional capacity: "..tostring(q)..")."
 elseif k=="machine_capacity" then return "No compatible machine can hold a batch of "..tostring(n).."."
 elseif k=="recovery" then return "Controller requires recovery. Inspect staged items and recovery state."
 elseif k=="recipe_missing" then return "Recipe storage files are missing. Reconnect recipe disks. "..textutils.serialiseJSON(d)
 elseif k=="recipe_storage" then return "Controller could not read recipe storage."
 elseif k=="training" then return "Recipe scanning is active. Finish or cancel it first."
 elseif k=="busy" then return "Controller busy. Try again."
 elseif k=="queue_full" then return "Crafting queue is full."
 elseif k=="timeout" then return "Controller did not respond."
 elseif k=="unknown" then return "Order not found (not received, expired history, or controller restarted)."
 elseif k=="tbox_missing" then return "TBOX unavailable. "..tostring(n or "Configure the shared TBOX.")
 elseif k=="offline" then return "Storage offline: "..tostring(n)
 elseif k=="cancelled" then return "Order cancelled"..(n and ": "..tostring(n) or "")
 end
 return textutils.serialiseJSON(d)
end
local function showPlan(r)
 assert(type(r)=="table" and type(r.item)=="string" and type(r.count)=="number" and type(r.rows)=="table" and type(r.ready)=="boolean","Invalid crafting plan response")
 print("Crafting plan: "..resource(r.item,r.count))
 local sections={{"Required from storage:","available"},{"To produce (including outputs):","craft"},{"Missing ingredients or recipes:","missing"}}
 for _,section in ipairs(sections) do
  print(section[1]);local any=false
  for _,row in ipairs(r.rows) do
   local amount=row[section[2]] or 0
   assert(type(row.name)=="string" and type(amount)=="number" and amount>=0,"Invalid crafting plan row")
   if amount>0 then print("  "..resource(row.name,amount));any=true end
  end
  if not any then print("  None") end
 end
 if r.diagnosticLimited then print("Ingredient estimate incomplete; resolve the reported planning error first.") end
 if not r.ready then
  if type(r.detail)=="table" and (r.detail[1]=="ingredients" or r.detail[1]=="recipe") and r.detail[2]==r.item then
   error("Cannot submit: no usable recipe registered for "..r.item..". Register the recipe first.",0)
  end
  error("Cannot submit: "..failure(r.detail),0)
 end
 assert(type(r.token)=="string" and r.token~="","Controller did not supply a confirmation token")
end
local function showTask(r)
 assert(type(r)=="table" and type(r.id)=="string" and type(r.state)=="number","Invalid order status")
 local line="Order "..r.id.." "..tostring(r.status)
 if r.position then line=line.." (#"..r.position..")" end
 if r.jobs then line=line.." ("..r.jobs.done.."/"..r.jobs.total.." jobs)" end
 if type(r.awaiting)=="table" then line=line.." - waiting for "..table.concat(r.awaiting,", ") end
 return line
end
return function(c,...)
 local a={...}
 if a[1]=="help" or a[1]=="--help" or c=="peripheral" and a[1]=="set" and (a[2]=="help" or a[2]=="--help" or a[3]=="help" or a[3]=="--help") then usage(c);return true end
 local ok,p=pcall(parse,c,a)
 if not ok then printError(tostring(p));usage(c);return false end
 local api=require("api")
 local function call(...)
  local r,e=api.call(...)
  if not r then error(type(e)=="table" and textutils.serialiseJSON(e) or tostring(e),0) end
  return r
 end
 local ticket,watch
 local function reportTask(r,previous)
  local line=showTask(r);if line~=previous then print(line) end
  if r.state==0 then error(failure(r.detail),0) end
  if r.state==2 and r.delivery then
   print("TBOX delivery: "..tostring(r.delivery.moved).."/"..r.count)
   if r.delivery.moved~=r.count then error("Crafting completed, but TBOX delivery incomplete: "..tostring(r.delivery.reason or "Check TBOX"),0) end
  end
  return line
 end
 local success,why=pcall(function()
  if c=="craft" or c=="scan" then
   ticket=api.id();p.ticket=ticket
   local started=call("scan.begin",p)
   if started.machine then print("Testing "..started.machine) end
   if p.selectors then print("Recipe selectors: "..table.concat(p.selectors,", ")) end
   print("Waiting for "..c..". Ctrl+T cancels.")
   while true do
    local r=call("scan.status",ticket)
    if r.state=="confirm" then
     for k,g in pairs(r.recipes) do for _,recipe in ipairs(g) do
      print(recipe[2]..(k:sub(1,1)=="~" and " mB " or " x ")..k:gsub("^~",""))
      for _,x in ipairs(recipe[3]) do
       local amount=0;for i=3,#x,2 do amount=amount+x[i] end
       print("  "..amount.." x "..x[1])
      end
      for _,x in ipairs(recipe[4]) do print("  "..x[2].." mB "..x[1]) end
     end end
     write("Save recipe? [y/N] ")
     local answer=read():lower();local keep=answer=="y" or answer=="yes"
     call("scan.finish",ticket,keep,false);ticket=nil
     print(keep and "Recipe saved." or "Recipe discarded.");return
    elseif r.state=="error" or r.state=="cancelled" then ticket=nil;error(r.message or "Cancelled",0) end
    sleep(.2)
   end
  end
  if c=="submit" then
   if p[1]=="status" then
    reportTask(call("tasks.get",p[2]));return
   end
   print("Calculating crafting plan...")
   local preview,err=api.call("submit.plan",p[1],p[2],p[3])
   if not preview then error(failure(err),0) end
   showPlan(preview)
   print(p[3] and "Output: shared TBOX" or "Output: storage")
   write("Send order? [y/N] ")
   local answer=read():lower():match("^%s*(.-)%s*$")
   if answer~="y" and answer~="yes" then print("Order not sent.");return end
   -- Use the resolved resource ID and the exact reviewed plan at admission.
   p[1]=preview.item:sub(1,1)=="~" and preview.item or "item:"..preview.item
   p[4]=preview.token;p[5]=api.id();watch="shell:"..p[5]
   print("Sending order "..watch)
   local r,e=api.call("command",c,p)
   if not r then error("Submission not confirmed: "..failure(e),0) end
   assert(r.id==watch,"Unexpected order ID")
   local previous=reportTask(r)
   if r.state~=2 then print("Watching order. Ctrl+T stops watching, not crafting.") end
   while r.state~=2 do
    sleep(1)
    local nextStatus,why=api.call("tasks.get",watch)
    if not nextStatus then error("Status unavailable: "..failure(why),0) end
    r=nextStatus;previous=reportTask(r,previous)
   end
   watch=nil;return
  end
  local r=call("command",c,p)
  if r.rules then
   if #r.rules==0 then print("No rules.") end
   for _,v in ipairs(r.rules) do rule(v) end
  elseif r.kind then rule(r)
  elseif r.removed then print("Removed "..r.removed.." rule(s).")
  elseif r.role then print(r.role.." set to "..r.name);if r.relay then print("Relay "..r.relay) end
  elseif c=="request" then
   if r.deliveries then
    for _,v in ipairs(r.deliveries) do print("Delivered "..v.moved.."/"..v.requested.." "..v.unit.." "..v.item:gsub("^~","")..(v.reason and " ("..v.reason..")" or "")) end
    if r.error then error("Partial request: "..r.error,0) end
   else print("Delivered "..r.moved.."/"..r.requested.." to TBOX"..(r.reason and " ("..r.reason..")" or "")) end

  else print("Sent.") end
 end)
 if ticket then
  local sent,r=pcall(api.call,"scan.cancel",ticket)
  print(sent and r and "Cancellation sent." or "Cancellation unconfirmed. Check the scanner.")
 end
 if api.close then api.close() end
 if not success then
  printError(tostring(why))
  if watch then print("Check order: submit status "..watch) end
  return false
 end
 return true
end
]====],
 ["craft.lua"]=[====[return require("cli")("craft", ...)
]====],
 ["export.lua"]=[====[return require("cli")("export", ...)
]====],
 ["import.lua"]=[====[return require("cli")("import", ...)
]====],
 ["peripheral.lua"]=[====[return require("cli")("peripheral", ...)
]====],
 ["request.lua"]=[====[return require("cli")("request", ...)
]====],
 ["scan.lua"]=[====[return require("cli")("scan", ...)
]====],
 ["submit.lua"]=[====[return require("cli")("submit", ...)
]====],
}
local needed,bytes={},0
for name,data in pairs(files) do
 local path="/"..name
 if fs.exists(path) then
  local f=assert(fs.open(path,"r"));local previous=f.readAll();f.close()
  assert(previous==data,"Different file at "..path..". Back it up before installing.")
 else
  needed[#needed+1]=name;bytes=bytes+math.max(#data,512)
 end
end
local free=fs.getFreeSpace("/")
assert(free=="unlimited" or free>=bytes,"Insufficient space on computer")
table.sort(needed)
for _,name in ipairs(needed) do
 local path="/"..name
 local f=assert(fs.open(path,"w"))
 local ok,e=pcall(f.write,files[name]);f.close();assert(ok,e)
 local check=assert(fs.open(path,"r"));local copy=check.readAll();check.close()
 assert(copy==files[name],"Failed to verify "..path)
end
print("Commands installed. Run from /")
print("Try peripheral help or scan help.")
-- Standalone command installer; refuses to overwrite different files.
local files={
 ["api.lua"]=[====[local api = {}

local function wired(_, m)
    return not m.isWireless()
end
local modem = assert(peripheral.find("modem", wired), "Wired modem not found")

local SERVER = 1818
local CHANNEL = 20000 + os.getComputerID() % 40000
local sequence = 0

api.timeout = 10

modem.open(CHANNEL)

function api.id()
    sequence = sequence + 1
    return os.getComputerID() .. ":" ..
           os.epoch("utc") .. ":" .. sequence
end
function api.call(command, ...)
    if modem.isOpen then
        local ok,open=pcall(modem.isOpen, CHANNEL)
        if not ok or not open then
            local replacement=peripheral.find("modem",wired)
            if not replacement or not pcall(replacement.open, CHANNEL) then
                return nil, {"network", "Wired modem unavailable"}
            end
            modem=replacement
        end
    end
    local id = api.id()
    local timer = os.startTimer(api.timeout)
    local sent,err=pcall(modem.transmit,SERVER, CHANNEL, {
        "ui", id, command, ...
    })
    if not sent then
        os.cancelTimer(timer)
        return nil, {"network", tostring(err)}
    end

    while true do
        local event, side, channel, sender, msg =
            os.pullEvent()

        if event == "timer" and side == timer then
            return nil, {"timeout"}
        end
        if event == "modem_message"
            and channel == CHANNEL
            and sender == SERVER
            and type(msg) == "table"
            and msg[1] == id
            and msg[2] == "ui" then

            os.cancelTimer(timer)

            if msg[3] then
                return msg[4]
            end

            return nil, msg[4]
        end
    end
end

local function namespace(name, methods)
    local t = {}
    for _, method in ipairs(methods) do
        local command = name .. "." .. method

        t[method] = function(...)
            return api.call(command, ...)
        end
    end

    return t
end
api.automation = namespace("automation", {"export","import","catalog","stock"})
api.quarantine = namespace("quarantine", {"list","get","add","set","delete"})
api.network = namespace("network", {"list","get","add","set","delete","peripherals","config","role","tbox","partition"})
api.recipes = namespace("recipes",{"list","get","add","set","delete","machines","storage","move"})
api.tasks = namespace("tasks",{"get","plan","submit","cancel"})
api.storage=namespace("storage",{"get","withdraw"})
function api.close() if modem.close then pcall(modem.close,CHANNEL) end end
return api
]====],
 ["autostock.lua"]=[====[return require("cli")("autostock", ...)
]====],
 ["cli.lua"]=[====[-- Standalone CC:Tweaked commands. All transfers and orders remain controller-owned.
local help={
 craft="craft\nTest the middle 3x3 of the shared item TBOX using an idle crafting turtle first. Confirm with y/N.",
 scan='scan {"machine_type","machine_name",...} [fluidTable]\nscan endpoints {"item_in","item_out","fluid_in","fluid_out"} [fluidTable]\nUse false for unused endpoints. A list of only names selects interchangeable machines; a list containing false uses endpoint mode. Fluid table: {["minecraft:water"]=1000}.',
 submit="submit <mod:id> <count> [autoRequest]\nDefault false. Fluid counts are mB; true delivers to the appropriate TBOX after production.",
 request='request <mod:id> <count> [fluidTable]\nMove available resources to the item/fluid TBOX. Fluid table: {["minecraft:water"]=1000}.',
 peripheral="peripheral set TBOX <inventory>\nperipheral set fluidTBOX <tank>\nperipheral set buffer <inventory>",
 autostock="autostock set <mod:id> <threshold> [delaySeconds]\nDefault delay 0 seconds.",
 export="export set <mod:id> <peripheral> [threshold] [submitRemaining] [delayMs]\nDefaults 64 items or 1000 mB, false, 500 ms.",
 import="import set <peripheral> [threshold]\nLeave this many of each resource (items or mB). Default 0."
}
local rules={autostock=true,export=true,import=true}
local function usage(c)
 print(help[c] or "Unknown command")
 if rules[c] then for _,suffix in ipairs({" list"," delete <id>"," reset"}) do print(c..suffix) end end
 if c=="autostock" or c=="export" or c=="submit" or c=="request" then
  print("Plain IDs are detected from recipes/storage. Use ~mod:id or fluid:mod:id for fluids, item:mod:id for items. Fluid counts are mB.")
 end
 print(c.." help")
end
local function integer(s,least)
 assert(type(s)=="string" and s:match("^%d+$") and tonumber(s)>=(least or 1) and tonumber(s)<=2147483647,"Invalid integer")
 return tonumber(s)
end
local function boolean(s)
 assert(s=="true" or s=="false","Expected true or false")
 return s=="true"
end
local function trim(s)return s:match("^%s*(.-)%s*$") end
local function unquote(s)return trim(s):gsub('^"(.-)"$',"%1"):gsub("^'(.-)'$","%1") end
local function entries(s,fn)
 local body=s:match("^%s*{(.-)}%s*$")
 assert(body,"Expected a table in braces")
 body=trim(body)
 if body=="" then return end
 if body:sub(-1)=="," then body=trim(body:sub(1,-2)) end
 for token in (body..","):gmatch("(.-),") do fn(trim(token)) end
end
local function endpoints(s)
 local t={};local hasFalse=false
 entries(s,function(token)
  token=unquote(token)
  assert(token:match("^[%w_.:/%-]+$") and #t<64,"Invalid scan selector")
  if token=="false" then t[#t+1]=false;hasFalse=true else t[#t+1]=token end
 end)
 assert(#t>0,"Select a machine")
 return t,hasFalse
end
local function fluids(s)
 local t={};local n=0
 entries(s,function(token)
  local k,a=token:match("^%s*%[(.-)%]%s*=%s*(%d+)%s*$")
  assert(k and a,"Expected [mod:fluid]=mB")
  k=unquote(k)
  assert(k:match("^[%w_.%-]+:[%w_./%-]+$") and not t[k] and n<64,"Invalid or duplicate fluid ID")
  t[k]=integer(a);n=n+1
 end)
 return t
end
local function parse(c,a)
 local n=#a
 if c=="craft" then assert(n==0,"Too many arguments");return {mode=3,io={},ff={},fromBox=true} end
 if c=="scan" then
  local explicit=a[1]=="endpoints"
  local arg=table.concat(a," ",explicit and 2 or 1)
  local first,rest=arg:match("^%s*({.-})%s*(.-)%s*$")
  assert(first,"Expected a table of machine selectors")
  local t,hasFalse=endpoints(first)
  local ff=rest=="" and {} or fluids(rest)
  if explicit or hasFalse then
   assert(#t<=4,"Expected at most four endpoints")
   local any=false;for _,v in ipairs(t) do if v then any=true end end;assert(any,"Select at least one endpoint")
   return {mode=2,io=t,ff=ff,fromBox=true}
  end
  return {mode=1,sel=t[1],selectors=t,io={},ff=ff,fromBox=true}
 end
 if c=="request" then
  assert(n>=2,"Expected ID and count")
  local t={a[1],integer(a[2])}
  if n>2 then t[3]=fluids(table.concat(a," ",3)) end
  return t
 elseif c=="submit" then
  assert(n==2 or n==3,"Expected ID, count and optional autoRequest")
  a[2]=integer(a[2]);if a[3] then a[3]=boolean(a[3]) end
 elseif c=="peripheral" then
  assert(n==3 and a[1]=="set" and (a[2]=="TBOX" or a[2]=="fluidTBOX" or a[2]=="crafter" or a[2]=="buffer"),"Invalid peripheral role")
 elseif not rules[c] then error("Unknown command",0)
 elseif a[1]=="delete" and n==2 then a[2]=integer(a[2])
 elseif (a[1]=="list" or a[1]=="reset") and n==1 then return a
 elseif a[1]=="set" then
  if c=="autostock" then
   assert(n==3 or n==4,"Expected ID, threshold and optional delay")
   a[3]=integer(a[3]);if a[4] then a[4]=integer(a[4],0) end
  elseif c=="import" then
   assert(n==2 or n==3,"Expected peripheral and optional threshold")
   if a[3] then a[3]=integer(a[3],0) end
  else
   assert(n>=3 and n<=6,"Expected ID, peripheral and optional settings")
   if a[4] then a[4]=integer(a[4]) end
   if a[5] then a[5]=boolean(a[5]) end
   if a[6] then a[6]=integer(a[6],0) end
  end
 else error("Invalid action",0) end
 return a
end
local function rule(r)
 local row={"#"..r.id}
 if r.item then row[#row+1]=r.item end
 if r.peripheral then row[#row+1]=r.peripheral end
 row[#row+1]="threshold="..r.threshold..(r.item and r.item:sub(1,1)=="~" and "mB" or "")
 if r.submitRemaining~=nil then row[#row+1]="submitRemaining="..tostring(r.submitRemaining) end
 if r.delay then row[#row+1]="delay="..r.delay..(r.kind=="export" and "ms" or "s") end
 print(table.concat(row," "))
end
return function(c,...)
 local a={...}
 if a[1]=="help" or a[1]=="--help" then usage(c);return true end
 local ok,p=pcall(parse,c,a)
 if not ok then printError(tostring(p));usage(c);return false end
 local api=require("api")
 local function call(...)
  local r,e=api.call(...)
  if not r then error(type(e)=="table" and textutils.serialiseJSON(e) or tostring(e),0) end
  return r
 end
 local ticket
 local success,why=pcall(function()
  if c=="craft" or c=="scan" then
   ticket=api.id();p.ticket=ticket
   local started=call("scan.begin",p)
   if started.machine then print("Testing "..started.machine) end
   if p.selectors then print("Recipe selectors: "..table.concat(p.selectors,", ")) end
   print("Waiting for "..c..". Ctrl+T cancels.")
   while true do
    local r=call("scan.status",ticket)
    if r.state=="confirm" then
     for k,g in pairs(r.recipes) do for _,recipe in ipairs(g) do
      print(recipe[2]..(k:sub(1,1)=="~" and " mB " or " x ")..k:gsub("^~",""))
      for _,x in ipairs(recipe[3]) do
       local amount=0;for i=3,#x,2 do amount=amount+x[i] end
       print("  "..amount.." x "..x[1])
      end
      for _,x in ipairs(recipe[4]) do print("  "..x[2].." mB "..x[1]) end
     end end
     write("Save recipe? [y/N] ")
     local answer=read():lower();local keep=answer=="y" or answer=="yes"
     call("scan.finish",ticket,keep,false);ticket=nil
     print(keep and "Recipe saved." or "Recipe discarded.");return
    elseif r.state=="error" or r.state=="cancelled" then ticket=nil;error(r.message or "Cancelled",0) end
    sleep(.2)
   end
  end
  local r=call("command",c,p)
  if r.rules then
   if #r.rules==0 then print("No rules.") end
   for _,v in ipairs(r.rules) do rule(v) end
  elseif r.kind then rule(r)
  elseif r.removed then print("Removed "..r.removed.." rule(s).")
  elseif r.role then print(r.role.." set to "..r.name);if r.relay then print("Relay "..r.relay) end
  elseif c=="request" then
   if r.deliveries then
    for _,v in ipairs(r.deliveries) do print("Delivered "..v.moved.."/"..v.requested.." "..v.unit.." "..v.item:gsub("^~","")..(v.reason and " ("..v.reason..")" or "")) end
    if r.error then error("Partial request: "..r.error,0) end
   else print("Delivered "..r.moved.."/"..r.requested.." to TBOX"..(r.reason and " ("..r.reason..")" or "")) end
  elseif c=="submit" then
   if r.state==0 then error(textutils.serialiseJSON(r.detail),0) end
   print("Order "..r.id.." "..r.status..(p[3] and " with TBOX delivery" or ""))
  else print("Sent.") end
 end)
 if ticket then
  local sent,r=pcall(api.call,"scan.cancel",ticket)
  print(sent and r and "Cancellation sent." or "Cancellation unconfirmed. Check the scanner.")
 end
 if api.close then api.close() end
 if not success then printError(tostring(why));return false end
 return true
end
]====],
 ["craft.lua"]=[====[return require("cli")("craft", ...)
]====],
 ["export.lua"]=[====[return require("cli")("export", ...)
]====],
 ["import.lua"]=[====[return require("cli")("import", ...)
]====],
 ["peripheral.lua"]=[====[return require("cli")("peripheral", ...)
]====],
 ["request.lua"]=[====[return require("cli")("request", ...)
]====],
 ["scan.lua"]=[====[return require("cli")("scan", ...)
]====],
 ["submit.lua"]=[====[return require("cli")("submit", ...)
]====],
}
local needed,bytes={},0
for name,data in pairs(files) do
 local path="/"..name
 if fs.exists(path) then
  local f=assert(fs.open(path,"r"));local previous=f.readAll();f.close()
  assert(previous==data,"Different file at "..path..". Back it up before installing.")
 else
  needed[#needed+1]=name;bytes=bytes+math.max(#data,512)
 end
end
local free=fs.getFreeSpace("/")
assert(free=="unlimited" or free>=bytes,"Insufficient space on computer")
table.sort(needed)
for _,name in ipairs(needed) do
 local path="/"..name
 local f=assert(fs.open(path,"w"))
 local ok,e=pcall(f.write,files[name]);f.close();assert(ok,e)
 local check=assert(fs.open(path,"r"));local copy=check.readAll();check.close()
 assert(copy==files[name],"Failed to verify "..path)
end
print("Commands installed. Run from /")
print("Try peripheral help or scan help.")
