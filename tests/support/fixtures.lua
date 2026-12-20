-- tests/support/fixtures.lua
-- Shared, readable test data builders for the addon behaviour suites.

local F = {}

F.TESTER = { name = "Tester", realm = "TestRealm" }
F.ALT = { name = "Altchar", realm = "TestRealm" }

-- A valid preset with two tabs. Callers can override fields.
function F.config(overrides)
    overrides = overrides or {}
    local config = {
        revision = overrides.revision or 1,
        updatedAt = overrides.updatedAt or 0,
        general = overrides.general or {
            messages = { "SAY", "GUILD", "LOOT" },
            channels = { "General" },
        },
        tabs = overrides.tabs or {
            { name = "Trade", messages = { "SAY", "CHANNEL" }, channels = { "General" } },
            { name = "Raid", messages = { "RAID", "PARTY" }, channels = {} },
        },
    }
    return config
end

-- Builds a SavedVariables table shaped like ChatTabPresetsDB.
-- opts.missingConfig = true -> no config (fresh account)
-- opts.onboardingDismissed (default true when a config exists, false otherwise)
-- opts.characters = map guid -> state
-- opts.revision = shortcut to set config.revision
function F.db(config, opts)
    opts = opts or {}
    local db = {
        schemaVersion = 1,
        characters = opts.characters or {},
        onboardingDismissed = opts.onboardingDismissed,
    }
    if not opts.missingConfig then
        local cfg = config or F.config()
        if opts.revision then cfg.revision = opts.revision end
        db.config = cfg
    end
    if db.onboardingDismissed == nil then
        db.onboardingDismissed = db.config ~= nil and true or false
    end
    return db
end

function F.characters(prompted, appliedRevision)
    return function(guid)
        local state = { prompted = prompted == true }
        if appliedRevision ~= nil then state.appliedRevision = appliedRevision end
        return { [guid] = state }
    end
end

return F
