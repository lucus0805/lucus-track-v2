-- KL trade loader + receiver movement fix
-- Use this file INSTEAD OF the old kl_trade_auto_loader (2).lua.
-- It loads the original loader, while disabling only the receiver's farm anchor.

local env = getgenv()
local Players = game:GetService("Players")
local player = Players.LocalPlayer

local function getReceiverName()
    local override = env.KL_RECEIVER
    if type(override) == "string" and override ~= "" then
        return override
    end
    local cfg = env.TradeConfig
    if type(cfg) == "table" and type(cfg.Receiver) == "string" and cfg.Receiver ~= "" then
        return cfg.Receiver
    end
    return "ZelioRx"
end

local isReceiver = player and player.Name:lower() == getReceiverName():lower()

if isReceiver then
    task.spawn(function()
        while true do
            -- The farm script's Heartbeat calls this function to keep the
            -- character suspended. Replace it only on the receiver account.
            local debugState = env.klDebug
            local characterApi = type(debugState) == "table" and debugState.Character
            if type(characterApi) == "table" then
                characterApi.anchorInAir = function()
                    local character = player.Character
                    local root = character and character:FindFirstChild("HumanoidRootPart")
                    local anchor = root and root:FindFirstChild("jacky")
                    if anchor then
                        anchor:Destroy()
                    end
                end
            end

            -- Also remove an anchor that was created before this patch ran.
            local character = player.Character
            local root = character and character:FindFirstChild("HumanoidRootPart")
            local anchor = root and root:FindFirstChild("jacky")
            if anchor then
                anchor:Destroy()
            end

            task.wait(0.2)
        end
    end)
end

-- Run the unchanged original trade loader.
local url = "https://raw.githubusercontent.com/lucus0805/lucus-track-v2/refs/heads/main/kl_trade_auto_loader%20(2).lua"
local ok, source = pcall(function()
    return game:HttpGet(url)
end)
if not ok or type(source) ~= "string" or source == "" then
    warn("[KL] Could not download original trade loader: " .. tostring(source))
    return
end

local compiler = loadstring or load
local fn, err = compiler(source)
if not fn then
    warn("[KL] Original trade loader compile error: " .. tostring(err))
    return
end
fn()
