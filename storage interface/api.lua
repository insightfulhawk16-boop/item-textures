local api = {}

local modem = assert(peripheral.find("modem", function(_, m)
    return not m.isWireless()
end), "Wired modem not found")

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
    local id = api.id()
    local timer = os.startTimer(api.timeout)

    modem.transmit(SERVER, CHANNEL, {
        "ui", id, command, ...
    })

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
            api.automation = namespace("automation", {"export","import"})

return api.call(command, ...)
        end
    end

    return t
end

api.quarantine = namespace("quarantine", {"list","get","add","set","delete"})
api.network = namespace("network", {"list","get","add","set","delete","peripherals","config","role","tbox","partition"})
api.recipes = namespace("recipes",{"list","get","add","set","delete","machines","storage","move"})
api.tasks = namespace("tasks",{"get","plan","submit","cancel"})
api.storage=namespace("storage",{"get","withdraw"})

return api
