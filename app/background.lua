-- Runs every few minutes while the app is closed: sends what is waiting and keeps the home screen tile right.
local core = require("core")
if core.signed_in() then
  core.on_idle = function() core.fetch() end
  if #core.queue() > 0 then core.pump() else core.fetch() end
end
core.tile()
