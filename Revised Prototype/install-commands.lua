-- Optional one-file setup for an otherwise blank shell computer.
-- Exits after writing the standalone commands. No startup file or daemon.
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
 ["cli.lua"]=[====[-- One invocation opens a wired reply channel, waits for the server, then exits.
-- The shell needs no listener, startup program or local configuration file.
local help={
 craft="craft\nTest one recipe in the middle 3x3 of the TBOX. Use an empty scanner or a vanilla crafter with a shared buffer.",
 scan='scan {"machine_name"}\nscan {"item_in","item_out","fluid_in","fluid_out"}\nUse false for an unused endpoint. The TBOX supplies the middle 3x3.',
 submit="submit <mod:id> <count> [autoRequest]\ntrue delivers the requested items after crafting. Default false.",
 request="request <mod:item> <count>\nMove available items into the TBOX.",
 peripheral="peripheral set TBOX <inventory>\nperipheral set crafter <scanner_or_crafter>\nperipheral set buffer <inventory>",
 autostock="autostock set <mod:id> <threshold> [delaySeconds]\nDefault delay 0 seconds.",
 export="export set <mod:id> <peripheral> [threshold] [submitRemaining] [delayMs]\nDefaults 64 items or 1000 mB, false, 500 ms.",
 import="import set <peripheral> [threshold]\nLeave this many of each resource in the source. Default 0."
}
local rules={autostock=true,export=true,import=true}
local function usage(command)
 print(help[command])
 if rules[command] then for _,suffix in ipairs({" list"," delete <id>"," reset"}) do print(command..suffix) end end
 if command=="autostock" or command=="export" or command=="submit" then print("Use ~mod:id to select a fluid explicitly. Fluid amounts are mB.") end
 print(command.." help")
end
local function integer(s,least)
 assert(type(s)=="string" and s:match("^%d+$") and tonumber(s)>=(least or 1) and tonumber(s)<=2147483647,"Invalid integer")
 return tonumber(s)
end
local function boolean(s)
 assert(s=="true" or s=="false","Expected true or false")
 return s=="true"
end
local function endpoints(s)
 -- CraftOS strips double quotes from shell arguments. Accept both quoted
 -- and bare wired names without evaluating input as Lua code.
 local body=s:match("^%s*{(.-)}%s*$")
 assert(body,"Expected a table of peripheral names")
 local t={}
 for token in (body..","):gmatch("(.-),") do
  token=token:match("^%s*(.-)%s*$"):gsub('^"(.-)"$',"%1"):gsub("^'(.-)'$","%1")
  assert(token:match("^[%w_.:/%-]+$") and #t<4,"Invalid scan endpoint")
  if token=="false" then t[#t+1]=false else t[#t+1]=token end
 end
 assert(#t>0 and (#t>1 or t[1]),"Select a machine")
 return t
end
local function parse(c,a)
 local n=#a
 if c=="craft" then assert(n==0,"Too many arguments");return {mode=3,io={},ff={},fromBox=true} end
 if c=="scan" then
  local t=endpoints(table.concat(a," "))
  if #t==1 then return {mode=1,sel=t[1],io={},ff={},fromBox=true} end
  return {mode=2,io=t,ff={},fromBox=true}
 end
 if c=="request" or c=="submit" then
  assert(n==2 or c=="submit" and n==3,"Expected an ID and count")
  a[2]=integer(a[2]);if a[3] then a[3]=boolean(a[3]) end
 elseif c=="peripheral" then
  assert(n==3 and a[1]=="set" and (a[2]=="TBOX" or a[2]=="crafter" or a[2]=="buffer"),"Invalid peripheral role")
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
 row[#row+1]="threshold="..r.threshold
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
   call("scan.begin",p)
   print("Waiting for "..c..". Ctrl+T cancels.")
   while true do
    local r=call("scan.status",ticket)
    if r.state=="confirm" then
     for k,g in pairs(r.recipes) do for _,recipe in ipairs(g) do
      print(recipe[2].." x "..k)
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
  elseif c=="request" then print("Delivered "..r.moved.."/"..r.requested.." to TBOX"..(r.reason and " ("..r.reason..")" or ""))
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
