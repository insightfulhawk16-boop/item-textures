local args={...}
local upgrade=args[1]=="\045\045upgrade"
assert(#args==0 or #args==1 and upgrade,"Usage: install-commands [\045\045upgrade]")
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
api.recipes = namespace("recipes",{"list","get","add","set","delete","machines","storage","move","timed"})
api.tasks = namespace("tasks",{"get","plan","submit","cancel"})
api.storage=namespace("storage",{"get","withdraw"})
function api.close() if modem.close then pcall(modem.close,CHANNEL) end end
return api
]====],
["autostock.lua"]=[====[return require("cli")("autostock", ...)
]====],
["cli.lua"]=[====[local help={
recipe="recipes list [search]\nrecipes get <number|item|@controller-id>\nrecipes delete <number>\nrecipes timed <number|@controller-id> <seconds|off>\nThe singular recipe command works too.",
tasks="tasks [list]\ntasks get <number|order-id>\ntasks end <number|order-id>\nNumbers come from the last tasks list on this computer. cancel also works.",
craft="craft\nTest the middle 3x3 of the shared item TBOX using an idle crafting turtle first. Confirm with y/N.",
scan='scan <registered-name|machine> [fluid:mB, ...]\nscan {machine_type,machine_name,...} [fluid:mB, ...]\nExample: scan SBF1 water:100, biofuel:300\nscan {assembler} false 80 true\nscan {assembler} false 80 false 5\nscan SBF1 water:100, biofuel:300 80 false 5\nUse false for no fluids. The percentage is the chance of success. Use true when each failure gives an item or false followed by a timeout in seconds.',
register='register {item_in,item_out,fluid_in,fluid_out} <name>\nUse false for unused ports. Example: register {input_1,output_1,false,false} SBF1\nregister list | register delete <name> (local only)',
submit="submit status <order-id>\nsubmit <id> <count> [autoRequest]\nDefault false. Fluid counts are mB; true delivers to the appropriate TBOX after production.",
request='request <id> <count> [fluid:mB, ...]\nMove available resources to the item/fluid TBOX.',
peripheral="peripheral set TBOX <inventory>\nperipheral set fluidTBOX <tank>\nperipheral set buffer <inventory>",
autostock="autostock set <id> <threshold> [delaySeconds]\nDefault delay 0 seconds.",
export="export set <id> <peripheral> [threshold] [submitRemaining] [delayMs]\nDefaults 64 items or 1000 mB, false, 500 ms.",
import="import set <peripheral> [threshold]\nLeave this many of each resource (items or mB). Default 0."
}
local rules={autostock=true,export=true,import=true}
local function usage(c)
print(help[c] or "Unknown command")
if rules[c] then for _,suffix in ipairs({" list"," delete <id>"," reset"}) do print(c..suffix) end end
if c=="autostock" or c=="export" or c=="submit" or c=="request" then
print("Use a unique short ID or full mod:id. Use ~id or fluid:id for fluids, item:id for items. Fluid counts are mB.")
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
local function add(k,a)
assert(k and a,"Expected fluid:mB (e.g. water:100)")
k=unquote(k):gsub("^~","")
assert((k:match("^[%w_.%-]+:[%w_./%-]+$") or k:match("^[%w_./%-]+$")) and not t[k] and n<64,"Invalid or duplicate fluid ID")
t[k]=integer(a);n=n+1
end
if s:match("^%s*{") then
entries(s,function(token) add(token:match("^%s*%[(.-)%]%s*=%s*(%d+)%s*$")) end)
else
for token in (s..","):gmatch("(.-),") do
add(trim(token):match("^(.+):(%d+)$"))
end
end
return t
end
local function loadLocal(path)
if not fs.exists(path) then return {} end
local f=assert(fs.open(path,"r"));local raw=f.readAll();f.close()
local t=textutils.unserialiseJSON(raw);assert(type(t)=="table","Invalid file: "..path);return t
end
local function saveLocal(path,t)
local f=assert(fs.open(path,"w"));local ok,e=pcall(f.write,textutils.serialiseJSON(t));f.close();assert(ok,e)
end
local aliasPath="/machine-registrations.json"
local function aliasName(s)
assert(type(s)=="string" and s:match("^[%w_.%-]+$") and #s<=128 and s~="help" and s~="\045\045help" and s~="endpoints","Invalid registration name")
return s
end
local function scanOptions(p,rest)
rest=trim(rest)
local function pop(s)
local head,tail=s:match("^(.-)%s+(%S+)$")
if head then return trim(head),tail end
return "",s
end
local before,last=pop(rest)
local options="Use scan {machine} false <percent> true or scan {machine} false <percent> false <seconds>"
if last=="true" and before~="" then
p.secondary=true
elseif before~="" then
local fields,mode=pop(before)
if mode=="false" and fields~="" then
p.seconds=tonumber(last)
assert(p.seconds and p.seconds>=.05 and p.seconds<math.huge/1000,"Enter a timeout of at least 0.05 seconds")
p.secondary=false;before=fields
end
end
if p.secondary~=nil then
local fluidSpec,percent=pop(before)
p.chance=tonumber((percent:gsub("%%$","")))
assert(p.chance and p.chance>0 and p.chance<=100,"Chance must be greater than 0 and at most 100 percent")
assert(fluidSpec~="",options)
rest=fluidSpec
end
if rest=="false" then p.noFluids=true;p.ff={}
elseif rest=="" then p.ff={}
else
assert(not rest:match("^false%s") and not rest:match("%s+false$") and not rest:match("%s+true%s"),options)
p.ff=fluids(rest)
end
return p
end
local function productNames(rows)
local names={}
for key in pairs(rows) do names[#names+1]=key end
table.sort(names)
assert(#names>0,"No output to save")
return names
end
local function selectProduct(rows,names)
if #names==1 then return names[1] end
for i,key in ipairs(names) do
local quantity=0
for _,r in ipairs(rows[key]) do quantity=quantity+r[2] end
print(i.."  "..quantity..(key:sub(1,1)=="~" and " mB " or " x ")..key:gsub("^~",""))
end
while true do
write("Primary output number (Enter to discard) ")
local answer=trim(read())
if answer=="" then return end
if answer:match("^%d+$") and names[tonumber(answer)] then return names[tonumber(answer)] end
print("Select a listed number.")
end
end
local function parse(c,a)
local n=#a
if c=="recipe" then
if a[1]=="storage" and n==1 then return a end
if a[1]=="chance" or a[1]=="probabilistic" then a[1]="timed" end
if a[1]=="timed" then
assert(n==3 and a[2]:match("^[#@]?%d+$"),"Expected recipes timed <number|@controller-id> <seconds|off>")
local t=tonumber(a[3])
assert(a[3]=="off" or t and t>=.05 and t<math.huge/1000,"Enter at least 0.05 seconds or off")
return a
end
assert(a[1]=="list" or (a[1]=="get" or a[1]=="delete") and n==2 and a[2]~="","Expected recipes list, get, storage, timed or delete")
if a[1]=="delete" then assert(a[2]:match("^#?%d+$"),"Delete needs a local recipe number") end
return a
end
if c=="tasks" then
if n==0 or n==1 and a[1]=="list" then return {"list"} end
local action=a[1]=="get" or a[1]=="status" or a[1]=="cancel" or a[1]=="end"
if n==1 and not action then return {"get",a[1]} end
assert(n==2 and action and a[2]~="","Expected tasks, tasks get <id> or tasks end <id>")
return a
end
if c=="submit" and a[1]=="status" then assert(n==2 and a[2]~="","Expected an order ID");return a end
if c=="craft" then assert(n==0,"Too many arguments");return {mode=3,io={},ff={},fromBox=true} end
if c=="register" then
if a[1]=="list" and n==1 then return {action="list"} end
if a[1]=="delete" and n==2 then return {action="delete",name=aliasName(a[2])} end
local first,name=table.concat(a," "):match("^%s*({.-})%s+(%S+)%s*$")
assert(first,"Expected four ports and a registration name")
local t=endpoints(first);assert(#t==4,"Expected four ports; use false for unused ports")
local any=false;for _,v in ipairs(t) do if v then any=true end end;assert(any,"Select at least one port")
return {action="set",name=aliasName(name),ports=t}
end
if c=="scan" then
assert(n>0,"Select a machine or registration")
local explicit=a[1]=="endpoints"
local arg=table.concat(a," ",explicit and 2 or 1)
local first,rest=arg:match("^%s*({.-})%s*(.-)%s*$")
local t,hasFalse
if first then t,hasFalse=endpoints(first) else
assert(not explicit,"Expected endpoint table")
first,rest=arg:match("^%s*(%S+)%s*(.-)%s*$")
local saved=loadLocal(aliasPath)[first]
if saved then
assert(type(saved)=="table" and #saved==4,"Invalid registration: "..first)
return scanOptions({mode=2,io=saved,fromBox=true,shell=true,registration=first,exact=true},rest)
end
assert(first:match("^[%w_.:/%-]+$"),"Invalid machine selector")
t={first}
end
if explicit or hasFalse then
assert(#t<=4,"Expected at most four endpoints")
local any=false;for _,v in ipairs(t) do if v then any=true end end;assert(any,"Select at least one endpoint")
return scanOptions({mode=2,io=t,fromBox=true,shell=true},rest)
end
return scanOptions({mode=1,sel=t[1],selectors=t,io={},fromBox=true,shell=true},rest)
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
return a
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
local function resource(n,q)
return tostring(q)..(n:sub(1,1)=="~" and " mB " or " x ")..n:gsub("^~","")
end
local function failure(d)
if type(d)~="table" then return tostring(d or "No failure details returned") end
local k,n,q=d[1],d[2],d[3]
if (k=="ingredients" or k=="recipe") and type(n)=="string" then
return "Missing "..resource(n,q or "?").."; add stock or register a recipe."
elseif k=="quarantined" then
return "Quarantined "..tostring(n)..(q and " - "..q or "")..(d[4] and " (needed for "..d[4]..")" or "")
elseif k=="busy" then return tostring(n or "Peripheral").." is busy"..(q and " - "..q or "")
elseif k=="reserved" then return tostring(n or "Peripheral").." is reserved"..(q and " - "..q or "")
elseif k=="interrupted" then return "Order interrupted. "..tostring(n)
elseif k=="recovering" then return "Recovering "..tostring(n)..". "..tostring(q or "")
elseif k=="already_requested" then return "An order for "..tostring(n).." is already running."
elseif k=="invalid" and n then return tostring(n)
elseif k=="machines" then
return "No available machine for "..tostring(n).." ("..(type(q)=="table" and table.concat(q,", ") or tostring(q)).."). "..tostring(d[4] or "Check the wired connection.")
elseif k=="plan_changed" then return "Ingredients or recipes changed since confirmation. Run submit again to review a fresh plan."
elseif k=="storage_capacity" or k=="fluid_storage_capacity" then return "Insufficient output storage for "..tostring(n).." (additional capacity: "..tostring(q)..")."
elseif k=="machine_capacity" then return "No compatible machine can hold a batch of "..tostring(n).."."
elseif k=="recovery" then return "Controller requires recovery. Inspect staged items and recovery state."
elseif k=="recipe_missing" then return "Recipe storage files are missing. Reconnect recipe disks. "..textutils.serialiseJSON(d)
elseif k=="recipe_storage" then return "Controller could not read recipe storage."
elseif k=="training" then return "Recipe scanning is active. Finish or cancel it first."
elseif k=="queue_full" then return "Crafting queue is full."
elseif k=="timeout" then return "Controller did not respond."
elseif k=="unknown" then return "Order not found. Check the ID and recent history."
elseif k=="tbox_missing" then return "TBOX unavailable. "..tostring(n or "Configure the shared TBOX.")
elseif k=="offline" then return tostring(n).." is offline or unreadable."
elseif k=="cancelled" then return "Order cancelled"..(n and ": "..tostring(n) or "")
end
return textutils.serialiseJSON(d)
end
local function showPlan(r)
assert(type(r)=="table" and type(r.item)=="string" and type(r.count)=="number" and type(r.rows)=="table" and type(r.ready)=="boolean","Invalid crafting plan response")
print("Crafting plan: "..resource(r.item,r.count))
if r.chances then
for _,v in ipairs(r.chances) do print(v.name.."  "..v.chance.."%  "..v.attempts.." estimated attempts") end
print("Actual consumption depends on the results.")
elseif r.timed then print("Timed recipe. These are starting quantities. Retries can use more ingredients.") end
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
for _,machine in ipairs(r.machines or {}) do
if machine.waiting then line=line.." - "..tostring(machine.waiting) end
end
if r.waiting then line=line.." - "..failure(r.waiting) end
if r.position then line=line.." (#"..r.position..")" end
if r.jobs then line=line.." ("..r.jobs.done.."/"..r.jobs.total.." jobs)" end
if type(r.awaiting)=="table" then line=line.." - waiting for "..table.concat(r.awaiting,", ") end
return line
end
local function display(lines)
local show=textutils.pagedPrint or print
show(table.concat(lines,"\n"))
end
local peripheralHelp = [[peripheral list [item|fluid|disk|capacity|machines|offline|search]
peripheral connected [search]
peripheral config
peripheral get <kind> <name>
peripheral add <item|fluid|disk> <name>
peripheral delete <kind> <name>
peripheral delete <storage-name> (if unambiguous)
peripheral enable|disable <item|fluid|disk> <name>
peripheral set TBOX|fluidTBOX|buffer <name>
peripheral set capacity <name> <mB>
peripheral mode <item|fluid> <name> <both|input|export>
peripheral priority <item|fluid> <name> <integer>
peripheral partition <item|fluid> <name> [resource-id ...|clear]
peripheral role <name> <storage|machine|tbox>
peripheral machine add <key> <item-in> <item-out> <fluid-in> <fluid-out>
peripheral machine delete <key> <index>
Use false for unused machine ports. Use exact full peripheral IDs.
Kinds: item, fluid, disk, capacity, machines, keep, stack.]]
local function peripheralCommand(p,call)
local aliases={item="itemContainers",fluid="fluidContainers",disk="diskDrives",capacity="cap",machine="machines",machines="machines",keep="keep",stack="stack",itemContainers="itemContainers",fluidContainers="fluidContainers",diskDrives="diskDrives",cap="cap"}
local short={itemContainers="item",fluidContainers="fluid",diskDrives="disk",cap="capacity"}
local function section(s) return assert(aliases[s],"Unknown configuration kind: "..tostring(s)) end
local function key(s,n) assert(type(n)=="string" and n~="","Expected exact peripheral ID");return s.."/"..n end
local function storage(s) return s=="itemContainers" or s=="fluidContainers" end
local function toggle(s) return storage(s) or s=="diskDrives" end
local function json(v) return textutils.serialiseJSON(v) end
local function safe(row) assert(not row.busy and not row.reserved,"Peripheral is busy or reserved: "..row.name) end
local function enabled(v) return v==true or type(v)=="table" and v.enabled~=false end
local function signed(s)
local v=tonumber(s);assert(v and v%1==0 and math.abs(v)<=2147483647,"Invalid priority");return v
end
local function rowText(row)
local state=row.online==nil and "" or (row.online and " [online]" or " [offline]")
if toggle(row.section) then state=state..(enabled(row.value) and " [enabled]" or " [disabled]") end
if row.reserved then state=state.." [reserved]" end
if row.busy then state=state.." [busy]" end
return (short[row.section] or row.section).." | "..row.name..state.." | "..json(row.value)
end
local function configRow(s,n) return call("network.get",key(s,n)) end
local function live(n)
for _,r in ipairs(call("network.peripherals")) do if r.id==n then return r end end
error("Not connected to controller: "..n,0)
end
local function checkStorage(s,n)
local r=live(n)
assert(not r.busy and not r.reserved and not r.quarantined,"Peripheral is busy, reserved or quarantined: "..n)
if storage(s) then
assert(s=="itemContainers" and r.itemSupport or s=="fluidContainers" and r.fluidSupport,"Wrong peripheral type: "..n)
assert(not r.fixedRole and not r.excluded and not r.importing and not r.exporting,"Peripheral already has another role: "..n)
for _,g in pairs(call("network.config").machines or {}) do for _,ports in ipairs(g) do for _,port in ipairs(ports) do
assert(port~=n,"Peripheral is assigned to a machine: "..n)
end end end
else
local disk=false;for _,t in ipairs(r.types or {}) do if t=="drive" then disk=true end end
assert(disk,"Expected a disk drive: "..n)
end
end
local action=p[1] or "list"
if action=="config" then assert(#p==1,"Too many arguments");display({json(call("network.config"))});return end
if action=="list" then
assert(#p<=2,"Expected optional kind, offline or search")
local filter=(p[2] or ""):lower();local exact=aliases[p[2]];local lines={}
for _,r in ipairs(call("network.list")) do
if (exact and r.section==exact) or (not exact and (filter=="offline" and r.online==false or filter~="offline" and (filter=="" and r.section~="autoSeen" or filter~="" and (r.name:lower():find(filter,1,true) or r.section:lower():find(filter,1,true))))) then
lines[#lines+1]=rowText(r)
end
end
display(#lines>0 and lines or {"No matching configuration entries."});return
end
if action=="connected" then
assert(#p<=2,"Expected optional search");local lines={};local q=(p[2] or ""):lower()
for _,r in ipairs(call("network.peripherals")) do
if r.id:lower():find(q,1,true) or r.name:lower():find(q,1,true) then
local flags={};if r.itemSupport then flags[#flags+1]="item" end;if r.fluidSupport then flags[#flags+1]="fluid" end
if r.storage then flags[#flags+1]="storage" end;if r.fixedRole then flags[#flags+1]=r.fixedRole end
if r.busy then flags[#flags+1]="busy" end;if r.reserved then flags[#flags+1]="reserved" end;if r.quarantined then flags[#flags+1]="quarantined" end
lines[#lines+1]=r.id.." | "..table.concat(flags,", ")..(r.name~=r.id and " | "..r.name or "")
end
end
display(#lines>0 and lines or {"No matching connected peripherals."});return
end
if action=="role" then
assert(#p==3 and (p[3]=="storage" or p[3]=="machine" or p[3]=="tbox"),"Expected name and storage, machine or tbox")
if p[3]=="storage" then
local r=live(p[2]);if r.itemSupport then checkStorage("itemContainers",p[2]) end;if r.fluidSupport then checkStorage("fluidContainers",p[2]) end
end
local r=call("network.role",p[2],p[3]);print(r.id.." role: "..r.role);return
end
if action=="set" and (p[2]=="TBOX" or p[2]=="fluidTBOX" or p[2]=="buffer" or p[2]=="crafter") then
assert(#p==3,"Expected role and name");local r=call("command","peripheral",p);print(r.role.." set to "..r.name);if r.relay then print("Relay "..r.relay) end;return
end
if action=="machine" then
local op,n=p[2],p[3];assert(n and n~="","Expected machine key")
local cfg=call("network.config");local old=(cfg.machines or {})[n];local groups=old or {}
if op=="add" then
assert(#p==7,"Expected four ports; use false for unused ports")
local ports,any={},false
for i=1,4 do
local port=p[i+3];ports[i]=port~="false" and port or false
if ports[i] then
any=true;local r=live(port)
assert(not r.storage and not r.fixedRole and not r.excluded and not r.importing and not r.exporting and not r.busy and not r.reserved and not r.quarantined,"Unavailable machine port: "..port)
assert(i<=2 and r.itemSupport or i>2 and r.fluidSupport,"Wrong port type: "..port)
end
end
assert(any,"Select at least one port")
for _,g in ipairs(groups) do local same=true;for i=1,4 do if g[i]~=ports[i] then same=false end end;assert(not same,"Machine mapping already exists") end
groups[#groups+1]=ports;call(old and "network.set" or "network.add",key("machines",n),groups);print("Added machine mapping #"..#groups.." for "..n);return
elseif op=="delete" then
assert(#p==4 and old,"Expected configured machine key and mapping index")
local i=integer(p[4]);assert(groups[i],"Unknown mapping index");table.remove(groups,i)
if #groups==0 then call("network.delete",key("machines",n)) else call("network.set",key("machines",n),groups) end
print("Deleted machine mapping #"..i.." for "..n);return
else error("Expected machine add or machine delete",0) end
end
if action=="delete" and #p==2 then
local found={};local cfg=call("network.config")
for _,s in ipairs({"itemContainers","fluidContainers"}) do if (cfg[s] or {})[p[2]]~=nil then found[#found+1]=s end end
assert(#found==1,"Specify item or fluid explicitly (no unique storage registration)")
p={"delete",found[1],p[2]}
end
local s,n=section(p[2]),p[3];local id=key(s,n)
if action=="get" then assert(#p==3,"Expected kind and name");display({rowText(configRow(s,n))});return end
if action=="delete" or action=="remove" then
assert(#p==3,"Expected kind and name");assert(s~="machines","Use peripheral machine delete <key> <index>")
safe(configRow(s,n));call("network.delete",id);print("Removed "..id);return
end
if action=="add" or action=="enable" or action=="disable" then
assert(#p==3 and toggle(s),"Expected item, fluid or disk and name")
local v=true
if action~="add" then local row=configRow(s,n);safe(row);v=row.value end
if action~="disable" then checkStorage(s,n) end
if type(v)=="table" then v.enabled=action~="disable" else v=action~="disable" end
local row=call(action=="add" and "network.add" or "network.set",id,v);print(rowText(row));return
end
if action=="set" then
assert(#p==4 and s=="cap","Use set capacity <name> <mB> or set TBOX/fluidTBOX/buffer <name>")
local r=live(n);assert(r.fluidSupport,"Expected a fluid tank");assert(not r.busy and not r.reserved,"Peripheral is busy or reserved")
print(rowText(call("network.set",id,integer(p[4]))));return
end
if action=="mode" or action=="priority" or action=="partition" then
assert(storage(s),"Expected item or fluid storage")
local row=configRow(s,n);safe(row);assert(enabled(row.value),"Storage is disabled; enable it first")
local kind=s=="itemContainers" and "item" or "fluid"
local current=call("network.partition",n);local v=assert(current[kind],"Storage policy unavailable")
if action=="partition" and #p==3 then display({json(v.partition)});return end
if action=="mode" then assert(#p==4 and (p[4]=="both" or p[4]=="input" or p[4]=="export"),"Expected both, input or export");v.mode=p[4]
elseif action=="priority" then assert(#p==4,"Expected integer priority");v.priority=signed(p[4])
else
assert(#p>=4,"Expected resource IDs or clear");v.partition={};local seen={}
if not (#p==4 and p[4]=="clear") then for i=4,#p do
local k=p[i];assert(k:match("^[%w_.%-]+:[%w_./%-]+$") and not seen[k],"Use unique full resource IDs without ~: "..k);seen[k]=true;v.partition[#v.partition+1]=k
end end
end
local result=call("network.partition",n,{[kind]=v});print(kind.." | "..n.." | "..json(result[kind]));return
end
error("Unknown peripheral action: "..action,0)
end
local function recipeCommand(p,api,call)
local action,key=p[1],p[2]
if action=="storage" then
local r=call("recipes.storage")
print(r.migrated and "Compressed recipe bank" or "Recipe migration pending")
if r.migrated or #r.files>0 then
print((r.stored or 0).." bytes in "..#r.files.." blocks. JSON size "..(r.plain or 0).." bytes.")
end
for _,f in ipairs(r.missing or {}) do print("Missing or invalid "..f.file.." on "..(f.disk and "disk "..f.disk or "controller")) end
if r.full then print("Low space. Free space or add a recipe disk.") end
return
end
local path="/recipe-ids.json"
local ids=loadLocal(path)
local function index(filter,exact)
local reverse,matches={},{}
for i,id in ipairs(ids) do reverse[tostring(id)]=i end
local changed=false
for _,r in ipairs(call("recipes.list")) do
local name=r.name:lower()
local short=name:match("^[^:]+:(.+)$") or name
if name:find(filter,1,true) and (not exact or name==filter or short==filter) then
local id=string.format("%.0f",r.id)
local n=reverse[id]
if not n then n=#ids+1;ids[n]=id;reverse[id]=n;changed=true end
matches[#matches+1]={n=n,name=r.name,seconds=r.seconds,chance=r.chance,secondary=r.secondary}
end
end
if changed then saveLocal(path,ids) end
return matches
end
local function list(rows,first)
local lines={first}
for _,r in ipairs(rows) do lines[#lines+1]=r.n.." | "..r.name..(r.chance and "  "..r.chance.."%" or "")..(r.secondary and "  failure items" or r.seconds and "  timed "..r.seconds.."s" or "") end
if #lines==0 then print("No matching recipes") else display(lines) end
end
if action=="list" then return list(index(table.concat(p," ",2):lower())) end
local digits=key:match("^#?(%d+)$")
local n=digits and tonumber(digits)
local raw=key:match("^@(%d+)$")
if action~="delete" and (raw or n and n>2147483647) then
raw=raw or digits
elseif action=="get" and not n then
local rows=index(key:lower(),true)
assert(#rows>0,"Unknown recipe. Run recipes list to search.")
if #rows>1 then return list(rows,"Several recipes match. Use recipes get with a number.") end
n=rows[1].n
elseif action~="delete" and not ids[n] then
index("")
end
local id=tonumber(raw or ids[n])
assert(id and id>0 and id<=9007199254740991 and id%1==0,"Unknown recipe number. Run recipes list first.")
local info,err
if action=="timed" then info,err=api.call("recipes.timed",id,tonumber(p[3]) or "off")
else info,err=api.call("recipes."..action,id) end
if not info then
if type(err)=="table" and err[1]=="unknown" then error("Recipe no longer exists. Run recipes list again.",0) end
error(failure(err),0)
end
if action=="delete" then print("Deleted recipe "..n);return end
if action=="timed" then
print(info.name.."  "..(info.seconds and "Timed retries after "..info.seconds.."s without visible inputs. Extra ingredients may be used." or "Timed retries off."))
return
end
local r=info.recipe
assert(type(r)=="table" and type(r[1])=="table","Incomplete recipe from controller")
local lines={"Recipe "..(raw and "@"..raw or "#"..n).."  "..info.name,
"Machines  "..table.concat(r[1],", "),"Inputs"}
local function row(k,amount,slot)
lines[#lines+1]="  "..resource(k,amount)..(slot and slot>0 and "  slot "..slot or "")
end
for _,x in ipairs(r[3] or {}) do for i=2,#x,2 do row(x[1],x[i+1],x[i]) end end
for _,x in ipairs(r[4] or {}) do row("~"..x[1],x[2]) end
if info.chance then
lines[#lines+1]="Success chance  "..info.chance.."%"
lines[#lines+1]=info.secondary and "Each non-primary item counts as one failure" or "Wait "..info.seconds.."s per consumed batch"
elseif info.seconds then lines[#lines+1]="Timed retries after "..info.seconds.."s without visible inputs" end
lines[#lines+1]=(info.chance or info.seconds) and "Requested output per successful sample" or "Outputs"
row(info.name,r[2],r[5])
if info.seconds and #(r[8] or {})>0 then lines[#lines+1]="Other sample outputs" end
for _,x in ipairs(r[8] or {}) do row(x[1],x[2],x[3]) end
if r[10] then lines[#lines+1]="Batch limit  "..r[10] end
display(lines)
end
local function machineStatus(m)
local a,d=m.activity,m.needs
if m.waiting then return m.waiting end
if a=="outcome" then
local line="Waiting for "..m.item.." or failure items ("..d..(d==1 and " attempt pending)" or " attempts pending)")
if m.supplied then line=line.."  "..m.supplied.." supplied, "..m.successes.." successes, "..m.failures.." failure items" end
return line
end
if a=="timed" then return string.format("Waiting for %s, retry in %.1fs",m.item,d) end
if a=="processing" then return "Waiting for visible inputs to be consumed for "..m.item end
if a=="behind" then return "Waiting for order "..tostring(d).." to finish" end
if a=="retry" then return "Retrying "..resource(d.item,math.floor(d.count)).." to "..d.destination end
if a=="output" or a=="input" or a=="materials" then
local rows={}
for k,n in pairs(d) do rows[#rows+1]=resource(k,math.floor(n)) end
table.sort(rows)
local label=a=="output" and "Waiting for output " or a=="input" and "Waiting to insert " or "Waiting for ingredients "
return label..table.concat(rows,", ")
end
local labels={crafting="Crafting",supplying="Sending ingredients",collecting="Collecting output",
cancelling="Cancelling",finishing="Finishing"}
return (labels[a] or "Processing").." "..m.item
end
local function showOrder(lines,r,n)
local progress=(r.progress or {})[r.item] or {}
local got=math.min(progress[1] or 0,r.count)
lines[#lines+1]=(n and "#"..n.."  " or "")..r.status.."  "..resource(r.item,string.format("%.0f/%.0f",got,r.count))
lines[#lines+1]="  ID "..r.id
local function add(msg)lines[#lines+1]="  "..msg end
local groups={}
for k,count in pairs(r.providers or {}) do if count>1 then groups[#groups+1]="pm"..count.."  "..k end end
table.sort(groups)
for _,line in ipairs(groups) do add(line) end
if r.state==4 then add("Cancellation requested. Check again for completion.");return end
if r.waiting then add(failure(r.waiting))
elseif r.position then add("Waiting in queue at position "..r.position)
elseif r.awaiting and #r.awaiting>0 then add("Waiting for a machine or input space on "..table.concat(r.awaiting,", ")) end
for _,m in ipairs(r.machines or {}) do
local v=m.endpoints or {}
local name=v[5] or m.id or "Machine"
if not v[5] and v[1] and v[2] and v[1]~=v[2] then name=v[1].." -> "..v[2] end
add(name.."  "..machineStatus(m))
end
if r.state==0 and r.status~="cancelled" and r.detail then add(failure(r.detail)) end
if r.delivery then add("TBOX received "..tostring(r.delivery.moved or 0).."/"..r.count) end
end
local function tasksCommand(p,call)
local path="/task-ids.json"
local lines={}
if p[1]=="list" then
local result=call("tasks.get",false,"details")
lines[1]="Tasks  parallel "..(result.parallel or 0)
local ids={}
for i,r in ipairs(result.tasks) do ids[i]=r.id;showOrder(lines,r,i) end
if #ids==0 then print("No active or queued tasks.");return end
local old=loadLocal(path)
if textutils.serialiseJSON(old)~=textutils.serialiseJSON(ids) then saveLocal(path,ids) end
else
local key=p[2]
local short=key:match("^#?(%d+)$")
local id=key
if short then
id=loadLocal(path)[tonumber(short)]
assert(type(id)=="string","Unknown task number. Run tasks first.")
elseif key:sub(1,1)=="@" then id=key:sub(2) end
assert(id~="","Expected an order ID")
local result
if p[1]=="cancel" or p[1]=="end" then result=call("tasks.cancel",id)
else result=call("tasks.get",id,"details") end
lines[1]="Task  parallel "..(result.parallel or 0)
showOrder(lines,result)
if result.jobs then lines[#lines+1]="  Jobs completed "..result.jobs.done.."/"..result.jobs.total end
end
display(lines)
end
return function(c,...)
if c=="recipes" then c="recipe" end
local a={...}
if c=="peripheral" and (a[1]=="help" or a[1]=="\045\045help" or a[1]=="set" and (a[2]=="help" or a[2]=="\045\045help" or a[3]=="help" or a[3]=="\045\045help")) then print(peripheralHelp);return true end
if a[1]=="help" or a[1]=="\045\045help" or c=="peripheral" and a[1]=="set" and (a[2]=="help" or a[2]=="\045\045help" or a[3]=="help" or a[3]=="\045\045help") then usage(c);return true end
local ok,p=pcall(parse,c,a)
if not ok then printError(tostring(p));usage(c);return false end
if c=="register" and p.action~="set" then
local success,why=pcall(function()
local aliases=loadLocal(aliasPath)
if p.action=="list" then
local names={};for name in pairs(aliases) do names[#names+1]=name end;table.sort(names)
for _,name in ipairs(names) do print(name.." | "..textutils.serialiseJSON(aliases[name])) end
if #names==0 then print("No registrations.") end
else assert(aliases[p.name],"Unknown registration: "..p.name);aliases[p.name]=nil;saveLocal(aliasPath,aliases);print("Deleted registration "..p.name) end
end)
if not success then printError(tostring(why)) end;return success
end
local api=require("api")
local function call(...)
local r,e=api.call(...)
if not r then error(failure(e),0) end
return r
end
local ticket,watch
local function reportTask(r,previous)
local line=showTask(r);if line~=previous then print(line) end
if r.state==0 then error(failure(r.detail),0) end
if r.state==2 and r.delivery then
if r.delivery.uncertain then error(tostring(r.delivery.reason),0) end
print("TBOX delivery: "..tostring(r.delivery.moved).."/"..r.count)
if r.delivery.moved~=r.count then error("Crafting completed, but TBOX delivery incomplete: "..tostring(r.delivery.reason or "Check TBOX"),0) end
end
return line
end
local success,why=pcall(function()
if c=="peripheral" then peripheralCommand(p,call);return end
if c=="recipe" then recipeCommand(p,api,call);return end
if c=="tasks" then tasksCommand(p,call);return end
if c=="register" then
local aliases=loadLocal(aliasPath)
local r=call("command","register",p.ports)
assert(type(r.ports)=="table" and #r.ports==4,"Invalid registration response")
aliases[p.name]=r.ports;saveLocal(aliasPath,aliases)
print("Registered "..p.name..". Run scan "..p.name);return
end
if c=="craft" or c=="scan" then
ticket=api.id();p.ticket=ticket
local started,problem=api.call("scan.begin",p)
if not started then
if type(problem)=="table" and problem[1]~="timeout" then ticket=nil end
error(failure(problem),0)
end
if started.machine then print("Testing "..started.machine) end
if p.registration then print("Registered machine: "..p.registration) end
if started.selectors then print("Recipe selectors: "..table.concat(started.selectors,", ")) end
print("Waiting for "..c..". Ctrl+T cancels.")
while true do
local r=call("scan.status",ticket)
if r.state=="confirm" then
local primary
local names=productNames(r.recipes)
if p.chance then
print("Success "..p.chance.."%  "..(p.secondary and "One failure per secondary item" or "Wait "..p.seconds.."s after consumption"))
primary=selectProduct(r.recipes,names)
if not primary then call("scan.finish",ticket,false,false);ticket=nil;print("Recipe discarded.");return end
if #names>1 then print("Only the primary product will be saved. Discard a failed sample.") end
names={primary}
end
local choose=c=="scan" and #names>1
for i,k in ipairs(names) do for _,recipe in ipairs(r.recipes[k]) do
print((choose and i.."  " or "")..recipe[2]..(k:sub(1,1)=="~" and " mB " or " x ")..k:gsub("^~",""))
for _,x in ipairs(recipe[3]) do
local amount=0;for i=3,#x,2 do amount=amount+x[i] end
print("  "..amount.." x "..x[1])
end
for _,x in ipairs(recipe[4]) do print("  "..x[2].." mB "..x[1]) end
end end
if choose then print("Y saves all outputs. Primary output number saves only that product.") end
write("Save recipe? [y/N] ")
local answer=read():lower()
if choose and (answer=="a" or answer:match("^%d+$")) then
if answer~="a" then
primary=names[tonumber(answer)]
while not primary do
write("Select a listed number or press Enter to discard. ")
local choice=trim(read())
if choice=="" then break end
primary=names[tonumber(choice)]
end
end
if primary or answer=="a" then
print(primary and "Only the primary product will be saved. "..primary or "Saving all outputs.")
write("Save recipe? [y/N] ")
answer=read():lower()
end
end
local keep=answer=="y" or answer=="yes"
call("scan.finish",ticket,keep,p.exact==true,primary);ticket=nil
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
["recipe.lua"]=[====[return require("cli")("recipe", ...)
]====],
["register.lua"]=[====[return require("cli")("register", ...)
]====],
["request.lua"]=[====[return require("cli")("request", ...)
]====],
["scan.lua"]=[====[return require("cli")("scan", ...)
]====],
["submit.lua"]=[====[return require("cli")("submit", ...)
]====],
["recipes.lua"]=[====[return require("cli")("recipes", ...)
]====],
["tasks.lua"]=[====[return require("cli")("tasks", ...)
]====],
}
local needed,bytes={},0
local backupDir
for name,data in pairs(files) do
local path="/"..name
if fs.exists(path) then
assert(not fs.isDir(path),"Expected file at "..path)
local f=assert(fs.open(path,"r"));local previous=f.readAll();f.close()
if previous~=data then
assert(upgrade,"Different file at "..path..". Run install-commands \045\045upgrade to back up and replace it.")
needed[#needed+1]={name=name,previous=previous};bytes=bytes+math.max(#data,512)+math.max(#previous,512)
end
else needed[#needed+1]={name=name};bytes=bytes+math.max(#data,512) end
end
local free=fs.getFreeSpace("/")
assert(free=="unlimited" or free>=bytes,"Insufficient space on computer")
table.sort(needed,function(a,b)return a.name<b.name end)
local function writeChecked(path,data)
local f=assert(fs.open(path,"w"));local ok,e=pcall(f.write,data);f.close();assert(ok,e)
local check=assert(fs.open(path,"r"));local copy=check.readAll();check.close();assert(copy==data,"Failed to verify "..path)
end
for _,row in ipairs(needed) do if row.previous~=nil then
if not backupDir then
local base="/command-backup-"..os.epoch("utc");backupDir=base;local i=0
while fs.exists(backupDir) do i=i+1;backupDir=base.."-"..i end
fs.makeDir(backupDir)
end
writeChecked(backupDir.."/"..row.name,row.previous)
end end
if backupDir then print("Previous commands backed up to "..backupDir) end
for _,row in ipairs(needed) do writeChecked("/"..row.name,files[row.name]) end
print("Commands installed. Run from /")
print("Try peripheral help, tasks help, recipes help, register help or scan help.")
