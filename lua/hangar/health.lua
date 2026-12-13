---`:checkhealth hangar` — self-diagnose setup problems.
---
---The checks themselves live in |hangar.doctor| so `:checkhealth hangar` and
---`:Hangar doctor` cannot disagree; this module only maps their levels onto
---vim.health.
local M = {}

local health = vim.health

---Entry point for `:checkhealth hangar`.
function M.check()
  health.start("hangar.nvim")
  for _, c in ipairs(require("hangar.doctor").check()) do
    -- written out rather than indexed by level: vim.health.ok takes no advice,
    -- and a dynamic call reads as a two-argument call to the type checker
    if c.level == "error" then
      if c.fix then
        health.error(c.message, c.fix)
      else
        health.error(c.message)
      end
    elseif c.level == "warn" then
      if c.fix then
        health.warn(c.message, c.fix)
      else
        health.warn(c.message)
      end
    else
      health.ok(c.message)
    end
  end
end

return M
