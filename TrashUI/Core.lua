local addonName, ns = ...

-- Shared namespace for all TrashUI modules.
ns.name = addonName
ns.modules = {}

function ns:Print(...)
    print("|cff00ccffTrashUI|r:", ...)
end

function ns:RegisterModule(name, module)
    self.modules[name] = module
    return module
end

-- Slash commands: /tui <module> [args]
SLASH_TRASHUI1 = "/tui"
SlashCmdList.TRASHUI = function(msg)
    local cmd, rest = strsplit(" ", strtrim(msg or ""), 2)
    cmd = cmd and cmd:lower() or ""

    local module = ns.modules[cmd]
    if module and module.OnSlashCommand then
        module:OnSlashCommand(rest)
        return
    end

    ns:Print("commands:")
    ns:Print("  /tui melee preview  - toggle indicator preview outside combat")
    ns:Print("  /tui melee debug    - print range check results for current target")
    ns:Print("  /tui crescents preview - toggle health / threat crescents outside combat")
    ns:Print("  /tui threat debug   - print raw threat values for current target")
    ns:Print("  /tui rage debug     - print current / max rage (warrior only)")
    ns:Print("  /tui auras scan     - print spell IDs of current auras (out of combat)")
end
